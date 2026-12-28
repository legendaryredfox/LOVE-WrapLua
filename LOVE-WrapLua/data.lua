lv1lua.loadOnce('LOVE-WrapLua/core/util.lua')
love.data = {}

-- Base64 alphabet
local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

local function b64enc(s)
    return ((s:gsub('.', function(c)
        local r, b = '', c:byte()
        for i = 8, 1, -1 do r = r .. (b % 2^i - b % 2^(i-1) > 0 and '1' or '0') end
        return r
    end) .. '0000'):gsub('%d%d%d?%d?%d?%d?', function(x)
        if #x < 6 then return '' end
        local c = 0
        for i = 1, 6 do c = c + (x:sub(i,i) == '1' and 2^(6-i) or 0) end
        return B64:sub(c+1, c+1)
    end) .. ({ '', '==', '=' })[#s % 3 + 1])
end

local function b64dec(s)
    s = s:gsub('[^' .. B64 .. '=]', '')
    return (s:gsub('.', function(c)
        if c == '=' then return '' end
        local r, f = '', (B64:find(c) - 1)
        for i = 6, 1, -1 do r = r .. (f % 2^i - f % 2^(i-1) > 0 and '1' or '0') end
        return r
    end):gsub('%d%d%d?%d?%d?%d?%d?%d?', function(x)
        if #x ~= 8 then return '' end
        local c = 0
        for i = 1, 8 do c = c + (x:sub(i,i) == '1' and 2^(8-i) or 0) end
        return string.char(c)
    end))
end

-- Parenthesised: gsub's second result (the match count) must not leak out.
local function hexenc(s)
    return (s:gsub('.', function(c) return string.format('%02x', c:byte()) end))
end

local function hexdec(s)
    return (s:gsub('..', function(h) return string.char(tonumber(h, 16)) end))
end

-- Coerce a ByteData/string argument down to a plain Lua string.
local function tostr(v)
    if type(v) == 'string' then return v end
    if type(v) == 'table' and v.getString then return v:getString() end
    return tostring(v)
end

-- The class of an object that holds its bytes as a string in _data.
local function dataClass(name)
    local class = lv1lua.util.class(name, 'Data')
    function class:getString()  return self._data end
    function class:getSize()    return #self._data end
    function class:getPointer() return nil end   -- no FFI on consoles
    class.getFFIPointer = class.getPointer
    function class:clone()
        local copy = setmetatable({}, class)
        for k, v in pairs(self) do copy[k] = v end
        return copy
    end
    return class
end

-- What compress returns for the container "data": it knows its format.
local CompressedData = dataClass('CompressedData')
function CompressedData:getFormat() return self._format end

local box

function love.data.encode(containerType, format, data, linelength)
    if format == 'base64' then return box(containerType, b64enc(tostr(data))) end
    if format == 'hex'    then return box(containerType, hexenc(tostr(data))) end
    -- LOVE raises here; returning the input unchanged made a misspelled format
    -- look like it had worked.
    error("love.data.encode: unsupported format '" .. tostring(format) .. "'", 2)
end

function love.data.decode(containerType, format, data)
    if format == 'base64' then return box(containerType, b64dec(tostr(data))) end
    if format == 'hex'    then return box(containerType, hexdec(tostr(data))) end
    error("love.data.decode: unsupported format '" .. tostring(format) .. "'", 2)
end

-- ── Vendored pure-Lua crypto / compression ───────────────────────
-- sha2.lua (MIT) and LibDeflate.lua (zlib) are loaded lazily and cached: a
-- game that never hashes or compresses pays no parse cost, and both libraries
-- are pure Lua and slow on-device, so callers should cache their own results.
local _sha, _deflate
local function sha()
    _sha = _sha or lv1lua.loadOnce('LOVE-WrapLua/vendor/sha2.lua')
    return _sha
end
local function deflate()
    _deflate = _deflate or lv1lua.loadOnce('LOVE-WrapLua/vendor/LibDeflate.lua')
    return _deflate
end

local HASH = {
    md5 = 'md5', sha1 = 'sha1', sha224 = 'sha224',
    sha256 = 'sha256', sha384 = 'sha384', sha512 = 'sha512',
}

-- love.data.hash(hashFunction, data) → raw-byte digest (LÖVE returns the raw
-- message digest, not hex). sha2.lua emits lowercase hex, so unhex it.
function love.data.hash(hashfunc, data)
    local fn = HASH[hashfunc]
    if not fn then
        error("love.data.hash: unsupported hash '" .. tostring(hashfunc) .. "'", 2)
    end
    return hexdec(sha()[fn](tostr(data)))
end

local FORMATS = { deflate = true, zlib = true, gzip = true, lz4 = true }
local _warnedFmt = {}
local function warnFmt(format)
    if _warnedFmt[format] then return end
    _warnedFmt[format] = true
    if lv1lua.util and lv1lua.util.warn then
        lv1lua.util.warn("love.data.compress: format '" .. tostring(format)
            .. "' has no encoder on this backend; using 'deflate'")
    end
end

-- Boxes a result string as a ByteData when the caller asked for a 'data'
-- container, matching LÖVE's return-type contract; otherwise returns the string.
function box(containerType, s)
    if containerType == 'data' then return love.data.newByteData(s) end
    return s
end

-- love.data.compress(container, format, rawstring, level)
-- The container "data" gives a CompressedData. Real DEFLATE/zlib via LibDeflate. LÖVE's 'gzip' and 'lz4' formats have no
-- encoder here; they fall back to 'deflate' (round-trips within this wrapper,
-- but is not byte-compatible with those two desktop formats — see vendor notes).
function love.data.compress(containerType, format, rawstring, level)
    format = format or 'deflate'
    if containerType == 'data' then
        local s = love.data.compress('string', format, rawstring, level)
        return setmetatable({ _data = s, _format = format }, CompressedData)
    end
    local D, cfg = deflate(), nil
    if type(level) == 'number' and level >= 1 and level <= 9 then
        cfg = { level = level }
    end
    if format == 'zlib' then
        return (D:CompressZlib(tostr(rawstring), cfg))
    end
    if not FORMATS[format] then
        error(("Invalid compressed data format '%s', expected one of: 'lz4', 'zlib', 'gzip', 'deflate'"):format(tostring(format)), 2)
    end
    if format ~= 'deflate' then warnFmt(format) end
    return (D:CompressDeflate(tostr(rawstring), cfg))
end

-- love.data.decompress(container, format, data), or (container, compressedData). `format` must match what
-- compress produced ('zlib' or 'deflate'/'gzip'/'lz4' → deflate here).
function love.data.decompress(containerType, format, data)
    if type(format) == 'table' then format, data = format:getFormat(), format end
    if containerType == 'data' then return love.data.newByteData(love.data.decompress('string', format, tostr(data))) end
    local D = deflate()
    local raw = tostr(data)
    local out = (format == 'zlib') and D:DecompressZlib(raw)
                                    or  D:DecompressDeflate(raw)
    return out or error("Could not decompress zlib/gzip-compressed data.", 2)
end

-- ByteData object
local ByteData = dataClass('ByteData')

-- newByteData(size), or a string or Data [, offset, size]
function love.data.newByteData(source, offset, size)
    if type(source) == 'number' then
        if source <= 0 then error('Data size must be a positive number.', 2) end
        return setmetatable({ _data = string.rep('\0', source) }, ByteData)
    end
    local s = tostr(source)
    if offset then s = s:sub(offset + 1, size and offset + size) end
    return setmetatable({ _data = s }, ByteData)
end

-- A view holds a copy: nothing here writes into a Data after it is made.
local DataView = dataClass('DataView')
function love.data.newDataView(data, offset, size)
    local s = tostr(data)
    if offset < 0 or size <= 0 or offset + size > #s then
        error("Offset and size of Data View must fit within the original Data's size.", 2)
    end
    return setmetatable({ _data = s:sub(offset + 1, offset + size) }, DataView)
end

-- Lua 5.3 and later have string.pack; Lua 5.1 and LuaJIT, which every console runs, use data/pack.lua.
local packer = string.pack and { pack = string.pack, unpack = string.unpack }
local function packlib()
    packer = packer or lv1lua.loadOnce('LOVE-WrapLua/data/pack.lua')
    return packer
end

-- love.data.pack(container, format, v1, v2, ...): a string, or a ByteData for container "data".
function love.data.pack(container, fmt, ...)
    local s = packlib().pack(fmt, ...)
    if container == 'data' then return love.data.newByteData(s) end
    return s
end

-- love.data.getPackedSize(format): the byte size of a format of fixed-size items; 's' and 'z' have none.
function love.data.getPackedSize(fmt)
    if string.packsize then return string.packsize(fmt) end
    return packlib().size(fmt)
end

-- love.data.unpack(format, data [, pos]) -> v1, v2, ..., next position (pos is 1-based).
function love.data.unpack(fmt, data, pos)
    local s = type(data) == 'string' and data or data:getString()
    return packlib().unpack(fmt, s, pos)
end

function love.data.getSize(data)
    if type(data) == 'string'        then return #data end
    if data and data.getSize         then return data:getSize() end
    return 0
end
