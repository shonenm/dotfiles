# Antigravity CLI

> **由来:** **Upstream** Antigravity CLI (`agy`)・標準 Terminal Sandbox・native skills/hooks/MCP / **Configuration** `config/Brewfile`・`config/tools.linux.bash`・`common/agy/`・`templates/agy-*.json`・`install.sh` / **Custom** `agy-guard.sh`・`agy-notify.sh`・`scripts/test-agy-config.sh`（[区分](../../provenance.md#区分)）

[Antigravity CLI](https://antigravity.google/product/antigravity-cli) はターミナル向けのコーディングエージェント。コマンドは `agy`。`/goal`、`/plan`、subagent、workflow、schedule、Web 検索、OS レベルの Terminal Sandbox は `agy` 標準機能を利用し、dotfiles は横断原則・権限境界・共有スキル・MCP・tmux 状態連携・再現可能な配置を担う。

## 導入

| 環境 | 正本 | 配置 |
| --- | --- | --- |
| macOS | `config/Brewfile` の cask `antigravity-cli` | `$(brew --prefix)/bin/agy` |
| Linux | `config/tools.linux.bash` | `~/.local/bin/agy` |

```bash
cd ~/dotfiles
./install.sh
agy --version
```

macOS の cask は `AGY_CLI_DISABLE_AUTO_UPDATE` を立てる。更新は `agy update` ではなく `brew upgrade --cask antigravity-cli`。

Linux は公式 installer を捨て HOME で実行し、checksum 検証済みの binary だけを `~/.local/bin/agy` に置く。公式の `curl -fsSL https://antigravity.google/cli/install.sh | bash` は `agy install` で `~/.zshrc` に PATH を追記する。`~/.zshrc` は Stow の symlink で、`~/.local/bin` は `.zshenv` が PATH に入れているため、この追記は使わない。Linux の更新は `agy update`。

## 認証

プロジェクトディレクトリで `agy` を実行する。初回はブラウザで Google アカウントにサインインする。SSH 先では URL が表示されるので、手元のブラウザで開き、表示されたコードを端末へ貼る。

ヘッドレスで Gemini API key を使う場合は、`~/.gemini/antigravity-cli/settings.json` に `"modelProvider": "gemini"` を書き、`GEMINI_API_KEY` を環境変数で渡す。key だけの設定ではサインインは切り替わらない。`install.sh` は `settings.json` をディープマージするため、ローカルの `modelProvider` や `permissions.allow` は保持される。

## ハーネス構成

Gemini CLI の `~/.gemini/settings.json` との干渉を避けるため、`agy` 設定は `~/.gemini/config/` と `~/.gemini/antigravity-cli/` に分離する。

| 対象 | 正本 | 配置先 | 管理方式 |
| --- | --- | --- | --- |
| Global Rules | `common/agy/.gemini/config/AGENTS.md` | `~/.gemini/config/AGENTS.md` | Stow |
| 共有スキル参照 | `common/agy/.gemini/config/skills.json` | `~/.gemini/config/skills.json` | Stow（`~/.config/agent/skills` を参照） |
| Guard / Notify hook | `common/agy/.gemini/config/hooks/agy-*.sh` | `~/.gemini/config/hooks/agy-*.sh` | Stow |
| CLI 設定・権限 | `templates/agy-settings.json` | `~/.gemini/antigravity-cli/settings.json` | `install.sh` ディープマージ（ローカルキー温存） |
| キーバインド | `templates/agy-keybindings.json` | `~/.gemini/antigravity-cli/keybindings.json` | `install.sh` マージ（`/keybindings` のローカル変更を温存） |
| Lifecycle hooks | `templates/agy-hooks.json` | `~/.gemini/config/hooks.json` | `install.sh` が `__HOME__` 展開 |
| グローバル MCP | `common/agent/.config/agent/mcp.json` | `~/.gemini/config/mcp_config.json` | `install.sh` が有効サーバーを変換 upsert（手動追加は温存） |

### 権限と安全ガード

- `templates/agy-settings.json` は `agentMode: "auto"`・`enableTerminalSandbox: true`・`colorScheme: "tokyo night"`・`editor: "nvim"` を既定とし、catch-all staging・worktree capacity 追加を `deny`、`gh pr merge` / `git push --force` を `ask` に設定する。
- `templates/agy-keybindings.json` はサブエージェント承認の既定キー衝突を回避する。既定の `ctrl+k`（`subagent.approve_fast`）は Rex / tmux / TUIOS のペイン上移動、既定の `alt+j`（`subagent.jump_to_waiting`）は AeroSpace の `focus down` / tmux の `M-j` と衝突するため、`ctrl+1` / `ctrl+2` へ移す（macOS の `Ctrl+1/2`・AeroSpace の `alt-1/2`・Rex / tmux / TUIOS のいずれとも未衝突、CSI u 経由で送信）。
- `common/agy/.gemini/config/hooks/agy-guard.sh` は `PreToolUse`（`run_command|read_file|write_file|edit_file`）で strict protojson（`allow` / `deny` / `force_ask`）を返す。
  - **Hard deny**: literal `/tmp` アクセス、`git add -A`/`--all`/`-u`/`.`、`git commit -a`、`git worktree add`、`pnpm wt provision`、シークレットファイル（`.env*`・`*.pem`/`*.key`・SSH 鍵・`ai-notify`・`secrets.*` 等）の読取/編集、`.git/`・`node_modules/` 等への直接書込。
  - **Outward force_ask**: `gh pr merge`、`git push --force`/`-f`/`--force-with-lease`、既定ブランチへの直接 `git push`（キャッシュ済み許可を無視して確認し、`ai-notify.sh agy permission` を発火する）。

### tmux 状態連携・通知・使用量表示

`common/agy/.gemini/config/hooks/agy-notify.sh` が `agy` のライフサイクルを `tmux-claude-pane.sh` / `ai-notify.sh`（provider: `agy`）へ橋渡しし、stdout には常に `{}` を返す。詳細は [AI agent状態管理](../../specs/agent-stop-notification.md) を参照。

- Slack 通知は 1Password の `op://Personal/Antigravity Webhook/password` を `install.sh` / `ai-notify.sh --setup agy` / `--refresh-cache` でキャッシュして使用し、未キャッシュ時は `gemini` キャッシュへフォールバックする（hook 実行時に `op` を直接呼ばない）。
- クォータ使用量は `tools/ai-usage`（`ai-usage agy`、`agy usage --json` を 5 分キャッシュ）で取得し、tmux サイドバー (`prefix A`)・Rex Metadata (`prefix A`)・TUIOS (`tui usage`) に表示する。

## 検証

```bash
scripts/test-agy-config.sh
cargo test --manifest-path tools/Cargo.toml -p ai-usage
```
