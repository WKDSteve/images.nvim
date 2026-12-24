---@diagnostic disable: duplicate-set-field
-- TESTS/tmux_origin_spec.lua -- the offset of the tmux pane on the outer terminal (images.tmux_origin): how tmux's
-- answer is read, and when tmux is asked. tmux is a stand-in here; the real one is the test sheet
-- images.osc1337-tmux-position.

---@param H table harness from TESTS/harness.lua
return function(H)
  local origin = require("images.tmux_origin")
  local function same(actual, expected, msg)
    H.eq(vim.inspect(actual), vim.inspect(expected), msg)
  end

  -- ── The answer ────────────────────────────────────────────────────────────
  local function at(text)
    local o = origin.parse(text)
    return o and { o.row, o.col } or nil
  end
  same(at("0,0,bottom,on,,\n"), { 0, 0 }, "one pane, the status line below")
  same(at("0,31,bottom,on,,"), { 0, 31 }, "the right half")
  same(at("11,0,bottom,2,,"), { 11, 0 }, "the lower half; status lines below do not count")
  same(at("0,0,top,on,,"), { 1, 0 }, "the status line above")
  same(at("11,31,top,3,,"), { 14, 31 }, "three of them")
  same(at("11,0,top,off,,"), { 11, 0 }, "none, although its place is above")
  same(at("11,31,bottom,on,5,20"), { 6, 11 }, "a window larger than the client shows from its offset on")
  same(at(""), nil, "no answer")
  same(at("can't find pane"), nil, "no such answer")
  H.eq(origin.argv({ TMUX_PANE = "%3" })[5], "%3", "asked for this pane, not for the active one")

  -- ── When tmux is asked ────────────────────────────────────────────────────
  local asked, waited, answer, pending = 0, 0, "0,31,bottom,on,,", nil
  local real_system, real_now = vim.system, vim.uv.now
  local clock = 1000000
  vim.uv.now = function()
    return clock
  end
  vim.system = function(_, _, on_exit)
    asked = asked + 1
    if on_exit then
      pending = on_exit
      return {}
    end
    return {
      wait = function()
        waited = waited + 1
        return { code = answer and 0 or 1, stdout = answer or "" }
      end,
    }
  end
  local function answered()
    local on_exit = pending
    pending = nil
    on_exit({ code = 0, stdout = answer })
    vim.wait(20)
  end
  local ok, err = pcall(function()
    origin.reset()
    for _ = 1, 5 do
      H.eq(origin.get().col, 31, "the offset")
    end
    same({ asked, waited }, { 1, 1 }, "asked once for five draws")

    for i, event in ipairs({ "VimResized", "FocusGained" }) do
      answer = ("0,%d,bottom,on,,"):format(i)
      vim.api.nvim_exec_autocmds(event, {})
      same({ origin.get().col, asked }, { i, 1 + i }, event .. ": asked again")
    end

    -- old: used as it is, refreshed without waiting
    answer = "0,50,bottom,on,,"
    clock = clock + origin.MAX_AGE_MS + 1
    same({ origin.get().col, origin.get().col }, { 2, 2 }, "an old offset does not hold up the draw")
    same({ asked, waited }, { 4, 3 }, "one question in the background, not one per draw")
    answered()
    same({ origin.get().col, asked }, { 50, 4 }, "the draw after the answer has it")

    -- an answer from before a change is dropped
    clock = clock + origin.MAX_AGE_MS + 1
    origin.get()
    vim.api.nvim_exec_autocmds("VimResized", {})
    answer = "7,0,bottom,on,,"
    H.eq(origin.get().row, 7, "asked anew after the change")
    answer = "0,99,bottom,on,,"
    answered()
    same({ origin.get().row, origin.get().col }, { 7, 0 }, "the late answer does not count")

    -- no answer: no offset, and not a question per draw
    origin.reset()
    answer = nil
    local before = asked
    same({ origin.get().row, origin.get().col }, { 0, 0 }, "tmux does not answer")
    origin.get()
    H.eq(asked, before + 1, "asked once")
  end)
  vim.system, vim.uv.now = real_system, real_now
  pcall(vim.api.nvim_del_augroup_by_name, "images.tmux_origin")
  origin.reset()
  if not ok then error(err, 0) end
end
