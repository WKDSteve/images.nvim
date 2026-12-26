-- TESTS/health_names_spec.lua — `:checkhealth images` names only commands that exist, and what is really missing.

---@param H table harness from TESTS/harness.lua
return function(H)
  local function source(module)
    local file = assert(io.open(vim.api.nvim_get_runtime_file(module, false)[1], "rb"))
    local text = file:read("*a")
    file:close()
    return text
  end

  local routes = {}
  for word in source("lua/images/bindings/usrcmds.lua"):gmatch('path = {%s*"([%a_-]+)"') do
    routes[word] = true
  end
  H.ok(routes.info and routes.pickers, "the routes are read from the source")

  local health = source("lua/images/health.lua")
  local named = 0
  for word in health:gmatch(":Image (%a+)") do
    named = named + 1
    H.ok(routes[word], "`:Image " .. word .. "` is a command")
  end
  H.ok(named > 0, "the health check names commands")

  -- Dimensions come from the file header without ImageMagick (`images.pixels`); only SVG needs it.
  H.falsy(health:find("`:Image info` dimensions", 1, true), "`:Image info` keeps its dimensions without magick")
end
