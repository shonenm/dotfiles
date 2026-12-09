# Agent共有設定レイヤー

> **由来:** **Upstream** Agent Skills仕様 / **Plugin** package提供skill / **Configuration** 共有設定・symlink / **Custom** dotfiles固有skills・knowledge（[区分](../../provenance.md#区分)）

標準形式で共有できるskillと、横断原則を `~/.config/agent/` に置く。MCP設定はruntime間で要件が異なるため、Claude Codeとは分離する。

## 構成

```text
~/.config/agent/
├── skills/<name>/SKILL.md   Agent Skills Standard
├── knowledge/*.md           人が参照する横断原則
└── mcp.json                 pi / Command Code用MCP設定
```

リポジトリ上の正本は `common/agent/.config/agent/`。GNU Stowで同じパスへリンクする。

## 読み込み先

| 対象 | 読み込み方法 |
|---|---|
| pi | `settings.json` の `skills` に `~/.config/agent/skills` を指定 |
| Command Code | shared skill pathを探索し、MCPはinstall時に `cmd mcp add-json` で登録 |
| Claude Code | Claude固有skillは `~/.claude/skills`。MCPはClaude専用設定から登録 |
| Codex | `install.sh` が共有skillを `~/.codex/skills/` へlink。runtime固有設定は `templates/codex-config.toml` |
| Cursor | `install.sh` が共有skillを `~/.cursor/skills/` へlink。MCPは `~/.cursor/mcp.json` を共有mcp.jsonから生成。d-* は Claude互換読み込み |
| Antigravity (`agy`) | `common/agy/.gemini/config/skills.json` で `~/.config/agent/skills` をネイティブ参照。MCPは `~/.gemini/config/mcp_config.json` を共有mcp.jsonから生成 |

## 責任分離

### Skills

共有skillの正本は `common/agent/.config/agent/skills/<name>/SKILL.md`。pi固有skillとの重複コピーは置かない。PiとCodexの双方で利用するskillはruntime固有toolを分岐して記載する。常時適用するscope・simplicity原則はskillではなく、各runtimeのsystem-level instructionsを正本とする。

### MCP

- pi / Command Code: `common/agent/.config/agent/mcp.json`。piは `~/.pi/agent/mcp.json` から同じ正本へlinkし、標準MCPが読み込む
- Claude Code: `common/claude/.config/claude/mcp.json`
- Cursor: 共有mcp.json → `~/.cursor/mcp.json`（`install.sh` が生成。ユーザー追加serverは残す）
- Antigravity (`agy`): 共有mcp.json → `~/.gemini/config/mcp_config.json`（`install.sh` がstdio/Streamable HTTPのみ変換生成。ユーザー追加serverは残す）

server集合とpermission機構が異なるため、「全runtimeで1ファイル」とはしない。詳細は[MCPレイヤー](mcp-layer.md)を参照。

### Knowledge

`knowledge/` はcommunication、security、web researchの横断原則を記録する参照資料であり、自動注入されない。runtimeの挙動を変える場合は、piの `APPEND_SYSTEM.md` やClaudeのrulesなど実際の読み込み先を更新する。

## 新しい共有skill

1. `common/agent/.config/agent/skills/<name>/SKILL.md` を作る
2. frontmatterに `name` と `description` を記載する
3. runtime固有tool名を使う場合は、そのruntimeに限定するか利用可能性を明記する
4. pi再起動または `/reload` 後に発見されることを確認する

Pi から Cursor モデルを使う場合、skill を自動カタログに載せない。`/name` または `/skill:name` でそのターンに展開する。プロジェクト skill に `disable-model-invocation` を付ける必要はない。

プロジェクト全体の開発原則は[`CLAUDE.md`](../../../CLAUDE.md)、pi固有の運用は[pi概要](overview.md)を参照。
