---@module 'images.ignored'
---@brief Which folders of a project git ignores.
---@description
--- `images.orphan_index` reads a folder named `build` or `dist` only when it belongs to the project. All of them in one
--- repository are asked about in one call of `git check-ignore` (it fails for a folder in a submodule, which is a
--- repository of its own); the names go through its standard input, so that neither their number
--- nor a character in them matters. An answer that is not clear is none.

local M = {}

---How long git may take for all the answers of one search, in milliseconds.
M.TIMEOUT_MS = 10000

---What a Neovim that git started (as the editor for a message) has in its environment about that one call, and what
---changes how git reads a name.
local FOREIGN = {
  "GIT_DIR",
  "GIT_WORK_TREE",
  "GIT_INDEX_FILE",
  "GIT_PREFIX",
  "GIT_COMMON_DIR",
  "GIT_OBJECT_DIRECTORY",
  "GIT_NAMESPACE",
  "GIT_LITERAL_PATHSPECS",
  "GIT_GLOB_PATHSPECS",
  "GIT_NOGLOB_PATHSPECS",
  "GIT_ICASE_PATHSPECS",
}

---Whether `root` lies in a git repository. Looks for `.git` only, which is a file in a worktree.
---@param root string normalized
---@return boolean
function M.repository(root)
  local dir = root
  while true do
    if vim.uv.fs_stat(dir:gsub("/*$", "/") .. ".git") then return true end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir or parent == "." then return false end
    dir = parent
  end
end

---Whether the `.git` at `path` is that of a submodule: a file that leads to the repository around it, as in a worktree,
---but to another folder there.
---@param path string
---@return boolean
function M.is_submodule(path)
  local st = vim.uv.fs_stat(path)
  if not st or st.type ~= "file" then return false end
  local fd = vim.uv.fs_open(path, "r", 292)
  local text = fd and vim.uv.fs_read(fd, 4096, 0) or ""
  if fd then vim.uv.fs_close(fd) end
  return text:find("[/\\]worktrees[/\\][^/\\]*%s*$") == nil
end

---@param root string
---@param names string[]
---@param limit integer  milliseconds
---@return string[] argv
---@return table opts
local function call(root, names, limit)
  local env = vim.fn.environ()
  for _, name in ipairs(FOREIGN) do
    env[name] = nil
  end
  -- The configuration of a repository may name programs, and it comes with the project. Two of them would run here:
  -- the file watcher when the index is read, and the transport of a partial clone when a `.gitignore` is missing.
  -- Its hooks are off as well, none is needed for the answer.
  env.GIT_NO_LAZY_FETCH = "1"
  -- `./`: a name that begins with a colon is a pattern to git
  local input = "./" .. table.concat(names, "\0./") .. "\0"
  local argv = { "git", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null" }
  vim.list_extend(argv, { "-C", root, "check-ignore", "--stdin", "-z" })
  return argv, {
    stdin = input,
    env = env,
    clear_env = true,
    text = false,
    timeout = limit,
  }
end

---@param res vim.SystemCompleted
---@param names string[]
---@return table<string, true>|nil ignored
---@return string|nil why
local function read(res, names)
  -- 0: some are ignored, 1: none is
  if res.code ~= 0 and res.code ~= 1 then
    if res.code == 124 then return nil, "no answer in time" end
    local line = vim.trim(res.stderr or ""):match("^[^\r\n]+")
    return nil, line or ("exit code " .. res.code)
  end
  local asked, ignored = {}, {}
  for _, name in ipairs(names) do
    asked[name] = true
  end
  for name in (res.stdout or ""):gmatch("%Z+") do
    name = name:gsub("^%./", "")
    if not asked[name] then return nil, "an answer about another name" end
    ignored[name] = true
  end
  if (res.code == 0) ~= (next(ignored) ~= nil) then return nil, "an answer that is none" end
  return ignored
end

---The folders among `names` that git ignores; nil and the reason when it does not say. The editor waits.
---@param root string
---@param names string[]  relative to `root`
---@param limit integer  milliseconds
---@return table<string, true>|nil ignored
---@return string|nil why
function M.ask(root, names, limit)
  local res = require("images.proc").sync(call(root, names, limit))
  return read(res, names)
end

---`M.ask` while the editor goes on.
---@param root string
---@param names string[]
---@param limit integer  milliseconds
---@param done fun(ignored: table<string, true>|nil, why: string|nil)  called later, on the main loop
---@return fun() stop
function M.ask_later(root, names, limit, done)
  local argv, opts = call(root, names, limit)
  local process = require("images.proc").async(
    argv,
    opts,
    vim.schedule_wrap(function(res)
      done(read(res, names))
    end)
  )
  return function()
    if process then pcall(process.kill, process, 15) end
  end
end

return M
