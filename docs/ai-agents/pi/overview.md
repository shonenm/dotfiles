# pi-coding-agent (Codex + Cursor)

> **由来:** **Upstream** pi本体・provider / **Plugin** settings.json導入package / **Configuration** settings・AGENTS.md・テーマ / **Custom** extensions / **Local patch** `scripts/patch-pi-tui.sh` / `scripts/patch-pi-cursor-agent.sh`（[区分](../../provenance.md#区分)）

[pi](https://pi.dev/) はミニマルな terminal coding harness。MCPは標準機能、sub-agents / permission popup / plan mode はCLI extensions と skills で組み立てる。既定は OpenAI。Cursor Agent も同じ Pi の UI / 権限 / session / tool で切り替えて使う。[pi-cursor-agent](https://www.npmjs.com/package/pi-cursor-agent) に host overlay を当て、xAI の Grok と Codex（subagent）も使える。`enabledModels` は `openai/*`、`cursor-agent/*`、`opencode-go/*`、`xai/*`。

## 構成

| 要素 | 役割 | 配置 |
| --- | --- | --- |
| pi CLI | エージェント本体。公式 installer が推移的依存を lockfile で固定し、`pi update` で更新 | `scripts/install-common.sh` の `install_pi` → `~/.pi/agent/install` |
| pi-tui narrow terminal patch | tmux focus zoomで1列/1行になった間は描画を停止し、Piの終了とscrollを防止 | `scripts/patch-pi-tui.sh` (Local patch) |
| pi-cursor-agent | Cursor サブスク → Pi ホスト上の Agent ランタイム | `settings.json` の `packages` → `pi install npm:pi-cursor-agent` |
| pi-cursor-agent host overlay | 薄い host prompt、skill 索引なし、Cursor usage、Grok 4.6 mapping | `scripts/patch-pi-cursor-agent.sh` + `extensions/cursor-host.ts` + `extensions/skill-slash.ts` |
| pi-dynamic-workflows | Claude Code-style workflow / fan-out orchestration | `settings.json` の `packages` → `pi install npm:@quintinshaw/pi-dynamic-workflows` |
| pi-loop | dynamic goal loop、cron/event re-wake loop、background monitor | `settings.json` の `packages` → `pi install npm:@trevonistrevon/pi-loop` |
| pi-goal | `/goal` で上限付き自動継続を行う goal mode | `settings.json` の `packages` + `pi-goal.json` |
| pi-better-openai | `/fast`でOpenAIの優先処理を切り替え、初期OFF | `npm:pi-better-openai@0.1.22` + `extensions/pi-better-openai.json` |
| 標準 MCP | 共有server設定、codemode / tool_search、`/mcp` | `~/.pi/agent/mcp.json` → 共有設定へのlink |
| pi-remote-control | Pi Relayとのremote操作 | `settings.json` の `npm:pi-remote-control@1.0.7` |
| pi-hermes-memory | 明示opt-inのmemory / session検索 | upstream依存修正版 `git:github.com/chandra447/pi-hermes-memory@b42abd3bc77f7413e445e7ed189706130abf953c` + `hermes-memory-config.json` |
| UI比較package | header / footer / editor / theme / browser workspaceを実機比較 | `settings.json` の `packages`（下記参照） |
| oh-my-pstack | pstack の Pi 移植。[pstack](../pstack.md) | `settings.json` の `packages` |
| AGENTS.md | グローバル指示書 | `common/pi/.pi/agent/AGENTS.md` → `~/.pi/agent/AGENTS.md` |
| pueue | バックグラウンドタスク・並列 delegation 用キュー | `config/Brewfile` (mac), `packages.linux.{apt,alpine}.txt` (linux) |

## 対話・Plan・Goalの使い分け

通常対話では、会話全体から「説明を求めているか、動く変更を求めているか」を判断する。具体的な変更要望は`〜にしたい`・`〜してほしい`でも着手し、`実装して`の言い直しや「進めてよいか」の確認を求めない。toolで実行できる承認済み操作を利用者へのコピペ手順に置き換えない。説明・比較・おすすめ・計画だけの依頼や`調査だけ`・`まだ変更しない`はread-onlyを維持する。確認は目的・範囲の実質的な曖昧さ、必須情報の不足、安全・権限境界に限り、通常の実装詳細は妥当な仮定を伝えて進める。依頼範囲の実装・関連検証を完了まで進める。任意の磨き込みは省くが、進捗率を理由に必要な作業を残さない。利用者が止めた操作を除き、作業branch作成・今回の変更だけのcommit・push・準備が整ったPRの作成まで進めてから制御を返す。各操作のopt-outは独立して尊重し、禁止された前提操作を迂回しない。追加指示や確認は求めないが、全差分や現在のbranchへの包括的な投入許可とは扱わない。実装前とcommit前にbranchの履歴・PR / issueの目的、staged / unstaged diffを確認し、今回の作業かつ投入先branchに属する変更だけを含める。別branchへの分離とbaseが自明なら、無関係なcommitを継承しない適切なbaseから同じworking treeで作業branchを作る。帰属・base・安全な分離が曖昧なら、変更・stage・commit前に利用者へ確認し、既存の変更とstage状態を保持する。既定branch上でも作業branchを作成して通常pushする。無関係な変更の取り込み、force push、既定branchへの直接pushは行わない。依頼範囲の変更と関連検証が完了し、作業branchをpush済みでbaseが明確なら、`pr`の追加指示を待たずPRを作成する。同じhead/baseのopen PRがあれば再利用し、変更内容・検証結果・対象外や未検証事項をPRに記載してURLを返す。merge・auto-mergeの有効化は明示承認なしでは行わない。関連検証の失敗時は変更を保持してcommit／pushを保留し、承認範囲の原因調査・修正・再検証を続ける。検証失敗や再現できないこと自体は終了理由にしない。認証・push先・PRのbase・安全機構に問題があれば該当操作を保留し、独立して実行できる承認済み作業は続ける。正本は `common/pi/.pi/agent/APPEND_SYSTEM.md`。実装中の通常のedit/bashはYOLO modeで止めず、方針変更や節目を自然言語で報告する。

作業中の方法修正、関連する質問、エラー報告、局所的な修正依頼は、利用者が目的の変更・停止・取消を明示しない限り本題への補足として扱う。本題、最新の範囲変更、残作業をセッション内で保持し、直近の補助指示だけを完了条件に置き換えない。修正や回答の後は、同じturnで本題の次の実行可能な手順へ戻る。了解・実行予告・局所修正だけで終了せず、追加承認も求めない。ただし、相談だけへの切り替えは尊重する。

進捗報告はcommentaryで行い、`今から実行します`と伝えた同じturnで対応するtoolを呼ぶ。対象外の指定は残りの作業の承認を取り消さない。除外分は対象外・未検証として記録し、独立して実行できる残りの作業へ直ちに進む。一部のblockerで全体を止めず、`続けて`・`止まらないで`には宣言ではなく次の具体的な操作で応じる。final前に最新の範囲、残作業、必要な検証、約束済みの操作を照合し、承認済みで実行可能なものがあれば実行する。background処理は実際に起動し、完了通知を設定してから待機する。通常の依頼範囲を完了するために`/goal`や追加承認を要求しない。情報の未取得と取得不能を区別し、blockerと判断する前に利用可能な承認済みの取得手段を試す。証拠不足なら承認範囲の実験やログ収集を実行し、追加権限や利用者の判断が必要な場合だけ提案に留める。停止時は試した操作・確認できた制約・必要な外部対応を示す。禁止操作を試して安全境界を証明する必要はない。

`APPEND_SYSTEM.md` の `Scope and Simplicity` を全coding taskの上位方針とする。要求された挙動に必要な最小変更を選び、既存実装・stdlib・native機能を優先する。将来用の抽象化、設定、fallback、feature flag、追加ファイルは、現在の具体的要件がない限り作らない。Ponytail packageによる長い毎turn prompt注入は使用しない。

要件や方式を先に固める場合は`/plan`を使う。read-onlyで調査・計画し、画面上のExecute選択または明示的な実装指示まで変更しない。計画と進捗は標準ではセッション内で管理する。長い作業やcompactionを理由に `TODO.md` / `docs/agent-plan.md` を自動生成せず、repo内の計画ファイルを作成・更新するのは、利用者がファイル保存を明示した場合か正式な成果物として必要な場合だけとする。

「全件完了まで継続」のように無人完遂を明示する場合だけ`/goal <goal>`を使う。通常会話では自動的に有効にならない。`pi-goal.json`は導入版の既定値に合わせ、`automaticTurns: 25`、`noProgressTurns: 3`とする。自動応答上限はGoalによる自動再開後のモデル応答数で、tool loop内の応答も数える。利用者が開始・再開・編集した実行はこの回数に含めない。無進捗判定は、tool呼び出しのない空または同一の応答の繰り返しに適用する。上限到達時は状態を保持して一時停止し、必要なら利用者が`/goal resume`を選ぶ。無制限化や別の継続拡張の追加は行わない。

Goal中も方法修正はsteeringで伝え、本題そのものを変更する場合は`/goal edit <goal>`で保存された目的を更新する。停止は`/goal pause`、状態確認は`/goal status`。`APPEND_SYSTEM.md`と`pi-goal.json`の変更は`/reload`またはpi再起動で反映する。利用者が「loop」と表現しても、時間間隔に意味がなければcron loopへ変換しない。

`/loop <goal>`のdynamic loopは、iteration上限内の反復作業に使う。各iterationの完了後に`LoopUpdate`で次回wakeを設定するため、agent実行中のtimer tickでは`maxFires`を消費しないが、iteration上限に達すると終了する。

`LoopCreate`によるcron loopはCI監視など、時間間隔そのものに意味がある観測・polling専用とする。cron loopの`maxFires`は実作業の完了回数ではなくschedule発火回数を数え、agent実行中に通知がcoalesceされても増加する。

## セットアップ

### 1. install.sh で pi 本体を入れる

```bash
cd ~/dotfiles
./install.sh
```

`install_pi` が公式 installer (`curl -fsSL https://pi.dev/install.sh | sh`) で pi を `~/.pi/agent/install` に入れ、続けて`patch-pi-tui.sh`を適用する。mise の Node に npm global 版が残っていれば、installer の前に `install_pi` がすべての Node から消す。`dots update` は `pi update` で本体を更新してから patch を再適用する。テストと patch は `scripts/pi-package-dir.sh` で installer が入れた package を探す。pi-tui 0.84.1はterminal幅1で幅3の行を描画すると例外終了するため、極小paneの間だけ描画を停止するlocal patchを再適用可能な形で管理する。`stow` で `common/pi/` がリンクされ `~/.pi/agent/AGENTS.md` が配置される。

確認:

```bash
pi --version
ls -la ~/.pi/agent/AGENTS.md  # dotfiles へのシンボリックリンクであること
```

### 2. サブスクリプション認証

`pi` を起動し `/login` で認証する。

```bash
pi
> /login
# OpenAI → Sign in with ChatGPT を選択 → ブラウザで OAuth (`/login openai`)
> /login
# Cursor Agent を選択 → ブラウザで OAuth (pi-cursor-agent)
> /login
# xAI を選択 → ブラウザで OAuth (Grok)
```

認証情報は `~/.pi/agent/auth.json` に保存される (gitignore 済み、stow 対象外)。

pi 1.2 以降、旧 `openai-codex` プロバイダは「OpenAI Codex (legacy)」扱いで、ChatGPT ログインは `openai` プロバイダに保存される。モデル指定は `openai/<model>` を使う。

サブスクリプションのおすすめ組合せ:

- **Codex ($20 or $100/月)** をメイン
  - `openai/gpt-6.3-astra`、`openai/gpt-6.2-sol`、`openai/gpt-6-luna`
- **Cursor Pro/Team** — `cursor-agent/composer-2.5` と `composer-2.5-fast`
- **xAI / Grok** — `xai/grok-4.6`
- **opencode go** — `opencode-go/kimi-k3.1-pro`
- Claude Pro/Max は pi 経由だと利用規約上 extra usage 課金になるため非推奨

この7件が通常の切り替え範囲。変更は `/scoped-models` で行い、既定の provider/model を範囲に含める。範囲外だと新規起動時に先頭候補が選ばれる。

### Cursor Provider (pi-cursor-agent)

[pi-cursor-agent](https://github.com/sudosubin/pi-frontier/tree/main/pi-cursor-agent) は Cursor Agent プロトコルで推論し、ツール実行は Pi 側にブリッジする。dotfiles は Cursor をランタイム、Pi をホストとして扱う。

| 項目 | 内容 |
| --- | --- |
| パッケージ | `npm:pi-cursor-agent` + `0.4.4` host overlay |
| ホスト拡張 | `extensions/cursor-host.ts`（薄い prompt、Pi 自動 compact 無効） |
| 前提 | Cursor サブスク / `/login` Cursor Agent |
| 認証 | pi 内 `/login` → Cursor Agent |
| モデル例 | `cursor-agent/cursor-grok-4.6-fast`（thinking で high-fast に切替） |

ホスト側は APPEND_SYSTEM / AGENTS.md だけを渡し、skill 索引は出さない。skill は `/name` または `/skill:name` でそのターンに展開する（`skill-slash.ts`）。共有・プロジェクトの SKILL.md に `disable-model-invocation` を足す必要はない。provider は Pi の `TranscriptContext.messages` から `getCurrentSystemPrompt()` / `getCurrentTools()` で有効な指示とtool定義を取得し、指示全文を再抽出せずCursorへ渡す。対話用host拡張を読み込まないgraph実行でも、Piの操作規則とAGENTS.mdを欠落させない。Cursor native toolとの重複広告は避けるが、bridgeにnative executorがない`edit` / `find` は除外せずMCP bridge経由で広告する。再接続ではcached root promptを更新し、tool結果の直前にsystem更新がある場合もlive sessionを再接続する。context % は Cursor の `used_tokens` / preCompact を使う。長い会話の要約は Cursor 側、`/compact` だけ Pi 手動。Esc / Enter steer で新しい user メッセージが来たら Cursor live session は切って送り直す（tool 結果の返却だけ再利用する）。会話ストアは捨てない。捨てると次の発言で conversationId が新しくなり、モデルが履歴を忘れる。新しい接続では Pi の会話履歴から turn を組み直す。

overlayの検証は `scripts/test-pi-cursor-host.sh`。隔離したpackageへpatchを再生成し、native Pi loaderを使って指示全文・tool schema・再接続時のsystem更新・実ファイルの差分編集・拒否結果の伝達を検証する。CIでも `config/packages.npm.txt` に宣言したPi本体とoverlay対象の `pi-cursor-agent@0.4.4` を導入してから実行し、開発者のHOMEにあるpackageを前提にしない。モデル通信と認証情報は使わない。Pi側で有効なprompt/toolを取得するAPIとbridgeが対応するupstream版へ移行できたら、この互換性patchを削除する。

`install.sh` はglobal packageへoverlayを再適用する。project-local packageは別の導入先なので、自動では変更しない。必要なprojectに適用する場合は、導入先を明示して既存scriptを使う。

```bash
PI_CURSOR_AGENT_DIR=/absolute/project/.pi/npm/node_modules/pi-cursor-agent \
  ~/dotfiles/scripts/patch-pi-cursor-agent.sh
```

適用後は対象Piを再起動する。providerが保持するlive sessionには変更前のrequestが残るため、実行中の接続を更新済みとみなさない。

`@netandreus/pi-cursor-provider` は Cursor CLI 子プロセス方式で、ツールが CLI 側で実行されるため pi ハーネス統合には不向き。dotfiles では採用していない。

**注意:** コミュニティ製・非公式 API。Cursor の仕様変更で動かなくなる可能性あり。

### 3. pueueを確認

`agent-delegation.ts` はpi起動時にpueue daemonの起動を試みる。通常は手動の常駐設定を追加しない。

```bash
pueue status
# daemonが停止している場合だけ:
pueued -d
```

## 使い方

### 対話モード

```bash
pi
```

subagent / workflowは利用者がdelegation、並列調査、multi-agent reviewを明示した場合だけ使う。通常実装の品質向上を理由に自動reviewせず、reviewは原則1 passとする。明示されたpueue backgroundだけcustom `delegate_agent`を使う。PiのWeb検索が利用不能な場合は、Web調査依頼に限り共有`deep-research` skillからCodex native searchへephemeral委譲する。

### 非対話モード (`-p`)

```bash
pi --model 'openai/gpt-5.6-sol:high' \
   --fallback-models 'openai/gpt-5.6-luna:medium' \
   -p '<instructions>'
```

### 並列 delegation (pueue)

pueueへ`pi -p`を直接追加せず、`delegate_agent`を使う。custom wrapperがstdin EOF、Pi JSON eventベースのinactivity監視、process treeの終了、最終assistant応答の回収を一体で扱う。task IDの確認と回収には`check_delegation` / `wait_delegation`を使う。詳細は[pi Agent Delegation Layer](agent-delegation.md#inactivity-watchdog)を参照する。

## tmux状態連携

`agent-notify.ts`は`agent_start`から`agent_settled`までを1つのrunning区間として扱い、stream/tool進捗を5秒間隔のheartbeatへ変換する。更新は直列化され、`turn_end`途中でidleへ戻る競合を起こさない。詳細は[AI agent状態管理](../../specs/agent-stop-notification.md)を参照。

## Memory

`pi-hermes-memory` は依存宣言のupstream修正版で継続する。標準resume / treeではmemory操作とセッション横断検索を代替できないため停止しない。memory保存は明示opt-inとする。`reviewEnabled`、`correctionDetection`、compact/shutdown時のflushは無効化し、利用者が保存・更新・削除を明示した場合だけmemory toolを使う。通常作業からdurable factを推測して保存しない。過去の会話を求められた場合は`session_search`、保存済みcontextの再利用を求められた場合は`memory_search`を使う。

## Web Research

詳細は [web-research.md](web-research.md) を参照。

dotfiles の拡張により Web Research Layer が利用可能。通常はSearXNG + Jina + ローカルキャッシュを使い、検索backendが利用不能な場合だけ`codex --search exec --ephemeral`のnative searchへfallbackする。Codexには`medium` reasoning、primary-source URL、根拠quoteを要求し、親sessionで取得元を検証する。

## カスタマイズ

### モデル選択を変更する

新規セッションの既定は `openai/gpt-6.3-astra`、thinking level（effort）は `low`。`common/pi/.pi/agent/settings.json` の `defaultProvider` / `defaultModel` / `defaultThinkingLevel` で管理する。起動時の明示指定やproject設定が優先され、既存セッションの再開時は保存済みのモデル・thinking levelが復元される。

`subagent` の既定モデルは `common/pi/.pi/agent/settings.json` の `subagents.defaultModel` / `defaultThinking` / `modelScope.allow`、`workflow` は `common/pi/.pi/workflows/model-tiers.json` の全tierで管理する。`subagent` の既定は `openai-codex/gpt-6.2-sol`、`workflow` の既定は `openai/gpt-5.6-luna`。通常の呼び出しでは `model` を指定しない。変更する場合は現在のregistryに存在する `provider/model` を設定し、piを再起動する。許可リストへの追加だけではモデルは登録されず、registryへの登録も現在の認証での利用を保証しない。モデル指定なしの子起動で応答まで検証する。

pueue用の `delegate_agent` だけは独立しているため、必要なら `common/pi/.pi/agent/extensions/agent-delegation.ts` の `MODEL_TIERS` を編集する。runtimeの利用方針は `AGENTS.md` に記載する。

### TUI テーマ

`tokyonight-high-contrast` を標準テーマとして `common/pi/.pi/agent/themes/` で管理する。通常は `settings.json` の `theme` がこれを選ぶ。pi を再起動すると反映され、調整中のテーマファイルは pi 上で自動再読込される。

### 統合Pi UI shell

`extensions/statusline.ts`がheader、composer、footer、working indicator、terminal tab titleを単一ownerとして管理する。packageを重ねて同じsurfaceを後勝ちで上書きせず、既存のprompt history editorとskill highlightをwrapして入力機能を保持する。
`session_shutdown` 後は、遅れて完了した処理から古いセッションのタブタイトルやエディタを更新しない。

- headerとterminal title: `/name` のセッション名（未設定は作業ディレクトリ名）。headerにPi version、titleに実行状態も表示
- composer: ASK / RUN / TOOL、ツールの経過時間、実行中の操作案内。圧縮後は次の実行開始まで compacted と表示
- footer: 通常1行。branch / dirty、モデル、context割合は狭いpaneでも優先。50列からthinking、80列からゲージとキュー・stash・Fast、120列からフルモデル名と収まる場合のディレクトリ名。エラーや承認待ちなどは補助行に表示
- `/status`: project、branch、provider/model、Fastの設定対象、キュー、context、委譲状況、extension status。ユーザー設定のモデル一覧が完全名だけの場合は既定モデルの範囲外も診断
- `/status cache`: 現在の分岐の圧縮前を含む通常応答を、コマンド実行時だけ集計する。BRANCH / LAST / LAST 10 は全件・直近1件・直近10件の入力合計に占める cache read の割合。入力は input + cache read + cache write、NOT READ と P50 NEW（中央値）は書き込みを含む。ZERO READ は読み取り報告がゼロの件数と入力合計で、未報告と実際のミスは区別できない。入力ゼロ、別分岐、cache warming は除外。要約リクエストの入力は COMPACT に別掲し、利用量に欠損があれば partial と表示する。
- 大きな再課金は Pi 標準の `notices.cacheMisses` で通知する。通常時はフッターに追加しない。キャッシュ維持の判断は `/session` で確認する。
- `/statusline on|off` でfooterを切り替える。引数なしはtoggle。旧profile名はonとして扱う
- 補完は最大8件、入力の左右余白は1列。fullscreen終了時は全文の代わりに再開方法を表示

#### バックグラウンド処理

処理がある間はフッターの上に1行追加する。狭い画面では件数を短縮し、承認待ち・失敗・取得不能を優先する。前景の並列ツールは入力枠で `TOOL · bash +2` のように表示する。

- `/status bg` または Activity 行をクリック。詳細は `j/k` で移動、`Enter` で説明と確認先を表示、`a` で選択した失敗を確認済みにし、`Esc` で閉じる。ジョブを停止・削除する操作ではない。
- `extensions/lib/activity.ts` は pi-subagents・pi-dynamic-workflows・Monitor のイベントと pi-loop のステータスを集約する。親の ID が分かる子は親と重複計上しない。Loop、未着手タスク、監視は区別する。詳細は `/subagents-fleet`、`/workflows status <id>`、`/loop`、`MonitorList` が正本。進捗用の非操作型パネルはスクロールモードを妨げない。
- タイトルには要対応・失敗・前景実行・バックグラウンド・待機などを表示する。Rex では [Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status) の子レコード `pi-bg` に件数だけを送る。前景と承認待ちは Pi 標準の root、裏の実行は `working`、予約・待機のみは `idle`、未確認の失敗は `error`。処理がなくなった時・終了時は子だけ消す。`PI_PROGRAM_STATUS=0` で無効。Rex の [Metadata](../../tools/rex.md)（prefix a）にも表示する。
- 詳細を開くと `rex-tools agents` が他のローカル Rex ペインの Pi 状態を取得する。ダイアログ本文・コマンド・エラー本文は転載しない。tmux 内は従来どおり同一 tmux サーバーのペインを参照し、外側の Rex には送信しない。
- pueue は起動・ターン終了・bash 実行後・詳細確認時に非同期取得し、稼働中は3秒、取得不能時は30秒で再確認。通常は終了済みを除く。委譲時に通知された ID 以外は所有元を推測せず `shared` と表示。`service` ラベルは常駐用。外部から投入された処理は次回取得まで見えず、取得間に終了したものは捕捉できない。
- 経過時間は観測開始から。失敗と60秒以上の完了を通知し、失敗は確認まで保持する。同じセッションの `/reload` では観測済みの状態をメモリで引き継ぐ。ただし pi-loop は終了時に Monitor を停止するため、稼働中の Monitor は引き継がない。Pi 再起動前の実行履歴、公開イベントがない処理、管理外の OS プロセスは復元しない。

Cursor上限、YOLO、package数 / auto-update、TOK / COST / WEB / MCPはfooterにも`/status`にも表示しない。Cursor上限の問い合わせとtoken / cost / research統計の読み取りもstatuslineから削除している。permission、package管理、Web / MCPの機能自体は変更しない。

Pi 1.12.0 で標準Mermaidを使い、無効にしていた競合UIと旧Mermaid拡張は導入しない。独自shellは既存のeditorをwrapし、標準ツールの登録は置き換えない。更新は `pi update --self` と `scripts/patch-pi-tui.sh`、子エージェントは `pi update npm:pi-subagents`（検証版 0.91.0）。本体更新後はPiを再起動する。

| Package | 状態・利用箇所 |
| --- | --- |
| `pi-autoresearch@2.4.0` | 明示的に選ぶベンチマーク実験。通常は実験ツール無効 |
| `awesome-pi-themes` | theme比較用に有効 |
| `pi-studio` | browser workspace、preview、annotationを有効。長い説明・表・HTMLは `/studio` |
| `git:github.com/kostyay/pi-k-excalidraw` | `/excalidraw` で Glimpse 窓に手描きキャンバス。`glimpseui` は package の npm 依存 |
| `pi-extmgr@0.5.0` | `/extensions` の管理画面。0.4.2 で起動時の読み込みが重かったため検証版に固定。`PI_TIMING=1 pi` で初回とキャッシュ後の module import を区別して比較する |
| `pi-agent-extensions` | 依存宣言修正PR版 `git:github.com/meirm/pi-agent-extensions@2f5590301150411c56ffc3cd42e9934dfeaa1511` を使用。ask-user / todo / control / sessions等を保持。footer / whimsical / workflow / loopは既存ownerとの競合を避けてfilter |
| `git:github.com/tomsej/pi-ext` | sem / vcc / tool-trim / wf-gateを保持し、skillはsemのみ。重複するreview / handoff / UI等と他のskills・promptsは読み込まない。依存宣言警告は未解消だが、host aliasとsem / vccの実動作は検証済み |

memory / session / todoの保存データは保持する。node_modules直書き、警告の抑制、旧piへのdowngradeは行わない。agent-extensionsは未mergeの[upstream PR #56](https://github.com/jayshah5696/pi-agent-extensions/pull/56) の内容を確認し、依存宣言・lockfile・changelogだけが変わるcommitを固定して採用する。merge / npm release後は公式sourceへ戻す。

`pi-ext` のmanifest不備は残っている。選択したTypeScript extensionsは通常のpi loaderを通り、旧名importもhostの同一SDK / TUI / TypeBoxへ割り当てられることを確認している。別のextensionやcompiled ESM dependencyにも安全だとは一般化しない。

command ownershipは `/btw`・`/sessions`・`/review`・`/handoff` がagent-extensions、`/loop` がpi-loop、`/mcp` が標準MCP。旧 `quick-question.ts` とcustomの `/sessions` 登録は削除し、session命名・import/exportと自作prompt history / stashは保持する。

検証は `scripts/test-pi-extension-packages.sh`。仮のHOME / agentDir / session / memory / todoだけを使い、代表toolの実行とcommand / tool / shortcut / flagの二重登録を確認する。

### セッション・レビュー・実験

- `/name` で命名、`/tree` で分岐（Ctrl+U はユーザー発言、Ctrl+L はラベル付き）。`/fork` は過去の依頼から、`/clone` は現在位置から別セッションを作る。ファイルは分離されない。
- `/files` または `/diff` で write / edit の対象を開く。`/status files` は現在の分岐で成功した read のパスを一覧から入力欄に挿入する。シェル経由の変更などは Git の差分でも確認する。
- `/review` で対象を選び、既存の会話では **Empty branch** で履歴を分離できる。`/end-review` で戻る。dotfiles では CLAUDE.md の依存・再現性・OS別経路・起動負荷を参照する。
- `/autoresearch` 単独はヘルプ。使うときだけ、例として専用の作業場所で `/autoresearch zshの起動中央値を改善。既存テストを維持し5試行まで` のように目標を渡す。既存の `.auto/prompt.md` があれば再開扱い。実験はファイル変更やコミットを伴い得る。
- `/autoresearch pause` は中断、`resume` は再開、`finalize` は終了処理。`off` は既存の実験がある場合は一時停止で、履歴を消さない。

CI と `dots check` では `scripts/test-pi-statusline.sh` が画面幅ごとの描画結果を検証する。権限判定は `scripts/test-pi-permission-gate.sh` で独立して確認する。

### キーボードで会話を遡る（fullscreen）

| 操作 | キー |
|---|---|
| スクロールモードに入る / 戻る | `Ctrl+O`（位置を維持） |
| 入力に戻り、末尾へ移動して追従を再開 | `Esc` |
| 1行下 / 上 | SCROLL 中の `j` / `k`。通常時も `Shift+↓` / `Shift+↑` が使える |
| 半画面上 / 下 | SCROLL 中の `Ctrl+U` / `Ctrl+D` |
| 1ページ上 / 下 | `PageUp` / `PageDown`（Macでは `Fn+↑` / `Fn+↓`） |
| 前 / 次のメッセージ | `Ctrl+↑` / `Ctrl+↓`（回答も含む） |
| 先頭 / 末尾に戻って追従 | `Ctrl+Home` / `Ctrl+End` |
| 上端に固定したユーザー発言へ戻る | SCROLL 中の `p` またはバーをクリック |

ユーザー発言の本文がすべて画面上端より上に隠れたときだけ、先頭の1行を固定する。折り返しを含めて本文が一部でも見えていれば同じ発言を重ねない。遡ると表示位置に応じて対象が切り替わり、末尾追従中は最新の発言を対象にする。`Ctrl+O` でスクロールに入ると、入力欄の下書きを残して補完候補を閉じ、取得中の補完も取り消す。検索・選択中、入力を受け取るダイアログの表示中は固定しない。入力枠とフッター左端の `SCROLL` が目印。通常時の `Ctrl+U` は行頭まで削除、`Ctrl+D` は前方削除または終了のまま。

ページ移動と `Shift+↑↓` は標準の `tui.altScreen.*`。固定バーは `statusline.ts` が Pi 1.10 / 1.12 の fullscreen 描画・入力処理をインスタンス単位で拡張する。`/reload` では起動中の Pi 本体は更新されない。1.10 の `childLines.parts` と 1.12 の `entries` の両方に対応する。非公開の描画データに依存するため、更新時は `scripts/test-pi-statusline.sh` でキー・クリック・幅変更を確認する。

### 表示を簡潔にする

独自UI導入前の標準設定では思考ブロックを隠し、起動ヘッダーを省略し、`/tree` はツール結果を除外して開く。必要な詳細だけをキーバインドで表示する。

- `Ctrl+T`: 思考ブロックを展開/折り畳み
- `F8`: ツール出力を展開/折り畳み
- `Ctrl+S`: 入力中の下書きを退避。入力欄が空の状態で再度押すと復元し、割り込み対応が終わってagentが停止した際も空欄なら自動復元する
- `Ctrl+R`: 現在の会話ブランチのプロンプト履歴を検索。文字入力で絞り込み、`↑↓`で選択、`Enter`で入力欄へ復元（自動送信しない）。`Esc`で下書きを変えずに戻る。改行は復元時に保持し、同じ入力は最新の1件にまとめる
- `Esc` を2回: `/tree` を開く。tree 内の `Ctrl+T` でツール結果を表示/非表示
- 実行中の `Enter` はsteer、`F4` は完了後のfollow-up、`F5` はキューを入力欄へ戻す。`Shift+Enter` は改行。`Ctrl+G` は外部エディタ、`Ctrl+X` はコピー
- `/statusline off`: footerを非表示（`on`で再表示）
- `/status`: project、model / thinking、context、background agents、表示対象のextension statusをoverlayで一覧表示
- 入力中の既知 skill 名はアクセント色でハイライトされる（`/reload` または再起動で skill 一覧を再読込）。
- skill 本体は `/name` または `/skill:name` で展開する。`/skills` で名前一覧。Cursor モデルでは自動カタログを出さない。
- 会話中の mermaid は Pi 標準の `markdown.mermaid: final` で応答完成後に描画する。手描き図は `/excalidraw`。ブラウザで見たい応答は `/studio`。

`Ctrl+S` / `Ctrl+R`はcustom extensionの`prompt-stash.ts` / `prompt-history.ts`が担当する。built-in shortcutとの競合警告を避けるため、thinking level保存・選択画面内のモデル選択保存・セッション並べ替えは`F3`、セッション名変更は`F2`へ`keybindings.json`で変更している。モデルの並べ替えは `Shift+↑↓`、単語移動は `Ctrl+←→`、単語削除は `Ctrl+W` / `Ctrl+Delete`、文字への後方ジャンプは `F6`、貼り付け候補の切り替えは `F7`。変更は`/reload`で反映される。

### Permission gate

`permission-system.json`の`yoloMode`と`settings.json`の`hideThinkingBlock`は有効のままにする。対話の承認境界はwrite permissionではなく、会話から判断した実行意図、利用者の明示的な制限と`/plan`で管理する。実装の承認は、必要な編集・削除・検証・既存lockfileからの依存同期・再生成可能な割当開発環境の復旧を含む。開発用DBのreset/seedやmigration再適用、service再起動/再作成、一時ファイル削除は、repoの規則に従って実際の対象と影響を確認し、報告して続行する。本番、他者が利用中の共有resource、再生成できないデータ、無関係な未commit変更への破壊的操作は別途承認する。利用者の明示した除外は維持し、計画・Issue・引き継ぎへ通常復旧の追加承認条件を勝手に書かない。正本は`common/pi/.pi/agent/APPEND_SYSTEM.md`。

`common/pi/.pi/agent/extensions/permission-gate.ts`はYOLO無効時にdangerous shell commandを実行前に確認する。YOLO有効時は通常の確認を省くが、hard denyは維持する。`git add -A` / `.` / `-u`と`git commit -a`はhard denyし、taskのpath / hunkだけをstageさせる。`gh pr merge`と既定branchへのpushはYOLO有効時も確認する。

### OpenAI Fast mode

既定の Astra 6.3 は固定版の対応リスト外で、`/status` では `not configured`。`/fast` の要求だけでは優先処理にならない。

[pi-better-openai](https://github.com/mattleong/pi-better-openai) の公開npm版 `0.1.22` を固定して使う。設定の正本は `common/pi/.pi/agent/extensions/pi-better-openai.json`。StowによりmacOS / Linux / no-sudoで同じ設定を配置する。新規環境では `settings.json` のpackage宣言からPiが導入する。現在の環境へ明示的に導入する場合は次を実行し、Piを完全終了して再起動する。

```bash
pi install npm:pi-better-openai@0.1.22
```

- `/fast`で現在のセッションのFast要求をtoggleする。`/fast on`・`/fast off`はこの版では使えない。起動時だけ有効にする場合は `pi --fast`。
- 初期OFF、`persistState: false`。Fast切り替えで共有の `settings.json` やStow管理の専用設定を書き換えず、次のセッションではOFFに戻る。
- OpenAIの対応モデルへ `service_tier: "priority"` を追加する。推論レベル・prompt・認証・providerは変更しない。既定対象に `openai/gpt-6.1-sol`、`gpt-6-astra`、`gpt-6-sol`、`gpt-6-luna` を追加している。Cursorなどの非対象モデルではrequestを変更しない。
- 使用量取得・画像生成・petは無効。footerは `status` にして既存の `statusline.ts` を置き換えず、Fast要求中の表示だけを追加する。画像toolや `/openai-settings` 等の登録自体はpackageに残る。設定画面から無効機能を再有効化しない。
- `.pi/extensions/pi-better-openai.json` があればproject設定が優先される。共有設定への書き込みを避ける方針を変える場合は明示的に設定を確認する。

Fastは優先処理の要求であり、backendでの採用・速度向上を保証しない。[OpenAIのCodex speed説明](https://developers.openai.com/codex/speed.md)によると、ChatGPTの含まれる利用枠はStandardの2.5倍、購入credit等は2倍のrateで消費する。API key利用時は別のAPI料金が適用される。subagentのFastは `pi-subagents` の `fast: true` で別途指定する。

検証は `scripts/test-pi-extension-packages.sh`。実際のPi loaderでpackageを読み込み、隔離したHOME / agentDirで `/fast`・`--fast`・GPT-6系のpayload・非対象モデル・設定保持・footer非置換・画像生成の拒否を確認する。command / tool / shortcut / flagの衝突も検出する。実APIのFast採用・認証・速度・課金はこのテストでは検証しない。コミュニティ拡張であり、採用数やテストの存在を安全性の保証とは扱わない。

### Tool操作の保護

`pi-automode` は導入しない。通常作業を繰り返し拒否するclassifierを撤去し、tool操作の保護は既存のpi-permission-system、permission-gate、protected-pathsを使う。macOS / Linux / no-sudoで同じpackage設定を使う。

`scripts/test-pi-extension-packages.sh` で実際のPi loaderにautomodeのextension・command・toolがなく、既存のpermission拡張が残ることを確認する。既存セッションに読み込まれたextensionを外すには、設定更新後にPiを完全終了して再起動する。memory・session・todoなどの保存データは削除しない。

### Bash timeout cap

Cursor の Grok / Composer は Shell に `timeout 30000s` を付ける。Pi の bash はその秒数まで待つため、失敗してもプロセスが死なないと数時間ブロックする。`common/pi/.pi/agent/extensions/bash-timeout-cap.ts` は `tool_call` で foreground bash の timeout を 300秒に制限する。未指定と不正値も 300秒にする。確認ダイアログは出さず、cap した場合だけ tool result に再実行しない旨を付ける。5分を超える処理は `MonitorCreate` または pueue を使う。変更は `/reload` または pi 再起動で有効になる。

### 拡張機能

pi packages 経由で extensions / skills を追加:

```bash
pi install npm:@foo/pi-tools
pi list
```

dotfiles 管理にしたい場合は `common/pi/.pi/agent/AGENTS.md` に `/skill:<name>` の利用方針を追記し、パッケージ自体は `pi install` でローカル管理する (`~/.pi/packages/` は stow 対象外)。

## 関連

- [web-research.md](web-research.md) — Web Research Layer 詳細
- `scripts/install-common.sh` の `install_pi` - pi 本体の公式 installer 呼び出し
- `common/pi/.pi/agent/AGENTS.md` - グローバル指示書
- `common/pi/.stow-local-ignore` - ランタイムファイル除外
