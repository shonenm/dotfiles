#!/bin/bash
# OmniWM への問い合わせ。ワークスペースは表示名 (1-9, A-Z) で扱う。

# OmniWM の再起動・再接続時に CLI が無期限待機するのを防ぐ。
# 表示更新は次の SketchyBar イベントで再試行される。
OMNIWMCTL_BIN=$(command -v omniwmctl)
_wm_query() {
    /usr/bin/perl -e 'alarm shift; exec @ARGV' 2 "$OMNIWMCTL_BIN" query "$@" 2>/dev/null
}

# ウィンドウのあるワークスペースを 1 行ずつ「表示名 TAB ディスプレイ名 TAB visible|hidden」で返す
wm_workspaces() {
    _wm_query workspaces | jq -r '.result.payload.workspaces[]
        | select(.counts.total > 0)
        | [.displayName, .display.name, (if .isVisible then "visible" else "hidden" end)]
        | @tsv'
}

# 接続中のディスプレイ名を 1 行ずつ返す (メインが先頭)
wm_displays() {
    _wm_query displays | jq -r '.result.payload.displays | sort_by(.isMain | not) | .[].name'
}

wm_focused_workspace() {
    _wm_query active-workspace | jq -r '.result.payload.workspace.displayName // empty'
}

wm_focused_app() {
    _wm_query focused-window | jq -r '.result.payload.window.app.name // empty'
}

# 使用法: wm_workspace_apps <ワークスペース>
wm_workspace_apps() {
    _wm_query windows --workspace "$1" | jq -r '.result.payload.windows[].app.name // empty'
}
