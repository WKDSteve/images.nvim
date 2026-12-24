-- TESTS/proc_spec.lua -- images.proc: the timeout and the magick resource limits every external call gets.

---@param H table harness from TESTS/harness.lua
return function(H)
  local config = require("images.config")
  local proc = require("images.proc")
  local prev = config.get()

  -- The argv below are those of ImageMagick 7, whatever this machine has.
  local executable = require("lib.nvim.cross.executable")
  local real_exists = executable.exists
  local installed = { magick = true }
  ---@diagnostic disable-next-line: duplicate-set-field
  executable.exists = function(name)
    return installed[name] == true
  end

  -- Defaults: limits right after the binary name, the rest of the argv untouched and in order.
  config.setup({})
  local argv = proc.magick({ "magick", "in.png", "-resize", "50%", "out.png" })
  H.eq(argv[1], "magick", "the binary stays first")
  local joined = table.concat(argv, " ")
  H.contains(joined, "-limit memory 512MiB", "memory limit by default")
  H.contains(joined, "-limit map 512MiB", "map limit by default")
  H.contains(joined, "-limit time 60", "time limit by default")
  H.eq(
    table.concat(vim.list_slice(argv, #argv - 3), " "),
    "in.png -resize 50% out.png",
    "the original arguments follow unchanged"
  )

  -- A subcommand (`magick identify`) stays right after the binary: before it, magick reads it as a file name
  -- ("no decode delegate for this image format `identify'") and :Image info lost the format.
  argv = proc.magick({ "magick", "identify", "-format", "%m %w %h", "a.png[0]" })
  H.eq(argv[2], "identify", "a subcommand stays second")
  H.contains(table.concat(argv, " "), "identify -limit memory 512MiB", "the limits follow the subcommand")
  H.eq(argv[#argv], "a.png[0]", "...and the rest of the argv follows them")

  -- Configured values and `false`.
  config.setup({ process = { magick_memory = "64MiB", magick_time_s = 5 } })
  joined = table.concat(proc.magick({ "magick", "a.png", "b.png" }), " ")
  H.contains(joined, "-limit memory 64MiB", "configured memory limit")
  H.contains(joined, "-limit time 5", "configured time limit")
  config.setup({ process = { magick_memory = false, magick_time_s = false } })
  H.eq(table.concat(proc.magick({ "magick", "a.png", "b.png" }), " "), "magick a.png b.png", "false leaves both limits off")

  -- ImageMagick 6 (Debian 12, Ubuntu 24.04 and older) has no `magick`: `convert` and `identify` are its programs.
  config.setup({ process = { magick_memory = "64MiB", magick_time_s = false } })
  installed = { convert = true, identify = true }
  if vim.fn.has("win32") == 0 then
    H.ok(proc.has_magick(), "version 6 counts as installed")
    H.eq(
      table.concat(proc.magick({ "magick", "a.png", "b.png" }), " "),
      "convert -limit memory 64MiB -limit map 64MiB a.png b.png",
      "version 6: convert, with the limits"
    )
    H.eq(
      table.concat(proc.magick({ "magick", "identify", "a.png" }), " "),
      "identify -limit memory 64MiB -limit map 64MiB a.png",
      "version 6: the subcommand is a program of its own"
    )
    installed.magick = true
    H.eq(proc.magick({ "magick", "a.png" })[1], "magick", "version 7 comes first")
  else
    H.falsy(proc.has_magick(), "convert.exe of Windows is not ImageMagick")
  end
  installed = { convert = true }
  H.falsy(proc.has_magick(), "a convert without identify is something else")
  installed = {}
  H.falsy(proc.has_magick(), "neither: not installed")

  -- :checkhealth names the program that is used.
  local real_health, said = vim.health, nil
  local function say(msg)
    said = msg
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.health = { ok = say, info = say, warn = say, error = say }
  local function health_with(programs)
    installed, said = programs, nil
    require("images.health").check_imagemagick()
    return said or ""
  end
  local ok_h, h_err = pcall(function()
    H.contains(health_with({ magick = true, convert = true, identify = true }), "`magick` found", "health: version 7")
    if vim.fn.has("win32") == 0 then
      local six = health_with({ convert = true, identify = true })
      H.contains(six, "`convert` and `identify` (ImageMagick 6) found", "health: version 6")
    end
    H.contains(health_with({}), "`magick` not found", "health: neither")
  end)
  vim.health = real_health
  executable.exists = real_exists
  if not ok_h then error(h_err, 0) end

  -- Only magick argv are touched.
  H.eq(proc.magick({ "tesseract", "a.png" })[1], "tesseract", "another program's argv is returned as it is")
  H.eq(#proc.magick({ "tesseract", "a.png" }), 2, "...unchanged")

  -- The timeout is one config value, and a process that never answers is killed, not waited for.
  config.setup({ process = { timeout_ms = 300 } })
  H.eq(proc.timeout_ms(), 300, "timeout comes from process.timeout_ms")
  local started = vim.uv.hrtime()
  local res, timed_out = proc.sync({ vim.v.progpath, "--headless", "-u", "NONE", "-c", "sleep 20" }, { text = true })
  local took_ms = (vim.uv.hrtime() - started) / 1e6
  H.ok(timed_out, "a hanging process is reported as timed out")
  H.ok(res.code ~= 0, "...with a failing exit code")
  H.ok(took_ms < 5000, "...long before the process would have ended (" .. math.floor(took_ms) .. " ms)")

  -- A fast process is untouched.
  config.setup({ process = { timeout_ms = 20000 } })
  local ok_res, ok_timed = proc.sync({ vim.v.progpath, "--version" }, { text = true })
  H.eq(ok_res.code, 0, "a normal process exits 0")
  H.falsy(ok_timed, "...and is not timed out")

  -- The documented defaults (annotations in @types) match DEFAULTS: a doc line once carried another key's text.
  local types_file = vim.api.nvim_get_runtime_file("lua/images/@types/init.lua", false)[1]
  local fh = assert(io.open(types_file, "rb"))
  local types_src = fh:read("*a")
  fh:close()
  local defaults = require("images.config.DEFAULTS")
  H.contains(
    types_src:match("@field timeout_ms integer a call that takes longer[^\n]*") or "",
    ("default %d"):format(defaults.process.timeout_ms),
    "@types names the real process.timeout_ms default"
  )
  H.contains(
    types_src:match("@field browse_max_entries integer[^\n]*") or "",
    ("default %d)"):format(defaults.display.browse_max_entries),
    "@types names the real display.browse_max_entries default"
  )

  config.setup(prev)

  -- ── a process ended by a signal is no success, although its exit code is 0 ──
  local real_system = vim.system
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(_, _, on_exit)
    local killed = { code = 0, signal = 9, stdout = "", stderr = "" }
    if on_exit then on_exit(killed) end
    return {
      wait = function()
        return killed
      end,
    }
  end
  local sync_code = proc.sync({ "convert", "a.png", "b.png" }).code
  local async_code
  proc.async({ "convert", "a.png", "b.png" }, nil, function(done)
    async_code = done.code
  end)
  vim.system = real_system
  H.eq(sync_code, 137, "sync: killed by signal 9 is a failure")
  H.eq(async_code, 137, "async: likewise")

  -- ── a program that cannot be started still answers, once ───────────────────
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function()
    error("ENOENT: no such file or directory")
  end
  local answers = {}
  local handle = proc.async({ "convert", "a.png", "b.png" }, nil, function(done)
    answers[#answers + 1] = done
  end)
  local info_answers = 0
  local real_has = proc.has_magick
  proc.has_magick = function()
    return true
  end
  H.tmpdir(function(dir)
    local fd = assert(io.open(dir .. "/a.png", "wb"))
    fd:write("x")
    fd:close()
    require("images.info").collect_async(dir .. "/a.png", function()
      info_answers = info_answers + 1
    end)
    vim.wait(1000, function()
      return #answers > 0 and info_answers > 0
    end, 5)
    vim.wait(30)
  end)
  vim.system, proc.has_magick = real_system, real_has
  H.eq(handle, nil, "no process")
  H.eq(#answers, 1, "on_exit is called once")
  H.ok(answers[1] and answers[1].code ~= 0, "...with a failure")
  H.contains(answers[1] and answers[1].stderr or "", "ENOENT", "...and the reason")
  H.eq(info_answers, 1, "a reader of the metadata gets one answer, not two")
end
