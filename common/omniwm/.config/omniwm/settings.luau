--!strict
-- OmniWM の設定。キー割り当て・モード・アプリルールは init.luau に置く。
--
-- ワークスペースは数字 1-9 と英字 A-Z。OmniWM の ID は数字だけなので、
-- 英字は 10-35 に表示名を付ける (A=10 … Z=35)。init.luau と sketchybar は表示名で扱う。

-- 数字ワークスペースを置くモニター。scripts/swap-monitors.sh がこの行を書き換える。
local NUMBERED_HOME = "secondary"
-- 画面下端の余白。sketchybar の表示切り替えで plugins/toggle_bar.sh がこの行を書き換える。
local BAR_GAP = 25

type Home = { type: "main" } | { type: "secondary" }
local function home(numbered: boolean): Home
    if numbered == (NUMBERED_HOME == "secondary") then
        return { type = "secondary" }
    end
    return { type = "main" }
end

local workspaces = {}
for n = 1, 35 do
    table.insert(workspaces, {
        id = string.format("00000000-0000-4000-8000-%012d", n),
        name = tostring(n),
        displayName = if n > 9 then string.char(55 + n) else nil,
        layoutType = "default" :: "default",
        monitorAssignment = home(n <= 9),
    })
end

local settings: OmniWMSettings = {
    general = {
        defaultLayoutType = "dwindle",
        -- sketchybar と scripts が omniwmctl で問い合わせる
        ipcEnabled = true,
    },
    gaps = {
        size = 2,
        outer = { left = 2, right = 2, top = 2, bottom = BAR_GAP },
    },
    -- バーは sketchybar を使う
    workspaceBar = { enabled = false },
    -- 一覧を渡すと載せていないグローバル操作は未割り当てになる。
    -- キーはすべて init.luau で割り当てるので、既定の割り当てをここで外す。
    hotkeys = {
        { id = "switchWorkspace.0", binding = "Unassigned" },
    },
    workspaces = workspaces,
}
return settings
