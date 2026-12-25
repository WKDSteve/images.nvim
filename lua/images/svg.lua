---@module 'images.svg'
---@brief Whether an SVG stands on its own, and the question when it does not.
---@description
--- An SVG can name other files and addresses: a picture beside it, a style sheet, a path on another computer. What
--- converts it may look at them. So an SVG is only converted unasked when it refers to nothing but itself: parts of its
--- own (`#id`) and raster pictures it carries inside (`data:image/png;base64,...`).
---
--- `M.held` reads the text of the file and is strict: a file beside it counts as outside, and whatever cannot be read
--- with certainty (compressed, UTF-16, encoded letters in a reference, markup that is not well-formed, a very large
--- file) is unclear and held as well. The one address that does not count is that of a DOCTYPE of the W3C, see
--- `DOCTYPES`. That is a rule about what happens by itself, no judgement of the
--- file: a command for this one picture asks (`M.admit`), and one that was given its name does not even ask.
---
--- A yes is for the file as it was then, until Neovim ends. The PNG made from it stays in the cache and is shown
--- without a question later: showing it reads nothing but that PNG.

local M = {}

--- Why an SVG was not converted. Fixed texts, see `images.source.report`.
M.OUTSIDE = "this SVG refers to something outside itself (`:Image show` asks about it)"
M.UNCLEAR = "this SVG cannot be checked for references to other files (`:Image show` asks about it)"

--- Larger files are not read for this.
M.MAX_BYTES = 8 * 1024 * 1024

---@param path string
---@return boolean
function M.is_svg(path)
  return path:lower():find("%.svgz?$") ~= nil
end

-- ── the DOCTYPE ──────────────────────────────────────────────────────────────

--- The DOCTYPEs that programs write in front of an ordinary SVG: the name the W3C gave each version, and the address it
--- gave to that name (SVG 1.0 and 1.1, section "SVG Namespace, Public Identifier and System Identifier"; Mobile SVG
--- Profiles, the head of each DTD), without `http:` or `https:`.
---
--- Only these pairs are let through. What converts an SVG does not fetch the address: neither librsvg nor
--- ImageMagick's own reader tells libxml2 to load a DTD.
---@type table<string, string>
local DOCTYPES = {
  ["-//W3C//DTD SVG 1.0//EN"] = "//www.w3.org/TR/2001/REC-SVG-20010904/DTD/svg10.dtd",
  ["-//W3C//DTD SVG 1.1//EN"] = "//www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd",
  ["-//W3C//DTD SVG 1.1 Basic//EN"] = "//www.w3.org/Graphics/SVG/1.1/DTD/svg11-basic.dtd",
  ["-//W3C//DTD SVG 1.1 Tiny//EN"] = "//www.w3.org/Graphics/SVG/1.1/DTD/svg11-tiny.dtd",
}

--- The end of a DOCTYPE of the W3C that starts at `from`, one without declarations of its own.
---@param text string
---@param from integer
---@return integer|nil stop nil when it is any other
local function known_doctype(text, from)
  local _, stop, _, name, _, address =
    text:find("^<!DOCTYPE%s+svg%s+PUBLIC%s+([\"'])([^\"'<>]*)%1%s+([\"'])([^\"'<>]*)%3%s*>", from)
  local known = stop and DOCTYPES[name]
  if known and (address == "http:" .. known or address == "https:" .. known) then return stop end
  return nil
end

-- ── references ───────────────────────────────────────────────────────────────

local NAMED = { quot = '"', apos = "'", amp = "&", lt = "<", gt = ">" }

--- The text behind the five names XML has for its own signs. Numbered characters stay as they are.
---@param text string
---@return string
local function unescape(text)
  return (text:gsub("&(%a+);", NAMED))
end

--- Whether a text has a character by its number that could hide a letter of a reference. A line break, and a letter
--- outside ASCII (an umlaut in a label), cannot.
---@param text string
---@return boolean
local function hides_ascii(text)
  for hex, digits in text:gmatch("&#([xX]?)(%x+);") do
    local code = tonumber(digits, hex ~= "" and 16 or 10)
    if not code or (code > 32 and code < 128) then return true end
  end
  return text:gsub("&#[xX]?%x+;", ""):find("&#", 1, true) ~= nil
end

--- Whether a text uses a name of its own (`&name;`), which only a DOCTYPE can give.
---@param text string
---@return boolean
local function names_unknown(text)
  for name in text:gsub("&#", ""):gmatch("&([^;%s&]*)") do
    if not NAMED[name] then return true end
  end
  return false
end

---@param value string without escapes
---@return string|nil why
local function check_href(value)
  if value:find("^#[^%s]*$") then return nil end
  local kind, data = value:match("^data:image/([%w%-%.%+]+);base64,(.*)$")
  local raster = { png = true, jpeg = true, jpg = true, gif = true, webp = true, bmp = true }
  if not (kind and raster[kind:lower()]) then return M.OUTSIDE end
  -- What it says it is, and what it is, are two things.
  local start = data:sub(1, 200):gsub("&#[xX]?%x+;", ""):gsub("%s", ""):sub(1, 64)
  local ok, head = pcall(vim.base64.decode, start:sub(1, #start - #start % 4))
  if ok and raster[require("images.source").format_of(head) or ""] then return nil end
  return M.UNCLEAR
end

--- A style: a `style` attribute, a presentation attribute, or what a `<style>` holds.
---@param value string without escapes
---@param style boolean an escape of CSS can only hide a letter where CSS is read
---@return string|nil why
local function check_style(value, style)
  if style and value:find("\\", 1, true) then return M.UNCLEAR end
  local text = value:lower()
  if text:find("@import", 1, true) then return M.OUTSIDE end
  for _, name in ipairs({ "image%-set", "image", "src" }) do
    if style and text:find("%f[%w]" .. name .. "%(") then return M.OUTSIDE end
  end
  local from = 1
  while true do
    local _, open = text:find("url%(", from)
    if not open then return nil end
    if not text:find("^%s*[\"']?#", open + 1) then return M.OUTSIDE end
    from = open + 1
  end
end

--- One attribute.
---@param name string with its prefix
---@param raw string as written
---@return string|nil why
local function check_attribute(name, raw)
  local prefix, own = name:lower():match("^(.-):?([^:]*)$")
  if own == "href" or own == "src" then
    local value = unescape(raw)
    if value:find("^data:") then return check_href(value) end
    if raw:find("&", 1, true) and value:find("^#") then return M.UNCLEAR end
    return check_href(value)
  end
  if names_unknown(raw) then return M.UNCLEAR end
  -- an animation can set a reference
  if own == "attributename" and unescape(raw):lower():find("href", 1, true) then return M.OUTSIDE end
  if own == "base" and prefix ~= "" then return M.OUTSIDE end
  -- ImageMagick takes `path` for the address of a picture too; everywhere else it holds the points of a line.
  if own == "path" and not raw:find("^[MmLlHhVvCcSsQqTtAaZzEe%d%s%.,%+%-]*$") then return M.OUTSIDE end
  if raw:find("&#", 1, true) and hides_ascii(raw) and prefix == "" then return M.UNCLEAR end
  -- an escape is only looked for where a reference could stand; a program's own `x:file="C:\a.png"` is none
  local style = own == "style" or (prefix == "" and raw:find("(", 1, true) ~= nil)
  return check_style(unescape(raw), style)
end

--- The attributes of a tag.
---@param text string between the name and the end of the tag
---@return string|nil why
local function check_attributes(text)
  local at = 1
  while true do
    local _, stop, name, quote = text:find("^%s+([^%s=\"'<>/]+)%s*=%s*([\"'])", at)
    if not stop then break end
    local close = text:find(quote, stop + 1, true)
    if not close then return M.UNCLEAR end
    local value = text:sub(stop + 1, close - 1)
    if value:find("<", 1, true) then return M.UNCLEAR end
    local why = check_attribute(name, value)
    if why then return why end
    at = close + 1
  end
  return not text:find("^%s*$", at) and M.UNCLEAR or nil
end

--- The end of a tag that starts at `from`: the first `>` outside quotes.
---@param text string
---@param from integer
---@return integer|nil
local function tag_end(text, from)
  local at = from
  while true do
    local stop = text:find("[>\"']", at)
    if not stop then return nil end
    local sign = text:sub(stop, stop)
    if sign == ">" then return stop end
    at = text:find(sign, stop + 1, true)
    if not at then return nil end
    at = at + 1
  end
end

--- Whether the text of an SVG refers to nothing but itself.
---@param text string
---@return string|nil why nil: it stands on its own; else `M.OUTSIDE` or `M.UNCLEAR`
function M.check(text)
  text = text:gsub("^\239\187\191", "")
  -- compressed, UTF-16, UTF-32, or no text at all
  if text:find("%z") or not text:find("^%s*<") then return M.UNCLEAR end
  local encoding = text:match("^%s*<%?xml%s[^>]-encoding%s*=%s*[\"']([^\"']*)")
  if encoding then
    encoding = encoding:lower()
    -- the ones in which the signs of the markup are what they are in ASCII
    if
      not (
        encoding == "utf-8"
        or encoding == "us-ascii"
        or encoding:find("^iso%-8859%-%d+$")
        or encoding:find("^windows%-125%d$")
      )
    then
      return M.UNCLEAR
    end
  end

  local at, root, style = 1, nil, nil ---@type integer, string|nil, string[]|nil
  local doctype = false
  while true do
    local open = text:find("<", at, true)
    local between = text:sub(at, (open or #text + 1) - 1)
    if style then style[#style + 1] = between end
    if names_unknown(between) then return M.UNCLEAR end
    if not open then break end

    if text:find("^<!%-%-", open) then
      local dashes = text:find("--", open + 4, true)
      if not dashes or text:sub(dashes + 2, dashes + 2) ~= ">" then return M.UNCLEAR end
      at = dashes + 3
    elseif text:find("^<!%[CDATA%[", open) then
      local from, stop = text:find("]]>", open + 9, true)
      if not from then return M.UNCLEAR end
      if style then style[#style + 1] = text:sub(open + 9, from - 1) end
      at = stop + 1
    elseif text:find("^<!", open) then
      -- any other DOCTYPE names a file, or can hold an ENTITY; a second one, or one behind the root, is no SVG
      local stop = not (doctype or root) and known_doctype(text, open)
      if not stop then return M.OUTSIDE end
      doctype = true
      at = stop + 1
    elseif text:find("^<%?", open) then
      local _, stop = text:find("?>", open + 2, true)
      if not stop then return M.UNCLEAR end
      if text:sub(open + 2, stop):lower():find("^xml%-stylesheet") then return M.OUTSIDE end
      at = stop + 1
    else
      local stop = tag_end(text, open + 1)
      if not stop then return M.UNCLEAR end
      local slash, name, rest = text:sub(open + 1, stop - 1):match("^(/?)([%w_:][^%s/>\"'=<]*)(.*)$")
      if not name then return M.UNCLEAR end
      local own = name:lower():match("[^:]*$")
      if slash == "/" then
        if not rest:find("^%s*$") then return M.UNCLEAR end
        if style then
          if own ~= "style" then return M.UNCLEAR end
          local css = table.concat(style)
          if hides_ascii(css) then return M.UNCLEAR end
          local why = check_style(unescape(css), true)
          if why then return why end
          style = nil
        end
      else
        if style then return M.UNCLEAR end
        root = root or own
        if root ~= "svg" then return M.UNCLEAR end
        local empty = rest:sub(-1) == "/"
        local why = check_attributes(empty and rest:sub(1, -2) or rest)
        if why then return why end
        if own == "style" and not empty then style = {} end
      end
      at = stop + 1
    end
  end
  if style or not root then return M.UNCLEAR end
  return nil
end

-- ── files ────────────────────────────────────────────────────────────────────

--- The answers for files looked at before, by path and version. See `images.pixels` for the TTL.
local answers = require("lib.nvim.cache.memory").namespace("images.svg", { ttl = 300 })

--- What the user agreed to, by path and version, until Neovim ends.
---@type table<string, true>
local agreed = {}

---@param path string
---@return string|nil key nil when the file is gone
---@return uv.fs_stat.result|nil stat
local function key_of(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then return nil end
  return path .. ":" .. require("images.cache").version(stat), stat
end

--- Why the SVG at `path` is not to be converted unasked.
---@param path string absolute path
---@return string|nil why nil: it stands on its own, or the user agreed to this version of it
function M.held(path)
  local key, stat = key_of(path)
  if not (key and stat) or agreed[key] then return nil end
  local known = answers.get(key)
  if known ~= nil then return known or nil end
  local why
  if stat.size > M.MAX_BYTES then
    why = M.UNCLEAR
  else
    local text = require("lib.nvim.fs.read")(path)
    why = not text and M.UNCLEAR or M.check(text)
  end
  answers.set(key, why or false)
  return why
end

--- Why a file whose first bytes are those of no known picture is not to be read for a new file without a question.
--- An SVG is told by its text here, whatever it is called: that is how ImageMagick tells it.
---@param path string absolute path
---@return string|nil why nil: an SVG that stands on its own, a yes for this version of the file, or no file at all
function M.held_to_write(path)
  local key = key_of(path)
  if not key or agreed[key] then return nil end
  if M.is_svg(path) then return M.held(path) end
  local fd = io.open(path, "rb")
  local head = fd and fd:read(256) or ""
  if fd then fd:close() end
  if head:gsub("^\239\187\191", ""):find("^%s*<") then return M.held(path) end
  return require("images.source").UNKNOWN
end

--- Ask about files, "No" being the default, and call `go` after a yes that still fits: every file as it was.
---@param question string
---@param yes string label of the yes
---@param title string
---@param failed string what the messages begin with ("not shown")
---@param why string the reason in the message when nobody can be asked
---@param paths string[] files that are there
---@param go fun(): any
---@return boolean asked false when nobody can be asked
local function ask(question, yes, title, failed, why, paths, go)
  local keys = vim.tbl_map(key_of, paths)
  local shown = vim.fn.strtrans(paths[1])
  local notify = require("lib.nvim.notify").create("[images]")
  local ok_dialog, dialog = pcall(require, "lib.nvim.ui.dialog")
  if #vim.api.nvim_list_uis() == 0 or not (ok_dialog and dialog.yesno) then
    notify.warn(("%s, nobody can be asked: %s\n%s"):format(failed, why, shown))
    return false
  end
  dialog.yesno(question, yes, function(answer)
    if answer ~= true then return end
    for i, path in ipairs(paths) do
      if key_of(path) ~= keys[i] then
        return notify.warn(("%s, the file has changed meanwhile: %s"):format(failed, vim.fn.strtrans(path)))
      end
    end
    for _, key in ipairs(keys) do
      agreed[key] = true
    end
    go()
  end, { unprompted = true, kind = "warn", title = title })
  return true
end

--- Why `M.admit` would ask about the picture at `path`.
---@param path string absolute path of any picture
---@return string|nil why nil: nothing speaks against showing it
function M.asks(path)
  if not M.is_svg(path) or not require("images.proc").has_magick() or not key_of(path) then return nil end
  local input, why = require("images.source").input(path)
  if input then return nil end
  -- converted before: a terminal is sent that PNG
  if require("images.convert").converted(path) and not require("images.ascii").wanted() then return nil end
  return why
end

--- For a command of the user that shows the picture at `path`: call `go` when nothing speaks against it, or after a
--- yes. "No" is the default.
---@param path string absolute path of any picture
---@param typed boolean|nil the user gave the command this very name: that is the yes
---@param go fun(): any
---@return any result what `go` returned; true while the question is open, false when nobody can be asked
function M.admit(path, typed, go)
  if typed then
    local key = M.is_svg(path) and require("images.proc").has_magick() and key_of(path)
    if key and not require("images.source").input(path) then agreed[key] = true end
    return go()
  end
  local why = M.asks(path)
  if not why then return go() end

  local reason = why == M.OUTSIDE and "This SVG refers to something outside itself, which may be looked at:"
    or "This SVG cannot be checked for references to other files, which may be looked at:"
  return ask(
    ("%s\n%s\nConvert and show it?"):format(reason, vim.fn.strtrans(path)),
    "show it",
    "SVG with references",
    "not shown",
    why,
    { path },
    go
  )
end

--- For a command of the user that makes a new file of the pictures at `paths`: call `go` when nothing speaks against
--- reading them, or after a yes. Nothing is written before that, and after a No nothing at all.
---@param paths string[] absolute paths
---@param typed boolean|nil the user gave the command this very name: that is the yes
---@param go fun(): any
---@return any result what `go` returned; true while the question is open, false when nobody can be asked
function M.admit_write(paths, typed, go)
  if not require("images.proc").has_magick() and not require("images.convert").pdfport() then return go() end
  local held, why = {}, nil ---@type string[], string|nil
  for _, path in ipairs(paths) do
    local input, reason = require("images.source").to_write(path)
    if not input then
      held[#held + 1] = path
      why = why or reason
    end
  end
  if #held == 0 then return go() end
  if typed then
    for _, path in ipairs(held) do
      agreed[key_of(path) or path] = true
    end
    return go()
  end
  local reasons = {
    [M.OUTSIDE] = "This SVG refers to something outside itself, which may be looked at:",
    [M.UNCLEAR] = "This SVG cannot be checked for references to other files, which may be looked at:",
  }
  local reason = reasons[why] or "This is no picture known by its first bytes, ImageMagick decides how to read it:"
  local more = #held > 1 and ("\nand %d more like this"):format(#held - 1) or ""
  return ask(
    ("%s\n%s%s\nRead it and write the new file?"):format(reason, vim.fn.strtrans(held[1]), more),
    "go on",
    "Not read unasked",
    "nothing written",
    tostring(why),
    held,
    go
  )
end

return M
