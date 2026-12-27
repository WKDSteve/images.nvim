---@module 'images.remote'
---@brief Download and cache an image from an http(s) URL.
---@description
--- Off by default: otherwise a markdown document containing a remote image
--- link would fire an outbound network request on a mere hover — exactly the
--- behaviour mail clients have blocked by default for years on privacy grounds
--- ("load external images"). `display.remote.enabled = true` turns it on
--- deliberately.
---
--- **One request needs one explicit call for exactly that picture**: `:Image
--- show`/hover/`zen` on it, choosing it in a picker, comparing it, or the load
--- key on its placeholder in the gallery and the zen window (the gallery has
--- one more key, for all of its pictures). Listing, moving
--- through a list, previews and counting never ask the network: there a remote
--- picture is its address (`M.placeholder`), also when it lies in the cache.
---
--- Every view downloads through `M.fetch`, so the limits below hold for all of
--- them. An address is shown through `M.label` only: it may carry a password
--- or a token.

local M = {}

--- Whether `target` looks like a downloadable remote URL. Deliberately http(s)
--- only — other schemes (`ftp://`, `file://`, …) would need different tools and
--- are not the practical case for markdown image links.
---@param target string
---@return boolean
function M.is_remote(target)
  return target:match("^https?://") ~= nil
end

---@return ImagesNvim.Config
local function cfg()
  return require("images.config").get()
end

local DISABLED_ERR = "remote images are disabled (`display.remote.enabled = true` to turn them on)"

--- The address as it may be shown (a title, a message, a list): without user
--- and password, query, fragment and path parameters, any of which can be a
--- secret. `?…` says that something was left out.
---@param url string
---@return string
function M.label(url)
  local scheme, authority, path = url:match("^(%a[%w+.-]*://)([^/?#\\]*)([^?#]*)")
  if not scheme then return "(address)" end
  authority = authority:gsub("^.*@", "")
  -- Behind the host only a port may follow. Anything else is an address nobody can take apart for certain (a
  -- password with a `/` in it), so none of it is shown.
  local bare = authority:gsub("%[.*%]", "")
  local host = bare:gsub(":%d*$", "")
  if host:find(":", 1, true) or (host ~= bare and path:find("@", 1, true)) then return scheme .. "…" end
  local shown_path = path:gsub(";[^/]*", "")
  local cut = shown_path ~= path or url:find("[?#]") ~= nil
  local text = scheme .. authority .. shown_path .. (cut and "?…" or "")
  return (text:gsub("%c", "?"))
end

--- `text` with every address in it replaced by its `M.label`.
---@param text string
---@return string
function M.scrub(text)
  return (text:gsub("%a[%w+.-]*://%S+", M.label))
end

--- What stands in for a picture that is not loaded, one entry per line.
---@param url string
---@param how string|nil how to load it, e.g. "<CR> loads it"
---@return string[]
function M.placeholder(url, how)
  if not cfg().display.remote.enabled then return { M.label(url), DISABLED_ERR } end
  return { M.label(url), "a picture from the net, not loaded", how }
end

--- The last part of a picture's name, for a title: of a file its name, of an address what may be shown of it.
---@param picture string file or address
---@return string
function M.tail(picture)
  if not M.is_remote(picture) then return vim.fn.fnamemodify(picture, ":t") end
  local label = M.label(picture)
  local name = label:match("([^/]+)$") or ""
  return (name == "" or name:find("^?")) and label or name
end

--- A picture from the net in a window that waits for it.
---@class Images.Remote.Net
---@field url string
---@field state "idle"|"loading"|"failed"
---@field err string|nil
---@field typed boolean|nil the user gave this very address: an SVG with references is not asked about (`images.svg`)
---@field handle Images.Remote.Handle|nil the running download

--- What a window writes in place of the picture `net`, one entry per line.
---@param net Images.Remote.Net
---@param key string|nil the key that loads it, when there is one
---@return string[]
function M.describe(net, key)
  if net.state == "loading" then return { M.label(net.url), "loading …" } end
  if net.state == "failed" and cfg().display.remote.enabled then
    return { M.label(net.url), "not loaded: " .. (net.err or "no reason given"), key and (key .. " tries again") or nil }
  end
  return M.placeholder(net.url, key and (key .. " loads it") or nil)
end

--- Ask for the picture `net` stands for and keep its state. `on_change(path)` runs when the answer is there, without
--- a path when it failed; it may run before this returns (a picture in the cache).
---
--- An SVG that refers to other files is asked about, as `:Image show` does: until the yes it counts as failed, with
--- the reason, and `on_change` runs once more after it. Whoever has let go of `net` by then has to ignore that call.
---@param net Images.Remote.Net
---@param on_change fun(path: string|nil)
---@param quiet boolean|nil do not ask: such an SVG only counts as failed
---@return nil
function M.load(net, on_change, quiet)
  net.state, net.err = "loading", nil
  local answered = false
  local handle = M.fetch(net.url, function(path, err)
    answered = true
    net.handle = nil
    if not path then
      net.state, net.err = "failed", err
      return on_change(nil)
    end
    local svg = require("images.svg")
    local why = not net.typed and svg.asks(path) or nil
    if why then
      net.state, net.err = "failed", why
      on_change(nil)
      if quiet then return end
    end
    svg.admit(path, net.typed, function()
      net.state, net.err = "loading", nil
      on_change(path)
    end)
  end)
  if not answered then net.handle = handle end
end

--- Downloads of one list that run at the same time.
local LIST_AT_ONCE = 4

--- Ask for several pictures the user has called for together: `LIST_AT_ONCE` at a time, each with the limits and the
--- check of its host that `M.fetch` has for one. More than one shows its progress (`lib.nvim.progress`); a single one
--- is told by the window it belongs to.
---
--- `on_change(net, path)` runs once for each, without a path when it failed or the user stopped the list from the
--- progress display. It does not run for one that was cancelled by its own `net.handle` or by the handle returned here.
--- An SVG with references is left out with the reason and not asked about: a list is no call for that one.
---@param nets Images.Remote.Net[]
---@param on_change fun(net: Images.Remote.Net, path: string|nil)
---@return Images.Remote.Handle all stops what runs and drops what still waits
function M.load_all(nets, on_change)
  local waiting = vim.list_slice(nets) ---@type Images.Remote.Net[]
  local open = {} ---@type table<Images.Remote.Net, true> not answered yet
  local active, settled, loaded, stopped, pumping = 0, 0, 0, false, false
  local progress = #nets > 1 and require("lib.nvim.progress").create({ title = "[images]" }) or nil

  local function report()
    if not progress then return end
    if settled < #nets then return progress:update({ text = "loading pictures", current = settled, total = #nets }) end
    if stopped then return progress:cancel("loading stopped") end
    progress:finish(("%d of %d pictures loaded"):format(loaded, #nets))
  end

  local pump

  --- Raise on its own: the list goes on, and nothing is swallowed. The words may name an address.
  ---@param why any
  local function raise_later(why)
    local text = M.scrub(tostring(why))
    vim.schedule(function()
      error(text, 0)
    end)
  end

  --- Give `net` up: no answer, no request.
  ---@param net Images.Remote.Net
  ---@param handle Images.Remote.Handle|nil its running download
  local function give_up(net, handle)
    if not open[net] then return end
    open[net] = nil
    net.state, net.handle = "idle", nil
    settled = settled + 1
    if handle then
      active = active - 1
      handle.cancel()
    end
    report()
    pump()
  end

  ---@param net Images.Remote.Net
  local function start(net)
    active = active + 1
    M.load(net, function(path)
      if not open[net] then return end
      open[net] = nil
      active, settled, loaded = active - 1, settled + 1, loaded + (path and 1 or 0)
      report()
      -- before the answer is given: one that raises does not stop the rest
      pump()
      on_change(net, path)
    end, true)
    local handle = net.handle
    if open[net] and handle then net.handle = {
      cancel = function()
        give_up(net, handle)
      end,
    } end
  end

  pump = function()
    if pumping then return end
    pumping = true
    while active < LIST_AT_ONCE and #waiting > 0 do
      local net = table.remove(waiting, 1)
      if open[net] then
        -- A picture from the cache is answered from in here: a receiver that raises must not leave the list standing.
        local ok, err = pcall(start, net)
        if not ok then
          raise_later(err)
          -- Still open: the download never got going. Its slot is free again and it counts as failed. Else the receiver
          -- of an answer from the cache raised, and that picture is settled already.
          if open[net] then
            open[net] = nil
            active, settled = active - 1, settled + 1
            net.state, net.err, net.handle = "failed", M.scrub(tostring(err)), nil
            report()
            local told, again = pcall(on_change, net, nil)
            if not told then raise_later(again) end
          end
        end
      end
    end
    pumping = false
  end

  --- What waits goes first, or stopping one would start the next.
  ---@param tell boolean
  local function stop_all(tell)
    waiting, stopped = {}, true
    for _, net in ipairs(nets) do
      if open[net] then
        if net.handle then net.handle.cancel() end
        if tell then
          -- one that raises must not leave the others running
          local told, why = pcall(on_change, net, nil)
          if not told then raise_later(why) end
        end
      end
    end
  end

  for _, net in ipairs(nets) do
    open[net] = true
    net.state, net.err = "loading", nil
    net.handle = {
      cancel = function()
        give_up(net)
      end,
    }
  end
  if progress then progress:on_cancel(function()
    stop_all(true)
  end) end
  if #nets > 0 then report() end
  pump()
  return {
    cancel = function()
      stop_all(false)
    end,
  }
end

---@return string
local function cache_dir()
  local dir = vim.fn.stdpath("cache") .. "/images.nvim/remote"
  require("lib.nvim.fs.mkdirp")(dir)
  require("images.cache").schedule_sweep()
  return dir
end

--- Cache path for a URL: a hash of the URL, with the extension taken from the
--- path component (without query/fragment) where recognisable. WezTerm detects
--- the image format from the bytes anyway; the extension is needed only so
--- that a `.svg` URL is still recognised as SVG after download and converted
--- (see `images.convert` and `images.terminal`'s draw path).
---
--- What is downloaded while private hosts are allowed lies under a name of its
--- own: a cache hit cannot tell any more which address a name resolved to or
--- where a redirect led, so such an entry is only served while they are allowed.
---@param url string
---@param private boolean downloaded with `display.remote.allow_private_hosts`
---@return string
local function cache_path(url, private)
  local key = vim.fn.sha256(url)
  local path_part = url:gsub("[?#].*$", "")
  local ext = path_part:match("%.([%w]+)$")
  return cache_dir() .. "/" .. key .. (private and "-private" or "") .. (ext and ("." .. ext:lower()) or "")
end

--- A configured positive number, made safe to divide/format below (ERR-22):
--- `(c.timeout_ms or 10000) / 1000` throws for a non-number `timeout_ms`
--- (reproduced with a boolean, a string and a table — "attempt to perform
--- arithmetic on a ... value") since `or` only substitutes on `nil`/`false`,
--- not on a wrong type. `>= 1` also rejects 0/negative, which would divide
--- down to a `timeout_s` of 0 before `math.max(1, ...)` masks it, or pass a
--- negative/zero byte quota straight through to curl/wget.
---@param value any
---@param default number
---@return number
local function valid_positive(value, default)
  if type(value) == "number" and value == value and value >= 1 then return value end
  return default
end

-- ── Which hosts a document may make the editor talk to ──────────────────────
--
-- A markdown file decides the URL, so the URL is untrusted. Without a check it
-- can point the editor at localhost, the router or a cloud metadata endpoint.
-- Everything below works on spellings, because that is all there is before the
-- connection is made -- except `check_host`, which also asks the resolver.

local MAX_REDIRECTS = 5

local PRIVATE_ERR = "refusing to fetch a local/private address (`display.remote.allow_private_hosts = true` to allow)"

--- The host part of an http(s) URL, lower-cased, without userinfo and port;
--- IPv6 literals come back without their brackets. `nil` for anything a
--- parser could read differently from curl (backslashes, whitespace, control
--- characters in the authority) -- those are refused rather than guessed at.
---@param url string
---@return string|nil
local function url_host(url)
  local authority = url:match("^https?://([^/?#]*)")
  if not authority or authority:find("[%s%c\\]") then return nil end
  authority = authority:gsub("^.*@", "")
  local bracketed = authority:match("^%[([^%]]*)%]")
  local host = bracketed or authority:gsub(":%d*$", "")
  return host:lower()
end

---@param p string
---@return boolean
local function looks_numeric(p)
  return p:match("^%d+$") ~= nil or p:match("^0[xX]%x*$") ~= nil
end

--- One component of an `inet_aton`-style address: `0x1f` hex, `017` octal,
--- otherwise decimal. `nil` for an invalid one such as `08`.
---@param p string
---@return number|nil
local function numeric_part(p)
  if p:match("^0[xX]%x*$") then return tonumber(p:sub(3), 16) or 0 end
  if p:match("^0[0-7]*$") then return tonumber(p, 8) or 0 end
  if p:match("^[1-9]%d*$") then return tonumber(p) end
  return nil
end

--- An IPv4 address in any spelling curl and the system resolver accept:
--- `127.0.0.1`, `127.1`, `2130706433`, `0x7f.1`, `0177.0.0.1`.
---@param host string
---@return number|nil address 32-bit value
---@return boolean numeric the host is made of such components at all; with `address == nil` that means "numeric but invalid" and is refused
local function parse_v4(host)
  local parts = vim.split(host, ".", { plain = true })
  for _, p in ipairs(parts) do
    if not looks_numeric(p) then return nil, false end
  end
  if #parts > 4 then return nil, true end
  local value = 0
  for i, p in ipairs(parts) do
    local v = numeric_part(p)
    if not v then return nil, true end
    if i < #parts then
      if v > 255 then return nil, true end
      value = value + v * 256 ^ (4 - i)
    else
      if v >= 256 ^ (5 - #parts) then return nil, true end
      value = value + v
    end
  end
  return value, true
end

---@param n number 32-bit address
---@return boolean
local function v4_is_private(n)
  local a = math.floor(n / 16777216)
  local b = math.floor(n / 65536) % 256
  return a == 0 -- "this network"
    or a == 10
    or a == 127
    or (a == 100 and b >= 64 and b <= 127) -- CGNAT
    or (a == 169 and b == 254) -- link-local, cloud metadata
    or (a == 172 and b >= 16 and b <= 31)
    or (a == 192 and b == 168)
    or a >= 224 -- multicast, reserved, broadcast
end

--- An IPv6 literal as eight 16-bit groups, `nil` when malformed.
---@param s string
---@return integer[]|nil
local function parse_v6(s)
  local tail = s:match("(%d+%.%d+%.%d+%.%d+)$")
  if tail then
    local n = parse_v4(tail)
    if not n then return nil end
    s = s:sub(1, #s - #tail) .. ("%x:%x"):format(math.floor(n / 65536), n % 65536)
  end

  ---@param str string
  ---@return integer[]|nil
  local function groups(str)
    local list = {}
    if str == "" then return list end
    for g in (str .. ":"):gmatch("([^:]*):") do
      if not g:match("^%x%x?%x?%x?$") then return nil end
      list[#list + 1] = tonumber(g, 16)
    end
    return list
  end

  local gap = s:find("::", 1, true)
  if not gap then
    local all = groups(s)
    return all and #all == 8 and all or nil
  end
  if s:find("::", gap + 1, true) then return nil end
  local head, rest = groups(s:sub(1, gap - 1)), groups(s:sub(gap + 2))
  if not head or not rest or #head + #rest > 7 then return nil end
  local all = head
  for _ = 1, 8 - #head - #rest do
    all[#all + 1] = 0
  end
  for _, g in ipairs(rest) do
    all[#all + 1] = g
  end
  return all
end

---@param g integer[] eight groups
---@return boolean
local function v6_is_private(g)
  local function zeros(from, to)
    for i = from, to do
      if g[i] ~= 0 then return false end
    end
    return true
  end
  local function embedded(hi, lo)
    return v4_is_private(g[hi] * 65536 + g[lo])
  end
  if zeros(1, 6) then return embedded(7, 8) end -- ::, ::1, ::a.b.c.d
  if zeros(1, 5) and g[6] == 0xffff then return embedded(7, 8) end -- ::ffff:a.b.c.d
  if g[1] == 0x64 and g[2] == 0xff9b and zeros(3, 6) then return embedded(7, 8) end -- NAT64
  if g[1] == 0x2002 then return embedded(2, 3) end -- 6to4
  return g[1] >= 0xff00 -- multicast
    or (g[1] >= 0xfe80 and g[1] <= 0xfebf) -- link-local
    or (g[1] >= 0xfc00 and g[1] <= 0xfdff) -- unique local
    or (g[1] >= 0xfec0 and g[1] <= 0xfeff) -- site-local (deprecated)
end

--- Name suffixes that only exist on a private network.
local PRIVATE_SUFFIXES = { "localhost", "local", "localdomain", "internal", "lan", "home.arpa" }

---@param host string
---@return boolean
local function host_is_private(host)
  host = host:gsub("%.+$", "") -- "localhost." is localhost
  if host == "" or host:find("[%%%s%c\\]") then return true end -- percent-encoded or zoned hosts: refused, not decoded

  if host:find(":", 1, true) then
    local g = parse_v6(host)
    return g == nil or v6_is_private(g)
  end

  local n, numeric = parse_v4(host)
  if n then return v4_is_private(n) end
  if numeric then return true end

  if not host:find(".", 1, true) then return true end -- a single label ("intranet", "router") resolves via the search domain
  for _, suffix in ipairs(PRIVATE_SUFFIXES) do
    if host == suffix or host:sub(-#suffix - 1) == "." .. suffix then return true end
  end
  return false
end

--- Whether `url` points at this machine or a private network by its host's
--- spelling: `localhost`, loopback, RFC1918, link-local (cloud metadata lives
--- at 169.254.169.254), CGNAT, IPv6 loopback/unique-local/link-local (also
--- when embedded as IPv4-mapped, NAT64 or 6to4), numeric spellings of IPv4
--- (`2130706433`, `0x7f.1`, `0177.0.0.1`), single-label and `.local`-style
--- names. A DNS name is judged by `check_host`, which also resolves it.
---@param url string
---@return boolean
function M.is_private_host(url)
  local host = url_host(url)
  if not host then return true end
  return host_is_private(host)
end

---@param addr string an address as the resolver returns it
---@return boolean
local function addr_is_private(addr)
  if addr:find(":", 1, true) then
    local g = parse_v6(addr:lower())
    return g == nil or v6_is_private(g)
  end
  local n = parse_v4(addr)
  return n == nil or v4_is_private(n)
end

--- Whether curl/wget will send `url` through a proxy from the environment:
--- `http_proxy` / `https_proxy` / `all_proxy` for the URL's scheme, unless the
--- host is listed in `no_proxy`. curl reads `http_proxy` in lower case only
--- (a CGI server sets `HTTP_PROXY` from a request header). Mistakes are meant
--- to go towards "no proxy", i.e. towards checking more.
---@param url string
---@return boolean
function M.proxy_applies(url)
  local function env(name)
    local v = vim.uv.os_getenv(name)
    if v and v ~= "" then return v end
    return nil
  end
  local scheme = url:match("^(https?):")
  if not scheme then return false end
  local proxy = env(scheme .. "_proxy") or (scheme == "https" and env("HTTPS_PROXY")) or env("all_proxy") or env("ALL_PROXY")
  if not proxy then return false end

  local host = url_host(url)
  local no_proxy = env("no_proxy") or env("NO_PROXY")
  if no_proxy and host then
    for entry in no_proxy:gmatch("[^,%s]+") do
      entry = entry:lower()
      if entry == "*" then return false end
      entry = entry:gsub("^%*?%.", "")
      if host == entry or host:sub(-#entry - 1) == "." .. entry then return false end
    end
  end
  return true
end

--- Judge `url`'s host, hop by hop: by its spelling, and for a DNS name also by
--- what it resolves to (a public-looking name such as `127.0.0.1.nip.io` or an
--- attacker's own record pointing at 169.254.169.254).
---
--- For a DNS name the checked address is handed back as `pin` (curl's
--- `--resolve host:port:addr`), so the download connects to exactly what was
--- judged here and a server answering differently the second time (DNS
--- rebinding) gains nothing. wget has no such option and asks the resolver
--- again.
---
--- When an environment proxy carries the request (`M.proxy_applies`), the
--- proxy resolves the name, so asking the local resolver would judge the wrong
--- answer and `--resolve` would not apply: only the spelling checks remain.
--- What the proxy can reach from its own network is then up to the proxy.
---@param url string
---@param allow boolean `display.remote.allow_private_hosts`
---@param cb fun(err: string|nil, pin: string|nil)
---@return nil
local function check_host(url, allow, cb)
  if allow then return cb(nil) end
  local host = url_host(url)
  if not host or host_is_private(host) then return cb(PRIVATE_ERR) end
  if host:find(":", 1, true) or parse_v4(host) then return cb(nil) end -- a public literal: nothing to resolve
  if M.proxy_applies(url) then return cb(nil) end

  local started = vim.uv.getaddrinfo(host, nil, { socktype = "stream" }, function(err, res)
    vim.schedule(function()
      -- A failed lookup is the download tool's to report.
      if err or not res then return cb(nil) end
      local chosen
      for _, r in ipairs(res) do
        if r.addr then
          if addr_is_private(r.addr) then return cb(PRIVATE_ERR) end
          chosen = chosen or r.addr
        end
      end
      if not chosen then return cb(nil) end
      local port = url:match("^https?://[^/?#]*:(%d+)[/?#]") or url:match("^https?://[^/?#]*:(%d+)$")
      port = port or (url:match("^https:") and "443" or "80")
      cb(nil, ("%s:%s:%s"):format(host, port, chosen:find(":", 1, true) and ("[" .. chosen .. "]") or chosen))
    end)
  end)
  if not started then cb(nil) end
end

--- An absolute URL for the `Location` of a redirect from `base`.
---@param base string
---@param location string
---@return string|nil
local function resolve_location(base, location)
  if location:match("^%a[%w+.-]*:") then return location end
  local scheme, authority = base:match("^(https?)://([^/?#]*)")
  if not scheme then return nil end
  if location:sub(1, 2) == "//" then return scheme .. ":" .. location end
  if location:sub(1, 1) == "/" then return scheme .. "://" .. authority .. location end
  local without_query = base:gsub("[?#].*$", "")
  local dir = without_query:match("^(https?://[^/]+.*)/[^/]*$") or (scheme .. "://" .. authority)
  return dir .. "/" .. location
end

--- The download command for `tool`, fetching ONE hop.
---
--- **Redirects are not followed by the tool.** `curl -L` would follow a
--- redirect from a public server to `http://169.254.169.254/` before anything
--- here could look at it, so neither tool is allowed to: `M.fetch` reads the
--- redirect target, checks the new host like the first one and starts the next
--- hop itself (at most `MAX_REDIRECTS`).
---
--- curl reports the status and redirect target on stdout (`-w`). wget, which
--- cannot, prints the response headers to stderr (`-S`). `--globoff` keeps
--- curl from expanding `[1-3]` or `{a,b}` in a URL into several requests.
---
--- Size: curl stops at `--max-filesize`; wget's `-Q` never limits a single
--- file fetched with `-O` (measured: a 4 MB chunked response arrived whole
--- under `-Q100000`), so `run` watches the file instead.
---@param tool "curl"|"wget"
---@param url string
---@param out string
---@param timeout_s integer
---@param max_bytes integer
---@param pin string|nil curl `--resolve` value from `check_host`
---@return string[]
function M.build_cmd(tool, url, out, timeout_s, max_bytes, pin)
  if tool == "curl" then
    local cmd = {
      "curl",
      "-fsS",
      "--globoff",
      "--proto",
      "=http,https",
      "--max-time",
      tostring(timeout_s),
      "--max-filesize",
      tostring(max_bytes),
      "-o",
      out,
      "-w",
      "%{http_code}\n%{redirect_url}",
    }
    if pin then
      table.insert(cmd, "--resolve")
      table.insert(cmd, pin)
    end
    table.insert(cmd, url)
    return cmd
  end
  return { "wget", "-q", "-S", "--tries=1", "--timeout=" .. tostring(timeout_s), "--max-redirect=0", "-O", out, url }
end

local settle = require("images.proc").settle

--- Run `cmd` and kill it as soon as `out` grows past `max_bytes`.
---@param cmd string[]
---@param out string file the tool writes
---@param max_bytes integer
---@param timeout_s integer wall-clock bound for the whole process (wget has none of its own)
---@param on_exit fun(result: vim.SystemCompleted, over_limit: boolean)
---@return vim.SystemObj|nil
local function run(cmd, out, max_bytes, timeout_s, on_exit)
  local over_limit, finished = false, false
  local timer ---@type uv.uv_timer_t|nil
  local function stop_timer()
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end

  local ok, proc = pcall(
    vim.system,
    require("images.start_argv")(cmd),
    { text = true, timeout = (timeout_s + 2) * 1000 },
    function(result)
      finished = true
      stop_timer()
      on_exit(settle(result), over_limit)
    end
  )
  if not ok then
    on_exit({ code = -1, signal = 0, stdout = "", stderr = tostring(proc) }, false)
    return nil
  end

  if finished then return nil end
  timer = assert(vim.uv.new_timer())
  timer:start(250, 250, function()
    local stat = vim.uv.fs_stat(out)
    if stat and stat.size > max_bytes then
      over_limit = true
      stop_timer()
      pcall(proc.kill, proc, 9)
    end
  end)
  return proc
end

--- Whether the file at `path` is a web page. A server answers an address that
--- wants a login, or no longer exists, with a page and status 200. An SVG may
--- start with the same `<?xml …?>` and comments, so those are skipped, not judged.
---@param path string
---@return boolean
local function is_web_page(path)
  local fd = io.open(path, "rb")
  if not fd then return false end
  local head = (fd:read(4096) or ""):gsub("^\239\187\191", "")
  fd:close()
  local rest, skipped = head
  repeat
    skipped = rest
    rest = rest:gsub("^%s+", ""):gsub("^<%?xml.-%?>", ""):gsub("^<!%-%-.-%-%->", "")
  until rest == skipped
  rest = rest:lower()
  return rest:match("^<!doctype%s+html") ~= nil or rest:match("^<html[%s>]") ~= nil or rest:match("^<head[%s>]") ~= nil
end

---@param status integer|nil
---@return boolean
local function is_redirect(status)
  return status == 301 or status == 302 or status == 303 or status == 307 or status == 308
end

---@class Images.Remote.Job
---@field waiters { on_done: fun(path: string|nil, err: string|nil) }[]
---@field stopped boolean nobody waits any more: no further hop, no file left behind
---@field part string the unfinished file
---@field proc vim.SystemObj|nil the running download program

--- The downloads that are running, by the cache path they will fill. A second
--- call for the same picture waits for the first one's answer instead of asking
--- the server again; one with other rules about private hosts does not.
---@type table<string, Images.Remote.Job>
local running = {}

---@param key string
---@param job Images.Remote.Job
---@return nil
local function stop(key, job)
  job.stopped = true
  if running[key] == job then running[key] = nil end
  if job.proc then pcall(job.proc.kill, job.proc, 9) end
  pcall(vim.uv.fs_unlink, job.part)
end

--- Answer everybody who waits for `job`. One that raises does not keep the
--- others from their answer.
---@param key string
---@param job Images.Remote.Job
---@param path string|nil
---@param err string|nil
---@return nil
local function answer(key, job, path, err)
  if running[key] == job then running[key] = nil end
  local raised
  for _, waiter in ipairs(job.waiters) do
    local ok, why = pcall(waiter.on_done, path, err)
    if not ok then raised = raised or why end
  end
  if raised then error(raised, 0) end
end

--- A download still running when Neovim ends would go on and leave its
--- unfinished file in the cache.
local exit_armed = false
local function arm_exit()
  if exit_armed then return end
  exit_armed = true
  local autocmd = require("lib.nvim.bindings.autocmd")
  autocmd.create("VimLeavePre", function()
    for key, job in pairs(running) do
      stop(key, job)
    end
  end, {
    group = autocmd.group("images.remote", true),
    desc = "images.remote: stop running downloads at exit",
  })
end

---@class Images.Remote.Handle
---@field cancel fun() no longer wait: `on_done` is not called any more, and without another waiter the download stops

---@type Images.Remote.Handle
local NOTHING_TO_CANCEL = { cancel = function() end }

--- Download the image at `url`, cached — a second call with the same URL does
--- not download again but hits the cache.
---
--- A private address is refused before the cache is looked at. A hit sends
--- nothing and looks nothing up, so only the spelling is judged there; what a
--- name resolved to or a redirect led to was judged when the entry was made
--- (see `cache_path`).
---
--- Asynchronous: the result arrives exclusively via `on_done`. The download
--- used to run through `vim.system(...):wait()` and held the UI thread for the
--- entire transfer — on a slow line, up to the configured timeout (default
--- 10s). A cache hit calls `on_done` within the same tick, with no process at
--- all.
---
--- The bytes go to a `.part` file next to the cache entry and are moved into
--- place only after the size has been checked: the cache path never holds a
--- half-written file that the TTL check above would serve as fresh.
---@param url string
---@param on_done fun(local_path: string|nil, err: string|nil)
---@return Images.Remote.Handle
function M.fetch(url, on_done)
  --- An answer that is there at once.
  ---@param path string|nil
  ---@param err string|nil
  ---@return Images.Remote.Handle
  local function now(path, err)
    on_done(path, err)
    return NOTHING_TO_CANCEL
  end

  local c = cfg().display.remote
  if not c.enabled then return now(nil, DISABLED_ERR) end

  local allow_private = c.allow_private_hosts == true
  -- Before the cache: an entry is no way around the rule.
  if not allow_private and M.is_private_host(url) then return now(nil, PRIVATE_ERR) end

  local out = cache_path(url, allow_private)
  -- PERF-42: a cache entry needs a defined invalidation, not "forever" --
  -- otherwise a URL whose content changes (an avatar, a status badge, a
  -- regenerated screenshot) is served stale for the life of the cache dir.
  local ttl_s = valid_positive(c.cache_ttl_s, 24 * 60 * 60)
  -- With private hosts allowed, what was downloaded without them is as good.
  for _, path in ipairs(allow_private and { out, cache_path(url, false) } or { out }) do
    local stat = vim.uv.fs_stat(path)
    if stat and stat.mtime and (os.time() - stat.mtime.sec) < ttl_s then return now(path, nil) end
  end

  local timeout_s = math.max(1, math.floor(valid_positive(c.timeout_ms, 10000) / 1000))
  local max_bytes = math.floor(valid_positive(c.max_bytes, 20 * 1024 * 1024))

  local waiter = { on_done = on_done }
  ---@param job Images.Remote.Job
  ---@return Images.Remote.Handle
  local function handle(job)
    return {
      cancel = function()
        for i, w in ipairs(job.waiters) do
          if w == waiter then table.remove(job.waiters, i) end
        end
        if #job.waiters == 0 and running[out] == job then stop(out, job) end
      end,
    }
  end
  local before = running[out]
  if before then
    before.waiters[#before.waiters + 1] = waiter
    return handle(before)
  end

  local executable = require("lib.nvim.cross.executable")
  local tool ---@type "curl"|"wget"
  if executable.exists("curl") then
    tool = "curl"
  elseif executable.exists("wget") then
    tool = "wget"
  else
    return now(nil, "neither `curl` nor `wget` found")
  end

  local part = ("%s.part-%d-%d"):format(out, vim.uv.os_getpid(), vim.uv.hrtime() % 1e9)
  local limit_err = ("download exceeds the %d byte limit (`display.remote.max_bytes`)"):format(max_bytes)

  ---@type Images.Remote.Job
  local job = { waiters = { waiter }, stopped = false, part = part }
  running[out] = job
  arm_exit()

  ---@param msg string
  local function fail(msg)
    pcall(vim.uv.fs_unlink, part)
    -- the program's own words may name the address
    answer(out, job, nil, M.scrub(msg))
  end

  ---@param current string
  ---@param hops integer redirects followed so far
  local function hop(current, hops)
    check_host(current, allow_private, function(host_err, pin)
      if job.stopped then return end
      if host_err then return fail(host_err) end

      local cmd = M.build_cmd(tool, current, part, timeout_s, max_bytes, pin)
      job.proc = run(cmd, part, max_bytes, timeout_s, function(result, over_limit)
        -- vim.system callbacks run outside the main loop; the caller draws to
        -- the terminal and notifies afterwards.
        vim.schedule(function()
          job.proc = nil
          if job.stopped then
            pcall(vim.uv.fs_unlink, part)
            return
          end
          if over_limit then return fail(limit_err) end

          local status, location
          if tool == "curl" then
            if result.code ~= 0 then
              return fail(("download failed (exit %d): %s"):format(result.code, vim.trim(result.stderr or "")))
            end
            local code, target = (result.stdout or ""):match("^(%d+)\n?([^\r\n]*)")
            status, location = tonumber(code), target
          else
            local err = result.stderr or ""
            for s in err:gmatch("HTTP/%d%.?%d?%s+(%d%d%d)") do
              status = tonumber(s)
            end
            for l in err:gmatch("[Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn]:%s*([^\r\n]+)") do
              location = l
            end
            if result.code == 0 then
              status = 200
            elseif not (is_redirect(status) and location) then
              local why = status and ("HTTP " .. status) or vim.trim(err:match("([^\r\n]*)%s*$") or "")
              return fail(("download failed (exit %d): %s"):format(result.code, why))
            end
          end

          if is_redirect(status) then
            if not location or location == "" then return fail("redirect without a target") end
            if hops >= MAX_REDIRECTS then return fail("too many redirects") end
            local nxt = resolve_location(current, location)
            if not nxt or not M.is_remote(nxt) then return fail("redirect to something that is not an http(s) URL") end
            return hop(nxt, hops + 1)
          end

          local stat = vim.uv.fs_stat(part)
          if not stat or stat.size == 0 then return fail("download produced no file") end
          if stat.size > max_bytes then return fail(limit_err) end
          if is_web_page(part) then return fail("the server answered with a web page, not with an image") end

          local renamed, rename_err = vim.uv.fs_rename(part, out)
          if not renamed then return fail("could not store the download: " .. tostring(rename_err)) end
          answer(out, job, out, nil)
        end)
      end)
    end)
  end

  hop(url, 0)
  return handle(job)
end

return M
