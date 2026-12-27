-- TESTS/paste_existing_name_spec.lua -- a name the user gave that is taken already is not replaced without a yes.
--
-- `:Image paste shot` over an existing shot.png asks (No = nothing written), `:Image! paste shot` does not ask, and a
-- name from the template never asks. The clipboard and the question are stand-ins.

---@param H table harness from TESTS/harness.lua
return function(H)
  local api = vim.api
  local paste = require("images.paste")
  local set = require("images.export_set")
  local dialog = require("lib.nvim.ui.dialog")
  local real = {
    clipboard = paste.clipboard_to_file,
    confirm = set.confirm_overwrite,
    input = dialog.input,
    notify = vim.notify,
  }
  local asked, answer, said = 0, false, {}
  set.confirm_overwrite = function()
    asked = asked + 1
    return answer
  end
  vim.notify = function(msg)
    said[#said + 1] = tostring(msg)
  end
  paste.clipboard_to_file = function(out, cb)
    H.write(out, "new")
    cb(true)
  end
  local cfg = require("images.config").setup({ command = "Image", paste = { link_cursor = { startinsert = false } } })
  require("images.bindings.usrcmds").register(cfg)

  local ok, err = pcall(H.tmpdir, function(dir)
    local file = dir .. "/assets/shot.png"
    local buf = api.nvim_create_buf(true, true)
    api.nvim_set_current_buf(buf)
    api.nvim_buf_set_name(buf, dir .. "/doc.md")

    local function reset()
      H.write(file, "old")
      api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
      asked, said = 0, {}
    end
    local function content()
      local f = assert(io.open(file, "rb"))
      local text = f:read("*a")
      f:close()
      return text
    end
    local function line()
      return api.nvim_buf_get_lines(buf, 0, -1, false)[1]
    end

    reset()
    answer = false
    vim.cmd("Image paste shot")
    H.eq(asked, 1, "a taken name is asked about")
    H.eq(content(), "old", "no: the file is kept")
    H.eq(line(), "", "no: no link")
    H.contains(table.concat(said, "|"), "not overwritten", "no: said")

    reset()
    answer = true
    vim.cmd("Image paste shot")
    H.eq(asked, 1, "yes: asked once")
    H.eq(content(), "new", "yes: replaced")
    H.contains(line(), "assets/shot.png", "yes: linked")

    reset()
    answer = false
    vim.cmd("Image! paste shot")
    H.eq(asked, 0, "`!` does not ask")
    H.eq(content(), "new", "`!` replaces")

    -- the name typed into the prompt is a given name too
    reset()
    dialog.input = function(_, cb)
      cb("shot")
    end
    paste.run(nil, true)
    H.eq(asked, 1, "a name from the prompt is asked about")
    H.eq(content(), "old", "prompt, no: the file is kept")
    H.eq(line(), "", "prompt, no: no link")

    reset()
    vim.cmd("Image paste other")
    H.eq(asked, 0, "a free name is not asked about")
    H.eq(vim.fn.filereadable(dir .. "/assets/other.png"), 1, "and written")

    reset()
    vim.cmd("Image paste")
    H.eq(asked, 0, "a name from the template is not asked about")
    H.eq(content(), "old", "and replaces nothing")

    api.nvim_buf_delete(buf, { force = true })
  end)

  paste.clipboard_to_file, set.confirm_overwrite = real.clipboard, real.confirm
  dialog.input, vim.notify = real.input, real.notify
  require("images.config").setup(nil)
  pcall(api.nvim_del_user_command, "Image")
  H.ok(ok, tostring(err))
end
