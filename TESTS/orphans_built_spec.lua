-- TESTS/orphans_built_spec.lua — a folder named `build`, `dist` or `target` is read when git does not ignore it, and the
-- images in it are never judged. `node_modules` is never read, which ends the search when git does not ignore it. Git
-- is asked once in a search, and an answer that is not clear ends it too. No git is started here: `vim.system` answers.

---@param H table harness from TESTS/harness.lua
return function(H)
  local index = require("images.orphan_index")
  local ignored = require("images.ignored")
  require("images.config").setup(nil) -- paste.dir = "assets"

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  local top = index.norm(vim.uv.fs_realpath(base) or base)
  local count, root = 0, ""

  ---@type { argv: string[], opts: table, names: string[] }[]
  local calls = {}
  ---What git does: the names it ignores, or its whole answer.
  local says ---@type (fun(name: string): boolean)|vim.SystemCompleted|"dead"|"silent"
  local killed = 0
  local system = vim.system
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.system = function(argv, opts, on_exit)
    if says == "dead" then error("ENOENT: no such file or directory: 'git'") end
    local call = { argv = argv, opts = opts, names = vim.split(opts.stdin:gsub("%z$", ""), "\0", { plain = true }) }
    calls[#calls + 1] = call
    local res = says
    if type(says) == "function" then
      local out = vim.tbl_filter(says, call.names)
      res = { code = out[1] and 0 or 1, signal = 0, stdout = out[1] and table.concat(out, "\0") .. "\0" or "", stderr = "" }
    end
    if on_exit and says ~= "silent" then vim.schedule(function()
      on_exit(res)
    end) end
    return {
      wait = function()
        return res
      end,
      kill = function()
        killed = killed + 1
      end,
    }
  end

  local function project(without_git)
    count = count + 1
    root = top .. "/" .. count
    if without_git then
      vim.fn.mkdir(root, "p")
    else
      H.write(root .. "/.git/HEAD", "ref: refs/heads/main\n")
    end
    H.write(root .. "/docs/doc.md", "nothing\n")
    H.write(root .. "/docs/assets/plot.png", "x")
    calls = {}
  end
  local function write(rel, text)
    H.write(root .. "/" .. rel, text or "x")
  end
  ---@return string list
  ---@return Images.OrphanIndex.Result result
  local function found(opts)
    index.clear_cache(root)
    local result = index.scan_sync(root, opts)
    local out = {}
    for path in pairs(result.orphans) do
      out[#out + 1] = path:sub(#root + 2)
    end
    table.sort(out)
    return table.concat(out, "|"), result
  end
  ---@param expected string
  ---@param reason string|nil
  ---@param label string
  local function finds(expected, reason, label)
    local list, result = found()
    H.eq(result.reason, reason, label)
    H.eq(result.partial, reason ~= nil, label)
    H.eq(list, expected, label)
  end
  local function nothing()
    return false
  end
  local function everything()
    return true
  end

  local ok, failure = pcall(function()
    -- ── entered or not ──────────────────────────────────────────────────────
    says = nothing
    project()
    finds("docs/assets/plot.png", nil, "fixture: nothing is linked")
    H.eq(#calls, 0, "no folder of such a name: git is not asked")
    for _, name in ipairs({ "build", "dist", "target" }) do
      project()
      write("docs/" .. name .. "/y.md", "![](../assets/plot.png)\n")
      says = nothing
      finds("", nil, name .. " belongs to the project")
      says = everything
      finds("docs/assets/plot.png", nil, name .. " is ignored")
      write("docs/" .. name .. "/y.md", "nothing\n")
      write("docs/" .. name .. "/assets/made.png")
      write("docs/" .. name .. "/deep/z.md", "nothing\n")
      write("docs/" .. name .. "/deep/assets/made.png")
      says = nothing
      finds("docs/assets/plot.png", nil, "an image in " .. name .. " is never judged")
      local list, result = found({ dirs = { root .. "/docs/" .. name .. "/assets" } })
      H.eq(list, "")
      H.contains(result.reason or "", "are not judged: " .. root .. "/docs/" .. name .. "/assets", "asked for, it is said")
    end

    project(true)
    write("docs/build/y.md", "![](../assets/plot.png)\n")
    write("node_modules/a.md", "nothing\n")
    finds("docs/assets/plot.png", nil, "without a repository nothing changes")
    H.eq(#calls, 0, "and git is not asked")

    project()
    write("node_modules/a.md", "![](../docs/assets/plot.png)\n")
    says = everything
    finds("docs/assets/plot.png", nil, "node_modules is ignored")
    says = nothing
    finds("", "folder not searched, git does not ignore it: " .. root .. "/node_modules", "node_modules is not ignored")
    write("sub/node_modules/a.md", "nothing\n")
    local _, several = found()
    H.contains(several.reason or "", " (and 1 more)")

    -- ── what git is asked ───────────────────────────────────────────────────
    project()
    write("build/dist/y.md", "nothing\n")
    -- a pattern to git; Windows has no such name
    local odd = vim.fn.has("win32") == 1 and "-odd" or ":odd"
    write(odd .. "/target/y.md", "nothing\n")
    write("docs/build/y.md", "nothing\n")
    write("node_modules/dist/y.md", "nothing\n")
    says = function(name)
      return name == "./node_modules"
    end
    finds("docs/assets/plot.png", nil, "several")
    H.eq(#calls, 1, "one question for all")
    local call = calls[1]
    call.argv[1] = call.argv[1]:match("[^/\\]*$"):gsub("%.exe$", "") -- started by its full path on Windows
    local switches = "git|-c|core.fsmonitor=false|-c|core.hooksPath=/dev/null|-C|"
    H.eq(table.concat(call.argv, "|"), switches .. root .. "|check-ignore|--stdin|-z", "no program of the project")
    table.sort(call.names)
    H.eq(table.concat(call.names, "|"), "./" .. odd .. "/target|./build|./docs/build|./node_modules", "names that are no pattern")
    H.ok(call.opts.timeout <= 10000, "with a limit")
    vim.env.GIT_INDEX_FILE = "/nowhere"
    found()
    vim.env.GIT_INDEX_FILE = nil
    H.eq(calls[2].opts.env.GIT_INDEX_FILE, nil, "nothing of a git that started this editor")
    H.eq(calls[2].opts.clear_env, true)
    H.ok(calls[2].opts.env.PATH or calls[2].opts.env.Path, "but the rest")

    -- ── no clear answer ─────────────────────────────────────────────────────
    project()
    write("docs/build/y.md", "nothing\n")
    local unclear = "git does not say whether it ignores " .. root .. "/docs/build: "
    for label, case in pairs({
      ["a failure"] = { { code = 128, stdout = "", stderr = "fatal: broken\nmore\n" }, "fatal: broken" },
      ["a failure without words"] = { { code = 3, stdout = "", stderr = "" }, "exit code 3" },
      ["too slow"] = { { code = 124, signal = 15, stdout = "", stderr = "" }, "no answer in time" },
      ["killed"] = { { code = 0, signal = 9, stdout = "", stderr = "" }, "exit code 137" },
      ["another name"] = { { code = 0, stdout = "./other\0", stderr = "" }, "an answer about another name" },
      ["some, but none named"] = { { code = 0, stdout = "", stderr = "" }, "an answer that is none" },
      ["none, but one named"] = { { code = 1, stdout = "./docs/build\0", stderr = "" }, "an answer that is none" },
      ["no git"] = { "dead", "ENOENT" },
    }) do
      says = case[1]
      local list, result = found()
      H.eq(list, "", label)
      H.eq(result.partial, true, label)
      H.contains(result.reason or "", unclear, label)
      H.contains(result.reason or "", case[2], label)
    end

    -- ── in the background ───────────────────────────────────────────────────
    project()
    write("docs/build/y.md", "![](../assets/plot.png)\n")
    says = nothing
    local done, times = nil, 0
    index.scan(root, function(result)
      done, times = result, times + 1
    end)
    vim.wait(5000, function()
      return done ~= nil
    end, 1)
    vim.wait(30)
    H.eq(times, 1, "one answer")
    H.eq(done and next(done.orphans), nil, "the same as in one go")
    H.eq(#calls, 1)
    says = "dead"
    done = nil
    index.scan(root, function(result)
      done = result
    end)
    vim.wait(5000, function()
      return done ~= nil
    end, 1)
    H.eq(done and done.partial, true, "no git to start")

    says, calls = "silent", {}
    done = nil
    local cancel = index.scan(root, function(result)
      done = result
    end)
    vim.wait(5000, function()
      return calls[1] ~= nil
    end, 1)
    vim.wait(30)
    H.eq(done, nil, "it waits for git")
    cancel()
    H.eq(killed, 1, "a search that is stopped stops git")

    -- ── links with such a name, and other repositories ──────────────────────
    says = nothing
    project()
    H.write(top .. "/outside/a.md", "nothing\n")
    write("common/a.md", "nothing\n")
    ---A link to a folder; on Windows a junction, which needs no privilege.
    local function link(target, rel)
      assert(vim.uv.fs_symlink(target, root .. "/" .. rel, { dir = true, junction = true }))
    end
    link(root .. "/common", "dist")
    link(root .. "/common", "node_modules")
    finds("docs/assets/plot.png", nil, "links to a folder of the project")
    link(top .. "/outside", "build")
    says = everything
    finds("docs/assets/plot.png", nil, "one that leads out and is ignored")
    says = nothing
    finds("", "linked folder not searched: " .. root .. "/build -> " .. top .. "/outside", "and is not ignored")

    -- ── submodules: each is asked itself, git fails for a folder of one ─────
    project()
    write("dist/y.md", "nothing\n")
    write("mod/.git", "gitdir: ../.git/modules/mod\n")
    write("mod/dist/y.md", "nothing\n")
    write("mod/node_modules/y.md", "nothing\n")
    write("mod/in/sub/.git", "gitdir: ../../../.git/modules/mod/modules/sub\n")
    write("mod/in/sub/build/y.md", "![](../../../../docs/assets/plot.png)\n")
    write("plain/.git", "gitdir: ../.git/modules/plain\n") -- nothing to ask there
    write("work/.git", "gitdir: /x/.git/worktrees/work\n")
    write("work/dist/y.md", "nothing\n")
    local function asked()
      local out = {}
      for _, one in ipairs(calls) do
        table.sort(one.names)
        out[#out + 1] = one.argv[7]:sub(#root + 1) .. ": " .. table.concat(one.names, " ")
      end
      table.sort(out)
      return table.concat(out, "|")
    end
    says = everything
    finds("docs/assets/plot.png", nil, "all of them ignored, node_modules too")
    H.eq(asked(), "/mod/in/sub: ./build|/mod: ./dist ./node_modules|: ./dist ./work/dist", "one question for each repository")
    says = function(name)
      return name ~= "./build"
    end
    finds("", nil, "a folder that the inner submodule does not ignore")
    says = nothing
    finds("", "folder not searched, git does not ignore it: " .. root .. "/mod/node_modules", "node_modules in a submodule")

    -- a submodule behind a folder that is only entered after git was asked
    project()
    write("dist/mod/.git", "gitdir: ../../.git/modules/mod\n")
    write("dist/mod/node_modules/y.md", "nothing\n")
    write("dist/mod/build/dist/y.md", "nothing\n")
    says = function(name)
      return name == "./node_modules"
    end
    finds("docs/assets/plot.png", nil, "asked as well")
    H.eq(asked(), "/dist/mod: ./build ./node_modules|: ./dist", "and once only")

    -- one submodule without a clear answer
    project()
    write("dist/y.md", "nothing\n")
    write("mod/.git", "gitdir: ../.git/modules/mod\n")
    write("mod/dist/y.md", "nothing\n")
    local answer = vim.system
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(argv, opts, on_exit)
      says = argv[7] == root and everything or { code = 128, stdout = "", stderr = "fatal: broken\n" }
      return answer(argv, opts, on_exit)
    end
    finds("", "git does not say whether it ignores " .. root .. "/mod/dist: fatal: broken", "a submodule that is broken")

    -- the limit is one for all: what the first took is gone for the second
    local slow = 40
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(argv, opts, on_exit)
      says = everything
      vim.uv.sleep(slow)
      return answer(argv, opts, on_exit)
    end
    calls = {}
    finds("docs/assets/plot.png", nil, "in time")
    H.ok(calls[1].opts.timeout - calls[2].opts.timeout >= slow - 1, "less is left for the second")
    local limit = ignored.TIMEOUT_MS
    ignored.TIMEOUT_MS = slow / 2
    calls = {}
    local _, late = found()
    ignored.TIMEOUT_MS = limit
    H.eq(late.partial, true)
    H.contains(late.reason or "", "no answer in time")
    H.eq(#calls, 1, "nothing is asked when no time is left")
  end)
  vim.system = system
  H.ok(ok, tostring(failure))
  H.eq(ignored.repository(top .. "/outside"), false)

  vim.fn.delete(base, "rf")
end
