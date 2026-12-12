#!/bin/bash
# install-common.sh - mac.sh と linux.sh で共通の Claude/agent 系インストール関数。
# 両 installer から source される。utils.sh の log_* ヘルパーに依存するため
# utils.sh を source した後に読み込むこと。定義のみで、呼び出しは各 installer の main が行う。
# shellcheck shell=bash

# compiled ツールをビルドして ~/.local/bin へ:
#   Rust (tools/ cargo workspace): ai-usage / wt / pomodoro
#   Go (tools/crew): crew (ralph-crew の Go 版。bash ralph-crew と並走、cutover は実サイクル実証後)
# build 失敗時は当該 binary が欠けるだけの degrade (run_step が失敗を収集し installer は継続)。
install_mise_tools_from_lock() {
  local mise_bin="$1" include_linux="${2:-false}" tmp status
  tmp=$(mktemp -d)
  mkdir -p "$tmp/mise/conf.d"
  cp "$DOTFILES_DIR/common/mise/.config/mise/config.toml" "$tmp/mise/config.toml"
  cp "$DOTFILES_DIR/common/mise/.config/mise/mise.lock" "$tmp/mise/mise.lock"
  if [[ "$include_linux" == "true" ]]; then
    cp "$CONFIG_DIR/mise-linux.toml" "$tmp/mise/conf.d/dotfiles-linux.toml"
  fi
  XDG_CONFIG_HOME="$tmp" "$mise_bin" install -y
  status=$?
  rm -rf "$tmp"
  return "$status"
}

install_compiled_tools() {
  mkdir -p "$HOME/.local/bin"

  # --- Rust ---
  local cargo_bin=""
  if command_exists cargo; then
    cargo_bin="cargo"
  elif [[ -x "$HOME/.cargo/bin/cargo" ]]; then
    cargo_bin="$HOME/.cargo/bin/cargo"
  fi
  if [[ -n "$cargo_bin" ]]; then
    local rust_rebuild=false b
    for b in ai-usage wt pomodoro; do
      if target_needs_rebuild "$HOME/.local/bin/$b" \
          "$DOTFILES_DIR/tools/Cargo.toml" "$DOTFILES_DIR/tools/Cargo.lock" \
          "$DOTFILES_DIR/tools/ai-usage" "$DOTFILES_DIR/tools/wt" "$DOTFILES_DIR/tools/pomodoro"; then
        rust_rebuild=true
        break
      fi
    done
    if [[ "$rust_rebuild" == "false" ]]; then
      log_success "rust tools already up to date"
    else
      log_info "Building rust tools (ai-usage / wt / pomodoro)..."
      if "$cargo_bin" build --release --manifest-path "$DOTFILES_DIR/tools/Cargo.toml"; then
        for b in ai-usage wt pomodoro; do
          install "$DOTFILES_DIR/tools/target/release/$b" "$HOME/.local/bin/"
        done
        log_success "rust tools installed to ~/.local/bin"
      else
        log_warn "rust tools build failed — ai-usage/wt/pomodoro は使用不可 (旧 bash は削除済みで fallback なし)"
      fi
    fi
  else
    log_warn "cargo not found, skipping rust tools (ai-usage / wt / pomodoro)"
  fi

  # --- Go (crew) ---
  local go_bin=""
  if command_exists go; then
    go_bin="go"
  elif command_exists mise; then
    go_bin="$(mise which go 2>/dev/null || true)"
  fi
  if [[ -n "$go_bin" ]]; then
    if target_needs_rebuild "$HOME/.local/bin/crew" "$DOTFILES_DIR/tools/crew"; then
      log_info "Building go crew (ralph-crew Go 版, bash と並走)..."
      if (cd "$DOTFILES_DIR/tools/crew" && "$go_bin" build -o "$HOME/.local/bin/crew" .); then
        log_success "crew installed to ~/.local/bin (bash ralph-crew は据え置き)"
      else
        log_warn "crew build failed — bash ralph-crew を継続使用"
      fi
    else
      log_success "crew already up to date"
    fi
  else
    log_warn "go not found, skipping crew (bash ralph-crew を継続使用)"
  fi
}


install_npm_packages() {
  if ! command_exists npm; then
    log_warn "npm not found, skipping npm packages"
    return
  fi

  local npm_file="$CONFIG_DIR/packages.npm.txt"
  if [[ ! -f "$npm_file" ]]; then
    log_warn "NPM package list not found: $npm_file"
    return
  fi

  log_info "Installing npm packages..."
  local installed
  installed=$(npm_global_packages)
  while IFS= read -r pkg; do
    local name
    name=$(npm_package_name "$pkg")
    if list_contains_line "$installed" "$pkg"; then
      log_success "$pkg already installed"
      continue
    fi
    if grep -Fq "${name}@" <<< "$installed"; then
      log_info "Updating $pkg..."
    else
      log_info "Installing $pkg..."
    fi
    npm install -g "$pkg"
    installed=$(printf '%s\n' "$installed" | grep -Fv "${name}@" || true)
    installed="${installed}${installed:+$'\n'}${pkg}"
  done < <(read_package_list "$npm_file")

}

# 公式 installer は推移的依存を lockfile で固定して ~/.pi/agent/install に入れ、
# `pi update` で本体を更新する。npm global は推移的依存を固定しないため使わない。
install_pi() {
  local agent_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
  remove_npm_global_pi
  if [[ -f "$agent_dir/install/managed-install.json" ]]; then
    if [[ "$UPDATE_INSTALL" == "true" ]]; then
      log_info "Updating pi..."
      "$agent_dir/bin/pi" update
    else
      log_success "pi already installed"
    fi
  else
    log_info "Installing pi..."
    # stdout が端末だと installer は最後に pi を起動するか尋ね、既定の Y で install を止める。
    (set -o pipefail; curl -fsSL https://pi.dev/install.sh | sh | cat) || return 1
    if [[ ! -f "$agent_dir/install/managed-install.json" ]]; then
      log_error "pi installer finished without installing pi"
      return 1
    fi
  fi

  # pi-tui 0.84.1でも、tmux focus zoomでpaneが1列/1行になると描画例外でPiが終了する。
  # 本体の更新のたびに再現可能なlocal patchを適用する。
  "$DOTFILES_DIR/scripts/patch-pi-tui.sh"
}

# installer が移行するのは今の npm prefix の pi だけで、mise の別の Node に残る npm global の
# pi は shim として PATH に残り、installer を止める。すべての Node から消す。
remove_npm_global_pi() {
  local node_dir
  for node_dir in "${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise}"/installs/node/*/; do
    [[ -L "${node_dir%/}" ]] && continue
    [[ -d "$node_dir/lib/node_modules/@earendil-works/pi-coding-agent" ]] || continue
    log_info "Removing npm-global pi from $node_dir..."
    PATH="$node_dir/bin:$PATH" npm uninstall -g @earendil-works/pi-coding-agent || return 1
  done
  if command_exists mise; then
    mise reshim
  fi
}

# ネイティブ版は ~/.local/bin/claude の 1 箇所に入り自動更新される。
# npm global は mise の Node ごとに別 version が残るため使わない。
install_claude_code() {
  if command_exists npm && npm ls -g --depth=0 @anthropic-ai/claude-code &>/dev/null; then
    log_info "Removing npm-global Claude Code..."
    npm uninstall -g @anthropic-ai/claude-code
  fi

  if [[ -x "$HOME/.local/bin/claude" ]]; then
    log_success "Claude Code (native) already installed"
    return
  fi

  log_info "Installing Claude Code (native)..."
  curl -fsSL https://claude.ai/install.sh | bash
  log_success "Claude Code installed"
}

install_claude_mem() {
  if ! command_exists npx; then
    log_warn "npx not found, skipping claude-mem"
    return
  fi

  if [[ -f "$HOME/.claude-mem/settings.json" ]]; then
    log_success "claude-mem already installed"
  else
    log_info "Installing claude-mem..."
    npx -y claude-mem install
  fi

  disable_claude_mem_stop_hook
}

disable_claude_mem_stop_hook() {
  if ! command_exists jq; then
    log_warn "jq not found, skipping claude-mem Stop hook patch"
    return
  fi

  local patched=false
  local hooks_json
  for hooks_json in "$HOME"/.claude/plugins/cache/thedotmack/claude-mem/*/hooks/hooks.json; do
    [[ -f "$hooks_json" ]] || continue

    if [[ "$(jq -r 'has("hooks") and (.hooks | has("Stop"))' "$hooks_json" 2>/dev/null)" != "true" ]]; then
      continue
    fi

    local tmp="${hooks_json}.tmp.$$"
    if jq 'del(.hooks.Stop)' "$hooks_json" > "$tmp" && mv "$tmp" "$hooks_json"; then
      log_success "Disabled claude-mem Stop hook: $hooks_json"
      patched=true
    else
      rm -f "$tmp"
      log_warn "Failed to patch claude-mem Stop hook: $hooks_json"
    fi
  done

  if [[ "$patched" == "false" ]]; then
    log_success "claude-mem Stop hook already disabled"
  fi
}

install_serena() {
  if ! command_exists uv; then
    log_warn "uv not found, skipping serena"
    return
  fi

  if command_exists serena; then
    log_success "Serena MCP already installed"
    return
  fi

  log_info "Installing Serena MCP (LSP-based semantic code search)..."
  uv tool install -p 3.13 serena-agent@latest --prerelease=allow
  log_success "Serena MCP installed"
}

install_context_mode() {
  if ! command_exists claude; then
    log_warn "claude CLI not found, skipping context-mode"
    return
  fi

  if claude plugin list 2>/dev/null | grep -q "context-mode@context-mode"; then
    log_success "context-mode plugin already installed"
    return
  fi

  log_info "Installing Context Mode Claude Code plugin..."
  if ! claude plugin marketplace list 2>/dev/null | grep -q "^  ❯ context-mode$"; then
    claude plugin marketplace add mksglu/context-mode
  fi
  claude plugin install context-mode@context-mode
  log_success "context-mode plugin installed"
}

install_pstack() {
  if ! command_exists claude; then
    log_warn "claude CLI not found, skipping pstack"
    return
  fi

  # 非公式移植版から cursor/plugins 公式版へ移行
  if claude plugin list 2>/dev/null | grep -q "pstack@pstack-claude"; then
    claude plugin uninstall pstack@pstack-claude
  fi
  if claude plugin marketplace list 2>/dev/null | grep -q "^  ❯ pstack-claude$"; then
    claude plugin marketplace remove pstack-claude
  fi

  # 第三者 marketplace は自動更新されないため、導入済みなら更新する
  if claude plugin list 2>/dev/null | grep -q "pstack@cursor-plugins"; then
    claude plugin marketplace update cursor-plugins
    claude plugin update pstack@cursor-plugins
    log_success "pstack plugin updated"
    return
  fi

  log_info "Installing pstack Claude Code plugin..."
  if ! claude plugin marketplace list 2>/dev/null | grep -q "^  ❯ cursor-plugins$"; then
    claude plugin marketplace add cursor/plugins
  fi
  claude plugin install pstack@cursor-plugins
  log_success "pstack plugin installed"
}

# dotfiles の claude-plugins/ を folder marketplace として登録する。
# 相対 source の plugin は folder から直接読まれるため、編集は /reload-plugins で反映される
install_dotfiles_claude_plugins() {
  if ! command_exists claude; then
    log_warn "claude CLI not found, skipping dotfiles Claude plugins"
    return
  fi

  if ! claude plugin marketplace list 2>/dev/null | grep -q "^  ❯ dotfiles$"; then
    claude plugin marketplace add "$DOTFILES_DIR/claude-plugins"
  fi
  if claude plugin list 2>/dev/null | grep -q "task-progress@dotfiles"; then
    log_success "task-progress plugin already installed"
    return
  fi
  claude plugin install task-progress@dotfiles
  log_success "task-progress plugin installed"
}

install_code_review_graph() {
  if ! command_exists uv; then
    log_warn "uv not found, skipping code-review-graph"
    return
  fi

  if command_exists code-review-graph; then
    log_success "code-review-graph already installed"
    return
  fi

  log_info "Installing code-review-graph (PR review blast-radius analyzer)..."
  uv tool install code-review-graph
  log_success "code-review-graph installed (run 'crg-daemon add <path>' per project to enable)"
}

# live-pr が ```mermaid を ASCII 図に差し替える optional CLI (PyPI のみ)。
# macOS 用。Linux は config/tools.linux.bash の uv tool 経路。
install_termaid() {
  if ! command_exists uv; then
    log_warn "uv not found, skipping termaid"
    return
  fi

  if command_exists termaid; then
    log_success "termaid already installed"
    return
  fi

  log_info "Installing termaid (live-pr Mermaid terminal renderer)..."
  uv tool install termaid
  log_success "termaid installed"
}

# codereview.nvim 同梱の CLI と skill を PATH と Claude Code に公開する。plugin 本体は nvim
# 初回起動時に lazy.nvim が入れるため、未インストールでもリンクだけ先に張る。
link_codereview() {
  local root="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/codereview.nvim"
  mkdir -p "$HOME/.local/bin" "$HOME/.claude/skills"
  ln -sfn "$root/bin/codereview" "$HOME/.local/bin/codereview"
  ln -sfn "$root/skills/codereview" "$HOME/.claude/skills/codereview"
  log_success "codereview CLI and skill linked"
}

install_auto_mode() {
  if ! command_exists jq; then
    log_warn "jq not found, skipping auto mode default"
    return
  fi

  local settings="$HOME/.claude/settings.json"
  [[ -f "$settings" ]] || echo '{}' > "$settings"

  if [[ "$(jq -r '.permissions.defaultMode // ""' "$settings" 2>/dev/null)" == "auto" ]]; then
    log_success "Claude auto mode already set as default"
    return
  fi

  log_info "Setting Claude auto mode as default..."
  local tmp="${settings}.tmp"
  jq '.permissions //= {} | .permissions.defaultMode = "auto"' "$settings" > "$tmp" && mv "$tmp" "$settings"
  log_success "Claude auto mode set as default"
}

install_gh_extensions() {
  if ! command_exists gh; then
    log_warn "gh CLI not found, skipping gh extensions"
    return
  fi

  if ! gh auth status &>/dev/null; then
    log_warn "gh CLI not authenticated, skipping gh extensions"
    return
  fi

  if gh extension list | grep -q "dlvhdr/gh-dash"; then
    log_success "gh-dash already installed"
  else
    log_info "Installing gh-dash extension..."
    if gh extension install dlvhdr/gh-dash; then
      log_success "gh-dash installed"
    else
      log_error "Failed to install gh-dash"
    fi
  fi
}
