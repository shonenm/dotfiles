# pi Web Research Layer

> **由来:** **Upstream** SearXNG・Jina / **Configuration** research運用 / **Custom** web-tools拡張・cache・citation管理（[区分](../../provenance.md#区分)）

`web-tools.ts` が、検索・取得・cache・citationを1つのextensionとして提供する。

## プロトコル

```text
web_search
  → web_cache_lookup
  → web_fetch（未保存時のみ。取得時に自動保存）
  → web_citation_add
  → web_citation_list
```

検索結果のsnippetだけで回答せず、参照したsourceを取得してcitationへ記録する。`web_cache_write` は未保存の本文を手動登録するときに使う。`web_fetch` 成功後に同じ本文を再送すると、取得元の記録を上書きし、会話と要約の両方に引数が重複する。

## Toolとbackend

| Tool | Backend / 保存先 |
|---|---|
| `web_search` | SearXNG `http://localhost:8899` → Jina Search |
| `web_fetch` | Jina Reader → raw HTTP fetch |
| `web_cache_lookup` / `web_cache_write` | `~/.pi/research/sources/` |
| `web_citation_add` / `web_citation_list` | `~/.pi/research/citations.jsonl` |

利用統計は `~/.pi/research/stats.json`、auditは `~/.pi/research/audit.log.jsonl` に保存する。

## セキュリティ

- queryと書き込み内容から既知のsecret形式を検出して拒否
- fetch先のschemeをHTTP(S)に限定
- DNS解決後のloopback、private、link-local addressを拒否
- shellを介さずcurlへargument arrayを渡す

redirect後の最終接続先はcurl側の挙動に依存するため、private情報を含むURLを渡さない。

## SearXNG

```bash
cd ~/dotfiles/common/pi/services
docker compose -f docker-compose.searxng.yml up -d
curl -fsS 'http://localhost:8899/search?q=test&format=json' >/dev/null
```

停止:

```bash
docker compose -f docker-compose.searxng.yml down
```

検索結果はタイトル、URL、抜粋、エンジン、公開日だけをモデルに渡し、URLの分解結果や順位などの重複を省く（SearXNG）。

SearXNGが停止中・空・候補が残らない場合は、外部のJina Searchへ検索語を送る。日本語を含む場合は日本語検索を使う。`site:` はホスト名またはそのサブドメインで照合し、`site:github.com` 単独指定はGitHubエンジンに検索語だけを渡す。SearXNGの候補を件数制限前に検査し、タイトル・本文抜粋・URLに検索語が2つ以上（1語なら1つ）含まれるものを残す。Jinaの応答は別形式なので、取得時にも対象サイトと本文を確認する。Jina API keyは任意で、設定する場合は `JINA_API_KEY` を使う。

## Skills

共有skillの `deep-research`、`docs-research`、`github-research` がこのtoolchainを利用する。正本は `common/agent/.config/agent/skills/`。
