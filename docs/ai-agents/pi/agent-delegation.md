# pi Agent Delegation Layer

> **由来:** **Upstream** pi・pueue / **Plugin** pi-subagents / **Configuration** agent定義・model tier / **Custom** agent-delegation拡張（[区分](../../provenance.md#区分)）

利用者が明示的にopt-inした場合だけ使うサブエージェント委譲の仕組み。pi-subagents（コミュニティ） + agent-delegation.ts（カスタム）の2層構成。通常実装の品質向上を理由に自動起動せず、reviewは原則1 passとする。

## Architecture

```
親セッション (pi)
  ├─ subagent (pi-subagents)        ← chain/parallel + TUI進捗
  │   └─ reviewer / scout / worker / oracle
  └─ delegate_agent (custom)        ← pueue非同期 + 自動モデル選択
      └─ pueue queue → inactivity watchdog → pi --mode json -p → 結果回収
```

## Tools

### pi-subagents (community)

| Tool | 用途 |
|------|------|
| `subagent` | 単一/チェーン/並列実行。TUI進捗表示付き |

自然言語で委譲可能:
```
"Use reviewer to audit auth module for security issues"
"Use scout to explore how the payment flow works"
"Run parallel reviewers: one for correctness, one for tests"
```

### agent-delegation.ts (custom)

下記3件と `workflow.ts` の `agent_parallel` / `agent_pipeline` は `exposure: deferred`。通常の初期リクエストには定義を含めず、委譲を依頼されたときに `tool_search` で名前を指定して次のリクエストから使う。MCPの接続状態に依存しないよう `defaultTools` に `+tool_search` を追加する。`subagent` は従来どおり直接使える。

| Tool | 用途 |
|------|------|
| `delegate_agent` | sync/async (pueue) サブエージェント起動。難易度自動モデル選択 |
| `check_delegation` | pueue タスク状態確認 |
| `wait_delegation` | タスク完了待ち + 結果取得 |

## Built-in Agent Roles

| ロール | 用途 | 推奨難易度 | モデル |
|--------|------|:--:|--------|
| `reviewer` | コードレビュー、セキュリティ監査、品質チェック | high | `subagents.defaultModel` |
| `scout` | コードベース探索、read-only調査、依存関係分析 | medium | `subagents.defaultModel` |
| `worker` | 承認済み計画からの実装 | medium | `subagents.defaultModel` |
| `oracle` | セカンドオピニオン、設計レビュー、前提検証 | high | `subagents.defaultModel` |

`pi-subagents` の既定モデルは `settings.json` の `subagents.defaultModel` に設定した `openai-codex/gpt-6.2-sol`。通常の呼び出しでは `model` を渡さない。`defaultThinking` は、agent定義にthinkingがない場合の既定値として `medium` を設定する。利用者が明示した場合だけ、`modelScope.allow` で許可したモデルを呼び出し時に指定する。例えば Sol 6.2 は `openai-codex/gpt-6.2-sol` を指定する。

`modelScope.allow` と `enabledModels` はモデルを登録する設定ではない。既定モデルは現在のregistryに存在する完全修飾名（`provider/model`）で設定し、`subagent` の `action: "list", capabilities: true` と `model` なしの起動で確認する。registryへの登録だけでは、現在の認証で利用できる保証はない。モデル指定なしの子起動で実際の応答まで検証する。`openai/gpt-5.4-mini` はChatGPTアカウントでの起動時に非対応エラーとなったため、既定値には使用しない。

`pi-dynamic-workflows` のモデル割り当ては別設定の `~/.pi/workflows/model-tiers.json` で管理する。`pi-subagents` の許可リスト変更では更新しない。

## Model Auto-Selection

`delegate_agent` は difficulty に応じて自動的にモデルを選択する:

| Difficulty | Primary Model | Override |
|:----------:|---------------|----------|
| `high` | openai/gpt-5.6-sol:high | 手動オーバーライド |
| `medium` | openai/gpt-6-luna:medium | 手動オーバーライド |
| `low` | openai/gpt-6-luna:off | 手動オーバーライド |

モデルは手動オーバーライド可能。

## Execution Modes

| Mode | 動作 | 用途 |
|------|------|------|
| **async** (default) | pueue でバックグラウンド実行。`check_delegation` + `wait_delegation` で結果回収 | 独立タスクの並列化 |
| **sync** | pueueへ登録後、最大10分待機。完了時は結果を返し、timeout時は継続中のtask IDを返す | 依存関係のある逐次タスク |

## pueue Integration

非同期実行には pueue デーモンが必要:

```bash
pueued -d        # デーモン起動
pueue status     # 状態確認
pueue log <id>   # ログ確認
pueue wait <id>  # 完了待ち
```

セッション開始時に自動でデーモン起動を試みる。sync/asyncとも必ずpueueへ登録するため、親側の待機がtimeoutしても子taskはtask IDで追跡できる。timeout時は同じtask IDを`wait_delegation`へ渡して再待機し、同じworktreeへ代替writerを起動しない。

`pi -p`はpipeから受け取った標準入力をEOFまでpromptへ追加する。pueueは`pueue send`用にtaskの標準入力pipeを保持するため、委譲時は標準入力を`/dev/null`へ明示的に接続する。この接続を外すと、model呼び出し前にtaskが無期限に待機し、pueue log、session artifact、worktree変更がすべて空のままになる。watchdog導入後も、pueueが起動する`sh -c 'exec "$@" </dev/null'`を通してwrapperとPiの両方へEOFを渡す。

切り分けでは、同じ最小promptをpueue直下と`</dev/null`付きで実行する。前者だけが停止する場合はprovider障害ではなく標準入力のEOF待ちである。model/provider単体は、pueueを介さず`pi --no-session --no-extensions --no-skills -p 'Reply only OK.'`で別に確認する。

## Inactivity Watchdog

観測した根本原因は、plain `pi -p`が最終応答までstdoutへ進捗を出さず、pueue metadataにも最後の進捗時刻がないため、開始済みの停止taskと正常な長時間taskを区別できないことだった。委譲task内のNode wrapperがPiを`--mode json`で起動し、JSONLを逐次parseして監視する。wrapperはpueueがtaskを実際に開始した後で起動するため、queue待ち時間はinactivityに含まれない。child spawn直後から最初のeventまでのsilenceもstartup silenceとして同じdeadlineで監視する。

activityはparseに成功したPi JSON recordの次のeventだけとする。

- `agent_start` / `agent_end`
- `message_update`
- `tool_execution_start` / `tool_execution_update` / `tool_execution_end`

model streamingとtool eventのたびにdeadlineをresetする。wall-clock runtime、CPU、file変更、plain text、parse不能な行、session headerはactivityにしない。`message_end`はauthoritativeな最終assistant textの回収に使うが、deadlineの延長には使わない。

固定thresholdは**10分**。foreground command capの5分をそのまま閾値にすると、`tool_execution_start`後に上限まで出力しない正当なtoolとprovider側の遅延が競合するため、2倍の余裕を取る。具体的な別use caseがないため設定項目は設けない。

10分間activityがない場合、wrapperはPiを独立process groupごと`SIGTERM`し、5秒待ってprocess groupが残存する場合だけ`SIGKILL`へescalateする。direct Pi childが先に終了してもgroup livenessを確認し、tool subprocessが残っている間はgraceとescalationを取り消さない。group消滅を確認してからwrapperはexit 124で終了し、pueueにはfailureとして残す。外部からwrapperへ届いた終了signalもchild process groupへ転送する。promptはargvのままでshell source、watchdog state、diagnosticへ複製しない。正常終了時は最後のassistant `message_end`のtextを通常のpueue logへ出す。

`check_delegation(taskId)`と`wait_delegation(taskId)`は`PI_DELEGATION_INACTIVITY` markerを検出し、startup silenceか最後に観測したeventを含むdiagnosticを表示する。発生時は同じtask IDのpueue logで最後のeventとSIGKILL escalation有無を確認し、providerまたは停止したtoolを修復してから新しい委譲を起動する。taskがまだrunningの場合は代替writerを起動せず、同じIDを追跡する。

## Audit

全委譲は `~/.pi/research/delegation.jsonl` に記録:

```json
{"timestamp":"2026-05-24T...","difficulty":"high","task":"review auth module","taskId":"0"}
```

## pi-subagents の期限と引き継ぎ

単独の非同期実行では、既定の期限（30分）の6分前に `~/.pi/agent/extensions/subagent/config.json` の `checkpointBeforeDeadlineMs` で子に引き継ぎを求める。最長5分の foreground bash が終わってから報告する時間を1分見込む。設定は `settings.json` の `subagents` ではなく、拡張の起動時に読み込む。期限の延長だけでは、検査中に子が終了した場合に親が作業を取りこぼす問題は残る。

[pi-subagents の仕様](https://github.com/nicobailon/pi-subagents/blob/main/docs/configuration.md#checkpointbeforedeadlinems)では、通知はツール呼び出しを中断しない。通知までの時間が1秒未満なら発行されず、同期実行や複合実行にも適用されない。報告が届かないまま期限を迎えることもある。

親は `APPEND_SYSTEM.md` の Delegation handoff に従い、完了条件と実際の状態を照合する。例えば競合解消後に子が終了したら、残った検査の終了コード、差分、リモートの SHA を確認する。[副作用のある操作を再実行](https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/)する前に、すでに push 済みなら同じ操作を繰り返さず、依頼が完了していれば再開しない。

- 子が実行中なら必要に応じて `steer` を使う。検査だけが残っていれば、そのジョブの終了を待つ。
- 子が終了し、委譲した作業が残っていれば、親が代行する前に `subagent({ action: "resume", id, message })` を使う。`message` には残作業と元の制約を渡す。[resume](https://github.com/nicobailon/pi-subagents/blob/main/docs/tool-reference.md#resume) は保存セッションから新しい run を起動する。以後は返された新しい ID を追う。
- pi-subagents 0.90.0 では期限切れは `failed` で、再開候補になる。単独の非同期実行には保存セッションと復旧情報が必要で、管理下の worktree が消えていれば元の checkout には切り替えない。明示停止（`stopped`）やキャンセルでは代替の子も起動しない。
- 復旧情報がなく再開できない場合は理由を報告する。元の委譲範囲で許される場合だけ、同じ作業場所と権限で後任1人に引き継ぐ。権限による拒否は迂回しない。同じ失敗が続いたら再試行を止めて原因を調べる。

## pi-subagents vs agent-delegation.ts

| | pi-subagents | agent-delegation.ts |
|---|---|---|
| **chain/parallel** | ✅ | ❌ |
| **TUI 進捗表示** | ✅ chain visualization | ❌ |
| **pueue 非同期** | ❌ | ✅ |
| **自動モデル選択** | ❌ | ✅ difficulty tiers |
| **audit log** | ❌ | ✅ delegation.jsonl |
| **check/wait** | ❌ | ✅ |
| **自然言語委譲** | ✅ | ✅ |
| **インストール** | `pi install npm:pi-subagents` | dotfiles 内蔵 |

両方を用途別に利用可能にするが、自動選択はしない。reviewerの提案は元のacceptance criteriaを拡張せず、再reviewは利用者が明示した場合だけ行う。

## Extensions

| Extension | 役割 |
|-----------|------|
| `agent-delegation.ts` | pueue非同期実行 + 自動モデル選択 |
| `pi-subagents` (package) | chain/parallel実行 + TUI表示 |

## Skills

| Skill | 用途 |
|-------|------|
| `github-delegate` | 委譲ワークフローガイドライン |

## 使用例

```
# コードレビュー（非同期）
delegate_agent(task: "Use reviewer to audit src/auth/ for security issues", difficulty: "high")

# 並列レビュー
delegate_agent(task: "Review for correctness", difficulty: "high")
delegate_agent(task: "Review for performance", difficulty: "high")

# 結果確認
check_delegation()
wait_delegation(taskId: "0")
```
