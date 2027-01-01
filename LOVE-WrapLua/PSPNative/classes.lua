-- What games and libraries find by going around love: the game's files through io, which LÖVE started from the game's folder finds, and
-- the class of every kind of object in debug.getregistry(), where libraries add methods to them.

local open, lines = io.open, io.lines
local GAME = "game/"

function io.open(path, mode)
    local f, err, code = open(path, mode)
    if not f and type(path) == "string" and (mode == nil or mode:sub(1, 1) == "r") and not path:find("^/") and not path:find(":", 1, true) then
        f = open(GAME .. path, mode)
    end
    if f then return f end
    return nil, err, code
end

function io.lines(path, ...)
    if path == nil then return lines(nil, ...) end
    local f, err = io.open(path)
    if not f then error("bad argument #1 to 'lines' (" .. tostring(err) .. ")", 2) end
    local formats, n = { ... }, select("#", ...)
    if n == 0 then formats, n = { "*l" }, 1 end
    local function pass(first, ...)
        if first == nil then f:close() end
        return first, ...
    end
    return function() return pass(f:read(unpack(formats, 1, n))) end
end

-- One object of each kind, made when a game first asks: its metatable is the class.
local SAMPLES = {
    Quad = function() return love.graphics.newQuad(0, 0, 1, 1, 1, 1) end,
    Font = function() return love.graphics.getFont() end,
    SpriteBatch = function(image) return love.graphics.newSpriteBatch(image) end,
    ParticleSystem = function(image) return love.graphics.newParticleSystem(image) end,
    Canvas = function() return love.graphics.newCanvas(1, 1) end,
    Mesh = function() return love.graphics.newMesh(3) end,
    Text = function() return love.graphics.newText(love.graphics.getFont()) end,
    Shader = function() return love.graphics.newShader("") end,
    Transform = function() return love.math.newTransform() end,
    RandomGenerator = function() return love.math.newRandomGenerator() end,
    BezierCurve = function() return love.math.newBezierCurve(0, 0, 1, 1) end,
    Source = function() return love.audio.newQueueableSource(8000, 16, 1) end,
    SoundData = function() return love.sound.newSoundData(1) end,
    ByteData = function() return love.data.newByteData(1) end,
    File = function() return love.filesystem.newFile("-") end,
    FileData = function() return love.filesystem.newFileData("", "-") end,
    Channel = function() return love.thread.newChannel() end,
    Thread = function() return love.thread.newThread("return") end,
}

local getregistry, filled = debug.getregistry, false
function debug.getregistry()
    local registry = getregistry()
    if not filled then
        filled = true
        local g = love.graphics
        registry.ImageData, registry.Image = g._ImageData, g._Image
        local pixel = love.image.newImageData(1, 1)
        local image = g.newImage(pixel)
        registry.Joystick = getmetatable(lv1lua.pad)
        for name, make in pairs(SAMPLES) do
            local ok, object = pcall(make, image)
            if ok and object then registry[name] = getmetatable(object) end
        end
    end
    return registry
end
