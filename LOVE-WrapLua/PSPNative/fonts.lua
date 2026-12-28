-- BMFont files for love.graphics.newFont, and love.font. Loaded by extras.lua, over lv1lua.nativeFont of love_psp.lua:
--   wrap(fields)       a Font object
--   source(from)       the path, or nil and the bytes, and the name of what LÖVE loads a file from
--   newFont            newFont for font files the engine reads by itself
local N = native
local g = love.graphics
local native_font = lv1lua.nativeFont

-- ── BMFont ───────────────────────────────────────────────────────
-- The pages become one image, one below the other, so a text never changes the texture.
local function isBMFont(from)
    local path, bytes, name = native_font.source(from)
    if not bytes and not name:lower():match("%.[to]t[fc]$") then bytes = love.filesystem.read(name) end
    return bytes and bytes:sub(1, 4) == "info" and bytes, name, path
end

local function newBMFont(text, name, pictures)
    lv1lua.loadOnce("LOVE-WrapLua/core/bmfont.lua")
    local font = lv1lua.core.readBMFont(text)
    if type(pictures) ~= "table" or pictures.type then pictures = { pictures } end
    local folder = name:match("^(.*/)") or ""
    local ids, pages, tops, width, height = {}, {}, {}, 0, 0
    for id in pairs(font.pages) do ids[#ids + 1] = id end
    for i = 1, #pictures do if not font.pages[i - 1] then ids[#ids + 1] = i - 1 end end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local picture = pictures[id + 1] or folder .. font.pages[id]
        if type(picture) ~= "table" or picture:type() ~= "ImageData" then picture = love.image.newImageData(picture) end
        pages[id], tops[id] = picture, height
        width, height = math.max(width, picture:getWidth()), height + picture:getHeight()
    end
    local chars, kernings = {}, {}
    for char, c in pairs(font.chars) do
        local page = pages[c.page]
        if not page then error("Invalid BMFont character page id: " .. c.page, 0) end
        local w, h = page:getDimensions()
        if c.x < 0 or c.y < 0 or c.x >= w or c.y >= h then error(("Invalid coordinates for BMFont character %d."):format(char), 0) end
        if c.x + c.w > w then error(("Invalid width %d for BMFont character %d."):format(c.w, char), 0) end
        if c.y + c.h > h then error(("Invalid height %d for BMFont character %d."):format(c.h, char), 0) end
        for _, v in ipairs({ char, c.x, c.y + tops[c.page], c.w, c.h, c.xoffset, c.yoffset, c.advance }) do chars[#chars + 1] = v end
    end
    for _, k in ipairs(font.kernings) do for i = 1, 3 do kernings[#kernings + 1] = k[i] end end
    local data = pages[ids[1]]
    if #ids > 1 then
        data = love.image.newImageData(width, height)
        for _, id in ipairs(ids) do data:paste(pages[id], 0, tops[id]) end
    end
    local image = g.newImage(data)
    local made = native_font.wrap({ _f = N.font_bitmap(image._tex, font.ascent, font.lineHeight, chars, kernings), _img = image,
        size = font.lineHeight, asc = font.ascent, desc = 0, height = font.lineHeight, lineheight = 1 })
    return made, data
end

local Rasterizer = lv1lua.util.class("Rasterizer")

-- newFont(file [, size]), newFont(BMFont file [, images]), or newFont(rasterizer)
function g.newFont(from, size, ...)
    if getmetatable(from) == Rasterizer then return from._new() end
    if from ~= nil and type(from) ~= "number" and type(size) ~= "number" then
        local text, name = isBMFont(from)
        if text then return (newBMFont(text, name, size)) end
        if size ~= nil then error("Invalid BMFont file: " .. name, 2) end
    end
    return native_font.newFont(from, size, ...)
end

-- ── love.font ────────────────────────────────────────────────────
love.font = {}

local GlyphData = lv1lua.util.class("GlyphData", "Data")
function GlyphData:getWidth() return self._w end
function GlyphData:getHeight() return self._h end
function GlyphData:getDimensions() return self._w, self._h end
function GlyphData:getAdvance() return self._advance end
function GlyphData:getBearing() return self._bx, self._by end
function GlyphData:getBoundingBox() return self._bx, self._h - self._by, self._w, 2 * self._by - self._h end
function GlyphData:getGlyph() return self._glyph end
function GlyphData:getGlyphString() return love.utf8.char(self._glyph) end
function GlyphData:getFormat() return self._format end
function GlyphData:getString() return self._bytes end
function GlyphData:getSize() return #self._bytes end
function GlyphData:clone()
    local copy = setmetatable({}, GlyphData)
    for k, v in pairs(self) do copy[k] = v end
    return copy
end

-- _new makes its font object, _data has the pixels of a font made of images
local function rasterizer(font, new, data, ascent) return setmetatable({ _font = font, _new = new, _data = data, _ascent = ascent }, Rasterizer) end
function Rasterizer:getHeight() return self._font:getHeight() end
function Rasterizer:getAscent() return self._ascent or math.floor(self._font:getAscent() + 0.5) end
function Rasterizer:getDescent() return math.floor(self._font:getDescent() + 0.5) end
function Rasterizer:getLineHeight() return math.floor(self._font.height * (self._data and 1 or 1.25)) end
function Rasterizer:getAdvance() return (N.font_info(self._font._f)) end
function Rasterizer:getGlyphCount() return (select(2, N.font_info(self._font._f))) end
function Rasterizer:hasGlyphs(...) return self._font:hasGlyphs(...) end
function Rasterizer:getGlyphData(glyph)
    if type(glyph) == "string" then glyph = love.utf8.codepoint(glyph) end
    local font = self._font
    local w, h, advance, bx, by, bytes, u, v = N.font_glyph(font._f, glyph)
    if self._data then
        if w > 0 and h > 0 then
            local part = love.image.newImageData(w, h)
            part:paste(self._data, 0, 0, u, v, w, h)
            bytes = part:getString()
        else bytes = "" end
    end
    return setmetatable({ _glyph = glyph, _w = w, _h = h, _advance = advance, _bx = bx, _by = by, _bytes = bytes,
        _format = self._data and "rgba8" or "la8" }, GlyphData)
end

function love.font.newTrueTypeRasterizer(from, size)
    if type(from) == "number" then from, size = nil, from end
    local function new() return native_font.newFont(from or size or 12, from and (size or 12) or nil) end
    return rasterizer(new(), new)
end
function love.font.newBMFontRasterizer(from, images)
    local text, name = isBMFont(from)
    if not text then error("Invalid BMFont file: " .. name, 2) end
    local font, data = newBMFont(text, name, images)
    return rasterizer(font, function() return (newBMFont(text, name, images)) end, data)
end
function love.font.newImageRasterizer(data, glyphs, spacing)
    local function new() return g.newImageFont(data, glyphs, spacing) end
    return rasterizer(new(), new, data, 0)
end
function love.font.newRasterizer(from, ...)
    if type(from) ~= "number" and type((...)) ~= "number" and isBMFont(from) then return love.font.newBMFontRasterizer(from, ...) end
    return love.font.newTrueTypeRasterizer(from, ...)
end
function love.font.newGlyphData(from, glyph) return from:getGlyphData(glyph) end
package.loaded["love.font"] = love.font
