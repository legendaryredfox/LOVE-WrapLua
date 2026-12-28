-- Redirects the game's `require` into the game's files.
--
-- Games written for LÖVE do `require("libraries.anim8")` or `require("libraries/anim8")` relative to their own folder, which is not
-- where the console's module search starts. A name is looked up as LÖVE does it: through love.filesystem, along its require path
-- ("?.lua;?/init.lua"), and the module gets its name as an argument. A module runs once, and every later require of it, in either
-- spelling, gets the same value back.
--
-- Not everything a game requires is a file of the game: the vendored libraries ask for the interpreter's own modules (LuaJIT's "bit",
-- for one), so a name that is not found falls back to the original require.
lv1lua.core = lv1lua.core or {}

local systemRequire = require
local loaded = {}
local RUNNING = {}

function require(param)
    param = tostring(param)
    local key = param:gsub("%.lua$", ""):gsub("/", ".")
    local value = loaded[key]
    if value == RUNNING then error("loop or previous error loading module '" .. param .. "'", 2) end
    if value ~= nil then return value end

    local chunk, where = lv1lua.core.findModule(key)
    if not chunk then
        if systemRequire then return systemRequire(param) end
        error("module '" .. param .. "' not found:" .. where, 2)
    end
    loaded[key] = RUNNING
    value = chunk(param)
    if value == nil then value = true end
    loaded[key] = value
    if package and package.loaded then package.loaded[param] = value end
    return value
end
