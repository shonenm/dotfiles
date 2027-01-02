// Pi UI shell: one owner for header, composer, footer, working indicator, and tab title.

import {
  CustomEditor,
  UserMessageComponent,
  VERSION,
  type ExtensionAPI,
  type ExtensionContext,
  type Theme,
} from "@earendil-works/pi-coding-agent";
import {
  compositeTuiLine,
  Container,
  Editor,
  isKeyRelease,
  isKeyRepeat,
  matchesKey,
  parseKey,
  stripTerminalSequences,
  TuiAltScreen,
  type TUI,
  type TuiMouseEvent,
  truncateToWidth,
  visibleWidth,
  type Focusable,
} from "@earendil-works/pi-tui";
import { Activity } from "./lib/activity.ts";
import { execSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { basename, join } from "node:path";

type DisplayMode = "off" | "on";
type EditorFactory = NonNullable<ReturnType<ExtensionContext["ui"]["getEditorComponent"]>>;
type ShellEditorFactory = EditorFactory & { __piUiShell?: true };

const MODE_FILE = join(homedir(), ".pi", "agent", "statusline-mode");
const DIRTY_CHECK_INTERVAL_MS = 5000;
const HIDDEN_STATUSES = new Set(["pi-permission-system", "extmgr"]);

function loadMode(): DisplayMode {
  try {
    return readFileSync(MODE_FILE, "utf-8").trim() === "off" ? "off" : "on";
  } catch { return "on"; }
}

function saveMode(value: DisplayMode): void {
  try { writeFileSync(MODE_FILE, value); } catch { /* non-fatal */ }
}

let mode = loadMode();
let dirtyState = false;
let lastDirtyCheck = 0;
let currentTool = "";
let running = false;
let startedAt = 0;
let compacted = false;
let scrollMode = false;
let branchName = "";
let fastModels: string[] = [];
let scopeWarning = "";
let latestStatuses: string[] = [];
const activity = new Activity();

function checkGitDirty(): boolean {
  try {
    return execSync("git status --porcelain", {
      encoding: "utf-8",
      timeout: 1000,
      stdio: ["pipe", "pipe", "ignore"],
    }).trim().length > 0;
  } catch { return false; }
}

function refreshSnapshot(): void {
  void activity.refresh(true);
  const now = Date.now();
  if (now - lastDirtyCheck > DIRTY_CHECK_INTERVAL_MS) {
    dirtyState = checkGitDirty();
    lastDirtyCheck = now;
  }
}

function formatTokens(value: number): string {
  if (value < 1000) return `${value}`;
  if (value < 1_000_000) return `${(value / 1000).toFixed(1)}k`;
  return `${(value / 1_000_000).toFixed(1)}M`;
}

// Read persisted usage only on demand. The branch includes pre-compaction history.
function cacheRows(ctx: ExtensionContext): Array<[string, string]> {
  const requests: { read: number; total: number }[] = [];
  let write = 0, compact = 0, compactions = 0, missing = 0;
  for (const entry of ctx.sessionManager.getBranch()) {
    if (entry.type === "compaction") {
      compactions++;
      const u = entry.usage;
      if (u) compact += u.input + u.cacheWrite + u.cacheRead;
      else missing++;
      continue;
    }
    if (entry.type !== "message" || entry.message.role !== "assistant") continue;
    const u = entry.message.usage;
    const total = u.input + u.cacheRead + u.cacheWrite;
    if (!(total > 0) || !(u.cacheRead >= 0 && u.cacheRead <= total)) continue;
    requests.push({ read: u.cacheRead, total });
    write += u.cacheWrite;
  }
  const sum = (rows: typeof requests) => rows.reduce((n, r) => n + r.total, 0);
  const reads = (rows: typeof requests) => rows.reduce((n, r) => n + r.read, 0);
  const rate = (rows: typeof requests) => {
    const n = sum(rows), r = reads(rows);
    if (!n) return "—";
    if (!r) return "0 read / unreported";
    return r < n && r / n >= 0.99995 ? ">99.99%" : (100 * r / n).toFixed(2) + "%";
  };
  const zero = requests.filter(r => !r.read);
  const fresh = requests.map(r => r.total - r.read).sort((a, b) => a - b);
  const mid = Math.floor(fresh.length / 2);
  const median = fresh.length ? (fresh[mid] + fresh[Math.floor((fresh.length - 1) / 2)]) / 2 : null;
  return [
    ["BRANCH", `${rate(requests)} · ${requests.length} calls`],
    ["LAST", rate(requests.slice(-1))],
    ["LAST 10", rate(requests.slice(-10))],
    ["INPUT", sum(requests).toLocaleString("en-US")],
    ["READ", reads(requests).toLocaleString("en-US")],
    ["WRITE", write.toLocaleString("en-US")],
    ["NOT READ", (sum(requests) - reads(requests)).toLocaleString("en-US")],
    ["P50 NEW", median?.toLocaleString("en-US") ?? "—"],
    ["ZERO READ", `${zero.length} · ${formatTokens(sum(zero))} input`],
    ["COMPACT", `${compactions} · ${missing === compactions && missing ? "?" : formatTokens(compact)} input${missing ? " (partial)" : ""}`],
  ];
}

function formatCwd(cwd: string): string {
  const home = homedir();
  return cwd === home ? "~" : cwd.startsWith(`${home}/`) ? `~/${cwd.slice(home.length + 1)}` : cwd;
}

function cleanStatus(value: string): string {
  return value.replace(/\x1b\[[0-9;]*m/g, "").replace(/[\r\n\t]+/g, " ").replace(/\s+/g, " ").trim();
}

function balanceLine(left: string, right: string, width: number): string {
  if (!left) return truncateToWidth(right, width);
  if (!right) return truncateToWidth(left, width);
  const rightWidth = visibleWidth(right);
  if (rightWidth >= width - 3) return truncateToWidth(right, width);
  const fittedLeft = truncateToWidth(left, width - rightWidth - 3);
  return truncateToWidth(fittedLeft + " ".repeat(Math.max(3, width - visibleWidth(fittedLeft) - rightWidth)) + right, width);
}

function fitBorder(left: string, right: string, width: number, paint: (text: string) => string): string {
  if (width <= 1) return paint("─".repeat(Math.max(0, width)));
  let lhs = left, rhs = right;
  while (visibleWidth(lhs) + visibleWidth(rhs) + 5 > width && visibleWidth(rhs) > 0) {
    rhs = truncateToWidth(rhs, visibleWidth(rhs) - 1, "");
  }
  while (visibleWidth(lhs) + visibleWidth(rhs) + 5 > width && visibleWidth(lhs) > 0) {
    lhs = truncateToWidth(lhs, visibleWidth(lhs) - 1, "");
  }
  return paint("─") + lhs + paint("─".repeat(Math.max(1, width - visibleWidth(lhs) - visibleWidth(rhs) - 2))) + rhs + paint("─");
}

// Pi 1.12 exposes scroll keys but not a sticky transcript row. Use the same
// fullscreen composition pass as "Jump to latest", never the editor or scrollback.
type RenderedChildren = {
  height: number;
  children: readonly unknown[];
  entries: readonly ({ kind: "lines"; lines: readonly string[] } | { kind: "nested"; childLines: RenderedChildren })[];
};
// Pi 1.10 keeps each child's flattened output on the container itself.
type LegacyLines = {
  children: readonly { childLines?: LegacyLines }[];
  parts: readonly (readonly string[])[];
  lines: readonly string[];
};
type PromptRow = { row: number; lastTextRow: number; text: string };

function promptRows(content: RenderedChildren | LegacyLines): PromptRow[] {
  const prompts: PromptRow[] = [];
  let row = 0;
  function visit(group: RenderedChildren | LegacyLines) {
    if ("parts" in group) {
      for (const [i, lines] of group.parts.entries()) {
        const child = group.children[i];
        if (child instanceof UserMessageComponent) addPrompt(lines);
        else if (child.childLines?.lines === lines) {
          visit(child.childLines);
          continue;
        }
        row += lines.length;
      }
      return;
    }
    for (const [i, entry] of group.entries.entries()) {
      if (entry.kind === "nested") {
        visit(entry.childLines);
        continue;
      }
      if (group.children[i] instanceof UserMessageComponent) addPrompt(entry.lines);
      row += entry.lines.length;
    }
  }
  function addPrompt(lines: readonly string[]) {
    const first = lines.findIndex(line => stripTerminalSequences(line).trim());
    if (first < 0) return;
    const last = lines.findLastIndex(line => stripTerminalSequences(line).trim());
    prompts.push({ row, lastTextRow: row + last, text: stripTerminalSequences(lines[first]).trim() });
  }
  visit(content);
  return prompts;
}

type TranscriptView = {
  child: { childLines?: LegacyLines; [key: symbol]: (() => RenderedChildren | undefined) | undefined };
  contentHeight: number;
  isFollowingEnd: boolean;
  scrollTop: number;
  viewportHeight: number;
  contentLines?: RenderedChildren;
  scrollTo(row: number): void;
};
type FullscreenHooks = {
  compositeScrollToEndIndicator(screen: string[], layout: { primaryScrollView?: TranscriptView }, width: number): string[];
  handleViewportInput(data: string): { consume: boolean } | undefined;
  shouldDeferViewportInput(): boolean;
  isOverlayFocused(): boolean;
  hasActiveSelection(): boolean;
  parseSgrMouseEvent(data: string): { x: number; y: number; button: number; release: boolean } | undefined;
};

function installPromptBar(tui: TUI, theme: Theme) {
  if (!(tui instanceof TuiAltScreen)) return;
  // The host passes a forwarding Proxy. Saving a method from it would recurse
  // when the renderer changes. Only wrap this instance, not the shared prototype.
  const host = tui as unknown as FullscreenHooks;
  const base: FullscreenHooks = Object.getPrototypeOf(tui);
  if (!base.compositeScrollToEndIndicator || !base.handleViewportInput || !base.parseSgrMouseEvent ||
      !base.shouldDeferViewportInput || !base.hasActiveSelection || !base.isOverlayFocused) return;
  // ScrollView drops its resize anchor at the end. Container still holds the
  // last render; pi-tui does not re-export getRenderedChildLines.
  const rendered = Object.getOwnPropertySymbols(Container.prototype).find(key => key.description === "renderedChildLines");
  const cache = new WeakMap<RenderedChildren | LegacyLines, PromptRow[]>();
  let halfPage = 1;
  let target: { view: TranscriptView; row: number; width: number } | undefined;
  const blocked = (ui: FullscreenHooks) => ui.isOverlayFocused() || ui.shouldDeferViewportInput() || ui.hasActiveSelection();
  host.compositeScrollToEndIndicator = function(screen, layout, width) {
    const result = base.compositeScrollToEndIndicator.call(this, screen, layout, width);
    target = undefined;
    const view = layout.primaryScrollView;
    halfPage = Math.max(1, Math.floor((view?.viewportHeight ?? 0) / 2));
    if (!view || view.viewportHeight < 3 || width < 12 || blocked(this) ||
        /\x1b(?:_G|\]1337;File=)/.test(result[0] ?? "")) return result;
    const content = view.contentLines ?? (rendered && view.child?.[rendered]?.()) ?? view.child?.childLines;
    if (!content || ("parts" in content ? content.lines.length : content.height) !== view.contentHeight) return result;
    let prompts = cache.get(content);
    if (!prompts) {
      prompts = promptRows(content);
      cache.set(content, prompts);
    }
    // Pick the turn first: a visible prompt must not fall back to an older one.
    const prompt = view.isFollowingEnd ? prompts.at(-1) : prompts.findLast(p => p.row <= view.scrollTop);
    if (!prompt || prompt.lastTextRow >= view.scrollTop) return result;
    const available = width - 1; // Leave the scrollbar clickable.
    const prefix = width >= 30 ? (scrollMode ? " ↑ p │ " : " ↑ ^O p │ ") : " ↑ ";
    const label = truncateToWidth(prefix + prompt.text, available);
    const bar = theme.bg("selectedBg", theme.fg("text", label + " ".repeat(available - visibleWidth(label))));
    const frame = [...result];
    frame[0] = compositeTuiLine(result[0] ?? "", bar, 0, available, width);
    target = { view, row: prompt.row, width: available };
    return frame;
  };
  host.handleViewportInput = function(data) {
    const toggle = matchesKey(data, "ctrl+o");
    if (toggle && !scrollMode && !this.isOverlayFocused() && !isKeyRelease(data) && !isKeyRepeat(data)) {
      // A pending Tab or @ request can otherwise open after Ctrl+O and
      // redirect j/k and Ctrl+D/U to the draft via capturesViewportInput.
      const focused = tui.getFocusedComponent();
      if (focused instanceof Editor) {
        const cancel = Reflect.get(focused, "cancelAutocomplete");
        if (typeof cancel === "function") cancel.call(focused);
      }
    }
    if (!this.isOverlayFocused() && !this.shouldDeferViewportInput()) {
      const exitToEnd = scrollMode && matchesKey(data, "escape");
      if (toggle || exitToEnd) {
        if (!isKeyRelease(data) && !isKeyRepeat(data)) {
          scrollMode = !scrollMode;
          if (exitToEnd) tui.scrollToBottom();
          tui.requestRender();
        }
        return { consume: true };
      }
      if (scrollMode) {
        const step = matchesKey(data, "j") ? 1 : matchesKey(data, "k") ? -1 :
          matchesKey(data, "ctrl+d") ? halfPage : matchesKey(data, "ctrl+u") ? -halfPage : 0;
        if (step) {
          if (!isKeyRelease(data)) tui.scrollBy(step);
          return { consume: true };
        }
        if (matchesKey(data, "p")) {
          if (target && !isKeyRelease(data)) target.view.scrollTo(target.row);
          return { consume: true };
        }
        // Let native viewport keys and mouse events through, not editor commands.
        if (parseKey(data) && !matchesKey(data, "ctrl+c"))
          return base.handleViewportInput.call(this, data) ?? { consume: true };
      }
    }
    if (target && !blocked(this)) {
      const mouse = this.parseSgrMouseEvent(data);
      if (mouse?.button === 0 && !mouse.release && mouse.y === 0 && mouse.x >= 0 && mouse.x < target.width) {
        if (!isKeyRelease(data)) target.view.scrollTo(target.row);
        return { consume: true };
      }
    }
    return base.handleViewportInput.call(this, data);
  };
  return () => {
    scrollMode = false;
    if (Object.getPrototypeOf(tui) !== base) return;
    host.compositeScrollToEndIndicator = base.compositeScrollToEndIndicator;
    host.handleViewportInput = base.handleViewportInput;
  };
}

function installHeader(pi: ExtensionAPI, ctx: ExtensionContext): void {
  ctx.ui.setHeader((tui, theme) => ({
    dispose: installPromptBar(tui, theme),
    render(width: number): string[] {
      const mark = theme.bold(theme.fg("accent", "π"));
      const title = theme.bold(theme.fg("text", pi.getSessionName() || basename(ctx.cwd)));
      return [balanceLine(` ${mark}  ${title}`, theme.fg("dim", `v${VERSION}`), width)];
    },
    invalidate() {},
  }));
}

function installEditor(pi: ExtensionAPI, ctx: ExtensionContext): void {
  const existing = ctx.ui.getEditorComponent() as ShellEditorFactory | undefined;
  if (existing?.__piUiShell) return;

  const factory: ShellEditorFactory = (tui, editorTheme, keybindings) => {
    const editor = existing
      ? existing(tui, editorTheme, keybindings)
      : new CustomEditor(tui, editorTheme, keybindings, { paddingX: 1 });
    const render = editor.render.bind(editor);
    editor.render = (width) => {
      const lines = [...render(width)];
      if (lines.length < 2) return lines;
      const theme = ctx.ui.theme;
      const elapsed = Math.floor((Date.now() - startedAt) / 1000);
      const state = currentTool ? ` TOOL · ${currentTool}${activity.tools.size > 1 ? " +" + (activity.tools.size - 1) : ""} · ${elapsed}s ` : running ? " RUN " : " ASK ";
      const stateColor = scrollMode ? "warning" : running ? "accent" : "muted";
      const topLeft = theme.bold(theme.fg(stateColor, scrollMode ? " SCROLL " : state));
      const topRight = theme.fg("dim", scrollMode ? " j/k · ^U/^D · p prompt · Esc input " :
        running ? " Esc stop · Enter steer · F4 queue " : " ^O scroll ");
      const bottomLeft = compacted ? theme.fg("warning", " compacted ") : "";
      const bottomRight = theme.fg("dim", " /status ");
      lines[0] = fitBorder(topLeft, topRight, width, (text) => theme.fg(stateColor, text));
      lines[lines.length - 1] = fitBorder(bottomLeft, bottomRight, width, (text) => theme.fg("border", text));
      return lines;
    };
    return editor;
  };
  factory.__piUiShell = true;
  ctx.ui.setEditorComponent(factory);
}

let panelOpen = false;
async function showActivity(ctx: ExtensionContext) {
  if (panelOpen) return;
  panelOpen = true;
  try {
    await ctx.ui.custom<void>((tui, theme, _keys, done) => {
      let selected = 0;
      let detail = false;
      let selectedKey: string | undefined;
      return {
        invalidate() {},
        handleInput(data: string) {
          if (isKeyRelease(data)) return;
          if (matchesKey(data, "escape") || data === "q") return done();
          if (data === "j" || matchesKey(data, "down")) selected++;
          else if (data === "k" || matchesKey(data, "up")) selected--;
          else if (matchesKey(data, "enter")) detail = !detail;
          else if (data === "a") activity.acknowledge(selectedKey);
          tui.requestRender();
        },
        render(width: number) {
          const rows = activity.rows();
          const page = Math.max(1, Math.min(14, (tui.terminal?.rows ?? 24) - 7));
          selected = Math.max(0, Math.min(selected, rows.length - 1));
          const first = Math.max(0, selected - page + 1);
          selectedKey = rows[selected]?.key;
          const lines = [theme.bold("ACTIVITY · " + (activity.summary(width) || "no tracked jobs"))];
          if (!rows.length) lines.push("No tracked jobs · /subagents-fleet · /workflows · /loop");
          for (const [i, row] of rows.slice(first, first + page).entries()) {
            const active = i + first === selected;
            lines.push(active ? theme.fg("accent", "› " + row.label) : "  " + row.label);
            if (active && detail) lines.push("  " + row.detail);
          }
          lines.push(theme.fg("dim", "j/k move · Enter details · a acknowledge failure · Esc close"));
          return lines.map(line => truncateToWidth(line, width));
        },
      };
    }, { overlay: true, overlayOptions: { width: "90%", maxHeight: "90%" } });
  } finally { panelOpen = false; }
}

class StatusOverlay implements Focusable {
  focused = false;
  readonly width = Math.max(36, Math.min(84, (process.stdout.columns || 88) - 4));

  private readonly theme: Theme;
  private readonly lines: Array<[string, string]>;
  private readonly done: () => void;

  constructor(theme: Theme, lines: Array<[string, string]>, done: () => void) {
    this.theme = theme;
    this.lines = lines;
    this.done = done;
  }

  handleInput(data: string): void {
    if (matchesKey(data, "escape") || matchesKey(data, "return") || data === "q") this.done();
  }

  invalidate(): void {}

  render(): string[] {
    const inner = this.width - 2;
    const border = (text: string) => this.theme.fg("border", text);
    const row = (text = "") => {
      const clipped = truncateToWidth(` ${text}`, inner);
      return border("│") + clipped + " ".repeat(Math.max(0, inner - visibleWidth(clipped))) + border("│");
    };
    const output = [
      border(`╭${"─".repeat(inner)}╮`),
      row(`${this.theme.bold(this.theme.fg("accent", "π  SESSION STATUS"))}  ${this.theme.fg("dim", `footer: ${mode}`)}`),
      row(),
    ];
    for (const [label, value] of this.lines) {
      output.push(row(`${this.theme.fg("muted", label.padEnd(10))} ${value || this.theme.fg("dim", "—")}`));
    }
    output.push(row(), row(this.theme.fg("dim", "Esc / Enter / q  close")), border(`╰${"─".repeat(inner)}╯`));
    return output;
  }
}

export default function (pi: ExtensionAPI) {
  let closed = false;
  let generation = 0;
  pi.on("session_shutdown", event => {
    closed = true;
    generation++;
    activity.stop(event.reason === "reload");
  });

  function setTabTitle(ctx: ExtensionContext, state: string): void {
    if (closed || !ctx.hasUI) return;
    ctx.ui.setTitle(`π ${activity.titleState(state)} · ${pi.getSessionName() || basename(ctx.cwd)}`);
  }

  pi.registerCommand("statusline", {
    description: "Show or hide the session footer: on, off",
    getArgumentCompletions: () => [
      { value: "on", label: "Show session information" },
      { value: "off", label: "Hide the footer" },
    ],
    handler: async (args, ctx) => {
      const requested = args.trim();
      if (requested === "on" || requested === "off") mode = requested;
      else if (["minimal", "compact", "balanced", "detailed", "legacy"].includes(requested)) mode = "on";
      else if (!requested) mode = mode === "off" ? "on" : "off";
      else {
        ctx.ui.notify("Usage: /statusline on|off", "warning");
        return;
      }
      saveMode(mode);
      installFooter(pi, ctx);
      ctx.ui.notify(`Statusline: ${mode}`, "info");
    },
  });

  pi.registerCommand("status", {
    description: "Show session information or /status cache, bg, files",
    handler: async (args, ctx) => {
      if (args.trim() === "cache") {
        const rows = cacheRows(ctx);
        return ctx.ui.custom<void>(
          (_tui, theme, _keybindings, done) => new StatusOverlay(theme, rows, () => done()),
          { overlay: true },
        );
      }
      if (args.trim() === "files") {
        const reads = new Map<string, string>();
        const paths = new Set<string>();
        for (const entry of ctx.sessionManager.getBranch()) {
          if (entry.type !== "message") continue;
          const msg = entry.message;
          if (msg.role === "assistant") {
            for (const block of msg.content) {
              if (block.type === "toolCall" && block.name === "read" && typeof block.arguments.path === "string") {
                reads.set(block.id, block.arguments.path);
              }
            }
          } else if (msg.role === "toolResult" && !msg.isError) {
            const path = reads.get(msg.toolCallId);
            if (path) paths.add(path);
          }
        }
        if (!paths.size) return ctx.ui.notify("No files read on this branch", "info");
        const path = await ctx.ui.select("Read files · insert path", [...paths].reverse());
        if (path) ctx.ui.pasteToEditor(path);
        return;
      }
      const token = generation;
      await activity.refresh();
      if (closed || token !== generation) return;
      if (args.trim() === "bg") {
        await activity.peers();
        if (!closed && token === generation) await showActivity(ctx);
        return;
      }
      const usage = ctx.getContextUsage();
      await ctx.ui.custom<void>(
        (_tui, theme, _keybindings, done) => new StatusOverlay(theme, [
          ["PROJECT", `${formatCwd(ctx.cwd)}${dirtyState ? "  *dirty" : ""}`],
          ["BRANCH", branchName],
          ["FAST", fastModels.includes(`${ctx.model?.provider}/${ctx.model?.id}`) ? "supported · /fast" : "not configured"],
          ["QUEUE", ctx.hasPendingMessages() ? "pending" : "empty"],
          ...(scopeWarning ? [["CONFIG", scopeWarning] as [string, string]] : []),
          ["MODEL", `${ctx.model?.provider ?? "—"}/${ctx.model?.id ?? "—"} · THINK ${pi.getThinkingLevel()}`],
          ["CONTEXT", usage?.percent == null ? "unknown" : `${usage.percent.toFixed(1)}% / ${formatTokens(usage.contextWindow ?? 0)}`],
          ["CACHE", "/status cache"],
          ["ACTIVITY", (activity.summary(46) || "—") + " · /status bg"],
          ["STATUS", latestStatuses.join(" · ")],
        ], () => done()),
        { overlay: true },
      );
    },
  });

  pi.on("session_start", async (_event, ctx) => {
    closed = false;
    if (!ctx.hasUI) return;
    activity.start(pi, ctx);
    activity.title = () => setTabTitle(ctx, currentTool || (running ? "RUN" : dirtyState ? "●" : "READY"));
    compacted = false;
    running = false;
    currentTool = "";
    const dir = join(homedir(), ".pi", "agent");
    try {
      fastModels = JSON.parse(readFileSync(join(dir, "extensions/pi-better-openai.json"), "utf8")).supportedModels ?? [];
      const { defaultProvider, defaultModel, enabledModels } = JSON.parse(readFileSync(join(dir, "settings.json"), "utf8"));
      const id = `${defaultProvider}/${defaultModel}`;
      scopeWarning = enabledModels?.length && !enabledModels.includes(id) && !enabledModels.some((p: string) => p.includes("*"))
        ? `${id} outside user model scope` : "";
    } catch { /* Optional user configuration. */ }
    refreshSnapshot();
    installShell(pi, ctx);
    setTabTitle(ctx, dirtyState ? "●" : "READY");
  });

  // resources_discover runs after package session handlers. Re-applying here
  // makes this extension the deterministic owner while preserving wrapped editor behavior.
  pi.on("resources_discover", async (_event, ctx) => {
    installShell(pi, ctx);
    setImmediate(() => {
      if (!closed) installShell(pi, ctx);
    });
  });

  pi.on("session_info_changed", (_event, ctx) => {
    setTabTitle(ctx, currentTool || (running ? "RUN" : dirtyState ? "●" : "READY"));
  });
  pi.on("session_compact", () => { compacted = true; });
  pi.on("agent_start", async (_event, ctx) => {
    running = true;
    currentTool = "";
    compacted = false;
    setTabTitle(ctx, "RUN");
  });

  pi.on("tool_execution_start", async (event, ctx) => {
    currentTool = event.toolName;
    startedAt = Date.now();
    activity.tools.set(event.toolCallId, { name: currentTool, since: startedAt });
    setTabTitle(ctx, event.toolName);
  });

  pi.on("tool_execution_end", async (event, ctx) => {
    activity.tools.delete(event.toolCallId);
    const last = [...activity.tools.values()].at(-1);
    currentTool = last?.name ?? "";
    startedAt = last?.since ?? 0;
    if (event.toolName === "delegate_agent" || event.toolName === "bash") void activity.refresh(true);
    setTabTitle(ctx, currentTool || "RUN");
  });

  pi.on("agent_settled", async (_event, ctx) => {
    running = false;
    activity.tools.clear();
    currentTool = "";
    dirtyState = checkGitDirty();
    lastDirtyCheck = Date.now();
    setTabTitle(ctx, dirtyState ? "●" : "✓");
  });

  pi.on("turn_end", async () => refreshSnapshot());
}

function installShell(pi: ExtensionAPI, ctx: ExtensionContext): void {
  if (!ctx.hasUI) return;
  installHeader(pi, ctx);
  installEditor(pi, ctx);
  ctx.ui.setWorkingIndicator({
    frames: ["·π·", "∙π∙", "•π•", "✦π✦", "•π•", "∙π∙"].map((frame) => ctx.ui.theme.fg("accent", frame)),
    intervalMs: 180,
  });
  installFooter(pi, ctx);
}

function installFooter(pi: ExtensionAPI, ctx: ExtensionContext): void {
  ctx.ui.setFooter((tui, theme, footerData) => {
    const redraw = () => tui.requestRender();
    activity.redraw = redraw;
    const unsubscribe = footerData.onBranchChange(redraw);
    return {
      dispose() {
        unsubscribe();
        if (activity.redraw === redraw) activity.redraw = undefined;
      },
      handleMouse(event: TuiMouseEvent) {
        if (event.y !== 0 || event.height < 2 || event.button !== "left") return;
        if (event.type === "click") {
          void activity.peers().then(() => { if (activity.redraw === redraw) void showActivity(ctx); });
        }
        return { handled: true };
      },
      invalidate() {},
      render(width: number): string[] {
        branchName = footerData.getGitBranch() ?? "";
        const statuses = footerData.getExtensionStatuses();
        latestStatuses = [...statuses]
          .filter(([key]) => !HIDDEN_STATUSES.has(key))
          .map(([, value]) => cleanStatus(value)).filter(Boolean);
        activity.update(new Map([...statuses].filter(([key]) => !HIDDEN_STATUSES.has(key))), ctx.hasPendingMessages());
        if (mode === "off" || width <= 0) return [];

        const usage = ctx.getContextUsage();
        const usedPct = usage?.percent == null ? null : Math.max(0, Math.min(100, usage.percent));
        const gaugeWidth = 8;
        const gaugeColor = usedPct == null ? "muted" : usedPct >= 85 ? "error" : usedPct >= 70 ? "warning" : "success";
        const filled = usedPct == null ? 0 : Math.round(usedPct / 100 * gaugeWidth);
        const minor = theme.fg("dim", " · ");
        const gauge = `${theme.fg(gaugeColor, "█".repeat(filled))}${theme.fg("dim", "░".repeat(gaugeWidth - filled))} ${theme.fg(gaugeColor, usedPct == null ? "?" : `${Math.round(usedPct)}%`)}`;

        const id = ctx.model?.id ?? "no-model";
        const model = width >= 120 ? id : id.replace(/^gpt-[\d.]+-/, "");
        const badges = [
          statuses.has("stash") && "stash",
          statuses.has("better-openai") && "fast",
        ].filter(Boolean).join(" · ");
        const pct = theme.fg(gaugeColor, usedPct == null ? "?" : `${Math.round(usedPct)}%`);
        const core = [
          theme.fg("customMessageLabel", truncateToWidth(model, Math.max(1, Math.floor(width / 3)))),
          width >= 50 && pi.getThinkingLevel(),
          width >= 80 ? gauge : pct,
        ].filter(Boolean).join(minor);
        const right = width >= 80 && badges && visibleWidth(badges + minor + core) <= width - 15
          ? theme.fg("muted", badges) + minor + core : core;
        const branch = branchName || basename(ctx.cwd);
        const path = width >= 120 && branchName ? theme.fg("dim", basename(ctx.cwd)) + minor : "";
        const left = theme.fg(dirtyState ? "warning" : "border", (dirtyState ? "*" : "") + branch);
        const badge = scrollMode ? theme.bg("selectedBg", theme.bold(theme.fg("warning", " SCROLL "))) : "";
        const location = visibleWidth(badge + path + left + right) + 3 <= width ? path + left : left;
        const line = truncateToWidth(badge + balanceLine(location, right, Math.max(0, width - visibleWidth(badge))), width);
        const summary = activity.summary(width);
        return summary ? [theme.fg(activity.attention ? "warning" : "accent", summary), line] : [line];
      },
    };
  });
}
