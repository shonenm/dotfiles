# AI agent状態管理

> **由来:** **Upstream** tmux・各agent hook API / **Configuration** hook・keybinding / **Custom** agent状態管理・通知・index処理（[区分](../provenance.md#区分)）

Claude Code、pi、Codex、Gemini CLI、Antigravity CLI、Cursor Agent、Command Code、Grok Build の実行状態をtmuxへ集約する現行仕様。

## 状態の正本

ローカルagentの正本はpane user optionであり、`scripts/tmux-claude-pane.sh`だけが更新する。

| option | 内容 |
| --- | --- |
| `@agent_status` | `running` / `idle` / `permission` / `complete` / `hang` / `error` |
| `@agent_provider` | `claude` / `pi` / `codex` / `gemini` / `agy` / `cursor` / `cmd` / `grok` |
| `@agent_state_since` | 現状態へ遷移したUnix時刻 |
| `@agent_heartbeat` | 最後に実イベントまたは画面変化を観測したUnix時刻 |
| `@agent_heartbeat_source` | `event`または`screen` |
| `@agent_outhash` | `screen` fallback用の末尾5行hash |

`complete`は後方互換用に受理するが、通常のturn完了は`idle`へ正規化する。SlackやSketchyBarの`complete`通知とは分離する。

## Provider adapter

| Provider | running | activity | waiting / stop | error / clear |
| --- | --- | --- | --- | --- |
| Claude Code | `UserPromptSubmit` | `PreToolUse`、`PostToolUse`、`PostToolUseFailure` | `PermissionRequest`、`Stop` | `StopFailure`、`SessionEnd` |
| pi | `agent_start` | `message_update`、tool execution events（5秒間引き） | `agent_settled` | assistant `stopReason`、`session_shutdown` |
| Codex | `UserPromptSubmit` | `PreToolUse`、`PostToolUse` | `PermissionRequest`、`Stop` | legacy `notify`はidle fallback |
| Gemini CLI | `BeforeAgent` | `BeforeTool`、`AfterTool` | `AfterAgent` | `SessionEnd` |
| Antigravity CLI | `PreInvocation` (`invocationNum == 0`) | `PreInvocation` (`invocationNum > 0`)、`PreToolUse` (`agy-guard.sh`)、`PostToolUse` | `PreToolUse` (`force_ask` 時の `permission`)、`Stop` | `Stop` (`terminationReason == "ERROR"`)。終了時は `hang-scan` の shell 判定で clear |
| Cursor Agent | `sessionStart`、`beforeSubmitPrompt` | shell/read/edit/thought hooks | `stop`（idle + Slack complete） | `sessionEnd` で clear。`/tmp` は `beforeShellExecution` で deny |
| Command Code | 最初の`PreToolUse` | `PreToolUse`、`PostToolUse` | `Stop` | prompt開始eventがないためtext-only turnのrunningは取得不可 |
| Grok Build | `UserPromptSubmit` | `PreToolUse`、`PostToolUse`、`PostToolUseFailure` | `Notification`(permission_prompt)、`Stop` | `StopFailure`、`SessionEnd` |

Provider hookはpane state更新を同期完了してから戻る。pane単位の更新はLinuxでは`flock`、macOSでは`shlock`で直列化し、hookが強制終了しても次回取得時にlockを解放または回収する。pi extensionはPromise queueで更新順を保証する。Codexは初回起動時にhook trust確認が表示されるため、内容を確認して許可する。

## Hang判定

`tmux-agent-hang-watch.sh`が15秒ごとに`hang-scan`を実行し、既定120秒進捗がない`running` paneを`hang`へ遷移する。

- `event`: hook heartbeatだけを使用する。TUI spinnerや再描画は生存扱いにしない。
- `screen`: eventを提供できない経路のfallback。末尾5行が変化した場合だけheartbeatを更新する。
- hang確定直前にstatusとheartbeatを再読込し、同時到着したactivityを上書きしない。
- `hang`または`permission`中に`heartbeat`が再開すれば`running`へ復帰する。`idle`後の遅延heartbeatは無視する。

`hang`は進捗停止の推定であり、process deathの断定ではない。

## IndexとUI

`tmux-agent-index.sh`はtmux socketごとのruntime directoryへpane/session snapshotを保存する。refreshとinvalidateは同じlockで直列化し、状態遷移後の次のconsumer読込で即refreshする。cacheが利用不能ならconsumerは直接`tmux list-*`へfallbackする。

record間のfield区切りは`0x1f`(US)を使う。tmux 3.4〜3.5aはコマンド出力をvisエスケープするため`0x1f`が`\037`という文字列になる(3.6で解消)。該当版では分割が1 fieldに潰れ、sidebar daemonが描画対象を見失って即終了するので、`tmux list-*`出力は読み取り境界で`agent_unvis` (`tmux-agent-lib.sh`) を通して復号する。非該当版ではno-op。

- `tmux-agent-status.sh popup`（キー割り当てなし）: read-only `capture-pane` previewとpane jump。実paneの`swap-pane`は行わない。
- `prefix+a`: sidebarのtoggle。描画はtmux serverごとに1本のdaemon (`tmux-agent-sidebar.sh daemon`) が担い、同じindexから3秒周期でframeを組み立て、各sidebar paneの`pane_tty`へ直接書き込む。pane側のprocessはpaneを保持するだけで状態を持たない。frameのうちpaneごとに異なるのは現在session/groupのmarkerとpane寸法だけなので、収集は1 tickに1回で済む。sidebarが1枚も無くなるとdaemonは終了し、次のtoggleで再起動する。
- session/window切替時は`tmux-agent-sidebar.sh poke`がindexをinvalidateしてdaemonへ`SIGUSR1`を送り、polling周期を待たずに再描画する。
- USAGE セクションはリミット消化ペースの推定を表示できる。tmux global optionで項目ごとにオンオフ(未設定=1):
  - `@agent-sidebar-usage-dot`: `% 残り時間` の右に色付き丸を置く
  - `@agent-sidebar-usage-pace`: gauge/%/残り時間テキストをペース色で塗る
  - 色は `pct × window長 ÷ 経過時間` の最終予測で判定する: 100%=青(使い切り)、予測95%以上=緑、80〜94%=黄、50〜79%=橙、未満=赤(勿体無い)。window長はlabelから推定(current=5h / weekly=7d / monthly・Cursorのcursor/other=30d / `Nd`表記)。未知label・rem空・window前半5%は判定しない。option変更は最長30秒(usage cache TTL)後に反映。
  - デバッグ: `tmux-agent-sidebar.sh usage`(1回出力) / `test`(`sb_pace_color` 自己チェック)。
  - 行の除外ではなくペース表示(丸/色)の対象外指定が `usage_section` 内の case 文でハードコード (現状: claude current=5h枠、grok extra)。行自体は表示される。
- `prefix+R`: 現tmux serverのwatcher再起動、hang scan、index refresh。

runtime namespaceは`${TMUX%%,*}`のchecksumを用いるため、複数tmux server間でcache/PIDを共有しない。

## Remote / container

remote状態は`${DOTFILES_SHARED_DIR:-$HOME/.cache}/claude/status/`へatomic publishする。JSONには`tool`、`status`、`workspace`、`tmux_session`、`tmux_window_index`、`updated`を含む。TUIOS paneでは`tmux_session`が`tuios:<session>`、`tmux_window_index`がpane IDになる。consumerはprovider/workspaceごとの最新recordをstatus filterより先に確定し、`none`をtombstoneとして扱う。

## 検証

```bash
scripts/test-tmux-agent-status.sh
scripts/test-tuios-notify-focus.sh
shellcheck -S warning -x scripts/tmux-agent-*.sh scripts/tmux-claude-pane.sh scripts/ai-notify.sh
scripts/check-markdown-links.py
scripts/check-package-duplication.sh
```

テストは隔離tmux socketを使用し、通常のtmux serverやruntime cacheを操作しない。
