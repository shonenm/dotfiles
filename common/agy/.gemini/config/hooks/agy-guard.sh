#!/usr/bin/env bash
# agy-guard.sh - Antigravity CLI PreToolUse safety guard
# Enforces dotfiles filesystem, secret, and git safety invariants using
# Antigravity's strict protojson PreToolUse contract (decision: allow|deny|force_ask).
set -euo pipefail

SCRIPTS_DIR="${DOTFILES_SCRIPTS_DIR:-$HOME/dotfiles/scripts}"

emit_decision() {
  local decision="$1"
  local reason="${2:-}"
  if [[ -n "$reason" ]]; then
    jq -nc --arg decision "$decision" --arg reason "$reason" \
      '{decision: $decision, reason: $reason}'
  else
    jq -nc --arg decision "$decision" '{decision: $decision}'
  fi
}

input="$(cat)"

if ! command -v jq >/dev/null 2>&1; then
  printf '{"decision":"allow"}\n'
  exit 0
fi

tool_name="$(printf '%s' "$input" | jq -r '.toolCall.name // empty' 2>/dev/null || true)"
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null || true)"

is_default_branch_push() {
  local unquoted="$1"
  local workdir="$2"
  local seg push_seg defaults_raw current_branch token ref target d
  local -a defaults=() args=()

  if ! printf '%s\n' "$unquoted" | grep -Eq '(^|[;&|[:space:]])([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:];&|]+)*[[:space:]]+push([[:space:]]|$|[;&|])'; then
    return 1
  fi

  if [[ -n "$workdir" && -d "$workdir" ]]; then
    defaults_raw="$(git -C "$workdir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  else
    defaults_raw=""
  fi
  if [[ -n "$defaults_raw" ]]; then
    defaults=("${defaults_raw#origin/}")
  else
    defaults=("main" "master")
  fi

  while IFS= read -r seg; do
    if ! printf ' %s ' "$seg" | grep -Eq '[[:space:]]([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:]]+)*[[:space:]]+push[[:space:]]'; then
      continue
    fi
    push_seg="$(printf ' %s' "$seg" | sed -E 's/^.*[[:space:]]([^[:space:]]*\/)?git([[:space:]]+-C[[:space:]]+[^[:space:]]+)*[[:space:]]+push([[:space:]]+|$)//')"
    args=()
    for token in $push_seg; do
      [[ "$token" == -* ]] && continue
      args+=("$token")
    done

    if (( ${#args[@]} > 1 )); then
      for ref in "${args[@]:1}"; do
        target="${ref#+}"
        target="${target##*:}"
        for d in "${defaults[@]}"; do
          if [[ "$target" == "$d" ]]; then
            return 0
          fi
        done
      done
      continue
    fi

    if [[ -n "$workdir" && -d "$workdir" ]]; then
      current_branch="$(git -C "$workdir" branch --show-current 2>/dev/null || true)"
      for d in "${defaults[@]}"; do
        if [[ -n "$current_branch" && "$current_branch" == "$d" ]]; then
          return 0
        fi
      done
    fi
  done < <(printf '%s\n' "$unquoted" | tr ';&|' '\n\n\n')

  return 1
}

notify_permission() {
  if [[ -x "$SCRIPTS_DIR/ai-notify.sh" ]]; then
    printf '%s' "$input" | "$SCRIPTS_DIR/ai-notify.sh" agy permission >/dev/null 2>&1 || true
  fi
}

notify_heartbeat() {
  if [[ -x "$SCRIPTS_DIR/tmux-claude-pane.sh" ]]; then
    "$SCRIPTS_DIR/tmux-claude-pane.sh" heartbeat agy event >/dev/null 2>&1 || true
  fi
}

case "$tool_name" in
  run_command)
    cmd="$(printf '%s' "$input" | jq -r '.toolCall.args.CommandLine // empty' 2>/dev/null || true)"
    if [[ -n "$cmd" ]]; then
      # 1. Literal /tmp access (same rule as Claude/Cursor block-tmp.sh).
      if printf '%s' "$cmd" | grep -Eq '(^|[[:space:]"'"'"'=:(`>])/tmp(/|$|[[:space:]"'"'"'):;,)|&>])'; then
        emit_decision deny "Blocked: /tmp への直接アクセスは禁止。XDG ディレクトリ (\$XDG_RUNTIME_DIR / \$XDG_CACHE_HOME / \$XDG_STATE_HOME) または mktemp (TMPDIR 尊重) を使用してください。docker 共有は \$DOTFILES_SHARED_DIR。"
        exit 0
      fi

      # Strip quoted strings so commit messages / echo text do not trigger flag rules.
      unquoted="$(printf '%s' "$cmd" | sed -E "s/\"[^\"]*\"/\"\"/g; s/'[^']*'/''/g")"

      # 2. Hard-deny worktree capacity creation.
      if printf '%s' "$unquoted" | grep -Eq '(^|[;&|])[[:space:]]*(sudo[[:space:]]+)?([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:];&|]+)*[[:space:]]+worktree[[:space:]]+add([[:space:]]|$|[;&|])'; then
        emit_decision deny "Blocked: Agents may not create worktrees; use the session working tree or an explicitly selected existing worktree."
        exit 0
      fi
      if printf '%s' "$unquoted" | grep -Eq '(^|[;&|])[[:space:]]*(sudo[[:space:]]+)?(corepack[[:space:]]+)?([^[:space:]]*/)?pnpm([[:space:]]+[^;&|]+)?[[:space:]]+wt([[:space:]]+--)?[[:space:]]+provision([[:space:]]|$|[;&|])'; then
        emit_decision deny "Blocked: Agents may not add pooled worktree capacity; run pnpm wt provision manually if required."
        exit 0
      fi

      # 3. Hard-deny catch-all git staging / commit -a.
      if printf '%s' "$unquoted" | grep -Eq '(^|[;&|[:space:]])([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:];&|]+)*[[:space:]]+add[[:space:]]+([^;&|]*[[:space:]])?(-A|--all|-u|--update|-[a-zA-Z]*[Au][a-zA-Z]*|\.)([[:space:]]|$|[;&|])'; then
        emit_decision deny "Blocked: Catch-all staging (git add -A / --all / -u / .) is not allowed; stage only task-owned paths or hunks."
        exit 0
      fi
      if printf '%s' "$unquoted" | grep -Eq '(^|[;&|[:space:]])([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:];&|]+)*[[:space:]]+commit[[:space:]]+([^;&|]*[[:space:]])?(--all|-[a-zA-Z]*a[a-zA-Z]*)([[:space:]]|$|[;&|])'; then
        emit_decision deny "Blocked: git commit -a / --all is not allowed; stage only task-owned paths or hunks."
        exit 0
      fi

      # 4. Outward-facing operations always require explicit confirmation (force_ask).
      if printf '%s' "$unquoted" | grep -Eq '(^|[;&|[:space:]])([^[:space:]]*/)?gh[[:space:]]+pr[[:space:]]+merge([[:space:]]|$|[;&|])'; then
        notify_permission
        emit_decision force_ask "Merging a PR requires explicit user confirmation."
        exit 0
      fi
      if printf '%s' "$unquoted" | grep -Eq '(^|[;&|[:space:]])([^[:space:]]*/)?git([[:space:]]+-C[[:space:]]+[^[:space:];&|]+)*[[:space:]]+push([[:space:]][^;&|]*)?[[:space:]](--force|--force-with-lease|-f)([[:space:]]|$|[;&|])'; then
        notify_permission
        emit_decision force_ask "Force-pushing requires explicit user confirmation."
        exit 0
      fi
      if is_default_branch_push "$unquoted" "$cwd"; then
        notify_permission
        emit_decision force_ask "Pushing directly to the default branch requires explicit user confirmation."
        exit 0
      fi
    fi
    ;;

  read_file|write_file|edit_file)
    path="$(printf '%s' "$input" | jq -r '.toolCall.args.Path // .toolCall.args.path // .toolCall.args.file_path // empty' 2>/dev/null || true)"
    if [[ -n "$path" ]]; then
      # Secret / credential files: deny both reads and writes.
      if printf '%s' "$path" | grep -Eq '(^|/)\.env($|\.|/)|\.(pem|key|p12|pfx)$|(^|/)id_(rsa|ed25519)($|\.)|(^|/)\.ssh/id_|(^|/)\.local/share/ai-notify/|_webhook$|(^|/)\.claude/\.credentials\.json$' \
        || printf '%s' "$path" | grep -Eiq '(^|/)(secrets?|credentials?)(\.(json|ya?ml|toml|ini|conf|config|env|txt))?$'; then
        emit_decision deny "Blocked: Access to secret or credential path ($path) is prohibited."
        exit 0
      fi

      # Internal/generated directories: deny writes/edits.
      if [[ "$tool_name" != "read_file" ]]; then
        if printf '%s' "$path" | grep -Eq '(^|/)\.(git|next|terraform|ssh|aws|docker)/|(^|/)node_modules/'; then
          emit_decision deny "Blocked: Direct modification of protected path ($path) is prohibited."
          exit 0
        fi
      fi
    fi
    ;;
esac

notify_heartbeat
emit_decision allow
