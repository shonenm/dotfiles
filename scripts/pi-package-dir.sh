#!/usr/bin/env bash
# 公式 installer (pi.dev/install.sh) が入れた pi の package directory を表示する。
# 引数に package 名を渡すと、pi-coding-agent から Node の解決順で見えるその依存の directory を表示する。
set -euo pipefail

install_dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/install"
version=$(<"$install_dir/current-version")
modules="$install_dir/releases/$version/node_modules"
pi_package="$modules/@earendil-works/pi-coding-agent"

if [[ $# -eq 0 ]]; then
  candidates=("$pi_package")
else
  candidates=("$pi_package/node_modules/$1" "$modules/$1")
fi

for dir in "${candidates[@]}"; do
  if [[ -d "$dir" ]]; then
    printf '%s\n' "$dir"
    exit 0
  fi
done
printf 'pi-package-dir: not found: %s\n' "${candidates[*]}" >&2
exit 1
