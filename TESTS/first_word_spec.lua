-- TESTS/first_word_spec.lua -- a file name typed with a space must not be cut to its first word.
--
-- `:Image paste my shot` must either save "my shot" or be refused; it must never write "my" (and so replace an
-- existing my.png). Driven through the real `:Image` command; `images` is a recorder, so the clipboard is not read
-- and nothing is written.

---@param H table harness from TESTS/harness.lua
return function(H)
  local cfg = require("images.config").setup({ command = "Image" })
  require("images.bindings.usrcmds").register(cfg)

  local calls = {} ---@type string[]
  local real_images = package.loaded["images"]
  package.loaded["images"] = {
    paste = function(name, _, mode)
      calls[#calls + 1] = tostring(name) .. "|" .. tostring(mode)
    end,
  }

  ---@param cmd string
  ---@return string
  local function run(cmd)
    calls = {}
    -- A refusal may surface as an error of the command; the recorded calls are the verdict.
    pcall(vim.cmd, cmd)
    return table.concat(calls, " ; ")
  end

  for _, name in ipairs({ "clear", "pin", "list", "gallery", "export", "browse" }) do
    package.loaded["images"][name] = function(first)
      calls[#calls + 1] = name .. "|" .. tostring(first)
    end
  end

  local failures = {}
  local ok, err = pcall(function()
    -- Surplus words where no argument takes them: refused, nothing runs.
    H.eq(run("Image clear"), "clear|nil", "control: clear")
    for _, cmd in ipairs({ "Image clear all", "Image pin now", "Image list all", "Image gallery 2 3" }) do
      H.eq(run(cmd), "", "surplus: nothing runs for " .. cmd)
    end
    -- A path is the rest of the line.
    H.eq(run("Image export my shots/a.png"), "export|my shots/a.png", "path with a blank")

    -- Controls: one word, and an escaped space, arrive whole.
    H.eq(run("Image paste shot"), "shot|nil", "control: one word")
    H.eq(run("Image paste my\\ shot"), "my shot|nil", "control: escaped space")
    H.eq(run("Image paste rel shot"), "shot|rel", "control: mode and one word")
    H.eq(run("Image paste rel my\\ shot"), "my shot|rel", "control: mode and escaped space")

    -- Two words: the whole name, or nothing at all.
    for cmd, expected in pairs({
      ["Image paste my shot"] = "my shot|nil",
      ["Image paste rel my shot"] = "my shot|rel",
    }) do
      local got = run(cmd)
      if got ~= "" and got ~= expected then failures[#failures + 1] = (":%s pasted as name|mode = %s"):format(cmd, got) end
    end

    -- The name is the rest of the line, as typed; a leading mode word is the mode.
    H.eq(run("Image paste my shot"), "my shot|nil", "the whole line is the name")
    H.eq(run("Image paste my  old shot"), "my  old shot|nil", "blanks as typed")
    H.eq(run("Image paste rel my old shot"), "my old shot|rel", "mode, then the rest is the name")
    H.eq(run("Image paste my shot path=abs"), "my shot|abs", "path= is not part of the name")
    H.eq(run("Image paste my rel"), "my rel|nil", "a mode word is one only as the first word")
  end)

  package.loaded["images"] = real_images
  pcall(vim.api.nvim_del_user_command, "Image")
  H.ok(ok, tostring(err))
  table.sort(failures)
  H.eq(#failures, 0, "cut to the first word:\n  " .. table.concat(failures, "\n  "))
end
