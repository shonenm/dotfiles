import { execFile } from "node:child_process";
import { promisify } from "node:util";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { stripTerminalSequences, truncateToWidth, visibleWidth } from "@earendil-works/pi-tui";

const execute = promisify(execFile);
type Kind = "agent" | "workflow" | "monitor" | "pueue" | "delegate" | "service";
type Job = { kind: Kind; id: string; state: string; since: number; parent?: string; name?: string; owned?: boolean };
type QueueTask = { label?: string; status: string | Record<string, { result?: unknown }> };
const safe = (s: string) => stripTerminalSequences(s).replace(/[\x00-\x1f\x7f]/g, " ").slice(0, 160);
const age = (start: number) => {
  const seconds = Math.max(0, Math.floor((Date.now() - start) / 1000));
  return seconds < 60 ? seconds + "s" : Math.floor(seconds / 60) + "m" + seconds % 60 + "s";
};
const hints = { agent: "/subagents-fleet", workflow: "/workflows status", monitor: "MonitorList",
  delegate: "pueue status", pueue: "pueue status", service: "pueue status" };

// Only keep metadata across a hot reload of the same process and session.
// Never persist commands, prompts, environment variables or tool results.
const shared = globalThis as typeof globalThis & { __piActivityReload?: { session: string; jobs: Job[] } };
export class Activity {
  readonly tools = new Map<string, { name: string; since: number }>();
  private jobs = new Map<string, Job>();
  private session = "";
  private file?: string;
  private ctx?: ExtensionContext;
  private generation = 0;
  private timer?: NodeJS.Timeout;
  private pending?: Promise<void>;
  private retry = false;
  private queue = "checking";
  private alerts: string[] = [];
  private permission = false;
  private slashAgent = "";
  private pendingMessage = false;
  private loops = "";
  private external: string[] = [];
  private tick?: NodeJS.Timeout;
  private lastNotice = "";
  private rexReport = "";
  private unsub: (() => void)[] = [];
  redraw?: () => void;
  title?: () => void;

  start(pi: ExtensionAPI, ctx: ExtensionContext) {
    this.stop(false);
    this.ctx = ctx;
    this.session = ctx.sessionManager.getSessionId();
    this.file = ctx.sessionManager.getSessionFile();
    const saved = shared.__piActivityReload;
    delete shared.__piActivityReload;
    if (saved?.session === this.session) {
      for (const job of saved.jobs) this.jobs.set(job.kind + ":" + job.id, job);
    }
    this.unsub.push(pi.events.on("agent-notify:permission", waiting => {
      this.permission = waiting === true;
      this.changed();
    }));
    this.unsub.push(pi.events.on("dotfiles:delegate-queued", data => {
      const id = (data as { taskId?: string })?.taskId;
      if (!id || !/^\d+$/.test(id)) return;
      this.jobs.set("delegate:" + id, { kind: "delegate", id, state: "queued", since: Date.now(), owned: true });
      void this.refresh(true);
      this.changed();
    }));
    for (const topic of ["monitor:started", "monitor:finished", "subagent:async-started",
      "subagent:async-complete", "task:subagent:lifecycle", "pi-dynamic-workflows:lifecycle"]) {
      this.unsub.push(pi.events.on(topic, data => {
        if (data && typeof data === "object") this.event(topic, data as Record<string, unknown>);
      }));
    }
  }

  stop(reload: boolean) {
    this.reportRex(true);
    if (reload && this.ctx) {
      // pi-loop shuts down its monitor manager on session_shutdown.
      const jobs = [...this.jobs.values()].filter(job => job.kind !== "monitor" || job.state === "failed");
      shared.__piActivityReload = { session: this.session, jobs };
    }
    this.generation++;
    for (const off of this.unsub.splice(0)) off();
    clearTimeout(this.timer);
    clearInterval(this.tick);
    this.tick = undefined;
    this.pending = this.ctx = this.redraw = this.title = undefined;
    this.retry = false;
    this.queue = "checking";
    this.permission = this.pendingMessage = false;
    this.slashAgent = "";
    this.alerts = [];
    this.external = [];
    this.loops = this.lastNotice = "";
    this.jobs.clear();
    this.tools.clear();
  }

  private event(topic: string, data: Record<string, unknown>) {
    if (data.sessionId && data.sessionId !== this.session && data.sessionId !== this.file) return;
    const kind = topic.startsWith("monitor:") ? "monitor" : topic.startsWith("pi-dynamic") ? "workflow" : "agent";
    const raw = data.monitorId ?? data.id ?? data.runId;
    if (typeof raw !== "string" && typeof raw !== "number") return;
    const id = safe(String(raw));
    const key = kind + ":" + id;
    const status = String(data.status ?? "");
    const parent = typeof data.parentWorkflowRunId === "string" ? safe(data.parentWorkflowRunId) : undefined;
    const name = data.agent ?? data.name ?? data.description;
    const job = this.jobs.get(key) ?? { kind, id, since: Date.now(), state: "running", parent,
      name: typeof name === "string" ? safe(name) : undefined };
    if (topic.endsWith("started") || ["started", "resumed", "paused"].includes(status)) {
      if (job.state === "failed") job.since = Date.now();
      job.state = status === "paused" ? "paused" : "running";
      this.jobs.set(key, job);
    } else {
      const cancelled = /cancel|abort|stop/i.test(status) || data.cancelled === true;
      const failed = !cancelled && (/fail|error|timeout/i.test(status) || data.success === false ||
        (typeof data.exitCode === "number" && data.exitCode !== 0));
      this.finish(key, job, failed, cancelled);
    }
    this.changed();
  }

  private finish(key: string, job: Job, failed: boolean, cancelled = false) {
    if (job.state === "failed") return;
    const label = job.kind + " #" + job.id;
    if (failed) {
      this.jobs.set(key, { ...job, state: "failed" });
      this.ctx?.ui.notify("✗ " + label + " · /status bg", "error");
    } else {
      this.jobs.delete(key);
      if (!cancelled && Date.now() - job.since >= 60_000 && !job.parent)
        this.ctx?.ui.notify("✓ " + label + " · " + age(job.since), "info");
    }
  }

  // Pi owns the root OSC 7501 record (foreground, dialogs and compaction).
  // Only report counts on our child record, never raw messages or commands.
  private reportRex(clear = false) {
    if (!process.env.REX_BLOCK || process.env.TMUX || !process.stdout.isTTY || process.env.PI_PROGRAM_STATUS === "0") return;
    const roots = this.roots().filter(job => !this.isQueue(job) || job.owned);
    const running = roots.filter(job => job.state === "running").length || Number(!!this.slashAgent);
    const failed = [...this.jobs.values()].filter(job => job.state === "failed").length;
    const waiting = roots.filter(job => job.state !== "running" && job.state !== "failed").length;
    const loops = this.loops.match(/\d+ (?:loops?|workflows?|orchestrations?|monitors?|tasks?)\b/g) ?? [];
    const counts = loops.filter(label => !label.includes("monitor") || !roots.some(job => job.kind === "monitor"));
    const parts = [failed && failed + " failed", running && running + " running", waiting && waiting + " queued/paused", ...counts].filter(Boolean);
    const state = clear || !parts.length ? "clear" : failed ? "error" :
      running || counts.some(label => label.includes("monitor")) ? "working" : "idle";
    const report = state === "clear" ? "" : state + ":app=pi:msg=" + Buffer.from(parts.join(" · ")).toString("base64");
    if (report === this.rexReport) return;
    this.rexReport = report;
    process.stdout.write("\x1b]7501;id=pi-bg:state=" + (report || "clear") + "\x1b\\");
  }

  private changed() {
    this.reportRex();
    const active = [...this.jobs.values()].some(j => j.state === "running" && !this.isQueue(j));
    if (active && !this.tick) {
      this.tick = setInterval(() => this.redraw?.(), 1000);
      this.tick.unref();
    } else if (!active && this.tick) {
      clearInterval(this.tick);
      this.tick = undefined;
    }
    this.title?.();
    this.redraw?.();
  }

  // The query excludes history. Fetch terminal outcomes only on disappearance.
  private async tasks(filter: string) {
    const { stdout } = await execute("pueue", ["status", "--json", filter],
      { timeout: 1500, maxBuffer: 8 * 1024 * 1024 });
    const tasks = JSON.parse(stdout).tasks as Record<string, QueueTask>;
    if (!tasks || typeof tasks !== "object") throw Error("Invalid queue");
    return tasks;
  }

  refresh(again = false): Promise<void> {
    if (!this.ctx) return Promise.resolve();
    if (this.pending) {
      this.retry ||= again;
      return this.pending;
    }
    clearTimeout(this.timer);
    const token = this.generation;
    this.pending = this.poll(token).finally(() => {
      if (token !== this.generation) return;
      this.pending = undefined;
      this.changed();
      const active = [...this.jobs.values()].some(job => this.isQueue(job) && job.state !== "failed");
      if (this.retry || active || this.queue) {
        const delay = this.retry ? 0 : this.queue ? 30000 : 3000;
        this.retry = false;
        this.timer = setTimeout(() => void this.refresh(), delay);
        this.timer.unref();
      }
    });
    return this.pending;
  }

  private isQueue(job: Job) {
    return ["pueue", "delegate", "service"].includes(job.kind);
  }

  private async poll(token: number) {
    try {
      const tasks = await this.tasks("status!=success status!=failed");
      if (token !== this.generation) return;
      const gone = [...this.jobs].filter(([, job]) => this.isQueue(job) && job.state !== "failed" && !tasks[job.id]);
      const outcomes = gone.length ? await this.tasks("") : {};
      if (token !== this.generation) return;
      for (const [key, job] of gone) {
        const status = outcomes[job.id]?.status;
        const result = typeof status === "object" ? status.Done?.result : undefined;
        if (result === undefined) {
          if (!status) this.jobs.delete(key);
          else job.state = "unknown";
        } else {
          const cancelled = /killed|cancel/i.test(JSON.stringify(result));
          this.finish(key, job, result !== "Success" && !cancelled, cancelled);
        }
      }
      for (const [id, task] of Object.entries(tasks)) {
        const state = typeof task.status === "string" ? task.status : Object.keys(task.status)[0];
        if (state === "Done") continue;
        const kind = task.label === "pi-delegate" ? "delegate" : task.label === "service" ? "service" : "pueue";
        const key = kind + ":" + id;
        const previous = this.jobs.get(key);
        this.jobs.set(key, { kind, id, state: state.toLowerCase(), since: previous?.since ?? Date.now(), owned: previous?.owned });
      }
      this.queue = "";
    } catch {
      if (token === this.generation) this.queue = "unavailable";
    }
  }

  update(statuses: ReadonlyMap<string, string>, pending: boolean) {
    this.pendingMessage = pending;
    const line = safe(statuses.get("loops") ?? "");
    const slashAgent = safe(statuses.get("subagent-slash") ?? "");
    const alerts = [...statuses.values()].map(safe).filter(s => /\b(error|failed|blocked|approval required|waiting for input)\b/i.test(s));
    if (line === this.loops && slashAgent === this.slashAgent && alerts.join() === this.alerts.join()) return;
    this.slashAgent = slashAgent;
    this.loops = line;
    this.alerts = alerts;
    const token = this.generation;
    queueMicrotask(() => {
      if (token !== this.generation) return;
      const notice = this.alerts.join(" · ");
      if (notice && this.lastNotice !== notice) this.ctx?.ui.notify(notice, "warning");
      this.lastNotice = notice;
      this.reportRex();
      this.title?.();
    });
  }

  private roots() {
    return [...this.jobs.values()].filter(job => !job.parent || !this.jobs.has("workflow:" + job.parent));
  }

  get attention() {
    return this.permission || this.alerts.length > 0 || [...this.jobs.values()].some(j => j.state === "failed");
  }

  summary(width: number) {
    const counts = new Map<string, number>();
    let oldest = Infinity;
    const parts: string[] = [];
    const attention = this.alerts.length + Number(this.permission);
    if (this.permission) parts.push("⚠ approval");
    if (this.alerts.length) parts.push("⚠ " + this.alerts.length + " alerts");
    const failed = [...this.jobs.values()].filter(j => j.state === "failed").length;
    if (failed) parts.push("✗ " + failed + " failed");
    if (this.queue) parts.push("? pueue " + this.queue);
    for (const job of this.roots()) {
      if (job.state === "failed" || (this.queue && this.isQueue(job))) continue;
      const label = job.state === "running" ? job.kind : job.state;
      counts.set(label, (counts.get(label) ?? 0) + 1);
      if (job.state === "running") oldest = Math.min(oldest, job.since);
    }
    if (this.slashAgent && !counts.has("agent")) counts.set("agent", 1);
    if (this.pendingMessage) parts.push("message queued");
    for (const [label, n] of counts) parts.push(n + " " + label);
    // The loop plugin already includes monitors. Never add the two counters.
    const known = counts.get("monitor") ?? 0;
    const reported = Number(this.loops.match(/▶\s*(\d+) monitors?/)?.[1] ?? 0);
    const loop = known && reported ? this.loops.replace(/▶\s*\d+ monitors?/, reported > known ? "▶ " + (reported - known) + " extra" : "")
      .replace(/^[ ·|]+|[ ·|]+$/g, "").replace(/ ·\s*· /g, " · ") : this.loops;
    if (loop) parts.push(loop);
    if (!parts.length) return "";
    const long = parts.join(" · ") + (oldest < Infinity ? " · " + age(oldest) : "");
    const compact = [attention && "⚠" + attention, failed && "✗" + failed,
      this.queue && "?Q", this.pendingMessage && "msg", ...[...counts].map(([k, n]) => k.slice(0, 3) + n), loop && "↻"].filter(Boolean).join(" ");
    return truncateToWidth(visibleWidth(long) <= width ? long : compact, width, "");
  }

  titleState(fallback: string) {
    if (this.permission || this.alerts.length) return "⚠";
    if (this.attention) return "✗";
    if (this.tools.size || fallback === "RUN") return fallback;
    if (this.queue === "unavailable") return "?";
    const roots = this.roots().filter(job => !this.isQueue(job) || job.owned);
    const running = roots.filter(job => job.state === "running").length || Number(!!this.slashAgent);
    if (running) return "BG:" + running;
    if (this.loops || roots.length) return "↻";
    return fallback;
  }

  async peers() {
    const token = this.generation;
    if (process.env.REX_BLOCK && !process.env.TMUX) {
      try {
        const { stdout } = await execute("rex-tools", ["agents"], { timeout: 4000 });
        if (token === this.generation) this.external = stdout.split("\n").filter(Boolean).map(safe);
      } catch { if (token === this.generation) this.external = ["? Rex unavailable"]; }
      return;
    }
    if (!process.env.TMUX) return;
    try {
      const { stdout } = await execute("tmux", ["list-panes", "-a", "-F", "#{pane_id} #{@agent_provider} #{pane_title}"], { timeout: 1000 });
      if (token === this.generation) this.external = stdout.split("\n").filter(s =>
        s.startsWith("%") && !s.startsWith(process.env.TMUX_PANE + " ") && /^%\d+ pi π /.test(s)).map(safe);
    } catch { if (token === this.generation) this.external = ["? tmux unavailable"]; }
  }

  rows() {
    const rows: { label: string; detail: string; key?: string }[] = [];
    if (this.permission) rows.push({ label: "⚠ approval required", detail: "Permission gate" });
    if (this.pendingMessage) rows.push({ label: "message queued", detail: "F5 · restore queue" });
    if (this.slashAgent) rows.push({ label: this.slashAgent, detail: "/subagents-fleet" });
    for (const label of this.alerts) rows.push({ label: "⚠ " + label, detail: "Extension status" });
    if (this.queue) rows.push({ label: "? pueue " + this.queue, detail: "pueue status" });
    if (this.loops) rows.push({ label: this.loops, detail: "/loop · MonitorList" });
    const jobs = [...this.jobs.entries()];
    for (const [key, job] of jobs.sort((a, b) => Number(!!a[1].parent) - Number(!!b[1].parent))) {
      const scope = this.isQueue(job) && !job.owned ? "shared · " : "";
      const prefix = job.parent ? "↳ " + job.parent + " / " : scope;
      rows.push({ label: prefix + job.kind + " #" + job.id + " · " + job.state + " · " + age(job.since),
        detail: [job.name, hints[job.kind], job.kind === "workflow" && job.id].filter(Boolean).join(" "), key });
    }
    for (const label of this.external) rows.push({ label: (process.env.TMUX ? "tmux" : "Rex") + " · " + label, detail: "Other pane · snapshot" });
    return rows;
  }

  acknowledge(key?: string) {
    if (key && this.jobs.get(key)?.state === "failed") {
      this.jobs.delete(key);
      this.changed();
    }
  }
}
