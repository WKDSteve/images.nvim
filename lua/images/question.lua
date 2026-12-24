---@module 'images.question'
---@brief A yes/no question that keys typed before it cannot answer.
---@description
--- Finding out which images nobody links takes a moment. Keys typed in it are meant for something else, and the
--- next prompt would take them as its answer: `l<CR>` is "Yes" there.
---
--- So nothing is shown to somebody who went on elsewhere (`still_there`), the queue of keys is emptied right before
--- the question, and for a moment after it is shown it takes no letter of a button (`unprompted` of
--- `lib.nvim.ui.dialog`, half a second).

local M = {}

---How long one look at the queue lets the editor take in keys that are on their way, in milliseconds.
local LOOK_MS = 10

---Forget the keys that were typed and not used yet.
function M.drop_typed()
  for _ = 1, 50 do
    -- keys come in as messages of the user interface: only those are let in, nothing scheduled runs
    pcall(vim.wait, LOOK_MS, function()
      return false
    end, LOOK_MS, true)
    local dropped = false
    for _ = 1, 10000 do
      local ok, key = pcall(vim.fn.getchar, 0) -- raises for a typed <C-c>
      if ok and key == 0 then break end
      dropped = true
    end
    if not dropped then return end
  end
end

---@class Images.Place
---@field win integer
---@field buf integer
---@field cursor integer[]
---@field tick integer

---Where the user is, to be handed to `M.still_there` later.
---@return Images.Place
function M.place()
  local buf = vim.api.nvim_get_current_buf()
  return {
    win = vim.api.nvim_get_current_win(),
    buf = buf,
    cursor = vim.api.nvim_win_get_cursor(0),
    tick = vim.api.nvim_buf_get_changedtick(buf),
  }
end

---Whether the user still waits where they were: a prompt that opens now takes no key meant for something else.
---@param place Images.Place
---@param idle? boolean  also not when the cursor moved or the text changed
---@return boolean
function M.still_there(place, idle)
  local mode = vim.api.nvim_get_mode()
  if mode.mode ~= "n" or mode.blocking or vim.fn.getcmdwintype() ~= "" then return false end
  local now = M.place()
  if now.win ~= place.win or now.buf ~= place.buf then return false end
  return not idle or (now.tick == place.tick and vim.deep_equal(now.cursor, place.cursor))
end

---Ask, with "No" as the default. Nothing typed before the question is shown answers it.
---@param question string
---@param yes_label string  "move to the trash": the button reads "Yes, move to the trash"
---@param cb fun(yes: boolean) called later, once
function M.ask(question, yes_label, cb)
  M.drop_typed()
  require("lib.nvim.ui.dialog").yesno(question, yes_label, cb, { kind = "danger", unprompted = true })
end

return M
