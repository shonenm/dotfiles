// Agent Delegation Extension for pi
//
// Spawn sub-agents for parallel work via pueue + pi -p.
// Supports natural language delegation and difficulty-based model auto-selection.
//
// Built-in agent roles (use in prompt/task description):
//   reviewer   — Code review, correctness, security audit
//   scout      — Codebase exploration, read-only research
//   worker     — Implementation from approved plan
//   oracle     — Second opinion, challenge assumptions, architecture advice
//
// Model selection tiers (from AGENTS.md):
//   high   → gpt-5.6-sol:high      (design, review, debugging)
//   medium → gpt-6-luna:medium     (coding from a plan)
//   low    → gpt-6-luna:off         (summaries, extraction)

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, appendFileSync, mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------

const DELEGATION_LOG = join(homedir(), ".pi", "research", "delegation.jsonl");
const WATCHDOG_PATH = fileURLToPath(new URL("./agent-delegation-watchdog.mjs", import.meta.url));
const INACTIVITY_DIAGNOSTIC_PREFIX = "PI_DELEGATION_INACTIVITY:";
// pueue label applied to delegated sub-agents (statusline filters on this).
const DELEGATE_LABEL = "pi-delegate";

const MODEL_TIERS: Record<string, string> = {
  high: "openai/gpt-5.6-sol:high",
  medium: "openai/gpt-6-luna:medium",
  low: "openai/gpt-6-luna:off",
};

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function ensureLogDir() {
  const dir = join(join(homedir(), ".pi", "research"));
  if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
}

// Best-effort secret redaction before writing the delegation audit log.
function redactSecrets(s: string): string {
  return s
    .replace(/("?(?:api[_-]?key|token|secret|password|authorization)"?\s*[:=]\s*"?)[^",}\s]+/gi, "$1[REDACTED]")
    .replace(/sk-[a-zA-Z0-9]{20,}/g, "[REDACTED]")
    .replace(/gh[pousr]_[a-zA-Z0-9]{20,}/g, "[REDACTED]")
    .replace(/xox[bprs]-[a-zA-Z0-9-]{10,}/g, "[REDACTED]");
}

function logDelegation(difficulty: string, task: string, taskId?: string) {
  ensureLogDir();
  appendFileSync(DELEGATION_LOG, JSON.stringify({
    timestamp: new Date().toISOString(),
    difficulty,
    task: redactSecrets(task).slice(0, 300),
    taskId: taskId ?? null,
  }) + "\n");
}

function resolveModel(difficulty: string, model?: string): string {
  return model || MODEL_TIERS[difficulty] || MODEL_TIERS.medium;
}

function queueDelegation(model: string, task: string): string {
  return execFileSync(
    "pueue",
    [
      "add",
      "--escape",
      "--immediate",
      "--print-task-id",
      "--label",
      DELEGATE_LABEL,
      "--",
      "sh",
      "-c",
      // pueue keeps a task's stdin pipe open for `pueue send`; the wrapper and pi must inherit an explicit EOF.
      'exec "$@" </dev/null',
      "sh",
      process.execPath,
      WATCHDOG_PATH,
      "--",
      "pi",
      "--mode",
      "json",
      "--model",
      model,
      "-p",
      task,
    ],
    { encoding: "utf-8", timeout: 30_000, stdio: ["ignore", "pipe", "pipe"] }
  ).trim();
}

function isTimeoutError(error: unknown): boolean {
  return error instanceof Error && "code" in error && error.code === "ETIMEDOUT";
}

export function extractInactivityDiagnostic(log: string): string | undefined {
  for (const line of log.split(/\r?\n/)) {
    const marker = line.indexOf(INACTIVITY_DIAGNOSTIC_PREFIX);
    if (marker < 0) continue;
    const diagnostic = line.slice(marker + INACTIVITY_DIAGNOSTIC_PREFIX.length).trim();
    if (diagnostic.startsWith("no parsed Pi lifecycle/progress event")) return diagnostic;
  }
  return undefined;
}

function taskLog(taskId: string): string {
  return execFileSync("pueue", ["log", taskId], {
    encoding: "utf-8", timeout: 5000,
    stdio: ["ignore", "pipe", "pipe"],
  });
}

function inactivityFailure(taskId: string, log: string) {
  const diagnostic = extractInactivityDiagnostic(log);
  if (!diagnostic) return undefined;
  return {
    content: [{
      type: "text" as const,
      text: `❌ Task ${taskId} failed the inactivity watchdog: ${diagnostic}\n\n\`\`\`\n${log.slice(-8000)}\n\`\`\``,
    }],
    details: { taskId, completed: false, inactivity: true, inactivityDiagnostic: diagnostic },
  };
}

// ---------------------------------------------------------------------------
// Extension
// ---------------------------------------------------------------------------

export default function (pi: ExtensionAPI) {
  // -----------------------------------------------------------------------
  // Tool: delegate_agent
  // -----------------------------------------------------------------------
  pi.registerTool({
    name: "delegate_agent",
    exposure: "deferred",
    label: "Delegate Agent",
    description:
      "Spawn a sub-agent (separate pi instance) for focused work. " +
      "Built-in roles: reviewer (code review), scout (codebase research), " +
      "worker (implement from plan), oracle (second opinion). " +
      "Supports sync (wait for result) and async (background via pueue) modes. " +
      "Use natural language in the task: 'Use reviewer to audit auth module for security issues'. " +
      "Difficulty auto-selects model: high=gpt-5.6-sol, medium=gpt-6-luna, low=gpt-6-luna:off.",
    promptSnippet: "Delegate a task to a sub-agent (reviewer/scout/worker/oracle)",
    promptGuidelines: [
      "Use delegate_agent only when the user explicitly requests delegation, subagents, or multi-agent review.",
      "Prefer role names in the task: 'Use reviewer to...', 'Use scout to explore...', 'Use oracle for a second opinion on...'.",
      "Run at most one review pass unless the user explicitly requests another; reviewer suggestions do not expand the task scope.",
      "Use async mode (default) for independent work. Use sync for sequential dependencies.",
      "Difficulty: high=review/design/debug, medium=coding from plan, low=summaries.",
    ],
    parameters: Type.Object({
      task: Type.String({ description: "Task description/instructions for the sub-agent" }),
      difficulty: Type.Optional(Type.String({ description: "high, medium, or low. Default: medium" })),
      mode: Type.Optional(Type.String({ description: "'async' (pueue background) or 'sync' (wait). Default: 'async'" })),
      model: Type.Optional(Type.String({ description: "Override model (e.g., 'openai/gpt-5.6-sol:high')" })),
    }),
    async execute(_toolCallId, params, _signal, onUpdate) {
      const difficulty = params.difficulty || "medium";
      const mode = params.mode || "async";
      const m = resolveModel(difficulty, params.model);

      onUpdate?.({ details: {}, content: [{ type: "text", text: `📋 Queuing sub-agent (${difficulty}, ${mode})...` }] });
      let taskId: string;
      try {
        taskId = queueDelegation(m, params.task);
        logDelegation(difficulty, params.task, taskId);
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : String(err);
        return {
          content: [{ type: "text", text: `❌ Failed to queue task: ${msg}. Is pueue daemon running? (\`pueued -d\`)` }],
          details: { difficulty, mode, error: msg.slice(0, 200) },
        };
      }

      pi.events.emit("dotfiles:delegate-queued", { taskId });
      if (mode === "sync") {
        onUpdate?.({ details: {}, content: [{ type: "text", text: `⏳ Waiting for task ${taskId}...` }] });
        try {
          execFileSync("pueue", ["wait", taskId], {
            encoding: "utf-8", timeout: 600_000,
            stdio: ["ignore", "pipe", "pipe"],
          });
          const result = taskLog(taskId);
          const inactivity = inactivityFailure(taskId, result);
          if (inactivity) {
            return {
              ...inactivity,
              details: { ...inactivity.details, difficulty, mode: "sync", model: m, pueueTaskId: taskId },
            };
          }
          return {
            content: [{
              type: "text",
              text: `## Sub-agent Result (${difficulty}, sync)\n\n${result.slice(-15000)}`,
            }],
            details: { difficulty, mode: "sync", model: m, pueueTaskId: taskId, completed: true },
          };
        } catch (err: unknown) {
          const msg = err instanceof Error ? err.message : String(err);
          if (isTimeoutError(err)) {
            return {
              content: [{
                type: "text",
                text: `⏳ Task ${taskId} is still running after the sync wait timed out. Resume with wait_delegation; do not launch a replacement writer.`,
              }],
              details: { difficulty, mode: "sync", model: m, pueueTaskId: taskId, completed: false, timedOut: true },
            };
          }
          try {
            const inactivity = inactivityFailure(taskId, taskLog(taskId));
            if (inactivity) {
              return {
                ...inactivity,
                details: { ...inactivity.details, difficulty, mode: "sync", model: m, pueueTaskId: taskId },
              };
            }
          } catch {
            // Keep the original wait error if the task log is unavailable.
          }
          return {
            content: [{ type: "text", text: `❌ Task ${taskId} wait failed: ${msg.slice(0, 500)}` }],
            details: { difficulty, mode: "sync", model: m, pueueTaskId: taskId, completed: false, error: msg.slice(0, 200) },
          };
        }
      }

      return {
        content: [{
          type: "text",
          text: `## Sub-agent Queued (${difficulty}, async)\n\n` +
            `**Pueue task ID**: ${taskId}\n\n` +
            `Check status: \`pueue status\`\n` +
            `View log: \`pueue log ${taskId}\`\n` +
            `Wait for completion: \`pueue wait ${taskId}\``,
        }],
        details: { difficulty, mode: "async", pueueTaskId: taskId, model: m },
      };
    },
  });

  // -----------------------------------------------------------------------
  // Tool: check_delegation
  // -----------------------------------------------------------------------
  const checkParams = Type.Object({
    taskId: Type.Optional(Type.String({ description: "Specific pueue task ID to check" })),
  });
  pi.registerTool<typeof checkParams, { taskId?: string; inactivityDiagnostic?: string; error?: string }>({
    name: "check_delegation",
    exposure: "deferred",
    label: "Check Delegation",
    description: "Check the status of pueue tasks (sub-agents). Shows running, queued, and completed tasks.",
    promptSnippet: "Check status of delegated sub-agent tasks",
    parameters: checkParams,
    async execute(_toolCallId, params) {
      try {
        if (params.taskId) {
          const log = taskLog(params.taskId);
          const diagnostic = extractInactivityDiagnostic(log);
          return {
            content: [{
              type: "text",
              text: `${diagnostic ? `❌ Inactivity watchdog: ${diagnostic}\n\n` : ""}## Task ${params.taskId}\n\n\`\`\`\n${log.slice(-5000)}\n\`\`\``,
            }],
            details: { taskId: params.taskId, inactivityDiagnostic: diagnostic },
          };
        }

        const status = execFileSync("pueue", ["status"], {
          encoding: "utf-8", timeout: 5000,
          stdio: ["ignore", "pipe", "pipe"],
        });
        return {
          content: [{ type: "text", text: `## Pueue Status\n\n\`\`\`\n${status.slice(0, 5000)}\n\`\`\`` }],
          details: {},
        };
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : String(err);
        return {
          content: [{ type: "text", text: `Pueue status unavailable: ${msg.slice(0, 300)}` }],
          details: { error: msg.slice(0, 200) },
        };
      }
    },
  });

  // -----------------------------------------------------------------------
  // Tool: wait_delegation
  // -----------------------------------------------------------------------
  pi.registerTool({
    name: "wait_delegation",
    exposure: "deferred",
    label: "Wait Delegation",
    description: "Wait for a specific pueue task to complete and return its output.",
    promptSnippet: "Wait for a delegated task to finish",
    parameters: Type.Object({
      taskId: Type.String({ description: "Pueue task ID to wait for" }),
    }),
    async execute(_toolCallId, params, _signal, onUpdate) {
      onUpdate?.({ details: {}, content: [{ type: "text", text: `⏳ Waiting for task ${params.taskId}...` }] });
      try {
        execFileSync("pueue", ["wait", params.taskId], {
          encoding: "utf-8", timeout: 600_000, // 10 min
          stdio: ["ignore", "pipe", "pipe"],
        });
        const log = taskLog(params.taskId);
        const inactivity = inactivityFailure(params.taskId, log);
        if (inactivity) return inactivity;
        return {
          content: [{
            type: "text",
            text: `## Task ${params.taskId} Complete\n\n\`\`\`\n${log.slice(-8000)}\n\`\`\``,
          }],
          details: { taskId: params.taskId, completed: true },
        };
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : String(err);
        if (isTimeoutError(err)) {
          return {
            content: [{ type: "text", text: `⏳ Task ${params.taskId} is still running. Call wait_delegation again with the same task ID.` }],
            details: { taskId: params.taskId, completed: false, timedOut: true },
          };
        }
        try {
          const inactivity = inactivityFailure(params.taskId, taskLog(params.taskId));
          if (inactivity) return inactivity;
        } catch {
          // Keep the original wait error if the task log is unavailable.
        }
        return {
          content: [{ type: "text", text: `❌ Task ${params.taskId} wait failed: ${msg.slice(0, 500)}` }],
          details: { taskId: params.taskId, completed: false, error: msg.slice(0, 200) },
        };
      }
    },
  });

  // -----------------------------------------------------------------------
  // Notify on startup
  // -----------------------------------------------------------------------
  pi.on("session_start", async (_event, ctx) => {
    try {
      execFileSync("pueued", ["-d"], { timeout: 2000, stdio: "ignore" });
    } catch {
      // daemon may already be running
    }
    ctx.ui.notify(
      "Delegation: sync + async (pueue) sub-agents available",
      "info"
    );
  });
}
