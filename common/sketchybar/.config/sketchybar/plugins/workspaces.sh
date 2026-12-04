#!/bin/bash

# shellcheck source=/dev/null
source "$CONFIG_DIR/plugins/colors.sh"
# shellcheck source=/dev/null
source "$CONFIG_DIR/plugins/wm.sh"

# ディスプレイ名 → sketchybarディスプレイ番号の変換
# macOSの内蔵ディスプレイは通常display=1、外部はdisplay=2
get_sketchybar_display() {
    local display_name=$1

    # シングルモニターの場合は常に1を返す
    if [ "$MONITOR_COUNT" -le 1 ]; then
        echo "1"
        return
    fi

    # Built-in Retina Display → sketchybar display=1
    # 外部モニター → sketchybar display=2
    if [[ "$display_name" == *"Built-in"* ]] || [[ "$display_name" == *"Retina"* ]]; then
        echo "1"
    else
        echo "2"
    fi
}

# モニターラベルを取得（メイン/サブ1/サブ2...）
get_monitor_label() {
    local monitor=$1
    if [ "$monitor" -eq 1 ]; then
        echo "メイン"
    else
        local sub_index=$((monitor - 1))
        echo "サブ${sub_index}"
    fi
}

# 使用法: workspaces_on <ディスプレイ名> [visible]
workspaces_on() {
    echo "$ROWS" | awk -F '\t' -v display="$1" -v state="$2" '$2 == display && (state == "" || $3 == state) { print $1 }'
}

# Get current mode color
HIGHLIGHT_COLOR=$(get_mode_color)

# ディスプレイ（メインが先頭）とウィンドウのあるワークスペース
DISPLAYS=$(wm_displays)
MONITOR_COUNT=$(echo "$DISPLAYS" | grep -c .)
[ "$MONITOR_COUNT" -eq 0 ] && MONITOR_COUNT=1
ROWS=$(wm_workspaces | sort)

# State file to track existing workspace items
STATE_FILE="${XDG_RUNTIME_DIR:-${TMPDIR:-$HOME/.cache}}/sketchybar/workspaces_state"
mkdir -p "$(dirname "$STATE_FILE")"
# Include monitor count in state to detect display changes
CURRENT_STATE="$MONITOR_COUNT:$(echo "$ROWS" | cut -f 1,2 | tr '\n\t' '|:')"
PREV_STATE=""
[ -f "$STATE_FILE" ] && PREV_STATE=$(cat "$STATE_FILE")

# Rebuild if workspace list or monitor count changed
if [ "$CURRENT_STATE" != "$PREV_STATE" ]; then
    echo "$CURRENT_STATE" > "$STATE_FILE"

    # Remove old workspace items, brackets, and monitor labels
    sketchybar --remove '/space\..*/' 2>/dev/null
    sketchybar --remove '/workspaces.*/' 2>/dev/null
    sketchybar --remove '/monitor_label_.*/' 2>/dev/null

    # Create workspace items per monitor
    monitor=0
    while IFS= read -r display_name; do
        monitor=$((monitor + 1))
        MONITOR_WS=$(workspaces_on "$display_name")
        [ -z "$MONITOR_WS" ] && continue

        SKETCHYBAR_DISPLAY=$(get_sketchybar_display "$display_name")

        SPACE_ITEMS=()

        # モニターラベル（マルチモニター時のみ）
        if [ "$MONITOR_COUNT" -gt 1 ]; then
            MONITOR_LABEL=$(get_monitor_label "$monitor")
            sketchybar --add item "monitor_label_$monitor" left \
                --set "monitor_label_$monitor" \
                display="$SKETCHYBAR_DISPLAY" \
                icon.drawing=off \
                label="$MONITOR_LABEL" \
                label.font="Hack Nerd Font:Bold:10.0" \
                label.color=0x88ffffff \
                label.padding_left=8 \
                label.padding_right=6 \
                background.drawing=off
            SPACE_ITEMS+=("monitor_label_$monitor")
        fi

        for sid in $MONITOR_WS; do
            SPACE_ITEMS+=("space.$sid")

            # ワークスペースアイテム（モニター指定付き）
            sketchybar --add item "space.$sid" left \
                --subscribe "space.$sid" wm_workspace_change \
                --set "space.$sid" \
                display="$SKETCHYBAR_DISPLAY" \
                icon.drawing=off \
                label="$sid" \
                label.font="Hack Nerd Font:Bold:12.0" \
                label.color=0xffffffff \
                label.padding_left=10 \
                label.padding_right=10 \
                background.color=0x00000000 \
                background.corner_radius=5 \
                background.height=24 \
                background.drawing=off \
                click_script="omniwmctl workspace focus-name $sid" \
                script="$CONFIG_DIR/plugins/space.sh $sid"

            # バッジアイテム（モニター指定付き）
            sketchybar --add item "space.${sid}_badge" left \
                --set "space.${sid}_badge" \
                display="$SKETCHYBAR_DISPLAY" \
                drawing=on \
                icon.drawing=off \
                label="" \
                label.drawing=off \
                label.font="Hack Nerd Font:Bold:9.0" \
                label.color=0xffffffff \
                label.width=14 \
                label.align=center \
                label.y_offset=1 \
                background.color=0xffff6600 \
                background.corner_radius=7 \
                background.height=14 \
                background.drawing=off \
                width=14 \
                y_offset=6 \
                padding_left=-5 \
                padding_right=0
        done

        # Create bracket for unified background (per monitor)
        if [ ${#SPACE_ITEMS[@]} -gt 0 ]; then
            sketchybar --add bracket "workspaces_$monitor" "${SPACE_ITEMS[@]}" \
                       --set "workspaces_$monitor" \
                       display="$SKETCHYBAR_DISPLAY" \
                       background.color=0xff1e1f29 \
                       background.corner_radius=5 \
                       background.height=24 \
                       background.border_color="$HIGHLIGHT_COLOR" \
                       background.border_width=2 \
                       background.drawing=on
        fi
    done <<< "$DISPLAYS"
fi

# Update highlight for visible workspaces on each monitor (not just focused)
monitor=0
while IFS= read -r display_name; do
    monitor=$((monitor + 1))
    # Update bracket border color
    sketchybar --set "workspaces_$monitor" background.border_color="$HIGHLIGHT_COLOR" 2>/dev/null

    # 各モニターの表示中ワークスペースを取得（フォーカスの有無に関係なく）
    VISIBLE_WS=$(workspaces_on "$display_name" visible)

    for sid in $(workspaces_on "$display_name"); do
        if [ "$sid" = "$VISIBLE_WS" ]; then
            sketchybar --set "space.$sid" \
                background.color="$HIGHLIGHT_COLOR" \
                background.drawing=on
        else
            sketchybar --set "space.$sid" \
                background.color=0x00000000 \
                background.drawing=off
        fi
    done
done <<< "$DISPLAYS"
