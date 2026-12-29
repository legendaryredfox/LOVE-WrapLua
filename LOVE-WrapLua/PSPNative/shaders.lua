-- love.graphics.newShader for shaders that change colours: greyscale, flash, tint, palette swap, hue. The PSP has no shaders. core/glsl.lua
-- reads the source and native/src/shader.c runs it on the palette of what is drawn. With a shader that needs the position of the pixel, or
-- one that cannot be read, things are drawn as they are; getWarnings() says why.

local N, g = native, love.graphics
local core = lv1lua.core
local unpack = table.unpack or unpack

local Shader = {}
Shader.__index = Shader
local current

function Shader:type() return "Shader" end
function Shader:typeOf(name) return name == "Shader" or name == "Object" end
function Shader:release()
    if self._released then return false end
    self._released = true
    return true
end
function Shader:getWarnings() return self._reason and "not drawn on this system: " .. self._reason or "" end
function Shader:hasUniform(name)
    local uniform = self._uniforms and self._uniforms[name]
    return uniform ~= nil and uniform.used == true
end

-- The engine points to the texture, so the shader keeps it: replacePixels gives an image another one.
local function set_image(self, number, image)
    self._images[number], self._textures[number] = image, image._tex
    N.shader_image(self._program, number, image._tex)
end
local function find(self, name)
    if not self._uniforms then return nil end
    return self._uniforms[name]
        or error("Shader uniform '" .. tostring(name) .. "' does not exist.\nA common error is to define but not use the variable.", 3)
end
function Shader:send(name, ...)
    local uniform = find(self, name)
    local program = self._program
    if not program or not uniform then return end
    if uniform.image then
        local image = ...
        if type(image) ~= "table" or not image.typeOf or not image:typeOf("Texture") then error("bad argument #2 to 'send' (Texture expected)", 2) end
        set_image(self, uniform.image, image)
    elseif uniform.slot then
        local first = ...
        if uniform.columns == 4 and type(first) == "table" and first.getMatrix then
            N.shader_send(program, uniform.slot, 16, uniform.count or 1, 4, { first:getMatrix() })
        else N.shader_send(program, uniform.slot, uniform.size, uniform.count or 1, uniform.columns or 0, ...) end
    end
end
function Shader:sendColor(name, ...)
    local uniform = find(self, name)
    if not uniform then return end
    if uniform.type ~= "vec3" and uniform.type ~= "vec4" then error("sendColor can only be used on vec3 or vec4 uniforms.", 2) end
    local colors = { ... }
    for i, color in ipairs(colors) do
        local clamped = {}
        for k = 1, 4 do clamped[k] = math.max(0, math.min(1, color[k] or 1)) end
        colors[i] = clamped
    end
    self:send(name, unpack(colors))
end

---@return string
local function source_of(from)
    if type(from) == "table" then return from:getString() end
    if not from:find("\n", 1, true) and love.filesystem.getInfo(from, "file") then return love.filesystem.read(from) end
    return from
end
---@param a string|love.File|love.FileData
---@param b? string|love.File|love.FileData
---@return love.Shader
function g.newShader(a, b)
    if a == nil then error("bad argument #1 to 'newShader' (string expected, got nil)", 2) end
    if not core.compileShader then lv1lua.load("LOVE-WrapLua/core/glsl.lua") end
    local first, second = source_of(a), b and source_of(b)
    local pixel = second and second:find("effect%s*%(") and second or first
    local made = core.compileShader(pixel)
    if second and made.effect then   -- the uniforms of the vertex shader can be sent, for nothing
        for name, uniform in pairs(core.compileShader(pixel == first and second or first).uniforms or {}) do
            if not made.uniforms[name] then made.uniforms[name] = { type = uniform.type, used = true } end
        end
    end
    -- without an effect() there is nothing to tell a wrong name by, and send() takes any
    local self = { _uniforms = made.effect and made.uniforms or nil, _reason = made.reason, _images = {}, _textures = {} }
    if made.program then self._program = N.shader_new(made.program)
    else PSP_LOG("shader not drawn: " .. tostring(made.reason)) end
    return setmetatable(self, Shader)
end

---@param shader? any A love.Shader.
function g.setShader(shader) ---@diagnostic disable-line: redundant-parameter
    if shader ~= nil and getmetatable(shader) ~= Shader then error("bad argument #1 to 'setShader' (Shader expected)", 2) end
    current = shader
    local program = shader and shader._program
    if program then
        for number, image in pairs(shader._images) do set_image(shader, number, image) end
    end
    N.shader_set(program)
end
function g.getShader() return current end
