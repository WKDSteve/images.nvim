-- TESTS/paste_name_dot_spec.lua — `:Image paste api.v2` is not `api.png`, whose picture it would overwrite.

---@param H table harness from TESTS/harness.lua
return function(H)
  local sanitize = require("images.paste").sanitize_filename

  H.eq(sanitize("api.v2"), "api.v2.png", "a version is part of the name")
  H.eq(sanitize("notes.final"), "notes.final.png", "so is a word")
  H.eq(sanitize("photo.JPEG"), "photo.png", "an image extension is replaced")
end
