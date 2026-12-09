#!/usr/bin/env bash
# agy-notify.sh - Antigravity CLI lifecycle bridge to tmux-claude-pane.sh / ai-notify.sh
# Always emits strict empty protojson ({}) on stdout so hooks never break or spam logs.
set -euo pipefail

SCRIPTS_DIR="${DOTFILES_SCRIPTS_DIR:-$HOME/dotfiles/scripts}"
input="$(cat)"

if command -v jq >/dev/null 2>&1; then
  event_name="$(printf '%s' "$input" | jq -r '.hookEventName // empty' 2>/dev/null || true)"

  case "$event_name" in
    SessionStart)
      if [[ -x "$SCRIPTS_DIR/tmux-claude-pane.sh" ]]; then
        "$SCRIPTS_DIR/tmux-claude-pane.sh" set idle agy >/dev/null 2>&1 || true
      fi
      ;;
    PreInvocation)
      if [[ -x "$SCRIPTS_DIR/tmux-claude-pane.sh" ]]; then
        inv_num="$(printf '%s' "$input" | jq -r '.invocationNum // -1' 2>/dev/null || echo -1)"
        if [[ "$inv_num" == "0" ]]; then
          "$SCRIPTS_DIR/tmux-claude-pane.sh" start agy event >/dev/null 2>&1 || true
        else
          "$SCRIPTS_DIR/tmux-claude-pane.sh" heartbeat agy event >/dev/null 2>&1 || true
        fi
      fi
      ;;
    PostToolUse)
      if [[ -x "$SCRIPTS_DIR/tmux-claude-pane.sh" ]]; then
        "$SCRIPTS_DIR/tmux-claude-pane.sh" heartbeat agy event >/dev/null 2>&1 || true
      fi
      ;;
    Stop)
      if [[ -x "$SCRIPTS_DIR/ai-notify.sh" ]]; then
        term_reason="$(printf '%s' "$input" | jq -r '.terminationReason // empty' 2>/dev/null || true)"
        if [[ "$term_reason" == "ERROR" ]]; then
          notify_event="error"
        else
          notify_event="complete"
        fi
        printf '%s' "$input" | "$SCRIPTS_DIR/ai-notify.sh" agy "$notify_event" >/dev/null 2>&1 || true
      fi
      ;;
  esac
fi

printf '{}\n'
