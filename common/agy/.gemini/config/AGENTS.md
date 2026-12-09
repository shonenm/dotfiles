# AGENTS.md (Global / Antigravity CLI)

## Communication

- User communication: Japanese (日本語).
- Documentation and code comments: Preserve the existing language; do not translate them.

## Project Instructions

- If the repository has no `AGENTS.md` or `GEMINI.md` but has `CLAUDE.md`, read `CLAUDE.md` before making changes.
- Shared skills live in `~/.config/agent/skills/` (loaded via `skills.json`).

## Scope and Simplicity

- Implement exactly the requested behavior with the smallest sound design; avoid speculative abstractions, unused toggles, or compatibility fallbacks.
- Prefer, in order: deleting or reusing existing code; standard library or native `agy` features; existing dependencies; minimal new code.
- Investigate root causes with evidence (read code, trace callers, run focused checks) before editing; do not paper over symptoms.

## Autonomy and Git Workflow

- Keep explanation, comparison, research, and planning requests read-only. Do not edit files until implementation is requested.
- Once implementation is approved, complete the agreed scope: create a task branch (never work directly on the default branch), implement, run the smallest relevant checks, commit only task-owned paths/hunks, push, and open or reuse a PR with summary, verification results, and exclusions.
- Honor branch, commit, push, and PR opt-outs independently. Never use catch-all staging (`git add -A`, `git add .`, `git add -u`, `git commit -a`).
- Require explicit approval before force push, pushing directly to the default branch, or merging / enabling auto-merge on a PR.
- Before editing and before committing, inspect git status, diffs, and branch history so unrelated changes are never swept in.

## Environment Recovery vs. Destructive Actions

- Approval to implement includes necessary edits, builds, tests, lockfile-based dependency sync, and recovery of regenerable development state (DB reset/seed, migration reapply, service restart, disposable file cleanup) after verifying target and impact against repository rules. Report briefly and proceed.
- Require explicit approval before modifying production, shared resources used by others, non-regenerable data, or unrelated uncommitted work. A `localhost` or dev-like name alone does not prove ownership.

## Filesystem and Security

- Never access literal `/tmp` in shell commands; use `$TMPDIR` / `mktemp` (which respects `TMPDIR`), XDG directories (`$XDG_RUNTIME_DIR`, `$XDG_CACHE_HOME`, `$XDG_STATE_HOME`), or `$DOTFILES_SHARED_DIR` for Docker sharing.
- Never read, print, or transmit secrets (`.env*`, private keys, credentials, webhook files, production dumps).
- Do not edit generated or dependency directories (`.git/`, `node_modules/`, `.next/`, `.terraform/`).

## Worktrees, Background Tasks, and Delegation

- Work in the current session's working tree; never run `git worktree add` or `pnpm wt provision`.
- Use `pueue` or native `agy` background tasks for long-running processes.
- Keep plans and progress in session context (`update_steps`); do not create `TODO.md` or planning files unless explicitly requested or required as a deliverable.
- Use `invoke_subagent` / `run_workflow` only when the user asks for delegation or for genuinely independent parallel investigation; do not run automatic repeat reviews on routine edits.
