--!strict
-- キー割り当て・モード・アプリルール・sketchybar への通知。
local wm = omniwm

local SKETCHYBAR = "/opt/homebrew/bin/sketchybar"

-- ワークスペースの表示名 (1-9, A-Z) を OmniWM の ID に直す (settings.luau と同じ対応: A=10 … Z=35)
local function ws(name: string): string
    if name >= "A" and name <= "Z" then
        return tostring(string.byte(name) - 55)
    end
    return name
end

-- OmniWM はプログラムを shell を介さず起動する。~ の展開と Homebrew の PATH のために bash を通す。
local function sh(command: string): ConfigAction
    return wm.act.launch({ "/bin/bash", "-c", "PATH=/opt/homebrew/bin:$PATH; " .. command })
end

----- フォーカス・移動・サイズ -----
for key, direction in { H = "left", J = "down", K = "up", L = "right" } :: { [string]: "left" | "down" | "up" | "right" } do
    wm.keymap.set("Option+" .. key, wm.cmd.focus(direction))
    wm.keymap.set("Option+Shift+" .. key, wm.cmd.move(direction))
end
wm.keymap.set("Option+Minus", wm.cmd.resizeFocused("shrink"))
wm.keymap.set("Option+Equal", wm.cmd.resizeFocused("grow"))
wm.keymap.set("Option+Slash", wm.cmd.toggleSplit())
wm.keymap.set("Option+Shift+F", wm.cmd.toggleFullscreen())

----- ワークスペース -----
for _, name in { "1", "2", "3", "4", "5", "6", "7", "8", "9", "B", "C", "F", "G", "P", "R", "T", "U", "Z" } do
    wm.keymap.set("Option+" .. name, wm.cmd.switchWorkspace("anywhere", ws(name)))
end
for _, name in { "1", "2", "3", "4", "5", "6", "7", "8", "A", "B", "C", "G", "R", "T", "U", "Z" } do
    wm.keymap.set("Option+Shift+" .. name, wm.cmd.moveToWorkspace(ws(name)))
end
wm.keymap.set("Option+Tab", wm.cmd.switchWorkspace("back-and-forth"))

-- ウィンドウのあるワークスペースを全モニターまたいで巡回する (端で折り返す)
local function cycle(step: number): ConfigFunction
    return function(ctx: ConfigContext)
        local rows = ctx.workspaces
        if not rows or not ctx.workspace then
            return
        end
        local numbers: { number } = {}
        local current = tonumber(ctx.workspace)
        for _, row in rows do
            local number = tonumber(row.name)
            local counts = row.windowCounts
            if number and (number == current or (counts and counts.total > 0)) then
                table.insert(numbers, number)
            end
        end
        table.sort(numbers)
        local index = table.find(numbers, current)
        if not index or #numbers < 2 then
            return
        end
        wm.dispatch("workspace", "focus-name", numbers[(index - 1 + step) % #numbers + 1])
    end
end
wm.keymap.set("Control+Option+Left Arrow", cycle(-1), { reads = { "workspaces", "details" } })
wm.keymap.set("Control+Option+Right Arrow", cycle(1), { reads = { "workspaces", "details" } })

-- 表示中のワークスペースを隣のモニターへ送る
-- ponytail: 左右に並んだモニターだけを想定。上下配置を使うなら方向の決め方を変える
wm.keymap.set("Option+Shift+Tab", function(ctx: ConfigContext)
    local rows, monitors = ctx.workspaces, ctx.monitors
    if not rows or not monitors or not ctx.workspace or #monitors < 2 then
        return
    end
    for _, row in rows do
        if row.name == ctx.workspace then
            local last = monitors[#monitors]
            local onLast = row.monitor == last.id or row.monitor == last.name
            wm.dispatch("workspace", "move-to-monitor", ctx.workspace, if onLast then "left" else "right", { force = true })
            return
        end
    end
end, { reads = { "workspaces", "monitors" } })

----- スクリプト -----
wm.keymap.set("Option+Shift+Slash", sh("~/.config/sketchybar/plugins/show_layout.sh"))
wm.keymap.set("Option+Shift+S", sh("~/.config/sketchybar/plugins/toggle_bar.sh"))
wm.keymap.set("Option+M", sh("~/dotfiles/scripts/swap-monitors.sh"))

----- service モード (Escape で抜ける) -----
wm.keymap.set("Option+Shift+Semicolon", wm.keymap.mode("service"))

-- 操作を 1 つ実行して main に戻る
local function once(action: ConfigAction): ConfigFunction
    return function()
        wm.dispatch(action)
        wm.dispatch(wm.cmd.exitKeyboardMode())
    end
end
wm.keymap.set("R", once(wm.cmd.balanceSizes()), { mode = "service" })
wm.keymap.set("F", once(wm.cmd.toggleFocusedWindowFloating()), { mode = "service" })
wm.keymap.set("C", once(sh('rm -f "${DOTFILES_SHARED_DIR:-$HOME/.cache}"/claude/status/*.json && sketchybar --trigger claude_status_change')), { mode = "service" })
-- フォーカス中以外のウィンドウを閉じる
wm.keymap.set("Delete", function(ctx: ConfigContext)
    for _, window in ctx.workspaceWindows or {} do
        if window.id ~= ctx.windowId then
            wm.dispatch("window", "close", window.id)
        end
    end
    wm.dispatch(wm.cmd.exitKeyboardMode())
end, { mode = "service", reads = { "workspaceWindows" } })

----- timer モード (Escape で抜ける) -----
wm.keymap.set("Option+Shift+P", wm.keymap.mode("timer"))
for key, minutes in { ["1"] = 1, ["2"] = 5, ["3"] = 15, ["4"] = 30, ["5"] = 60 } do
    wm.keymap.set(key, sh("~/dotfiles/scripts/sleep-timer.sh set " .. minutes), { mode = "timer" })
end
for key, arguments in { W = "set 25", B = "set 5", L = "set 60", S = "toggle", R = "reset" } do
    wm.keymap.set(key, sh("~/.local/bin/pomodoro " .. arguments), { mode = "timer" })
end

----- sketchybar への通知 -----
wm.on("workspace.active", function()
    wm.launch({ SKETCHYBAR, "--trigger", "wm_workspace_change" })
end)
wm.on("keybinds.submap", function(event: ConfigSubmapEvent)
    local mode = if event.name == "normal" then "main" else event.name
    wm.launch({ SKETCHYBAR, "--trigger", "wm_mode_change", "MODE=" .. mode })
end)

----- アプリの振り分け -----
local function assign(workspace: string, bundleId: string, titleRegex: string?)
    wm.rule({
        bundleId = bundleId,
        titleRegex = titleRegex,
        assignToWorkspace = ws(workspace),
        assignToWorkspaceForAllWindows = true,
    })
end
assign("F", "com.apple.finder")
assign("C", "com.cron.electron")
assign("T", "com.todoist.mac.Todoist")
assign("Z", "us.zoom.xos")
assign("U", "com.unity3d.unityhub")
assign("G", "com.mitchellh.ghostty")
assign("P", "com.1password.1password")
assign("R", "com.superlogical.rex")
-- VS Code はプロジェクトごと。同順位のルールは先に書いた方が勝つので、具体的な名前を先に置く
assign("2", "com.microsoft.VSCode", "myproject-dev-review")
assign("3", "com.microsoft.VSCode", "myproject-deploy")
assign("4", "com.microsoft.VSCode", "fluid-sbi")
assign("1", "com.microsoft.VSCode", "myproject-dev")
