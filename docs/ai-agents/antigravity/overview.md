# Antigravity CLI

> **由来:** **Upstream** Antigravity CLI (`agy`) / **Configuration** `config/Brewfile`・`config/tools.linux.bash`（[区分](../../provenance.md#区分)）

[Antigravity CLI](https://antigravity.google/product/antigravity-cli) はターミナル向けのコーディングエージェント。コマンドは `agy`。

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

ヘッドレスで Gemini API key を使う場合は、`~/.gemini/antigravity-cli/settings.json` に `"modelProvider": "gemini"` を書き、`GEMINI_API_KEY` を環境変数で渡す。key だけの設定ではサインインは切り替わらない。
