---@module 'images.scan'
---@brief Collect every image link in a buffer.

local M = {}

--- A buffer's image targets, optionally restricted to a line range.
---@param buf integer|nil default: current buffer
---@param first integer|nil 1-based first line
---@param last integer|nil 1-based last line
---@param opts { remote?: boolean, here?: boolean }|nil `remote`: links to pictures from the net count as found, `path` is their address. Without it they are among the unresolvable ones: a caller that does not say so expects files. `here`: leave out what leads to another computer. With either one a link `//server/a.png` is not looked up, a list with `remote` has it among the unresolvable ones. On Windows, where a look would go to the network, no list looks at one, unless it is on the computer of the document or of the working directory (`images.share`).
---@return ImagesNvim.Target[] targets found
---@return string[] unresolvable targets (to warn the user about)
---@return string[] away the links to another computer that were not looked at (Windows)
function M.buffer(buf, first, last, opts)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) then return {}, {}, {} end
  local resolve, share = require("images.resolve"), require("images.share")

  local from = (first and first > 0) and first - 1 or 0
  local to = last or -1
  local lines = vim.api.nvim_buf_get_lines(buf, from, to, false)

  local with_remote = opts ~= nil and opts.remote == true
  local leave_out = opts ~= nil and opts.here == true
  local found, missing, elsewhere = {}, {}, {}
  local windows = share.is_windows()
  for i, line in ipairs(lines) do
    for _, link in ipairs(resolve.links_in_line(line, from + i)) do
      local image = resolve.is_image(link.target)
      local far = not windows and (with_remote or leave_out) and share.is_network(require("lib.nvim.uri").decode(link.target))
      local path, away
      if image and not far then
        path, away = resolve.to_path(link.target, buf)
      end
      if away then
        far = true
        elsewhere[#elsewhere + 1] = link.target
      end
      if image and not (far and leave_out) then
        if not path and with_remote and require("images.remote").is_remote(link.target) then path = link.target end
        if path then
          found[#found + 1] = { raw = link.target, path = path, lnum = from + i }
        else
          missing[#missing + 1] = link.target
        end
      end
    end
  end
  return found, missing, elsewhere
end

--- The pictures a buffer links to, files and addresses, in the order of their first link and each only once. Reading
--- the links asks nobody for a picture.
---@param buf integer|nil
---@param first integer|nil 1-based first line
---@param last integer|nil 1-based last line
---@return string[]
---@return string[] away see `M.buffer`
function M.pictures(buf, first, last)
  local out, seen = {}, {}
  local found, _, away = M.buffer(buf, first, last, { remote = true })
  local is_remote, real_folder = require("images.remote").is_remote, require("images.resolve").real_folder
  for _, target in ipairs(found) do
    local key = is_remote(target.path) and target.path or real_folder(target.path)
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = target.path
    end
  end
  return out, away
end

--- Say that links to another computer were left out, in one quiet line.
---@param away string[]
---@param missing string[]|nil the unresolvable links
---@return string[] missing without those
function M.tell_away(away, missing)
  missing = missing or {}
  if #away == 0 then return missing end
  require("lib.nvim.notify")
    .create("[images]")
    .info(("%d image(s) on another computer left out, showing the one under the cursor asks first"):format(#away))
  return vim.tbl_filter(function(link)
    return not vim.list_contains(away, link)
  end, missing)
end

return M
