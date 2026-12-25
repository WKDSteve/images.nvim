---@module 'images.source'
---@brief What ImageMagick is given to read when nobody asked for that file by name.
---@description
--- ImageMagick goes by the content of a file, not by its name: a drawing called `a.png` is read as a drawing, and a
--- drawing may name other files and addresses, which are then looked at. So whatever starts ImageMagick to *show* a
--- picture (a draw, a hover, a gallery, a size for the layout) passes the file through `M.input`:
---
---   * the format is read from the first bytes, here, and handed on as a prefix (`png:/a.png`): ImageMagick then reads
---     the file as that and as nothing else;
---   * a file that starts like no picture known here starts no process, unless it is an SVG by its name;
---   * and an SVG only when it refers to nothing but itself, or the user agreed (`images.svg`).
---
--- The formats below hold pixels only. Containers that can name other files (MVG, MSL, PostScript, PDF, MPC, ...) are
--- left out on purpose.

local M = {}

--- Why a file was not given to ImageMagick. Fixed texts, so that `M.report` knows them.
M.UNKNOWN = "not a picture format known by its first bytes, so ImageMagick is not started for it"

--- How many bytes are read: a PICT says what it is behind the first 512.
local HEAD = 526

--- What a file starts with, and the format that is. Lua patterns on the first bytes.
---@type { [1]: string, [2]: string }[]
local SIGNATURES = {
  { "^\137PNG\r\n\26\n", "png" },
  { "^\255\216\255", "jpeg" },
  { "^GIF8[79]a", "gif" },
  { "^RIFF....WEBP", "webp" },
  { "^BM", "bmp" },
  { "^BA", "bmp" },
  { "^II%*%z", "tiff" },
  { "^MM%z%*", "tiff" },
  { "^II%+%z", "tiff" },
  { "^MM%z%+", "tiff" },
  { "^%z%z\1%z", "ico" },
  { "^%z%z\2%z", "cur" },
  { "^\255\10", "jxl" },
  { "^%z%z%z\12JXL ", "jxl" },
  { "^%z%z%z\12jP  ", "jp2" },
  { "^\255\79\255\81", "j2k" },
  { "^8BPS%z\1", "psd" },
  { "^8BPS%z\2", "psb" },
  { "^qoif", "qoi" },
  { "^\138MNG\r\n\26\n", "mng" },
  { "^\139JNG\r\n\26\n", "jng" },
  { "^DDS ", "dds" },
  { "^v/1\1", "exr" },
  { "^#%?RADIANCE", "hdr" },
  { "^#%?RGBE", "hdr" },
  { "^gimp xcf", "xcf" },
  { "^SIMPLE  =", "fits" },
  { "^SDPX", "dpx" },
  { "^XPDS", "dpx" },
  { "^farbfeld", "ff" },
  { "^P[14]%s", "pbm" },
  { "^P[25]%s", "pgm" },
  { "^P[36]%s", "ppm" },
  { "^P7\n", "pam" },
  { "^\1\218[%z\1][\1\2]", "sgi" },
  { "^\89\166\106\149", "sun" },
  { "^/%* XPM", "xpm" },
  { "^AT&TFORM", "djvu" },
  { "^id=ImageMagick%s", "miff" },
  -- pictures of a camera with a signature of their own
  { "^FUJIFILMCCD%-RAW", "raf" },
  { "^IIU%z", "rw2" },
  { "^IIR[OS]", "orf" },
  { "^MMOR", "orf" },
  { "^%zMRM", "mrw" },
  { "^II\26%z%z%zHEAPCCDR", "crw" },
  { "^FOVb", "x3f" },
}

--- Pictures of a camera that start like a TIFF: only the name says which one it is.
---@type table<string, true>
local CAMERA = {}
for _, ext in ipairs({ "3fr", "arw", "cr2", "dcr", "dng", "erf", "iiq", "k25", "kdc", "mef", "nef", "nrw", "pef", "sr2", "srf" }) do
  CAMERA[ext] = true
end

--- The brands of the ISO container (`ftyp`) that hold a still picture.
---@type table<string, string>
local BRANDS = {
  avif = "avif",
  avis = "avif",
  heic = "heic",
  heix = "heic",
  heim = "heic",
  heis = "heic",
  hevc = "heic",
  hevx = "heic",
  mif1 = "heic",
  msf1 = "heic",
  miaf = "heic",
  ["crx "] = "cr3",
}

---@param path string
---@return string
local function extension(path)
  return (path:match("%.([%w]+)$") or ""):lower()
end

--- AVIF or HEIC: by the main brand, and `mif1`/`msf1` (either of them) by the ones after it.
---@param head string
---@return string|nil
local function iso_media(head)
  if head:sub(5, 8) ~= "ftyp" then return nil end
  local main = head:sub(9, 12)
  if main == "mif1" or main == "msf1" then
    for at = 17, math.min(#head, head:byte(3) * 256 + head:byte(4)) - 3, 4 do
      if BRANDS[head:sub(at, at + 3)] == "avif" then return "avif" end
    end
  end
  return BRANDS[main]
end

--- The formats without a signature: the name has to say it, and the header has to make sense as one.
---@param head string
---@param ext string
---@return string|nil
local function unsigned(head, ext)
  if #head < 18 then return ext == "xbm" and head:find("^#define%s") and "xbm" or nil end
  local b = { head:byte(1, 18) }
  if ext == "tga" or ext == "icb" or ext == "vda" or ext == "vst" then
    local kinds = { [1] = true, [2] = true, [3] = true, [9] = true, [10] = true, [11] = true }
    local depths = { [8] = true, [15] = true, [16] = true, [24] = true, [32] = true }
    if b[2] <= 1 and kinds[b[3]] and depths[b[17]] then return "tga" end
  elseif ext == "pcx" then
    if b[1] == 10 and b[2] <= 5 and b[3] <= 1 then return "pcx" end
  elseif ext == "wbmp" then
    if b[1] == 0 and b[2] == 0 then return "wbmp" end
  elseif ext == "pict" or ext == "pct" then
    -- behind 512 bytes of the program that wrote it, the size and the frame
    local version = head:sub(523, 526)
    if version == "\0\17\2\255" or version:find("^\17\1") then return "pict" end
  elseif ext == "xbm" then
    if head:find("^#define%s") then return "xbm" end
  end
  return nil
end

--- The format of a picture that starts with `head`, as ImageMagick names it.
---@param head string the first bytes, `HEAD` are enough
---@param ext string|nil the extension of its name, lower case
---@return string|nil format nil: no picture known here
function M.format_of(head, ext)
  ext = ext or ""
  -- First: a TGA of plain colours starts like the pointer of a mouse.
  local named = unsigned(head, ext)
  if named then return named end
  for _, signature in ipairs(SIGNATURES) do
    if head:find(signature[1]) then
      if signature[2] == "tiff" and CAMERA[ext] then return ext end
      return signature[2]
    end
  end
  return iso_media(head)
end

--- The format of the file at `path`, from its first bytes.
---@param path string
---@return string|nil
function M.format(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local head = f:read(HEAD)
  f:close()
  return head and M.format_of(head, extension(path)) or nil
end

--- `path` as ImageMagick may read it to show it: with the format in front.
---@param path string absolute path
---@return string|nil input nil: ImageMagick is not to be started for this file
---@return string|nil why
function M.input(path)
  local format = M.format(path)
  if format then return format .. ":" .. path end
  local svg = require("images.svg")
  if svg.is_svg(path) then
    local why = svg.held(path)
    if why then return nil, why end
    return "svg:" .. path
  end
  -- A file that is gone is for ImageMagick, or whoever asked first, to report.
  if not vim.uv.fs_stat(path) then return path end
  return nil, M.UNKNOWN
end

--- What ImageMagick is given to read where the result is a new file: the format in front when the first bytes say it.
--- A file they say nothing about goes as it is, so that ImageMagick reads what it always read, but only when nothing
--- speaks against it: see `images.svg.held_to_write`. The commands of the user ask first (`images.svg.admit_write`),
--- so a reason here is for a caller that did not, or for a file that changed after the question.
---@param path string absolute path
---@return string|nil input nil: not to be read
---@return string|nil why
function M.to_write(path)
  local format = M.format(path)
  if format then return format .. ":" .. path end
  local why = require("images.svg").held_to_write(path)
  if why then return nil, why end
  return path
end

--- Tell the user that a picture was not shown: a file left alone on purpose is a note, everything else an error.
---@param notify table the notifier of the caller
---@param why string
---@return nil
function M.report(notify, why)
  local svg = require("images.svg")
  if why == M.UNKNOWN or why == svg.OUTSIDE or why == svg.UNCLEAR then return notify.info("not shown: " .. why) end
  notify.error(why)
end

return M
