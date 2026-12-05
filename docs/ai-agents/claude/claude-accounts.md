# Claude Code アカウント切替

> **由来:** **Upstream** Claude Code の `CLAUDE_CONFIG_DIR` / **Custom** `claude-as` ラッパー（[区分](../../provenance.md#区分)）

複数の Claude アカウントを、毎回 `/login` し直さずに使い分けるための仕組み。

## 使い方

```bash
claude            # 既定アカウント (~/.claude)
claude-as work    # work アカウント。初回のみ起動後に /login でブラウザ認証する
claude-as work -c # 引数はそのまま claude に渡る
```

2 回目以降は `claude-as <name>` だけで、そのアカウントで起動する。

## 起動時のアカウント選択

`claude-accounts/` にアカウントがあると、対話起動の `claude` は先に fzf でアカウントを選ばせる。各行には `ai-usage claude` と同じ形式で current / weekly の使用量を出す。色は tmux の Agent sidebar の USAGE と同じで、gauge と % が橙、label と残り時間が dim。Esc で起動を取り消す。

- current か weekly が 100% のアカウントは選択肢に出さない
- 候補が使用量を取得できた 1 つだけなら、選択を出さずにそのアカウントで起動する。全アカウントが 100% なら既定アカウントで起動する
- 使用量を取得できない (`--`) アカウントは候補に残す。100% で候補から外れている間に access token が切れると `--` になり、選んで起動するまで reset 後の使用量を取得できないため
- `-p` / `--print`・`--help`・`--version`・subcommand、標準入出力が端末でないとき、`CLAUDE_CONFIG_DIR` が設定済みのとき（`claude-as` 経由を含む）は選択しない
- 選択を飛ばすには `command claude` を使う

## 仕組み

`.zshrc.functions` の `claude-as()` が `CLAUDE_CONFIG_DIR` を `${XDG_STATE_HOME:-~/.local/state}/claude-accounts/<name>` にして `claude()` ラッパーを呼ぶ。

| 項目 | 扱い |
|------|------|
| 認証情報 | 分離。macOS は Keychain の `Claude Code-credentials-<設定ディレクトリの hash>`、Linux は `<dir>/.credentials.json` |
| `.claude.json` | 分離。初回に `~/.claude.json` から `oauthAccount` を除いてコピーする (MCP・trust 設定を引き継ぐ) |
| その他の `~/.claude` 配下 | `~/.claude` への symlink で共有。設定・skills・hooks・プラグイン・会話履歴が共通になる |

symlink は起動ごとに作るため、`~/.claude` に後から増えた項目も追従する。

## statusline 表示

statusline のモデル名の後ろに `@<name>` を付け、どのアカウントの認証情報で動いているかを示す。`scripts/statusline-render.sh` が `CLAUDE_CONFIG_DIR` の末尾を名前として使う。既定アカウントでは `@default` を付ける。

## 使用量表示

`ai-usage claude` は既定アカウントに続けて `claude-accounts/` 配下の全アカウントを名前順に出す。label は `utokyo current` / `utokyo weekly` のように名前を前置する。tmux sidebar・tuios の `tui usage`・rex の Metadata ポップアップはこの出力をそのまま表示する。

## 制約

- `.claude.json` は初回コピー後は独立する。既定アカウントで追加した MCP サーバーは自動では反映されない
- 起動時にアカウントが決まり、セッション途中では切り替わらない
- セッション中のリミット到達時の自動切替は行わない
- 未ログインのアカウントは使用量が `--` になる。不要なら `claude-accounts/<name>` を削除する
- `ai-usage` は token を refresh しないため、しばらく起動していないアカウントは access token の期限切れで `--` になる。起動時の選択でそのアカウントを選ぶか、`claude-as <name>` で一度起動すると戻る
