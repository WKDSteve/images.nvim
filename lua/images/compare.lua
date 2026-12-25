---@module 'images.compare'
---@brief Compare two images from a scan side by side.
---@description
--- A thin adapter over `ui.kit.compare` (see there for the
--- SEARCH->MARKED->COMPARE flow): this module supplies only the image list
--- (reused from `images.browse`, no second scanner) and the `render` function
--- that draws an image into a `surface`'s window geometry — exactly the same
--- coordinate arithmetic as the picker preview in `images.browse`.
---
--- Scaling relative to each other (see `images.scale`): as soon as both images
--- know their real pixel dimensions (from the file header via `images.pixels`, for SVG
--- via `images.info` and ImageMagick, asynchronously, so an SVG pair is scaled from the next draw on), the
--- smaller one gets a proportionally smaller, centred box instead of filling
--- its whole pane — otherwise an icon and a large photo would look the same
--- size merely because both panes are. The one point in the `kit.compare`
--- contract where both images are known at once is `on_compare(a, b)`, which
--- was added for exactly this (see there). Without ImageMagick the previous
--- behaviour stands: both fill their pane.

local M = {}

---@return Lib.Notify.Notifier
local function notify()
  return require("lib.nvim.notify").create("[images]")
end

--- The dimensions of one image without blocking: from its own header first
--- (`images.pixels`, no process), and only when the header says nothing (SVG,
--- an unknown container) from `images.info.collect_async`.
---@param path string
---@param callback fun(dims: Images.Scale.MaybeDims|nil) called synchronously for a header hit, later otherwise
---@return nil
local function dims_of(path, callback)
  local dims = require("images.pixels").read(path)
  if dims then
    callback(dims)
    return
  end
  -- err (2nd argument) is irrelevant here: missing dimensions -> scale.compute falls back to 1/1
  require("images.info").collect_async(path, function(info)
    callback(info)
  end)
end

--- Scale factors for two images relative to each other. `done` fires once both
--- sizes are known: at once when both come from the file header, after the
--- `magick identify` answers otherwise. Never waits on a process.
---@param a string absolute path
---@param b string absolute path
---@param done fun(result: Images.Scale.Result)
---@return nil
function M.measure(a, b, done)
  dims_of(a, function(info_a)
    dims_of(b, function(info_b)
      done(require("images.scale").compute(info_a, info_b))
    end)
  end)
end

--- Search for images below a scope and pick two of them to compare.
---@param scope string|nil "cfile"|"cwd"|"path"; nil = "cwd"
---@param arg string|nil for scope="path": the target directory
---@return nil
function M.open(scope, arg)
  local browse = require("images.browse")
  local root, err = browse.roots(scope, arg)
  if not root then
    notify().warn(err or "no root found")
    return
  end

  local files = browse.candidates(scope, root)
  if #files < 2 then
    notify().info("comparing needs at least two images, found: " .. #files)
    return
  end

  -- Unlike `:Image list` (`images.browse`, snacks first, `ui.kit.select` or
  -- `vim.ui.select` after) there is no fallback UI for a side-by-side
  -- SEARCH->MARKED->COMPARE flow -- `ui.kit.compare` is the only thing that
  -- draws it. docs/installation.md calls ui.nvim optional for this command
  -- too, so a missing install has to degrade to a clean message rather than
  -- the uncaught `module 'ui.kit' not found` error this used to raise.
  local ok_kit, kit = pcall(require, "ui.kit")
  if not ok_kit or type(kit.compare) ~= "function" then
    notify().error("`:Image compare` needs ui.nvim (optional dependency, not installed) — https://github.com/WKDSteve/ui.nvim")
    return
  end

  require("images.guard").pictures_only(":Image compare")

  local remote, terminal = require("images.remote"), require("images.terminal")

  ---@type table<integer, { item: string, surface: Ui.Kit.Surface }> what each window shows, by window
  local panes = {}
  ---@type table<string, Images.Remote.Net> the pictures from the net, once they are compared
  local nets = {}
  ---@type table<string, string> their files, once loaded
  local loaded = {}
  local list ---@type Images.Remote.Handle|nil the download of both
  -- Filled once both sizes are known: how a picture relates to its partner.
  ---@type table<string, number>
  local scales = {}
  local queued, closed = false, false
  ---@type string[] the two pictures, once both are chosen
  local compared = {}

  --- The file of an entry; nil for a picture from the net that is not loaded.
  ---@param item string
  ---@return string|nil
  local function file_of(item)
    if remote.is_remote(item) then return loaded[item] end
    return item
  end

  --- Show what every open window has to show. All of them each time: a picture cannot be taken off the terminal alone,
  --- so clearing the one the cursor left takes the marked one along.
  local function draw_all()
    if queued then return end
    queued = true
    vim.schedule(function()
      queued = false
      if closed then return end
      terminal.clear()
      for winid, pane in pairs(panes) do
        -- a window that shows another buffer by now is the user's: no picture over that one
        if not vim.api.nvim_win_is_valid(winid) or vim.api.nvim_win_get_buf(winid) ~= pane.surface.bufnr then
          panes[winid] = nil
        else
          local lines = {}
          if not file_of(pane.item) then
            local net = nets[pane.item]
            lines = net and remote.describe(net, "<CR>") or remote.placeholder(pane.item, "comparing it loads it")
          end
          pane.surface:set_lines(require("images.canvas").wrap(lines, vim.api.nvim_win_get_width(winid)))
        end
      end
      for winid, pane in pairs(panes) do
        local file, scale = file_of(pane.item), scales[pane.item]
        if file then
          local position = (scale and scale < 1) and "center" or "full"
          require("images.anchor").draw(winid, position, file, {
            scale = scale,
            keep = true,
            on_done = function(ok)
              if not ok then pcall(pane.surface.set_title, pane.surface, "(cannot be drawn)") end
            end,
          })
        end
      end
    end)
  end

  --- Scale the two to each other, once both are files.
  local function measure()
    local a, b = compared[1], compared[2]
    local file_a, file_b = file_of(a), file_of(b)
    if not (file_a and file_b) then return end
    M.measure(file_a, file_b, function(result)
      scales[a], scales[b] = result.a, result.b
      draw_all()
    end)
  end

  ---@param net Images.Remote.Net
  ---@param path string|nil
  local function answered(net, path)
    -- closed, or asked for again: this answer is nobody's
    if closed or nets[net.url] ~= net then return end
    loaded[net.url] = path
    measure()
    draw_all()
  end

  --- Ask once more for a picture that could not be loaded: the one in the pane of the cursor, else the other one. A
  --- key press is one request, for an address that was chosen here; `images.remote` judges its host as the first time.
  ---@param item string what the pane of the cursor shows
  local function load_again(item)
    for _, each in ipairs({ item, compared[1], compared[2] }) do
      local net = nets[each]
      if net and net.state == "failed" then
        local again = { url = each, state = "idle" }
        nets[each] = again
        remote.load(again, function(path)
          answered(again, path)
        end)
        return draw_all()
      end
    end
  end

  ---@param item string file or address
  ---@param surface Ui.Kit.Surface
  local function render(item, surface)
    panes[surface.winid] = { item = item, surface = surface }
    if next(nets) then -- both are chosen, and one is from the net
      require("lib.nvim.bindings.keymap")("n", "<CR>", function()
        load_again(item)
      end, { buffer = surface.bufnr, nowait = true, record = false }, "images: compare: load a picture again that failed")
    end
    draw_all()
  end

  --- Both picks are made: this is the call for exactly these two pictures.
  ---@param a string file or address
  ---@param b string
  local function on_compare(a, b)
    compared = { a, b }
    local wanted = {} ---@type Images.Remote.Net[]
    for _, item in ipairs(compared) do
      if remote.is_remote(item) and not nets[item] then
        nets[item] = { url = item, state = "idle" }
        wanted[#wanted + 1] = nets[item]
      end
    end
    list = remote.load_all(wanted, answered)
    measure()
  end

  local autocmd = require("lib.nvim.bindings.autocmd")
  local group = autocmd.group("images.compare", true)
  autocmd.create("VimResized", draw_all, {
    group = group,
    desc = "images.compare: the pictures follow the size of the editor",
  })

  kit.compare({
    items = files,
    format_item = function(item)
      return browse.entry(root, item)
    end,
    render = render,
    on_compare = on_compare,
    clear = function()
      require("images.terminal").clear()
    end,
    title = "Compare images: " .. root,
    on_close = function()
      closed = true
      pcall(vim.api.nvim_del_augroup_by_id, group)
      if list then list.cancel() end
      for _, net in pairs(nets) do
        if net.handle then net.handle.cancel() end
      end
      require("images.terminal").clear()
    end,
  })
end

return M
