-- TESTS/ignored_git_spec.lua — `images.ignored` with the real git: asking which folders are ignored starts no program
-- that the configuration of the project names. Every other spec about it answers for git.

---@param H table harness from TESTS/harness.lua
return function(H)
  if vim.fn.executable("git") == 0 then
    print("n/a  git is not installed")
    return
  end
  H.tmpdir(function(dir)
    local root, ran = dir .. "/project", dir .. "/ran"
    vim.fn.mkdir(root .. "/build", "p")
    H.write(dir .. "/none", "")
    ---@param ... string
    ---@return vim.SystemCompleted
    local function git(...)
      return vim
        .system({ "git", "-C", root, ... }, {
          text = true,
          timeout = 60000,
          env = { GIT_CONFIG_GLOBAL = dir .. "/none", GIT_CONFIG_NOSYSTEM = "1" },
        })
        :wait()
    end
    ---@param what string
    local function starts_nothing(what)
      vim.fn.delete(ran)
      local ignored, why = require("images.ignored").ask(root, { "build", "docs" }, 60000)
      H.falsy(vim.uv.fs_stat(ran), what .. ": the program is not started")
      return ignored, why
    end

    H.eq(git("init", "-q").code, 0, "a repository")
    H.write(root .. "/.gitignore", "build/\n")
    H.eq(git("add", ".gitignore").code, 0, "... with an index")
    H.write(dir .. "/program", ('#!/bin/sh\necho ran >> "%s"\n'):format(ran))
    vim.uv.fs_chmod(dir .. "/program", 493)

    -- ── the file watcher ───────────────────────────────────────────────────
    git("config", "core.fsmonitor", dir .. "/program")
    git("status", "--short")
    H.ok(vim.uv.fs_stat(ran), "git does start it")
    local ignored = starts_nothing("core.fsmonitor")
    H.ok(ignored and ignored["build"] and not ignored["docs"], "... and the answer is right")
    git("config", "--unset", "core.fsmonitor")

    -- ── a partial clone that lacks a .gitignore ────────────────────────────
    H.write(root .. "/docs/.gitignore", "x/\n")
    git("add", "docs/.gitignore")
    local blob = vim.trim(git("rev-parse", ":docs/.gitignore").stdout)
    git("update-index", "--skip-worktree", "docs/.gitignore")
    vim.uv.fs_unlink(root .. "/docs/.gitignore")
    local object = ("%s/.git/objects/%s/%s"):format(root, blob:sub(1, 2), blob:sub(3))
    vim.uv.fs_chmod(object, 438)
    H.ok(vim.uv.fs_unlink(object), "the object is missing")
    for key, value in pairs({
      ["core.repositoryformatversion"] = "1",
      ["extensions.partialClone"] = "origin",
      ["remote.origin.url"] = dir .. "/nowhere",
      ["remote.origin.promisor"] = "true",
      ["remote.origin.uploadpack"] = dir .. "/program",
    }) do
      git("config", key, value)
    end
    vim.fn.delete(ran)
    git("check-ignore", "docs/x")
    if not vim.uv.fs_stat(ran) then
      print("n/a  this git fetches no missing .gitignore")
      return
    end
    vim.fn.delete(ran)
    local names = { "docs/x" }
    require("images.ignored").ask(root, names, 60000)
    H.falsy(vim.uv.fs_stat(ran), "a missing .gitignore: nothing is fetched")
  end)
end
