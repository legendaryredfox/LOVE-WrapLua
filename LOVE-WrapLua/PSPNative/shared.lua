-- Loads the pure-Lua modules the wrapper shares with every backend (love.math, love.data, love.joystick) over the native
-- backend, and keeps the C engine's fast paths where it has one:
--   random, RandomGenerator            native/src/random.c, LÖVE's own generator, not the Lua one of math/random.lua
--   love.math.noise                    native/src/noise.c, over the permutation of math/noise.lua
--   Transform                          native/src/mathobj.c, on the tables of math/transform.lua
--   love.data.encode / decode          base64 through native.b64encode / b64decode
--   love.data.compress / decompress    native/src/zip.c through native.deflate / inflate
--   love.data.hash                     md5 / sha1 / sha2 through native.hash
-- Everything else (triangulate, bezier, the rest of Transform, colour helpers, pack, unpack,
-- ByteData) is the shared Lua. The files sit under LOVE-WrapLua/ next to the EBOOT.

local N = native

lv1lua = lv1lua or {}
lv1lua.mode = lv1lua.mode or "PSPNative"
lv1lua.dataloc = lv1lua.dataloc or ""
lv1lua.screenWidth, lv1lua.screenHeight = 480, 272
if not lv1lua.loadOnce then dofile(lv1lua.dataloc .. "LOVE-WrapLua/core/loader.lua") end
lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")

-- ── love.math ────────────────────────────────────────────────────
love.math = {}
lv1lua.load("LOVE-WrapLua/math.lua")
for name, fn in pairs(N.rng or {}) do love.math[name] = fn end
love.math.setRandomSeed(os.time(), math.floor(N.time() * 1000) % 65536)
love.math.noise = N.noise(lv1lua.noisePermutation)
-- native/src/mathobj.c works on the objects of the shared Lua.
for name, fn in pairs(N.transform_methods or {}) do getmetatable(love.math.newTransform())[name] = fn end

-- ── love.data ────────────────────────────────────────────────────
local old = love.data or {}
lv1lua.load("LOVE-WrapLua/data.lua")
local data = love.data
local sharedEncode, sharedDecode = data.encode, data.decode
local sharedCompress, sharedDecompress = data.compress, data.decompress

local function hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
local function unhex(s) return (s:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)) end

function data.encode(containerType, format, raw, linelength)
    if containerType == "string" and linelength == nil then
        if format == "base64" then return N.b64encode(raw) end
        if format == "hex" then return hex(raw) end
    end
    return sharedEncode(containerType, format, raw, linelength)
end

function data.decode(containerType, format, raw)
    if containerType == "string" then
        if format == "base64" then return N.b64decode(raw) end
        if format == "hex" then return unhex(raw) end
    end
    return sharedDecode(containerType, format, raw)
end

-- Every format is the engine's (native/src/zip.c): the shared LibDeflate needs more digits than single precision numbers have. The
-- container "data" comes back here for the string from the shared functions.
local FORMATS = { zlib = true, gzip = true, deflate = true, lz4 = true }
function data.compress(containerType, format, raw, level)
    format = format or "deflate"
    if containerType ~= "string" or not FORMATS[format] then return sharedCompress(containerType, format, raw, level) end
    if type(raw) == "table" then raw = raw:getString() end
    return N.deflate(raw, level, format) or error("Could not compress the data.", 2)
end

function data.decompress(containerType, format, raw)
    if type(format) == "table" then format, raw = format:getFormat(), format end
    if containerType ~= "string" or not FORMATS[format] then return sharedDecompress(containerType, format, raw) end
    if type(raw) == "table" then raw = raw:getString() end
    return N.inflate(raw, format)
        or error(format == "lz4" and "Could not decompress LZ4-compressed data." or "Could not decompress zlib/gzip-compressed data.", 2)
end

-- love.data.hash is the engine's C digest (native/src/hash.c): the shared sha2.lua needs 53-bit numbers, and the
-- fast EBOOT runs single precision Lua numbers.
function data.hash(hashFunction, raw)
    if type(raw) == "table" and raw.getString then raw = raw:getString() end
    local digest = N.hash(tostring(hashFunction), raw)
    if not digest then error("love.data.hash: unsupported hash '" .. tostring(hashFunction) .. "'", 2) end
    return digest
end

-- ── love.joystick ────────────────────────────────────────────────
-- The shared Joystick reads lv1lua.joystickState, which love_psp.lua fills from the pad. The object the gamepad
-- events carry takes the shared methods, so it stays the one getJoysticks returns; the PSP mapping string stays
-- too (games that find a mapping skip their unknown-device setup). The PSP has no vibration motor.
local pad, nativeJoystick = love.joystick.getJoysticks()[1], love.joystick
love._console_name = love._console_name or "PSP"
lv1lua.load("LOVE-WrapLua/joystick.lua")
lv1lua.pad = pad
setmetatable(pad, getmetatable(love.joystick.getJoysticks()[1]))
love.joystick.getJoysticks = function() return { pad } end
function pad:getGamepadMappingString() return love.joystick.getGamepadMappingString(self:getGUID()) end
for _, k in ipairs({ "getGamepadMappingString", "setGamepadMapping", "saveGamepadMappings" }) do
    love.joystick[k] = nativeJoystick[k] or love.joystick[k]
end

package.loaded["love.math"] = love.math
package.loaded["love.data"] = love.data
package.loaded["love.joystick"] = love.joystick
