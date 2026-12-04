#!/bin/bash

# OmniWM は settings.luau の保存を検知して再読み込みする
CONFIG_FILE="$HOME/.config/omniwm/settings.luau"
DEFAULT_PADDING=25
CURRENT=$(sketchybar --query bar | jq -r ".hidden")

if [ "$CURRENT" = "off" ]; then
    # Hide bar
    sketchybar --bar hidden=on
    sed -i '' 's/^local BAR_GAP = [0-9]*/local BAR_GAP = 2/' "$CONFIG_FILE"
else
    # Show bar
    sketchybar --bar hidden=off
    sed -i '' "s/^local BAR_GAP = [0-9]*/local BAR_GAP = $DEFAULT_PADDING/" "$CONFIG_FILE"
fi
