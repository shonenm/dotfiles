-- rex-hostcolor の listener を dotfiles の popup を除いて動かす（launchd から rex do で起動）。
-- listener は ssh 中の pane の label を書き換えるが、popup は label で識別しているため、
-- 書き換わると同じ popup を再表示できない。block 一覧から popup を外すと listener は対象にしない。
local TAG = "dotfiles-popup/"
local call = rex.call
rex.call = function(method, args)
  local result, err = call(method, args)
  if method == "session.list_blocks" and result then
    local blocks = {}
    for _, block in ipairs(result.blocks or {}) do
      if (block.label or ""):sub(1, #TAG) ~= TAG then blocks[#blocks + 1] = block end
    end
    result.blocks = blocks
  end
  return result, err
end
dofile((os.getenv("XDG_DATA_HOME") or os.getenv("HOME") .. "/.local/share") .. "/rex/plugins/rex-hostcolor/listener.lua")
