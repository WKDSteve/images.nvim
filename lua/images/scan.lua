---@module 'images.scan'
---@brief Collect every image link in a buffer.

local M = {}

--- A buffer's image targets, optionally restricted to a line range.
---@param buf integer|nil default: current buffer
---@param first integer|nil 1-based first line
---@param last integer|nil 1-based last line
---@param opts { remote?: boolean, here?: boolean }|nil `remote`: links to pictures from the net count as found, `path` is their address. Without it they are among the unresolvable ones: a caller that does not say so expects files. `here`: leave out what leads to another computer. With either one a link `//server/a.png` is not looked up, which would go to the network on Windows: a list with `remote` has it among the unresolvable ones.
---@return ImagesNvim.Target[] targets found
---@return string[] unresolvable targets (to warn the user about)
function M.buffer(buf, first, last, opts)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) then return {}, {} end
  local resolve = require("images.resolve")

  local from = (first and first > 0) and first - 1 or 0
  local to = last or -1
  local lines = vim.api.nvim_buf_get_lines(buf, from, to, false)

  local with_remote = opts ~= nil and opts.remote == true
  local leave_out = opts ~= nil and opts.here == true
  local found, missing = {}, {}
  for i, line in ipairs(lines) do
    for _, link in ipairs(resolve.links_in_line(line, from + i)) do
      local far = (with_remote or leave_out)
        and require("images.orphan_index").is_network(require("lib.nvim.uri").decode(link.target))
      if resolve.is_image(link.target) and not (far and leave_out) then
        local path = not far and resolve.to_path(link.target, buf) or nil
        if not path and with_remote and require("images.remote").is_remote(link.target) then path = link.target end
        if path then
          found[#found + 1] = { raw = link.target, path = path, lnum = from + i }
        else
          missing[#missing + 1] = link.target
        end
      end
    end
  end
  return found, missing
end

--- The pictures a buffer links to, files and addresses, in the order of their first link and each only once. Reading
--- the links asks nobody for a picture.
---@param buf integer|nil
---@param first integer|nil 1-based first line
---@param last integer|nil 1-based last line
---@return string[]
function M.pictures(buf, first, last)
  local out, seen = {}, {}
  for _, target in ipairs((M.buffer(buf, first, last, { remote = true }))) do
    if not seen[target.path] then
      seen[target.path] = true
      out[#out + 1] = target.path
    end
  end
  return out
end

return M
