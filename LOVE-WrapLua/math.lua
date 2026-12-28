-- love.math: backend-agnostic, pure Lua.
--
-- Entry point only: one module per area of the API.

if not lv1lua.load then
    dofile((lv1lua.dataloc or "") .. "LOVE-WrapLua/core/loader.lua")
end
lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")

lv1lua.load("LOVE-WrapLua/math/random.lua")
lv1lua.load("LOVE-WrapLua/math/noise.lua")
lv1lua.load("LOVE-WrapLua/math/transform.lua")
lv1lua.load("LOVE-WrapLua/math/geometry.lua")
lv1lua.load("LOVE-WrapLua/math/bezier.lua")
lv1lua.load("LOVE-WrapLua/math/color.lua")

-- Names from LOVE 0.10 that LOVE 11 still answers to: compress(string or Data [, format [, level]]) gives a CompressedData, decompress
-- takes one, or a string or Data and its format, and gives a string.
function love.math.compress(data, format, level) return love.data.compress("data", format or "lz4", data, level) end
function love.math.decompress(data, format)
    if format == nil and type(data) == "table" and data.getFormat then return love.data.decompress("string", data) end
    return love.data.decompress("string", format or "lz4", data)
end
