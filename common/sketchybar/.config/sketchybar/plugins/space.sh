#!/bin/bash

# shellcheck source=/dev/null
source "$CONFIG_DIR/plugins/colors.sh"
# shellcheck source=/dev/null
source "$CONFIG_DIR/plugins/wm.sh"

# 表示中のワークスペースを強調する（フォーカスの有無に関係なく）
if wm_workspaces | awk -F '\t' -v ws="$1" '$1 == ws && $3 == "visible" { found = 1 } END { exit !found }'; then
    sketchybar --set "$NAME" \
        background.color="$(get_mode_color)" \
        background.drawing=on
else
    sketchybar --set "$NAME" \
        background.color=0x00000000 \
        background.drawing=off
fi
