-- Compressed images: what a DDS file holds, as LÖVE's CompressedImageData. The pixels stay in blocks; the backend says which formats it draws.
--   lv1lua.core.isDDS(bytes)                    whether they are a DDS file with a compressed image
--   lv1lua.core.newCompressedData(bytes)        a CompressedImageData, or an error with LÖVE's text
-- An object keeps its blocks in _bytes, and in _levels the width, height, place and size of each mipmap.

local core = lv1lua.core
local max, ceil = math.max, math.ceil

-- the names in the header of a file, and the numbers of the DXGI formats in a file with the longer header
local NAMED = {
    DXT1 = "DXT1", DXT2 = "DXT3", DXT3 = "DXT3", DXT4 = "DXT5", DXT5 = "DXT5",
    ATI1 = "BC4", BC4U = "BC4", BC4S = "BC4s", ATI2 = "BC5", BC5U = "BC5", BC5S = "BC5s",
}
local NUMBERED = {
    [70] = "DXT1", [71] = "DXT1", [72] = "DXT1", [73] = "DXT3", [74] = "DXT3", [75] = "DXT3", [76] = "DXT5", [77] = "DXT5", [78] = "DXT5",
    [79] = "BC4", [80] = "BC4", [81] = "BC4s", [82] = "BC5", [83] = "BC5", [84] = "BC5s",
    [94] = "BC6h", [95] = "BC6h", [96] = "BC6hs", [97] = "BC7", [98] = "BC7", [99] = "BC7",
}
local BLOCK = { DXT1 = 8, BC4 = 8, BC4s = 8 }   -- bytes; 16 in the others
local HEADER, LONG_HEADER = 128, 148

local function number(bytes, at)
    local a, b, c, d = bytes:byte(at + 1, at + 4)
    return a + b * 256 + c * 65536 + d * 16777216
end
-- the format, and the bytes before the first block
local function format(bytes)
    if #bytes < HEADER or bytes:sub(1, 4) ~= "DDS " or number(bytes, 4) ~= 124 or number(bytes, 76) ~= 32 then return nil end
    if math.floor(number(bytes, 80) / 4) % 2 == 0 then return nil end   -- no name: plain pixels
    local name = bytes:sub(85, 88)
    if name ~= "DX10" then return NAMED[name], HEADER end
    return #bytes >= LONG_HEADER and NUMBERED[number(bytes, 128)] or nil, LONG_HEADER
end
function core.isDDS(bytes) return format(bytes) ~= nil end

local CompressedImageData = lv1lua.util.class("CompressedImageData", "Data")

local function level(self, index)
    index = index or 1
    return self._levels[index] or error("Mipmap level " .. index .. " does not exist", 3)
end
function CompressedImageData:getWidth(mipmap) return level(self, mipmap).w end
function CompressedImageData:getHeight(mipmap) return level(self, mipmap).h end
function CompressedImageData:getDimensions(mipmap) local l = level(self, mipmap); return l.w, l.h end
function CompressedImageData:getMipmapCount() return #self._levels end
function CompressedImageData:getFormat() return self._format end
function CompressedImageData:getString() return self._bytes end
function CompressedImageData:getSize() return #self._bytes end
function CompressedImageData:clone()
    return setmetatable({ _format = self._format, _bytes = self._bytes, _levels = self._levels }, CompressedImageData)
end
function core.isCompressedData(object) return type(object) == "table" and getmetatable(object) == CompressedImageData end

function core.newCompressedData(bytes)
    local name, from = format(bytes)
    if not name then error("Could not parse compressed data: Unknown format.", 0) end
    local w, h, block = number(bytes, 16), number(bytes, 12), BLOCK[name] or 16
    local levels, at = {}, 0
    for i = 1, max(1, number(bytes, 28)) do
        local size = max(1, ceil(w / 4)) * max(1, ceil(h / 4)) * block
        if w < 1 or h < 1 or from + at + size > #bytes then
            if i == 1 then error("Could not parse compressed data: No readable texture data.", 0) end
            break
        end
        levels[i] = { w = w, h = h, from = at, size = size }
        at = at + size
        w, h = max(1, math.floor(w / 2)), max(1, math.floor(h / 2))
    end
    return setmetatable({ _format = name, _bytes = bytes:sub(from + 1, from + at), _levels = levels }, CompressedImageData)
end
