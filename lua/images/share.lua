---@module 'images.share'
---@brief Pictures on another computer.
---@description
--- On Windows one look at `//server/share/a.png` connects to that computer, and the account signs in there. The text of
--- a document must not be able to do that. So a path from a link goes through `foreign` before anything looks at it:
---
---   * the computer the document is on, and the one of the working directory, are the user's own (a project on a network
---     drive or in `//wsl.localhost`): nothing is asked there;
---   * every other one is left alone by whatever lists, pages or searches;
---   * a key or command for the picture under the cursor asks first (`ask`). What the user agreed to is handed on as
---     `yes`: the name of the computer, or the path when the name is not clear. markdown.nvim takes the same value.
---
--- A path the user typed, or one another plugin hands over, does not come here: whoever took it from a document has asked.
--- Elsewhere a path with two slashes in front is an ordinary one, and nothing here is on another computer.

local M = {}

local ok_lib, lib_foreign_host = pcall(require, "lib.nvim.fs.foreign_host")

---@param path string
---@return string
local function slashes(path)
  return (path:gsub("\\", "/"))
end

---Whether a path or a link is spelled like one to another computer, on every system: `//server/share`,
---`\\server\share`, `\??\UNC\server\share`, or `//cdn.example.org/a.png`, which is a web address in a page. Every path
---`host` finds a computer in is one of these; the search for unused images takes all of them for one.
---@param path string
---@return boolean
function M.is_network(path)
  if path:find("^[/\\][/\\]") or path:find("^\\%?%?\\") then return true end
  return path:find("^/%?%?/") ~= nil and M.is_windows()
end

---The computer in a path, for a lib.nvim without `fs.foreign_host`. Coarser: whatever is no plain name is unclear.
---@param path string
---@return string|nil
local function name_in(path)
  path = slashes(path):gsub("^/%?%?/", "//?/")
  local host, rest = path:match("^//+([^/]+)(.*)$")
  if not host then return nil end
  if host == ".." or (rest .. "/"):find("/../", 1, true) then return "" end
  if host == "?" or host == "." then return not rest:match("^/%a:/") and "" or nil end
  return host:lower()
end

---@return boolean
function M.is_windows()
  return vim.fn.has("win32") == 1
end

---The computer a path is on; nil for this one, `""` when the text does not name it clearly.
---@param path string|nil
---@return string|nil
function M.host(path)
  if type(path) ~= "string" or not M.is_network(path) or not M.is_windows() then return nil end
  if ok_lib then return lib_foreign_host(path) end
  return name_in(path)
end

---The computer `path` is on when it is not one of the user's own.
---@param path string|nil a path with its variables and escapes resolved
---@param buf integer|nil the document; default: the current buffer
---@param yes string|nil what the user agreed to
---@return string|nil host `""`: another one, but not clearly named
function M.foreign(path, buf, yes)
  local host = M.host(path)
  if not host then return nil end
  if host == "" then
    if
      yes and slashes(yes) == slashes(path --[[@as string]])
    then
      return nil
    end
    return host
  end
  if yes == host then return nil end
  if host == M.host(vim.api.nvim_buf_get_name(buf or 0)) then return nil end
  if host == M.host(vim.uv.cwd()) then return nil end
  return host
end

---Ask before the computer of `path` is looked at, and call `go` after a yes. "No" is the default; <Esc> is a no.
---@param path string on another computer (`M.foreign`)
---@param go fun(yes: string)
---@return boolean asked false when nobody can be asked
function M.ask(path, go)
  local notify = require("lib.nvim.notify").create("[images]")
  local shown = vim.fn.strtrans(path)
  local ok_dialog, dialog = pcall(require, "lib.nvim.ui.dialog")
  if #vim.api.nvim_list_uis() == 0 or not (ok_dialog and dialog.yesno) then
    notify.warn("not shown, it is on another computer and nobody can be asked: " .. shown)
    return false
  end
  local host = M.host(path) or ""
  local name = host ~= "" and vim.fn.strtrans(host) or "(its name is not clear)"
  dialog.yesno(("This picture is on another computer: %s\n%s\nConnect to it?"):format(name, shown), "connect", function(answer)
    if answer == true then go(host ~= "" and host or path) end
  end, { unprompted = true, kind = "warn", title = "Another computer" })
  return true
end

return M
