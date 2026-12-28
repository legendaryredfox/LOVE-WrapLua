-- Array images: one Image object with several pictures of the same size, its layers. Each layer is an image of its own, so this needs
-- nothing from a backend but love.graphics.newImage and draw.
--
-- _layers holds the images; _tex is the texture of the first one, for what takes the object as a plain image (a Mesh).
lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")
lv1lua.core = lv1lua.core or {}

local ArrayImage = lv1lua.util.class("Image", "Texture", "Drawable")
for _, name in ipairs({ "getWidth", "getHeight", "getDimensions", "getPixelWidth", "getPixelHeight", "getPixelDimensions", "getDPIScale",
    "getFilter", "getWrap", "getFormat", "getMipmapFilter", "getMipmapCount", "isCompressed" }) do
    ArrayImage[name] = function(self, ...) return self._layers[1][name](self._layers[1], ...) end
end
for _, name in ipairs({ "setFilter", "setWrap", "setMipmapFilter", "release" }) do
    ArrayImage[name] = function(self, ...)
        for i = 1, #self._layers do self._layers[i][name](self._layers[i], ...) end
        return true
    end
end
function ArrayImage:getTextureType() return "array" end
function ArrayImage:getLayerCount() return #self._layers end
function ArrayImage:getDepth() return 1 end
function ArrayImage:isReadable() return true end
function ArrayImage:isFormatLinear() return false end
function ArrayImage:replacePixels(data, slice, ...)
    local layer = self._layers[slice or 1]
    if not layer then error(("Invalid image slice index %s."):format(tostring(slice)), 2) end
    layer:replacePixels(data, 1, ...)
    self._tex = self._layers[1]._tex
end

local function isArray(texture) return getmetatable(texture) == ArrayImage end
lv1lua.core.isArrayImage = isArray
-- The image of a layer, or LOVE's error.
function lv1lua.core.imageLayer(texture, layer)
    local image = texture._layers[layer]
    if not image then
        error(("Invalid layer: %s (Texture has %d layers)"):format(tostring(layer), #texture._layers), 0)
    end
    return image
end
-- What a draw or a SpriteBatch shows of an array image by itself: the layer of the quad, or the first one.
local function layerOf(quad) return type(quad) == "table" and quad.getLayer and quad:getLayer() or 1 end
lv1lua.core.quadLayer = layerOf

function ArrayImage:_draw(quad, ...)
    return love.graphics.draw(lv1lua.core.imageLayer(self, layerOf(quad)), quad, ...)
end

-- newArrayImage({ image, ... } [, settings]), each a file name or whatever newImage takes. A layer may also be a table of its mipmaps,
-- of which only the first is used where newImage does not take one (lv1lua.core.imageLevels).
function love.graphics.newArrayImage(slices, settings)
    if type(slices) ~= "table" or slices.type then slices = { slices } end
    local layers, w, h = {}, nil, nil
    for i = 1, math.max(1, #slices) do
        local from = slices[i]
        if type(from) == "table" and not from.type and (#from < 2 or not lv1lua.core.imageLevels) then from = from[1] end
        if from == nil then error("bad argument #1 to 'newArrayImage' (ImageData expected, got nil)", 2) end
        local image = love.graphics.newImage(from, settings)
        local iw, ih = image:getDimensions()
        w, h = w or iw, h or ih
        if iw ~= w then error(("Width of image data (slice %d, mipmap level 1) is incorrect (expected %d, got %d)"):format(i, w, iw), 2) end
        if ih ~= h then error(("Height of image data (slice %d, mipmap level 1) is incorrect (expected %d, got %d)"):format(i, h, ih), 2) end
        layers[i] = image
    end
    return lv1lua.util.registerDrawObject(setmetatable({ _layers = layers, _tex = layers[1]._tex }, ArrayImage))
end

-- drawLayer(texture, layer [, quad], x, y, r, sx, sy, ox, oy)
function love.graphics.drawLayer(texture, layer, ...)
    if not isArray(texture) then error("drawLayer can only be used with Array Textures!", 2) end
    return love.graphics.draw(lv1lua.core.imageLayer(texture, layer), ...)
end

for name, what in pairs({ newVolumeImage = "Volume textures are", newCubeImage = "Cubemap textures are" }) do
    love.graphics[name] = function() error(what .. " not supported on this system.", 2) end
end
