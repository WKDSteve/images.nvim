-- TESTS/sheets_old_neovim_spec.lua -- the sheets on a Neovim without nvim_ui_send (0.11).
--
-- Runs the cases of sheets_spec.lua with a recording `sheet.check` in an editor whose nvim_ui_send is gone. A sheet
-- that needs it must end as `n/a` before `sheet.check`: there a skipped sheet with a `feature` is a failure under CI.

---@param H table harness from TESTS/harness.lua
return function(H)
  local ok_sheet, sheet = pcall(require, "testing.sheet")
  if not ok_sheet then
    print("n/a  testing.nvim is not on the runtimepath (testing.sheet)")
    return
  end
  local spec = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/sheets_spec.lua"

  local real = { check = sheet.check, ui_send = vim.api.nvim_ui_send }
  local cases, checked, printed = {}, {}, {}

  ---Every case of the spec, with `ui_send` as this editor's nvim_ui_send.
  ---@param ui_send function|nil
  local function run(ui_send)
    cases, checked, printed = {}, {}, {}
    local env = setmetatable({
      describe = function(_, body)
        body()
      end,
      it = function(name, body)
        cases[name] = body
      end,
      print = function(text)
        printed[#printed + 1] = text
      end,
    }, { __index = _G })
    vim.api.nvim_ui_send = ui_send
    sheet.check = function(s)
      checked[s.id] = true
    end
    local ok, err = pcall(function()
      setfenv(assert(loadfile(spec)), env)()
      for _, body in pairs(cases) do
        body()
      end
    end)
    vim.api.nvim_ui_send, sheet.check = real.ui_send, real.check
    H.ok(ok, "the cases run: " .. tostring(err))
  end

  run(nil)
  H.ok(not checked["images.browse"], "a feature sheet that draws is not checked without nvim_ui_send")
  H.ok(vim.tbl_contains(printed, "n/a  Neovim 0.11 draws no pictures (nvim_ui_send came with 0.12)"), "it says why")
  H.ok(next(checked) ~= nil, "the sheets that draw nothing are checked all the same")
  local skipped = #printed

  run(function() end)
  H.ok(checked["images.browse"], "with nvim_ui_send it is checked")
  H.eq(#printed, 0, "and nothing is n/a")
  H.ok(skipped > 0 and skipped < vim.tbl_count(cases), "some sheets, not all")
end
