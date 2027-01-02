#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
pi_package=$("$root/scripts/pi-package-dir.sh")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/home/.pi/agent" "$tmp/bin" "$tmp/node_modules/@earendil-works"
ln -s "$pi_package" "$tmp/node_modules/@earendil-works/pi-coding-agent"
ln -s "$("$root/scripts/pi-package-dir.sh" @earendil-works/pi-tui)" "$tmp/node_modules/@earendil-works/pi-tui"
mkdir -p "$tmp/lib"
cp "$root/common/pi/.pi/agent/extensions/lib/activity.ts" "$tmp/lib/"
cp "$root/common/pi/.pi/agent/extensions/statusline.ts" "$tmp/statusline.ts"
cp "$root/common/pi/.pi/agent/keybindings.json" "$tmp/"
printf '%s' 'detailed' >"$tmp/home/.pi/agent/statusline-mode"
printf '%s\n' '#!/bin/sh' \
  'if [ -e "$HOME/pueue-unavailable" ]; then exit 1; fi' \
  'if [ -e "$HOME/pueue-empty" ]; then echo "{\"tasks\":{}}"; exit; fi' \
  'printf '\''%s'\'' '\''{"tasks":{"1":{"label":"pi-delegate","status":"Running"},"2":{"label":"pi-delegate","status":"Queued"}}}'\''' \
  >"$tmp/bin/pueue"
printf '%s\n' '#!/bin/sh' 'touch "$HOME/ai-usage-called"; exit 1' >"$tmp/bin/ai-usage"
chmod +x "$tmp/bin/pueue" "$tmp/bin/ai-usage"

cd "$tmp"
HOME="$tmp/home" PATH="$tmp/bin:$PATH" node --experimental-strip-types --input-type=module - "$tmp" <<'JS'
import assert from "node:assert/strict";
import { existsSync, readFileSync, writeFileSync, unlinkSync } from "node:fs";
import { stripVTControlCharacters } from "node:util";
import { visibleWidth } from "@earendil-works/pi-tui";

const tmp = process.argv[2];
const { default: registerStatusline } = await import(`file://${tmp}/statusline.ts`);
const bus = new Map();
const events = { on(name, handler) { bus.set(name, handler); return () => bus.delete(name); } };
let title;
const notices = [];
const handlers = new Map();
const commands = new Map();
let footerFactory;
let headerFactory;
let editorFactory = () => ({ render: () => ["border", "draft", "border"] });
let overlay;
let contextPercent = 42;
let branch = "main";
const statuses = new Map([
  ["pi-permission-system", "yolo"],
  ["ponytail", "🐴 ponytail: ⚡ FULL"],
  ["extmgr", "32 pkgs • auto-update off"],
  ["stash", "📝 STASHED"],
  ...Array.from({ length: 6 }, (_, i) => [`notice-${i}`, `notice-${i}`]),
]);
const ansi = { success: 32, warning: 33, error: 31, muted: 37, dim: 90 };
const theme = {
  fg: (color, text) => `\x1b[${ansi[color] ?? 36}m${text}\x1b[0m`,
  bg: (_color, text) => text,
  bold: (text) => text,
};

registerStatusline({
  events,
  registerCommand: (name, options) => commands.set(name, options),
  getSessionName: () => "refresh",
  getThinkingLevel: () => "high",
  on(event, handler) {
    const list = handlers.get(event) ?? [];
    list.push(handler);
    handlers.set(event, list);
  },
});

const ctx = {
  hasUI: true,
  hasPendingMessages: () => false,
  cwd: `${tmp}/home/dotfiles`,
  sessionManager: { getSessionId: () => "test", getSessionFile: () => undefined, getBranch: () => assert.fail("Token history must not be collected") },
  getContextUsage: () => ({ tokens: 42000, contextWindow: 100000, percent: contextPercent }),
  model: { provider: "openai", id: "gpt-5.6-sol", contextWindow: 100000 },
  ui: {
    theme,
    setFooter: (factory) => { footerFactory = factory; },
    setHeader: (factory) => { headerFactory = factory; },
    getEditorComponent: () => editorFactory,
    setEditorComponent: (factory) => { editorFactory = factory; },
    setWorkingIndicator: () => {},
    setTitle: (value) => { title = value; assert(title.endsWith("· refresh")); },
    setStatus: (key, value) => value === undefined ? statuses.delete(key) : statuses.set(key, value),
    custom: async (factory) => { overlay = factory({ requestRender() {} }, theme, {}, () => {}); },
    notify: message => notices.push(message),
  },
};
const emit = async (event, data = {}) => {
  for (const handler of handlers.get(event) ?? []) await handler(data, ctx);
};
const footerData = {
  getGitBranch: () => branch,
  getExtensionStatuses: () => statuses,
  onBranchChange: () => () => {},
};
const footer = () => footerFactory({ requestRender() {} }, theme, footerData);
const text = (lines) => stripVTControlCharacters(lines.join("\n")).replace(/\s+/g, " ");
const compactText = (lines) => text(lines).replace(/\s/g, "");
const removed = /\b(?:CURSOR|yolo|pkgs|auto-update|TOK|TOKENS|COST|WEB|MCP|CTX)\b/i;

await emit("session_start");
await commands.get("status").handler("", ctx);
await emit("agent_start");
await emit("tool_execution_start", { toolName: "bash", toolCallId: "b" });
const component = footer();
for (const width of [160, 120, 100, 80, 64, 50, 40]) {
  const lines = component.render(width);
  assert.equal(lines.length, 2);
  assert(lines.every(l => visibleWidth(l) <= width));
  assert(text([lines[0]]).includes("delegate"));
  assert(!removed.test(text(lines)));
  for (const expected of ["main", "sol", "42%"]) assert(text(lines).includes(expected));
  assert.equal(text(lines).includes("stash"), width >= 80);
  assert.equal(text(lines).includes("high"), width >= 50);
}
assert.equal(headerFactory({}, theme).render(40).length, 1);
const editor = editorFactory({}, {}, {});
assert(text(editor.render(80)).includes("TOOL · bash"));
assert(!text(editor.render(80)).includes("42%"));
await emit("session_compact");
assert(text(editor.render(80)).includes("compacted"));
statuses.set("alert", "approval required");
assert.equal(component.render(80).length, 2);
statuses.delete("alert");
branch = "feature/日本語の長いブランチ名-".repeat(4);
for (const width of [40, 64, 100]) {
  assert(visibleWidth(component.render(width)[0]) <= width);
  assert(text(component.render(width)).includes("42%"));
}
for (const width of [0, 1, 2, 10]) {
  assert(component.render(width).every((line) => visibleWidth(line) <= width));
}
branch = "main";

await emit("tool_execution_start", { toolName: "read", toolCallId: "a" });
assert(text(editor.render(80)).includes("read +1"));
await emit("tool_execution_end", { toolCallId: "a" });
assert(text(editor.render(80)).includes("TOOL · bash"));
await emit("tool_execution_end", { toolCallId: "b" });
assert(text(editor.render(80)).includes("RUN"));
await emit("agent_settled");
assert(!text(component.render(80)).includes("Esc stop"));
for (const [percent, color] of [[42, 32], [75, 33], [90, 31]]) {
  contextPercent = percent;
  assert(component.render(80).join("\n").includes(`\x1b[${color}m${percent}%\x1b[0m`));
}
contextPercent = null;
assert(text(component.render(80)).includes("?"));

await commands.get("status").handler("", ctx);
overlay.invalidate();
assert(!removed.test(text(overlay.render())));
assert(text(overlay.render()).includes("1 delegate · 1 queued"));
assert(text(overlay.render()).includes("/status bg"));
bus.get("agent-notify:permission")(true);
assert(text(component.render(80)).includes("approval"));
assert(title.includes("⚠"));
bus.get("agent-notify:permission")(false);
bus.get("monitor:started")({ monitorId: 4 });
statuses.set("loops", "↻ 1 loop · ▶ 1 monitor");
assert.equal(text(component.render(100)).match(/1 monitor/g)?.length, 1);
bus.get("pi-dynamic-workflows:lifecycle")({ runId: "wf", status: "started" });
bus.get("task:subagent:lifecycle")({ id: "child", parentWorkflowRunId: "wf", status: "started" });
bus.get("subagent:async-started")({ id: "other", sessionId: "other" });
assert(!text(component.render(100)).includes("1 agent"));
assert(text(component.render(100)).includes("1 workflow"));
assert(title.includes("BG:"));
await commands.get("status").handler("bg", ctx);
assert(text(overlay.render(90)).includes("↳ wf / agent #child"));
overlay.handleInput("j");
overlay.handleInput("\r");
assert(text(overlay.render(90)).includes("pueue status"));
bus.get("task:subagent:lifecycle")({ id: "child", status: "completed" });
bus.get("pi-dynamic-workflows:lifecycle")({ runId: "wf", status: "completed" });
bus.get("monitor:finished")({ monitorId: 4, status: "failed" });
statuses.delete("loops");
assert(text(component.render(25)).includes("✗1"));
assert(title.includes("✗"));
await commands.get("status").handler("", ctx);
assert.equal(statuses.get("pi-permission-system"), "yolo", "Hiding badges must not change extension state");
assert(statuses.has("ponytail") && statuses.has("extmgr"));
assert(text(overlay.render()).includes("not configured"));
assert(text(overlay.render()).includes("empty"));
ctx.hasPendingMessages = () => true;
assert(text(component.render(80)).includes("message queued"));
ctx.hasPendingMessages = () => false;
const cacheView = async entries => {
  await commands.get("status").handler("cache", { ...ctx, sessionManager: { getBranch: () => entries } });
  return text(overlay.render()).replace(/\s+/g, " ");
};
const usageEntry = (input, cacheRead, cacheWrite = 0) => ({
  type: "message", message: { role: "assistant", usage: { input, cacheRead, cacheWrite, output: 999 } },
});
assert.match(await cacheView([]), /BRANCH — · 0 calls/);
assert.match(await cacheView([usageEntry(1, 0)]), /0 read \/ unreported/);
const report = await cacheView([
  usageEntry(100, 0), { type: "compaction", usage: usageEntry(123, 7).message.usage },
  { type: "usage", usage: usageEntry(500, 500).message.usage }, { type: "message", message: { role: "user" } },
  ...Array.from({ length: 9 }, () => usageEntry(1, 9)), usageEntry(2, 5, 3), usageEntry(0, 0),
]);
for (const metric of ["BRANCH 43.00% · 11 calls", "LAST 50.00%", "LAST 10 86.00%", "INPUT 200",
  "WRITE 3", "NOT READ 114", "P50 NEW 1", "ZERO READ 1 · 100 input", "COMPACT 1 · 130 input"]) {
  assert(report.includes(metric), metric);
}
let inserted;
await commands.get("status").handler("files", {
  ...ctx,
  sessionManager: { getBranch: () => [
    { type: "message", message: { role: "assistant", content: ["one", "two"].map(id =>
      ({ type: "toolCall", id, name: "read", arguments: { path: id } })) } },
    { type: "message", message: { role: "toolResult", toolCallId: "one", isError: false } },
    { type: "message", message: { role: "toolResult", toolCallId: "two", isError: true } },
  ] },
  ui: { ...ctx.ui, select: async (_, paths) => { assert.deepEqual(paths, ["one"]); return paths[0]; },
    pasteToEditor: path => { inserted = path; } },
});
assert.equal(inserted, "one");

for (const mode of ["minimal", "compact", "balanced", "detailed", "legacy", "on"]) {
  await commands.get("statusline").handler(mode, ctx);
  assert.equal(compactText(footer().render(40)), compactText(component.render(40)));
}
await commands.get("statusline").handler("off", ctx);
assert.deepEqual(footer().render(80), [], "Off must hide the footer, not restore built-in telemetry");
assert.equal(readFileSync(`${tmp}/home/.pi/agent/statusline-mode`, "utf8"), "off");
await commands.get("statusline").handler("", ctx);
assert(footer().render(80).length > 0);
await emit("turn_end");
await emit("resources_discover");
await emit("agent_settled");
// Exercise the real fullscreen layout, keyboard handling and SGR mouse coordinates.
const { initTheme, UserMessageComponent } = await import("@earendil-works/pi-coding-agent");
const { Container, Editor, ScrollView, TuiAltScreen, setKeybindings } = await import("@earendil-works/pi-tui");
const sdk = import.meta.resolve("@earendil-works/pi-coding-agent");
const { KeybindingsManager } = await import(new URL("./core/keybindings.js", sdk));
const { createInteractiveTuiReference } = await import(new URL("./modes/interactive/tui-renderer.js", sdk));
setKeybindings(new KeybindingsManager(JSON.parse(readFileSync(`${tmp}/keybindings.json`, "utf8"))));
initTheme("dark");
const terminal = { rows: 10, columns: 60, write() {}, hideCursor() {} };
const ui = new TuiAltScreen(terminal, false, undefined, { scrollToEndIndicator: () => "latest" });
const document = new Container();
const chat = new Container();
document.addChild(chat);
const reply = { render: () => Array.from({length: 20}, (_, i) => i ? "reply" : "\x1b]133;A\x07assistant"), invalidate() {} };
chat.addChild(new UserMessageComponent("最初の質問\n\n続きの行"));
chat.addChild(reply);
chat.addChild(new UserMessageComponent("次の質問"));
chat.addChild(reply);
const view = new ScrollView(document, { primary: true, follow: "end" });
ui.setLayoutRoot(view);
ui.altScreenActive = true;
ui.requestViewRender = ui.requestRender = () => {};
const header = headerFactory(createInteractiveTuiReference(() => ui), theme);
const frame = () => { ui.doRender(); return text([ui.previousScreen[0]]); };
const key = data => { assert(ui.handleViewportInput(data)?.consume); return frame(); };
assert(frame().includes("次の質問"));
assert(frame().includes("^O p"));
terminal.rows = 70;
function assertVisibleOnce(prompt) {
  assert(!frame().includes("↑"), "no jump bar when the prompt is already visible");
  assert.equal(text(ui.previousScreen).split(prompt).length - 1, 1);
}
assertVisibleOnce("次の質問");
key("\x0f");
assertVisibleOnce("次の質問");
key("\x1b");
assertVisibleOnce("次の質問");
terminal.rows = 10;
assert(frame().includes("次の質問"));
// A Pi process started before the upgrade still uses 1.10 after /reload.
const legacyLines = { children: chat.children, parts: chat.children.map(c => c.render(60)) };
legacyLines.lines = legacyLines.parts.flat();
const legacyView = {
  child: { childLines: { children: [{ childLines: legacyLines }], parts: [legacyLines.lines], lines: legacyLines.lines } },
  scrollTop: legacyLines.lines.length - 10, viewportHeight: 10, contentHeight: legacyLines.lines.length, isFollowingEnd: true
};
const legacyFrame = ui.compositeScrollToEndIndicator([" ".repeat(60)], { primaryScrollView: legacyView }, 60);
assert(text(legacyFrame).includes("次の質問"));
frame();
const end = view.scrollTop;
// A completion started before Ctrl+O can resolve while SCROLL is visible.
const input = new Editor(ui, { borderColor: s => s, selectList: {} });
ui.setFocus(input);
const choices = { prefix: "/s", items: ["status", "settings"].map(value => ({ label: value, value })) };
let resolveSuggestions;
input.setAutocompleteProvider({ getSuggestions: () => new Promise(resolve => { resolveSuggestions = resolve; }) });
input.setText("/s");
ui.handleTerminalInput("\t");
await new Promise(resolve => setImmediate(resolve));
assert.equal(typeof resolveSuggestions, "function");
ui.handleTerminalInput("\x0f");
assert(text(editor.render(80)).includes("SCROLL"));
resolveSuggestions(choices);
await new Promise(resolve => setImmediate(resolve));
ui.handleTerminalInput("k");
frame();
assert.equal(view.scrollTop, end - 1, "late autocomplete must not steal k");
assert.equal(input.getText(), "/s");
ui.handleTerminalInput("\x15");
assert.equal(view.scrollTop, end - 6);
ui.handleTerminalInput("\x04");
assert.equal(view.scrollTop, end - 1);
ui.handleTerminalInput("j");
assert.equal(view.scrollTop, end);
ui.handleTerminalInput("\x1b");
assert(!text(editor.render(80)).includes("SCROLL"));
ui.handleTerminalInput("\t");
await new Promise(resolve => setImmediate(resolve));
resolveSuggestions(choices);
await new Promise(resolve => setImmediate(resolve));
assert(input.isShowingAutocomplete(), "normal completion still works after Esc");
ui.handleTerminalInput("\x0f");
assert(!input.isShowingAutocomplete());
ui.handleTerminalInput("k");
assert.equal(view.scrollTop, end - 1);
ui.handleTerminalInput("\x1b");
assert.equal(input.getText(), "/s");
ui.setFocus(null);

assert(key("\x1b[1;2A").includes("次の質問"));
assert.equal(view.scrollTop, end - 1);
key("\x1b[1;2B");
assert.equal(view.scrollTop, end);
assert.equal(ui.handleViewportInput("k"), undefined);
assert.equal(ui.handleViewportInput("\x04"), undefined);
assert(key("\x0f").includes("次の質問"));
assert(text(editor.render(80)).includes("SCROLL"));
assert(text(component.render(40)).includes("SCROLL"));
for (const input of ["x", "\r", "\n", "\x7f"]) key(input);
assert.equal(view.scrollTop, end);
assert(key("k").includes("次の質問"));
assert.equal(view.scrollTop, end - 1);
key("j");
assert.equal(view.scrollTop, end);
key("\x15");
assert.equal(view.scrollTop, end - 5);
key("\x04");
assert.equal(view.scrollTop, end);
key("\x15");
key("p");
const second = view.scrollTop;
assert.equal(second, chat.children[0].render(terminal.columns).length + reply.render().length);
assertVisibleOnce("次の質問");
key("\x1b");
assert.equal(view.scrollTop, end);
assert(view.isFollowingEnd);
assert(frame().includes("次の質問"));
assert(!text(component.render(40)).includes("SCROLL"));
assert(!text(editor.render(80)).includes("SCROLL"));
assert.equal(ui.handleViewportInput("j"), undefined);
key("\x0f");
key("k");
key("\x0f");
assert.equal(view.scrollTop, end - 1);
assert.equal(ui.handleViewportInput("\x15"), undefined);
view.scrollTo(second - 2);
assert(frame().includes("最初の質問"));
assert(text(ui.previousScreen).includes("latest"));
key("\x1b[<0;3;1M");
assert.equal(view.scrollTop, 0);
assertVisibleOnce("最初の質問");
const firstText = chat.children[0].render(60).findIndex(line => text([line]).includes("最初の質問"));
view.scrollTo(firstText);
assertVisibleOnce("最初の質問");
const lastText = chat.children[0].render(60).findIndex(line => text([line]).includes("続きの行"));
assert(lastText > firstText);
view.scrollTo(lastText);
assertVisibleOnce("続きの行");
view.scrollTo(lastText + 1);
assert(frame().includes("↑") && frame().includes("最初の質問"));
view.scrollTo(10);
terminal.columns = 18;
assert(frame().includes("最初の質問"));
assert(visibleWidth(ui.previousScreen[0]) <= terminal.columns);
const overlayHandle = ui.showOverlay({ render: () => ["dialog"], invalidate() {} });
assert(!frame().includes("最初の質問"));
overlayHandle.hide();
const passive = ui.showOverlay({ render: () => ["progress"], invalidate() {} },
  { nonCapturing: true, anchor: "bottom-right" });
assert(frame().includes("最初の質問"));
key("\x0f");
key("\x0f");
passive.hide();
assert(frame().includes("最初の質問"));
header.dispose();
assert(!frame().includes("最初の質問"));

await emit("session_shutdown", { reason: "reload" });
assert.equal(bus.size, 0);
await emit("session_start");
assert(text(footer().render(80)).includes("failed"));
await commands.get("status").handler("bg", ctx);
overlay.render(80);
overlay.handleInput("j");
overlay.render(80);
overlay.handleInput("j");
assert(text(overlay.render(80)).includes("monitor #4"));
overlay.handleInput("a");
assert(!text(footer().render(80)).includes("failed"));
assert.equal(notices.filter(s => s.includes("monitor #4")).length, 1);
writeFileSync(process.env.HOME + "/pueue-unavailable", "");
await commands.get("status").handler("", ctx);
assert(text(footer().render(80)).includes("? pueue unavailable"));
unlinkSync(process.env.HOME + "/pueue-unavailable");
writeFileSync(process.env.HOME + "/pueue-empty", "");
await commands.get("status").handler("", ctx);
assert.equal(footer().render(80).length, 1);
bus.get("subagent:async-started")({ id: "r1", agent: "scout", sessionId: "test" });
assert(text(footer().render(80)).includes("1 agent"));
bus.get("subagent:async-complete")({ id: "r1", success: true });
assert.equal(footer().render(80).length, 1);
const originalNow = Date.now;
bus.get("monitor:started")({ monitorId: 8 });
Date.now = () => originalNow() + 65_000;
bus.get("monitor:finished")({ monitorId: 8, exitCode: 0, status: "completed" });
Date.now = originalNow;
assert.equal(notices.filter(s => s.includes("✓ monitor #8")).length, 1);
bus.get("monitor:started")({ monitorId: 9 });
await emit("session_shutdown", { reason: "reload" });
await emit("session_start");
await commands.get("status").handler("", ctx);
assert.equal(footer().render(80).length, 1);
await emit("session_shutdown", { reason: "quit" });

// Capture only our child record. Root status belongs to Pi itself.
const reports = [];
const write = process.stdout.write;
const tty = Object.getOwnPropertyDescriptor(process.stdout, "isTTY");
try {
  process.env.REX_BLOCK = "test";
  delete process.env.TMUX;
  delete process.env.PI_PROGRAM_STATUS;
  Object.defineProperty(process.stdout, "isTTY", { value: true, configurable: true });
  process.stdout.write = data => { reports.push(data); return true; };
  await emit("session_start");
  bus.get("monitor:started")({ monitorId: 1, description: "private" });
  bus.get("monitor:started")({ monitorId: 1 });
  bus.get("monitor:finished")({ monitorId: 1, status: "failed" });
  await emit("session_shutdown", { reason: "quit" });
} finally {
  process.stdout.write = write;
  if (tty) Object.defineProperty(process.stdout, "isTTY", tty);
  else delete process.stdout.isTTY;
}
assert.deepEqual(reports.map(s => s.match(/7501;id=pi-bg:state=(\w+)/)?.[1]), ["working", "error", "clear"]);
assert.equal(Buffer.from(reports[0].split("msg=")[1].slice(0, -2), "base64").toString(), "1 running");
for (const key of ["hasUI", "ui", "cwd"]) {
  Object.defineProperty(ctx, key, { get() { throw new Error("stale session context"); } });
}
await new Promise(resolve => setImmediate(resolve));
assert(!existsSync(`${tmp}/home/ai-usage-called`), "Cursor usage must not be queried");

console.log("OK: statusline adapts to terminal width, hides unwanted telemetry, and keeps run controls/context colors");
JS
