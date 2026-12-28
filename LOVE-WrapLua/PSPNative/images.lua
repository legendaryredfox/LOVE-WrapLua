-- Images with mipmaps and compressed images, after love_psp.lua and shared.lua. The engine draws DXT1, DXT3 and DXT5 blocks as they are in the
-- file (native/src/dxt.c), an eighth or a quarter of the memory of plain pixels, and the mipmap closest to the size on the screen
-- (mip_for in native/src/engine.c).

local N, g = native, love.graphics
local core = lv1lua.core
local ImageData, Image = g._ImageData, g._Image   -- classes that answer nil for a missing name with a _ in front
local file_source, filtered = g._file_source, g._filtered
local max, floor = math.max, math.floor

lv1lua.load("LOVE-WrapLua/core/compressed.lua")
local isCompressedData = core.isCompressedData
core.imageLevels = true   -- newImage takes a table of mipmaps

-- ── love.image ───────────────────────────────────────────────────
local function file_bytes(from)
    local path, bytes = file_source(from)
    if bytes then return bytes end
    local f = assert(io.open(path, "rb"))
    bytes = f:read("*a")
    f:close()
    return bytes
end
function love.image.newCompressedData(from) return core.newCompressedData(file_bytes(from)) end
function love.image.isCompressed(from) return core.isDDS(file_bytes(from)) end

-- ── love.graphics.newImage ───────────────────────────────────────
local KINDS = { DXT1 = 1, DXT3 = 3, DXT5 = 5 }
function g.getImageFormats() return { normal = true, rgba8 = true, DXT1 = true, DXT3 = true, DXT5 = true } end

local mipmapFilter, mipmapSharpness = "linear", 0
local MIPMAP_FILTERS = { linear = true, nearest = true, none = true }
local function mipmap_filter(filter)
    if filter == nil then return "none" end
    if not MIPMAP_FILTERS[filter] then error("Invalid filter mode '" .. tostring(filter) .. "', expected one of: 'none', 'linear', 'nearest'", 3) end
    return filter
end
function g.setDefaultMipmapFilter(filter, sharpness) mipmapFilter, mipmapSharpness = mipmap_filter(filter), sharpness or 0 end
function g.getDefaultMipmapFilter() return mipmapFilter, mipmapSharpness end

local function level_count(w, h)
    local n, side = 1, max(w, h)
    while side > 1 do n, side = n + 1, floor(side / 2) end
    return n
end
local function no_memory(level) error("Could not create the texture (out of memory)", level + 1) end
-- An Image over a texture. mips: how many levels it has when it has mipmaps.
local function new_image(tex, w, h, mips, format)
    local image = { _tex = tex, w = w, h = h, _mips = mips, _format = format }
    if mips then image._mipFilter, image._mipSharpness = mipmapFilter, mipmapSharpness end
    setmetatable(image, Image)
    filtered(image)
    if mips then N.tex_mip_filter(tex, mipmapFilter ~= "none", mipmapSharpness) end
    return image
end
local function from_blocks(data, index)
    local l = data._levels[index]
    return N.tex_blocks(KINDS[data._format], l.w, l.h, data._bytes, l.from) or no_memory(3)
end
local function expect_levels(w, h, got)
    local expected = level_count(w, h)
    if got ~= 1 and got ~= expected then error(("Image does not have all required mipmap levels (expected %d, got %d)"):format(expected, got), 3) end
end
local function compressed_image(data, mipmaps)
    local format, w, h = data._format, data:getDimensions()
    if not KINDS[format] then error("Cannot create image: " .. format .. " images are not supported on this system.", 2) end
    local count = mipmaps and data:getMipmapCount() or 1
    expect_levels(w, h, count)
    local tex = from_blocks(data, 1)
    if count > 1 then
        local mips = {}
        for i = 2, count do mips[i - 1] = from_blocks(data, i) end
        N.tex_mips(tex, mips)
    end
    return new_image(tex, w, h, count > 1 and count or nil, format)
end
-- an ImageData, or a CompressedImageData with the level to take from it, for each mipmap the game made
local function image_from_levels(list)
    local data, w, h, format = {}, nil, nil, nil
    for i = 1, max(1, #list) do
        local from = list[i]
        if from == nil then error("bad argument #1 to 'newImage' (ImageData expected, got nil)", 2) end
        if type(from) ~= "table" or getmetatable(from) ~= ImageData and not isCompressedData(from) then
            from = love.image.isCompressed(from) and love.image.newCompressedData(from) or love.image.newImageData(from)
        end
        data[i] = from
    end
    w, h = data[1]:getDimensions(); format = data[1]:getFormat()
    expect_levels(w, h, #data)
    local lw, lh = w, h
    for i, level in ipairs(data) do
        local iw, ih = level:getDimensions()
        if iw ~= lw then error(("Width of image data (slice 1, mipmap level %d) is incorrect (expected %d, got %d)"):format(i, lw, iw), 2) end
        if ih ~= lh then error(("Height of image data (slice 1, mipmap level %d) is incorrect (expected %d, got %d)"):format(i, lh, ih), 2) end
        if level:getFormat() ~= format then error("All Image slices and mipmaps must have the same pixel format.", 2) end
        lw, lh = max(1, floor(lw / 2)), max(1, floor(lh / 2))
    end
    local textures = {}
    for i, level in ipairs(data) do
        textures[i - 1] = isCompressedData(level) and from_blocks(level, 1) or N.pixels_texture(level) or no_memory(2)
    end
    local tex, count = textures[0], #data
    if count > 1 then N.tex_mips(tex, textures) end
    local image = new_image(tex, w, h, count > 1 and count or nil, format)
    if count > 1 then image._levels = textures end   -- the game's own, from [1] on the mipmaps
    return image
end

function g.newImage(from, settings)
    local mipmaps = type(settings) == "table" and settings.mipmaps and true or false
    if type(from) == "table" then
        if isCompressedData(from) then return compressed_image(from, mipmaps) end
        if getmetatable(from) == ImageData then
            local tex = not mipmaps and from._tex or N.pixels_texture(from) or no_memory(2)   -- without mipmaps they share the texture
            if mipmaps then N.tex_mips(tex) end
            return new_image(tex, from.w, from.h, mipmaps and level_count(from.w, from.h) or nil)
        end
        if from.type == nil then return image_from_levels(from) end
    end
    local path, bytes, name = file_source(from)
    local tex, w, h = N.image_load(path, bytes, mipmaps)
    if tex then return new_image(tex, w, h, mipmaps and level_count(w, h) or nil) end
    local failure = w
    bytes = bytes or file_bytes(from)
    if core.isDDS(bytes) then return compressed_image(core.newCompressedData(bytes), mipmaps) end
    error("Could not decode file '" .. name .. "' to ImageData: " .. tostring(failure), 0)
end

-- ── Image ────────────────────────────────────────────────────────
function Image:isCompressed() return KINDS[self._format] ~= nil end
function Image:getFormat() return self._format or "rgba8" end
function Image:getMipmapCount() return self._mips or 1 end
local function side(size, mipmap) return max(1, floor(size / 2 ^ (mipmap - 1))) end
local function at_mipmap(self, mipmap)
    if mipmap < 1 or mipmap > self:getMipmapCount() then error("Invalid mipmap index: " .. mipmap, 3) end
    return side(self.w, mipmap), side(self.h, mipmap)
end
function Image:getWidth(mipmap) if mipmap then return (at_mipmap(self, mipmap)) end return self.w end
function Image:getHeight(mipmap) if mipmap then return (select(2, at_mipmap(self, mipmap))) end return self.h end
function Image:getDimensions(mipmap) if mipmap then return at_mipmap(self, mipmap) end return self.w, self.h end
Image.getPixelWidth, Image.getPixelHeight, Image.getPixelDimensions = Image.getWidth, Image.getHeight, Image.getDimensions

function Image:getMipmapFilter() return self._mipFilter or "none", self._mipSharpness or 0 end
function Image:setMipmapFilter(filter, sharpness)
    filter = mipmap_filter(filter)
    if self:getMipmapCount() == 1 then
        if filter ~= "none" then error("Non-mipmapped texture cannot have mipmap filtering.", 2) end
        return
    end
    self._mipFilter, self._mipSharpness = filter, sharpness or 0
    N.tex_mip_filter(self._tex, filter ~= "none", self._mipSharpness)
end

-- replacePixels(imageData [, slice, mipmap, x, y [, new mipmaps]])
function Image:replacePixels(data, slice, mipmap, x, y, remake)
    if slice ~= nil and slice ~= 1 then error("Invalid image slice index " .. slice .. ".", 2) end
    if self:isCompressed() then error("Pixel formats must match.", 2) end
    mipmap = mipmap or 1
    local levels = self._levels
    if mipmap < 1 or mipmap > (levels and self._mips or 1) then error("Invalid image mipmap index " .. mipmap .. ".", 2) end
    x, y = x or 0, y or 0
    local w, h = side(self.w, mipmap), side(self.h, mipmap)
    if x < 0 or y < 0 or x + data.w > w or y + data.h > h then
        error(("Invalid rectangle dimensions (x=%d, y=%d, w=%d, h=%d) for %dx%d Image."):format(x, y, data.w, data.h, w, h), 2)
    end
    -- a texture written to is a new one the first time: it has all its bytes, and is no longer the one of the ImageData it was made from
    if not self._written then self._written = {} end
    local tex = N.tex_write(mipmap > 1 and levels[mipmap - 1] or self._tex, data, x, y, self._written[mipmap]) or error("out of memory", 2)
    self._written[mipmap] = true
    if mipmap > 1 then levels[mipmap - 1] = tex; N.tex_mips(self._tex, levels) return end
    self._tex = tex
    if self._mips and not levels and remake ~= false then N.tex_mips(tex) end
end

function Image:release()
    if self._released then return false end
    self._released = true
    return true
end
