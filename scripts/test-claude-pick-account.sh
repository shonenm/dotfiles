#!/usr/bin/env zsh
# _claude_pick_account の候補選択を、ai-usage / fzf を stub にして確かめる。
root="${0:A:h:h}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state/claude-accounts/a" "$tmp/state/claude-accounts/b"
print -r -- '#!/bin/sh
cat "$USAGE_FILE"' >"$tmp/bin/ai-usage"
# 先頭行を選び、呼ばれたことを記録する
print -r -- '#!/bin/sh
touch "$FZF_CALLED"; head -1' >"$tmp/bin/fzf"
chmod +x "$tmp/bin/ai-usage" "$tmp/bin/fzf"
export PATH="$tmp/bin:$PATH" XDG_STATE_HOME="$tmp/state" USAGE_FILE="$tmp/usage" FZF_CALLED="$tmp/fzf-called"
source "$root/common/zsh/.zshrc.functions"

s=$'\x1f'
ok()   { print -r -- "i${s}$1 current${s}_${s}10%${s}1h"; print -r -- "i${s}$1 weekly${s}_${s}20%${s}1d"; }
full() { print -r -- "i${s}$1 current${s}_${s}0%${s}";    print -r -- "i${s}$1 weekly${s}_${s}100%${s}1d"; }
na()   { print -r -- "i${s}--"; }

check() { # <説明> <期待する出力> <fzf が呼ばれるか 0/1>
  rm -f "$FZF_CALLED"
  local got; got="$(_claude_pick_account 2>/dev/null)"
  local called=0; [[ -e $FZF_CALLED ]] && called=1
  [[ $got == "$2" && $called == "$3" ]] || { print -u2 "FAIL: $1 (got='$got' fzf=$called)"; exit 1; }
  print "ok: $1"
}

{ na; ok a; full b; } >"$USAGE_FILE"
check "取得失敗の既定は候補に残り、選択を出す" default 1
{ full default; ok a; full b; } >"$USAGE_FILE"
check "候補が 1 つだけなら選択を出さない" a 0
{ full default; full a; full b; } >"$USAGE_FILE"
check "全アカウント 100% は既定で起動 (出力なし)" "" 0
