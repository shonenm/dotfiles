# Dotfiles 同期戦略

> **由来:** **Upstream** Git・GNU Stow・Docker / **Configuration** 同期・mount方針 / **Custom** install・rcon連携（[区分](../provenance.md#区分)）

Mac (source of truth) → myhost (Linux source of truth) → 各 docker container (bind mount で参照) の 3 層構成で、編集箇所を 1 つに保ちつつ全環境へ反映する仕組み。

## 全体像

```
Mac (編集)
  │
  └─ dotsync ──> github
                   │
                   └─ ssh myhost git pull ──> myhost:~/dotfiles
                                                   │
                                                   ├─ post-merge hook → tmux 全 server reload (myhost 側)
                                                   │
                                                   └─ bind mount (ro) ──> 各 docker container
```

`git pull` が走るのは **Mac (任意)** と **myhost (`dotsync` 経由で自動)** の 2 箇所のみ。container は git clone を持たず、myhost の clone を bind mount で参照するので pull 不要。

## 構成要素

### 1. Mac で `dotsync`

`common/zsh/.zshrc.common` で定義:

```zsh
dotsync           # git push + myhost で git pull --ff-only
dotsync --no-pull # push のみ (myhost 接続不可時)
```

pull 先の SSH alias は git 管理外の `~/.config/dotsync/host` に 1 行で書く。未設定なら pull をスキップする。

```bash
echo myhost > ~/.config/dotsync/host
```

push が失敗すれば myhost pull もスキップされる。myhost 側で `--ff-only` を強制しているので、myhost 側で先に変更があれば fail し、明示的な merge を促す。

### 2. myhost `post-merge` git hook

`scripts/git-hooks/post-merge` を `.git/hooks/post-merge` に symlink (`install.sh` の `setup_git_hooks` step が実行)。

`git pull` 完了後に `$TMUX_TMPDIR`（dotfiles では `~/.cache` もしくは `/run/user/UID`）配下の全 socket に対して `tmux source-file ~/.config/tmux/tmux.conf` を broadcast。`prefix+r` を手で叩く必要がなくなる。

> 注: `default-terminal` 等 server-startup-only な option は live reload では適用されない。99% の編集は live で OK だが、稀にズレた時だけ手動で `tmux kill-server` 検討。

### 3. Container は myhost dotfiles を bind mount

各 container の `compose.yml` に追記:

```yaml
volumes:
  - ${HOME}/dotfiles:/home/devuser/dotfiles:ro
```

container 内では:

- git clone は **行わない** (bind mount で参照するだけ)
- 初回 build 時 (Dockerfile / setup script) に `~/dotfiles/install.sh --no-sudo` を 1 回実行
  - stow で `~/.config/...` 等の symlink 作成
  - `pixi-packages.txt` 等で user-scope tool 導入
- 以降、myhost 側で dotfiles が更新されれば mount 経由で即時反映 (symlink の指す先が更新されるだけ)
- 設定反映: tmux は host 側 server なので myhost post-merge hook で reload 済み。zsh は `.zshrc.functions` の関数だけ次の prompt で自動反映され、それ以外は `exec zsh` or 新規 shell で。

#### compose.yml 設定例

`myproject-dev`, `fluid-sbi-dev`, `geniac-patent-pipeline` 等の compose.yml `services.<name>.volumes` に追加:

```yaml
volumes:
  - ${HOME}/dotfiles:/home/${USERNAME:-devuser}/dotfiles:ro
```

`ro` (read-only) は意図的: container 内から dotfiles を編集すると myhost 側と矛盾するので、編集は host (Mac → myhost) 経由に限定する。

#### Dockerfile 修正例

```dockerfile
# 旧: container 内で git clone + install
# RUN git clone https://github.com/shonenm/dotfiles ~/dotfiles \
#  && ~/dotfiles/install.sh --no-sudo

# 新: bind mount された dotfiles を使って install のみ実行
# (volume mount は build 時には存在しないので、ENTRYPOINT で初回判定 or
#  compose の post-create hook 等で 1 回だけ実行する)
```

簡易には container 起動後に手動で `docker exec -it <name> ~/dotfiles/install.sh --no-sudo --skip-prompt` を初回だけ叩く運用で良い。

## install.sh / install ワークフロー

各環境で 1 度だけ実行:

| 環境 | コマンド | 何をする |
|------|---------|---------|
| Mac | `./install.sh` | brew + stow + tmux plugins + git hooks |
| myhost | `./install.sh --no-sudo` | pixi + source-built tmux + stow + git hooks |
| container | `./install.sh --no-sudo --skip-prompt` | 同上 (mount された dotfiles に対して実行) |

dotfiles の中身 (config) を変えただけなら **再 install 不要**。新規 package を `tools.linux.bash` / `pixi-packages.txt` に追加した時だけ再実行。

## 何が共有でき、何ができないか

| 種類 | 共有手段 | 自動性 |
|------|---------|--------|
| ソースファイル (`tmux.conf`, `.zshrc.common` 等) | git + bind mount | 編集 → `dotsync` で全環境反映 |
| symlink (`~/.config/tmux/tmux.conf` 等) | 各環境で `stow` | 初回 install.sh で 1 回作る |
| system パッケージ (zsh, tmux, gh 等) | apt / pixi / source build | 環境ごと 1 回 install.sh |
| tmux 設定の live reload | post-merge hook | myhost で自動、Mac は手動 `prefix+r` |
| zsh 関数 (`.zshrc.functions`) の live reload | precmd で mtime を検知して再読み込み | 自動 (次の prompt) |
| それ以外の zsh 設定の live reload | (手動 `exec zsh`) | 自動化しない (副作用大) |

## トラブルシュート

### `dotsync` で myhost pull が fail

```
dotsync: myhost pull failed (push succeeded)
```

myhost 側で先に local 変更があるか、conflict あり。手動で:

```bash
ssh myhost 'cd ~/dotfiles && git status'
```

### post-merge hook が反応しない

- `~/dotfiles/.git/hooks/post-merge` が symlink になっているか確認
- なければ `~/dotfiles/install.sh` を再実行 (`setup_git_hooks` が走る)
- hook が実行されても tmux server がなければ何も起きない (no-op exit)

### container で dotfiles 編集したい

bind mount を `:ro` から外せば書ける。ただし source of truth が分裂するので非推奨。基本は Mac で編集 → `dotsync` で全環境同期。

## 関連ドキュメント

- [インストールガイド](../install/index.md) — 通常install
- [No-Sudo Install Mode](../install/install-no-sudo.md) — Linux no-sudo install
- [rconセットアップ](./rcon-setup.md) — リモート接続設定
