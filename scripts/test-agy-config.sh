#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${TMPDIR:-}" ]]; then
  tmp="$(mktemp -d "${TMPDIR%/}/agy-test.XXXXXX")"
else
  tmp="$(mktemp -d)"
fi
trap 'rm -rf "$tmp"' EXIT

# 1. Validate templates, skills.json, AGENTS.md size, and stow ignore rules.
python3 - "$root" <<'PY'
import json, pathlib, sys

root = pathlib.Path(sys.argv[1])

settings = json.loads((root / "templates/agy-settings.json").read_text())
assert settings["$schema"] == "https://antigravity.google/schemas/v1/settings.json"
assert settings["agentMode"] == "auto"
assert settings["enableTerminalSandbox"] is True
for rule in ("command(git add -A)", "command(git commit -a)", "command(git worktree add)", "command(pnpm wt provision)"):
    assert rule in settings["permissions"]["deny"], rule
for rule in ("command(gh pr merge)", "command(git push --force)"):
    assert rule in settings["permissions"]["ask"], rule

keybindings = json.loads((root / "templates/agy-keybindings.json").read_text())
assert keybindings["subagent.approve_fast"] == ["ctrl+1"]
assert keybindings["subagent.jump_to_waiting"] == ["ctrl+2"]

hooks = json.loads((root / "templates/agy-hooks.json").read_text())
guard = hooks["dotfiles-guard"]
assert isinstance(guard["PreToolUse"], list) and guard["PreToolUse"][0]["matcher"]
assert guard["PreToolUse"][0]["hooks"][0]["command"].endswith("/.gemini/config/hooks/agy-guard.sh")

notify = hooks["dotfiles-notify"]
for flat_event in ("SessionStart", "PreInvocation", "Stop"):
    assert isinstance(notify[flat_event], list)
    assert notify[flat_event][0]["command"].endswith("/.gemini/config/hooks/agy-notify.sh")
assert notify["PostToolUse"][0]["matcher"] == "*"
assert notify["PostToolUse"][0]["hooks"][0]["command"].endswith("/.gemini/config/hooks/agy-notify.sh")

skills = json.loads((root / "common/agy/.gemini/config/skills.json").read_text())
assert any(entry.get("path") == "~/.config/agent/skills" for entry in skills["entries"])

agents_md = (root / "common/agy/.gemini/config/AGENTS.md").read_bytes()
assert len(agents_md) < 24000, f"AGENTS.md exceeds 24KB cap: {len(agents_md)}"

ignore = (root / "common/agy/.stow-local-ignore").read_text()
for pattern in (r"\.gemini/antigravity-cli", r"\.gemini/settings\.json", r"\.gemini/config/hooks\.json", r"\.gemini/config/mcp_config\.json"):
    assert pattern in ignore, pattern
PY

# 2. Exercise agy-guard.sh and verify strict protojson output.
guard="$root/common/agy/.gemini/config/hooks/agy-guard.sh"
notify="$root/common/agy/.gemini/config/hooks/agy-notify.sh"
[[ -x "$guard" && -x "$notify" ]]

fake_scripts="$tmp/scripts"
mkdir -p "$fake_scripts"
event_log="$tmp/events.log"
: > "$event_log"

cat > "$fake_scripts/tmux-claude-pane.sh" <<EOF
#!/usr/bin/env bash
printf 'pane:%s\n' "\$*" >> "$event_log"
echo "noisy stdout must be suppressed"
EOF
cat > "$fake_scripts/ai-notify.sh" <<EOF
#!/usr/bin/env bash
printf 'notify:%s\n' "\$*" >> "$event_log"
echo "noisy stdout must be suppressed"
EOF
chmod +x "$fake_scripts/tmux-claude-pane.sh" "$fake_scripts/ai-notify.sh"

# Create an isolated git repo with default branch `main`.
repo="$tmp/repo"
mkdir -p "$repo"
GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" init -q -b main
GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" config user.email "test@example.com"
GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" config user.name "Test"
touch "$repo/README.md"
GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" add README.md
GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" commit -q -m "init"

assert_guard() {
  local payload="$1" expected="$2" out
  out="$(printf '%s' "$payload" | DOTFILES_SCRIPTS_DIR="$fake_scripts" "$guard")"
  python3 - "$out" "$expected" "$payload" <<'PY'
import json, sys
data = json.loads(sys.argv[1])
allowed_keys = {"decision", "reason", "permissionOverrides", "overwrite"}
assert set(data.keys()) <= allowed_keys, f"unexpected keys: {data}"
assert data.get("decision") == sys.argv[2], f"expected {sys.argv[2]}, got {data} for {sys.argv[3]}"
PY
}

# /tmp rules
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"cat /tmp/foo"}}}' deny
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"echo $TMPDIR/foo && cat /var/tmp/foo"}}}' allow

# Hard-deny git & worktree rules
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git add -A"}}}' deny
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git add ."}}}' deny
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git add -u"}}}' deny
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git commit -am \"wip\""}}}' deny
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git commit -m \"avoid git add -A\""}}}' allow
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git worktree add ../wt"}}}' deny
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"pnpm wt provision"}}}' deny

# Outward force_ask rules
: > "$event_log"
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh pr merge 42"}}}' force_ask
grep -qxF 'notify:agy permission' "$event_log"

assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git push --force origin feat"}}}' force_ask
assert_guard '{"toolCall":{"name":"run_command","args":{"CommandLine":"git push -f origin feat"}}}' force_ask
assert_guard "{\"cwd\":\"$repo\",\"toolCall\":{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"git push\"}}}" force_ask

GIT_CONFIG_GLOBAL=/dev/null git -C "$repo" checkout -q -b feat/test
assert_guard "{\"cwd\":\"$repo\",\"toolCall\":{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"git push -u origin feat/test\"}}}" allow
assert_guard "{\"cwd\":\"$repo\",\"toolCall\":{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"git push origin main\"}}}" force_ask
assert_guard "{\"cwd\":\"$repo\",\"toolCall\":{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"git push origin HEAD:main\"}}}" force_ask
assert_guard "{\"cwd\":\"$repo\",\"toolCall\":{\"name\":\"run_command\",\"args\":{\"CommandLine\":\"git push origin feat/test && git push origin main\"}}}" force_ask

# Protected file paths
assert_guard '{"toolCall":{"name":"read_file","args":{"Path":"/proj/.env"}}}' deny
assert_guard '{"toolCall":{"name":"read_file","args":{"Path":"/proj/.env.production"}}}' deny
assert_guard '{"toolCall":{"name":"read_file","args":{"Path":"/home/u/.ssh/id_ed25519"}}}' deny
assert_guard '{"toolCall":{"name":"read_file","args":{"Path":"/home/u/.local/share/ai-notify/agy_webhook"}}}' deny
assert_guard '{"toolCall":{"name":"read_file","args":{"Path":"/proj/secrets.json"}}}' deny
assert_guard '{"toolCall":{"name":"read_file","args":{"Path":"/proj/.git/HEAD"}}}' allow
assert_guard '{"toolCall":{"name":"write_file","args":{"Path":"/proj/.git/config"}}}' deny
assert_guard '{"toolCall":{"name":"write_file","args":{"Path":"/proj/node_modules/pkg/index.js"}}}' deny
assert_guard '{"toolCall":{"name":"edit_file","args":{"Path":"/proj/src/main.ts"}}}' allow

# 3. Exercise agy-notify.sh lifecycle events and strict {} output.
: > "$event_log"
assert_notify() {
  local payload="$1" out
  out="$(printf '%s' "$payload" | DOTFILES_SCRIPTS_DIR="$fake_scripts" "$notify")"
  [[ "$out" == "{}" ]] || { echo "notify returned non-empty protojson: $out" >&2; exit 1; }
}

assert_notify '{"hookEventName":"SessionStart"}'
assert_notify '{"hookEventName":"PreInvocation","invocationNum":0}'
assert_notify '{"hookEventName":"PreInvocation","invocationNum":2}'
assert_notify '{"hookEventName":"PostToolUse","toolCall":{"name":"run_command"}}'
assert_notify '{"hookEventName":"Stop","terminationReason":"NO_TOOL_CALL"}'
assert_notify '{"hookEventName":"Stop","terminationReason":"ERROR"}'

expected_log=$'pane:set idle agy\npane:start agy event\npane:heartbeat agy event\npane:heartbeat agy event\nnotify:agy complete\nnotify:agy error'
actual_log="$(cat "$event_log")"
[[ "$actual_log" == "$expected_log" ]] || {
  echo "unexpected notify event sequence:" >&2
  diff -u <(printf '%s\n' "$expected_log") <(printf '%s\n' "$actual_log") >&2 || true
  exit 1
}

# 4. Exercise install.sh helpers (write_agy_settings / write_agy_mcp) and Stow coexistence.
HOME="$tmp/home"
mkdir -p "$HOME/.gemini/antigravity-cli"
printf '{"security":{"auth":{"selectedType":"oauth-personal"}}}\n' > "$HOME/.gemini/settings.json"
printf '{"modelProvider":"gemini","permissions":{"allow":["command(pytest)"]}}\n' > "$HOME/.gemini/antigravity-cli/settings.json"

# shellcheck disable=SC1091
source "$root/install.sh"

write_agy_settings "$root/templates/agy-settings.json" "$HOME/.gemini/antigravity-cli/settings.json"
python3 - "$HOME/.gemini/antigravity-cli/settings.json" <<'PY'
import json, sys
data = json.loads(open(sys.argv[1]).read())
assert data["modelProvider"] == "gemini"
assert data["agentMode"] == "auto"
assert data["permissions"]["allow"] == ["command(pytest)"]
assert "command(git add -A)" in data["permissions"]["deny"]
assert "command(gh pr merge)" in data["permissions"]["ask"]
PY
if write_agy_settings "$root/templates/agy-settings.json" "$HOME/.gemini/antigravity-cli/settings.json"; then
  echo "unchanged agy settings.json was rewritten" >&2
  exit 1
fi

printf '{"cli.clear_screen":["ctrl+shift+l"]}\n' > "$HOME/.gemini/antigravity-cli/keybindings.json"
write_agy_settings "$root/templates/agy-keybindings.json" "$HOME/.gemini/antigravity-cli/keybindings.json"
python3 - "$HOME/.gemini/antigravity-cli/keybindings.json" <<'PY'
import json, sys
data = json.loads(open(sys.argv[1]).read())
assert data["cli.clear_screen"] == ["ctrl+shift+l"]
assert data["subagent.approve_fast"] == ["ctrl+1"]
assert data["subagent.jump_to_waiting"] == ["ctrl+2"]
PY
if write_agy_settings "$root/templates/agy-keybindings.json" "$HOME/.gemini/antigravity-cli/keybindings.json"; then
  echo "unchanged agy keybindings.json was rewritten" >&2
  exit 1
fi

mkdir -p "$tmp/mcp" "$HOME/.gemini/config"
cat > "$tmp/mcp/agent.json" <<'EOF'
{
  "mcpServers": {
    "woodpecker-ci": {
      "type": "stdio",
      "command": "woodpecker-mcp",
      "args": ["serve"],
      "description": "ci",
      "shapes": {"get_logs": "tail"},
      "maxResultSize": 10000,
      "enabled": true
    },
    "remote-http": {
      "type": "http",
      "url": "https://mcp.example.com/mcp",
      "description": "remote",
      "enabled": true
    },
    "legacy-sse": {
      "type": "sse",
      "url": "https://legacy.example.com/sse",
      "enabled": true
    },
    "disabled-srv": {
      "type": "stdio",
      "command": "disabled-bin",
      "enabled": false
    },
    "cache": {
      "type": "stdio",
      "command": "cache-mcp",
      "args": ["--dir", "${HOME}/.cache/mcp"]
    }
  }
}
EOF
cat > "$HOME/.gemini/config/mcp_config.json" <<'EOF'
{
  "mcpServers": {
    "user-extra": {"command": "keep-me"}
  }
}
EOF

write_agy_mcp "$tmp/mcp/agent.json" "$HOME/.gemini/config/mcp_config.json"
python3 - "$HOME/.gemini/config/mcp_config.json" "$HOME" <<'PY'
import json, sys
data = json.loads(open(sys.argv[1]).read())
home = sys.argv[2]
servers = data["mcpServers"]
assert servers["user-extra"] == {"command": "keep-me"}
assert servers["woodpecker-ci"] == {"command": "woodpecker-mcp", "args": ["serve"]}
assert servers["remote-http"] == {"url": "https://mcp.example.com/mcp"}
assert "legacy-sse" not in servers
assert "disabled-srv" not in servers
assert servers["cache"]["args"] == ["--dir", f"{home}/.cache/mcp"]
PY
if write_agy_mcp "$tmp/mcp/agent.json" "$HOME/.gemini/config/mcp_config.json"; then
  echo "unchanged agy mcp_config.json was rewritten" >&2
  exit 1
fi

# Verify Stow links common/agy cleanly alongside existing Gemini CLI settings.json.
stow --dir="$root/common" --target="$HOME" --no-folding agy
[[ -L "$HOME/.gemini/config/AGENTS.md" ]]
[[ -L "$HOME/.gemini/config/skills.json" ]]
[[ -L "$HOME/.gemini/config/hooks/agy-guard.sh" ]]
[[ -f "$HOME/.gemini/settings.json" && ! -L "$HOME/.gemini/settings.json" ]]

# Verify ai-notify.sh hook path never invokes 1Password CLI (op) when webhook cache is missing.
op_stub_bin="$tmp/op-stub-bin"
op_called="$tmp/op-called"
mkdir -p "$op_stub_bin" "$tmp/empty-data"
cat > "$op_stub_bin/op" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$op_called"
exit 1
EOF
chmod +x "$op_stub_bin/op"
printf '{"cwd":"%s"}\n' "$repo" | \
  PATH="$op_stub_bin:$PATH" HOME="$tmp/home" XDG_DATA_HOME="$tmp/empty-data" DOTFILES_SHARED_DIR="$tmp/empty-shared" \
  "$root/scripts/ai-notify.sh" agy complete
sleep 0.3
if [[ -e "$op_called" ]]; then
  echo "ai-notify.sh invoked op from background hook: $(cat "$op_called")" >&2
  exit 1
fi

bash -n "$root/install.sh" "$root/scripts/ai-notify.sh"
echo "agy config tests: OK"
