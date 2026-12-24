---@module 'images.question'
---@brief A yes/no question that keys typed before it cannot answer.
---@description
--- Finding out which images nobody links takes a moment, in which the editor does not react. Whoever goes on
--- typing fills the queue of keys, and the next prompt would take them as its answer: `l<CR>` is "Yes" there.
---
--- So the queue is emptied right before the question, and for a moment after it is shown it does not take the
--- letter of a button (`unprompted` of `lib.nvim.ui.dialog`, half a second).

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

---Ask, with "No" as the default. Nothing typed before the question is shown answers it.
---@param question string
---@param yes_label string  "move to the trash": the button reads "Yes, move to the trash"
---@param cb fun(yes: boolean) called later, once
function M.ask(question, yes_label, cb)
  M.drop_typed()
  require("lib.nvim.ui.dialog").yesno(question, yes_label, cb, { kind = "danger", unprompted = true })
end

return M
