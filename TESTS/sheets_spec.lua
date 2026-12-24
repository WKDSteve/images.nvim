-- TESTS/sheets_spec.lua — the live checks of TESTS/sheets/*.sheet.lua (testing.sheet), run by the
-- RPC klicker in a child editor. Busted style on purpose: each sheet is its own case named
-- `sheet:<id>`, the name `testing sheets report` finds the result by.
-- @cache-inputs TESTS/sheets/ TESTS/__snapshots__/
---@diagnostic disable: undefined-global
-- luacheck: read globals describe it

local sheet = require("testing.sheet")
local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(this))

---Why this Neovim cannot run the sheet at all: it needs nvim_ui_send, which 0.11 does not have. Asked here and not
---left to the sheet: under CI `sheet.check` fails a skipped sheet that belongs to a feature. The other requirements
---(a program, a plugin) stay with the sheet, so that a CI without them is still red.
---@param s Testing.Sheet
---@return string|nil reason
local function too_old(s)
  if vim.api.nvim_ui_send then return nil end
  for _, need in ipairs(s.requires or {}) do
    if need.lua:find("nvim_ui_send", 1, true) then return need.reason end
  end
end

describe("test sheets", function()
  -- A pty sheet drives a terminal buffer of this editor: its cursor moves make the runtime's matchparen register a
  -- SafeState autocmd in its own group, which the state guard counts as a leak. The editor of the run needs no
  -- bracket highlighting.
  pcall(vim.cmd, "silent! NoMatchParen")
  for _, path in ipairs(sheet.files(root .. "/TESTS/sheets")) do
    local s, err = sheet.load(path)
    it(s and sheet.spec_name(s) or path, function()
      assert(s, err)
      local reason = too_old(s)
      if reason then
        print("n/a  " .. reason)
        return
      end
      sheet.check(s, { root = root })
    end)
  end
end)
