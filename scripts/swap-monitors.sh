#!/bin/bash
# 数字ワークスペースと英字ワークスペースを置くモニター (main / secondary) を入れ替える。
# OmniWM は settings.luau の保存を検知して再読み込みする。

CONFIG_FILE="$HOME/.config/omniwm/settings.luau"

if grep -q '^local NUMBERED_HOME = "secondary"' "$CONFIG_FILE"; then
    sed -i '' 's/^local NUMBERED_HOME = "secondary"/local NUMBERED_HOME = "main"/' "$CONFIG_FILE"
    echo "Swapped: numbered workspaces -> main"
else
    sed -i '' 's/^local NUMBERED_HOME = "main"/local NUMBERED_HOME = "secondary"/' "$CONFIG_FILE"
    echo "Swapped: numbered workspaces -> secondary"
fi
