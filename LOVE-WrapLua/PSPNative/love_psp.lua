-- LÖVE 11 backend for the native PSP engine (game-independent).
-- Config: global PSP_CONFIG (set by the host script, or psp_config.lua next to the EBOOT), all optional:
--   identity (save name), title, os (love.system.getOS), font (default TTF path inside game/).
-- Sits on the C module `native` (GPU sprites, polygons, TTF text, pad, fs, zlib).
local N = native
PSP_CONFIG = PSP_CONFIG or (loadfile("psp_config.lua") or function() return {} end)()
local CFG = PSP_CONFIG
-- Garbage collector: the PSP has ~40 MB of Lua heap, so collect earlier than stock Lua (pause 200).
-- Config: gc_pause (default 130), gc_stepmul (default 300).
collectgarbage("setpause", CFG.gc_pause or 130); collectgarbage("setstepmul", CFG.gc_stepmul or 300)
-- Games written for desktop RAM stop the collector and step it by time (e.g. a 2 GB "ceiling"): on the PSP that
-- ends in "not enough memory". Ignore collectgarbage("stop") unless the config sets gc_allow_stop = true.
if not CFG.gc_allow_stop then
    local real_gc = collectgarbage
    function collectgarbage(opt, ...)
        if opt == "stop" then return 0 end
        return real_gc(opt, ...)
    end
end
local floor, sin, cos, sqrt, abs, max, min = math.floor, math.sin, math.cos, math.sqrt, math.abs, math.max, math.min
local unpack = unpack

local W, H = 480, 272
local DEFAULT_FONT = (PSP_CONFIG or {}).font or "default.ttf"
local GAME, SAVE = "game/", "save/"

function PSP_LOG(msg)
    local f = io.open("psp_log.txt", "a")
    if f then f:write(tostring(msg), "\n"); f:close() end
end

-- LÖVE runs games on LuaJIT, whose math.randomseed uses the whole number; Lua 5.1 casts the seed to int, so every
-- seed in (-1, 1) restarts the same sequence. Balatro seeds each draw with a fraction from pseudoseed(), and with
-- one sequence its "pick again until available" loops never end. Fractional seeds are spread over the int range.
do
    local seed, floor = math.randomseed, math.floor
    math.randomseed = function(s)
        local n = tonumber(s) or 0
        local i = floor(n)
        if n ~= i then n = (i * 7919 + floor((n - i) * 2147483648)) % 2147483648 end
        return seed(n)
    end
end

love = { _version = "11.5", _psp = true }
function love.getVersion() return 11, 5, 0, "Mysterious Mysteries" end
local love = love

-- The capability record is shared with the other backends: core/capabilities.lua, key "PSPNative".
lv1lua = lv1lua or {}
do
    local caps = loadfile("LOVE-WrapLua/core/capabilities.lua")
    if not caps then error("love_psp.lua needs LOVE-WrapLua/core/capabilities.lua next to the EBOOT", 0) end
    caps()
end
love._backend = lv1lua.core.capabilities("PSPNative")

-- ------------------------------------------------------------------ filesystem
-- love.filesystem is the shared module (LOVE-WrapLua/filesystem.lua) over these hooks: one stat answers existence,
-- kind, size and date, and the game folder is listed from the build manifest, which keeps the real file-name case
-- (the emulator host FS reports 8.3 names in upper case).
lv1lua.mode = lv1lua.mode or "PSPNative"
lv1lua.dataloc = lv1lua.dataloc or ""
lv1lua.loveconf = lv1lua.loveconf or { identity = CFG.identity or "love" }
local manifest
do local f = loadfile("manifest.lua"); if f then manifest = f() end end
lv1lua.fileio = {
    open = function(path, mode)
        local f, err = io.open(path, mode)
        -- the emulator host FS cannot append to a missing file
        if not f and mode == "ab" then f, err = io.open(path, "wb") end
        return f, err
    end,
    loadfile = loadfile,
    stat = N.stat,
    exists = function(path) return N.stat(path) ~= nil end,
    isDir = function(path) return N.stat(path) == "directory" end,
    list = function(dir)
        local rel = manifest and dir:match("^" .. GAME .. "(.*)$")
        if rel then return manifest[(rel:gsub("/+$", ""))] or {} end
        return N.listdir(dir)
    end,
    mkdir = function(path) N.mkdir(path); return N.stat(path) == "directory" end,
    remove = function(path) return N.stat(path) ~= nil and N.remove(path) or false end,
    saveDirectory = function() return SAVE end,
}
-- A write from a love.thread goes to the engine's file thread and the thread waits for it, so the game keeps running, as in LOVE.
-- Returns nil for a write the caller has to do itself. Everything else that touches files waits for a write under way.
local writing = 0
for _, name in ipairs({ "open", "loadfile", "stat", "exists", "isDir", "list", "mkdir", "remove" }) do
    local fn = lv1lua.fileio[name]
    lv1lua.fileio[name] = function(...)
        if writing > 0 then N.file_wait() end
        return fn(...)
    end
end
lv1lua.fileio.write = function(path, data)
    if type(data) ~= "string" or not love.thread._inThread() or love.thread._waiting then return nil end
    writing = writing + 1
    local started = N.file_write(path, data)
    while started == false do
        coroutine.yield()
        started = N.file_write(path, data)
    end
    local done
    while started and done == nil do
        if love.thread._waiting then N.file_wait() else coroutine.yield() end
        done = N.file_poll()
    end
    writing = writing - 1
    return done
end
-- Before the program ends: let the threads finish the files they are writing, for 4 seconds at most.
local function finish_writes()
    local t = N.time()
    love.thread._step()
    while writing > 0 and N.time() - t < 4 do
        N.file_wait()
        love.thread._step()
    end
end
do
    local exit = N.exit
    N.exit = function() finish_writes(); return exit() end
end
lv1lua.exists = lv1lua.fileio.exists
love.filesystem = {}
do
    local chunk = loadfile("LOVE-WrapLua/filesystem.lua")
    if not chunk then error("love_psp.lua needs LOVE-WrapLua/filesystem.lua next to the EBOOT", 0) end
    chunk()
end
local fs = love.filesystem
local resolve = lv1lua.core.resolvePath
PSP_FSCOUNT = {}
for _, name in ipairs({ "read", "write", "append", "getInfo", "createDirectory", "remove", "getDirectoryItems", "load" }) do
    local orig = fs[name]
    fs[name] = function(a, ...)
        local k = name .. ":" .. tostring(a)
        PSP_FSCOUNT[k] = (PSP_FSCOUNT[k] or 0) + 1
        return orig(a, ...)
    end
end

-- ----------------------------------------------------------------------- timer
local timer = {}
love.timer = timer
do
    local t0 = N.time()
    local last, delta, avg, frames, fpst, fps = t0, 0, 0, 0, t0, 0
    function timer.getTime() return N.time() - t0 end
    function timer.step()
        local n = N.time(); delta = n - last; last = n
        avg = avg * 0.9 + delta * 0.1
        frames = frames + 1
        if n - fpst >= 1 then fps = frames; frames = 0; fpst = n end
        return delta
    end
    function timer.getDelta() return delta end
    function timer.getAverageDelta() return avg end
    function timer.getFPS() return fps end
    -- inside a love.thread coroutine, sleeping hands control back to the main loop (threads are cooperative)
function timer.sleep(s)
    if love.thread._inThread() then coroutine.yield() else N.sleep(s) end
end
end

-- ----------------------------------------------------------------------- system
love.system = {
    getOS = function() return CFG.os or "PSP" end,
    getProcessorCount = function() return 1 end,
    openURL = function() return false end,
    getClipboardText = function() return "" end,
    setClipboardText = function() end,
    getPowerInfo = function() return "unknown", nil, nil end,
}
love.arg = { parseGameArguments = function() return {} end }
love.data = {
    compress = function(_, _, data, level) return N.deflate(data, level) end,
    decompress = function(_, _, data) return N.inflate(data) end,
}

-- ----------------------------------------------------------------------- window/mouse/touch/keyboard stubs
love.window = {
    getMode = function() return W, H, { fullscreen = true, vsync = 1, resizable = false, display = 1, msaa = 0, minwidth = W, minheight = H, borderless = false, centered = true } end,
    updateMode = function() return true end, setMode = function() return true end,
    getDesktopDimensions = function() return W, H end,
    getFullscreenModes = function() return { { width = W, height = H } } end,
    getDisplayCount = function() return 1 end,
    toPixels = function(...) return ... end, fromPixels = function(...) return ... end,
    getDPIScale = function() return 1 end, getPixelScale = function() return 1 end,
    isOpen = function() return true end, getTitle = function() return CFG.title or "LOVE" end, setTitle = function() end,
    showMessageBox = function() return true end, setFullscreen = function() return true end,
    getFullscreen = function() return true end, setVSync = function() end, getVSync = function() return 1 end,
    hasFocus = function() return true end, getSafeArea = function() return 0, 0, W, H end,
    isVisible = function() return true end, setIcon = function() return true end,
}
local noop = function() end
love.mouse = {
    setVisible = noop, isVisible = function() return false end, setGrabbed = noop, isGrabbed = function() return false end,
    setRelativeMode = noop, getRelativeMode = function() return false end,
    getPosition = function() return 0, 0 end, getX = function() return 0 end, getY = function() return 0 end,
    isDown = function() return false end, setPosition = noop, newCursor = function() return {} end, setCursor = noop,
}
love.touch = { getTouches = function() return {} end, getPosition = function() return 0, 0 end }
love.keyboard = {
    isDown = function() return false end, isScancodeDown = function() return false end, setKeyRepeat = noop,
    hasKeyRepeat = function() return false end, setTextInput = noop, hasTextInput = function() return false end,
    hasKeyboard = function() return false end,
}

-- ----------------------------------------------------------------------- graphics
local g = {}
love.graphics = g
local bg = { 0, 0, 0, 1 }
local linew = 1
local default_linear = false
local blend_mode = "alpha"
local cur_font
local scissor_rect

local Image = {}; Image.__index = Image
local Quad = {}; Quad.__index = Quad
local Font = {}; Font.__index = Font
local Text = {}; Text.__index = Text
local Stub = {}; Stub.__index = Stub

function g.getWidth() return W end
function g.getHeight() return H end
function g.getDimensions() return W, H end
g.getPixelWidth = g.getWidth; g.getPixelHeight = g.getHeight; g.getPixelDimensions = g.getDimensions
function g.getDPIScale() return 1 end
function g.isActive() return true end
function g.isCreated() return true end
function g.isGammaCorrect() return false end
function g.getSystemLimits() return love._backend.limits end
function g.getRendererInfo() return "PSP", "GE", "Sony", "1.0" end
function g.getSupported() return love._backend.supported end
function g.setDefaultFilter(min, mag) default_linear = (min == "linear" or mag == "linear") end
function g.getDefaultFilter() return default_linear and "linear" or "nearest", default_linear and "linear" or "nearest" end
function g.setLineStyle() end
function g.setLineJoin() end
function g.setLineWidth(w) linew = w end
function g.getLineWidth() return linew end
function g.setPointSize() end
function g.setColorMask() end
function g.setDepthMode() end
function g.setWireframe() end
function g.setMeshCullMode() end

local function readcolor(a, b, c, d)
    if type(a) == "table" then return a[1], a[2], a[3], a[4] or 1 end
    return a, b, c, d or 1
end
g.setColor, g.getColor = N.set_color, N.get_color
function g.setBackgroundColor(a, b, c, d) bg[1], bg[2], bg[3], bg[4] = readcolor(a, b, c, d) end
function g.getBackgroundColor() return bg[1], bg[2], bg[3], bg[4] end
function g.clear(a, b, c, d)
    if a == nil or a == false then N.clear(bg[1], bg[2], bg[3], bg[4]) return end
    local r, gg, bb, aa = readcolor(a, b, c, d)
    N.clear(r, gg, bb, aa)
end
function g.setBlendMode(mode)
    blend_mode = mode
    N.blend(mode == "add" and 1 or mode == "multiply" and 2 or 0)
end
function g.getBlendMode() return blend_mode, "alphamultiply" end
function g.setScissor(x, y, w, h)
    if x == nil then scissor_rect = nil; N.scissor(); return end
    scissor_rect = { x, y, w, h }; N.scissor(x, y, w, h)
end
function g.getScissor() if scissor_rect then return unpack(scissor_rect) end end

-- transforms live in C (matrix stack)
g.push, g.pop, g.origin, g.translate, g.scale, g.rotate = N.push, N.pop, N.origin, N.translate, N.scale, N.rotate
g.shear = N.shear
function g.transformPoint(x, y)
    local a, b, c, d, e, f = N.get_matrix()
    return a * x + c * y + e, b * x + d * y + f
end
function g.inverseTransformPoint(x, y)
    local a, b, c, d, e, f = N.get_matrix()
    local det = a * d - b * c
    if det == 0 then return x, y end
    x, y = x - e, y - f
    return (d * x - c * y) / det, (a * y - b * x) / det
end
-- A love.math Transform keeps a column-major 3x3 in `_m`: columns (1,2), (4,5) and the translation (7,8).
function g.applyTransform(t)
    local m = t and t._m
    if m then N.mul_matrix(m[1], m[2], m[4], m[5], m[7], m[8]) end
end
function g.replaceTransform(t)
    local m = t and t._m
    if m then N.set_matrix(m[1], m[2], m[4], m[5], m[7], m[8]) end
end
function g.reset()
    N.reset_stack(); g.setColor(1, 1, 1, 1)
    g.setBlendMode("alpha"); g.setScissor(); linew = 1
end

-- images
local ImageData = {}; ImageData.__index = ImageData
function g.newImage(path)
    if type(path) == "table" and getmetatable(path) == ImageData then  -- from love.image.newImageData (shares the texture)
        local d = path
        local tex = d._tex
        if not tex and not d._rg then d:_materialize() end
        if d._rg then
            tex = d:_upload()
            if not tex then error("Could not create the texture (out of memory)", 2) end
        end
        N.tex_filter(tex, default_linear)
        return setmetatable({ _tex = tex, w = d.w, h = d.h, linear = default_linear }, Image)
    end
    local p = type(path) == "string" and (love.filesystem.getInfo(path) and (resolve(path))) or nil
    if not p then error("Could not open file " .. tostring(path), 2) end
    local tex, w, h = N.image_load(p)
    if not tex then error("Could not load image " .. p .. ": " .. tostring(w), 2) end
    N.tex_filter(tex, default_linear)
    return setmetatable({ _tex = tex, w = w, h = h, linear = default_linear }, Image)
end
function ImageData:getWidth() return self.w end
function ImageData:getHeight() return self.h end
function ImageData:getDimensions() return self.w, self.h end
local function inRange(d, x, y, level)
    if type(x) ~= "number" or type(y) ~= "number" or x < 0 or y < 0 or x >= d.w or y >= d.h then
        error(("Attempt to get out-of-range pixel (%s, %s)"):format(tostring(x), tostring(y)), level + 1)
    end
end
-- CPU pixels live as two numbers per pixel (r + g*256, b + a*256), which stay exact in single precision floats.
local function materialize(d)
    if d._rg then return end
    local rg, ba, n = {}, {}, d.w * d.h
    if d._tex then
        local i = 1
        for y = 0, d.h - 1 do
            for x = 0, d.w - 1 do
                local r, gr, b, a = N.tex_pixel(d._tex, x, y)
                rg[i], ba[i] = r + gr * 256, b + a * 256; i = i + 1
            end
        end
    else
        for i = 1, n do rg[i], ba[i] = 0, 0 end
    end
    d._rg, d._ba, d._tex = rg, ba, nil
end
ImageData._materialize = materialize
function ImageData:getPixel(x, y)
    inRange(self, x, y, 2)
    if self._rg then
        local i = y * self.w + x + 1
        local rg, ba = self._rg[i], self._ba[i]
        return (rg % 256) / 255, math.floor(rg / 256) / 255, (ba % 256) / 255, math.floor(ba / 256) / 255
    end
    if not self._tex then return 0, 0, 0, 0 end
    local r, gr, b, a = N.tex_pixel(self._tex, x, y)
    return r / 255, gr / 255, b / 255, a / 255
end
local function to255(v) v = (tonumber(v) or 0) * 255 + 0.5; return v < 0 and 0 or v > 255 and 255 or math.floor(v) end
function ImageData:setPixel(x, y, r, gr, b, a)
    inRange(self, x, y, 2)
    if type(r) == "table" then r, gr, b, a = r[1], r[2], r[3], r[4] end
    materialize(self)
    local i = y * self.w + x + 1
    self._rg[i] = to255(r) + to255(gr) * 256
    self._ba[i] = to255(b) + to255(a == nil and 1 or a) * 256
end
function ImageData:mapPixel(fn, sx, sy, sw, sh)
    sx, sy = sx or 0, sy or 0; sw, sh = sw or self.w - sx, sh or self.h - sy
    for y = sy, sy + sh - 1 do
        for x = sx, sx + sw - 1 do
            local r, gr, b, a = fn(x, y, self:getPixel(x, y))
            self:setPixel(x, y, r, gr, b, a)
        end
    end
end
function ImageData:clone()
    materialize(self)
    local rg, ba = {}, {}
    for i = 1, self.w * self.h do rg[i], ba[i] = self._rg[i], self._ba[i] end
    return setmetatable({ w = self.w, h = self.h, _rg = rg, _ba = ba }, ImageData)
end
function ImageData:paste(src, dx, dy, sx, sy, sw, sh)
    materialize(self); materialize(src)
    sx, sy = sx or 0, sy or 0; sw, sh = sw or src.w - sx, sh or src.h - sy
    for y = 0, sh - 1 do
        local ty, fy = dy + y, sy + y
        if ty >= 0 and ty < self.h and fy >= 0 and fy < src.h then
            for x = 0, sw - 1 do
                local tx, fx = dx + x, sx + x
                if tx >= 0 and tx < self.w and fx >= 0 and fx < src.w then
                    local to, from = ty * self.w + tx + 1, fy * src.w + fx + 1
                    self._rg[to], self._ba[to] = src._rg[from], src._ba[from]
                end
            end
        end
    end
end
function ImageData:getFormat() return "rgba8" end
function ImageData:getString()
    materialize(self)
    local rg, ba, parts, n = self._rg, self._ba, {}, self.w * self.h
    -- unpack and string.char take at most about 8000 values per call (LUAI_MAXCSTACK), so 1024 pixels at a time
    local char, floor = string.char, math.floor
    for from = 1, n, 1024 do
        local bytes, k = {}, 0
        for i = from, math.min(n, from + 1023) do
            local p, q = rg[i], ba[i]
            bytes[k + 1], bytes[k + 2], bytes[k + 3], bytes[k + 4] = p % 256, floor(p / 256), q % 256, floor(q / 256)
            k = k + 4
        end
        parts[#parts + 1] = char(unpack(bytes, 1, k))
    end
    return table.concat(parts)
end
function ImageData:_upload()
    return (N.image_from_rgba(self.w, self.h, self:getString()))
end
function ImageData._fromRGBA(w, h, str)
    local rg, ba, byte = {}, {}, string.byte
    for i = 1, w * h do
        local r, gr, b, a = byte(str, i * 4 - 3, i * 4)
        rg[i], ba[i] = r + gr * 256, b + a * 256
    end
    return setmetatable({ w = w, h = h, _rg = rg, _ba = ba }, ImageData)
end
function ImageData:encode(format, filename)
    if format ~= "png" then error("Unsupported image format: " .. tostring(format) .. " (png only)", 2) end
    local png = N.png_encode(self.w, self.h, self:getString())
    if not png then error("Could not encode the image", 2) end
    if filename then love.filesystem.write(filename, png) end
    return love.filesystem.newFileData(png, filename or "image.png")
end
function ImageData:release() return true end            -- an unmodified file ImageData shares its texture with the Image
function ImageData:type() return "ImageData" end
function ImageData:typeOf(t) return t == "ImageData" or t == "Data" or t == "Object" end
g._ImageData = ImageData
function Image:getWidth() return self.w end
function Image:getHeight() return self.h end
function Image:getDimensions() return self.w, self.h end
Image.getPixelWidth = Image.getWidth; Image.getPixelHeight = Image.getHeight; Image.getPixelDimensions = Image.getDimensions
function Image:getDPIScale() return 1 end
function Image:setFilter(min, mag) self.linear = (min == "linear" or mag == "linear"); if self._tex then N.tex_filter(self._tex, self.linear) end end
function Image:getFilter() return self.linear and "linear" or "nearest", self.linear and "linear" or "nearest" end
function Image:setWrap() end
function Image:type() return "Image" end
function Image:typeOf(t) return t == "Image" or t == "Texture" or t == "Drawable" end
function Image:release() end

function g.newQuad(x, y, w, h, sw, sh) return setmetatable({ x = x, y = y, w = w, h = h }, Quad) end
function Quad:getViewport() return self.x, self.y, self.w, self.h end
function Quad:setViewport(x, y, w, h) self.x, self.y, self.w, self.h = x, y, w, h end
function Quad:type() return "Quad" end
function Quad:release() return true end
function Quad:typeOf(t) return t == "Quad" or t == "Object" end

-- stubs for features the PSP lacks: shaders, canvas, video
function Stub:send() end
function Stub:sendColor() end
function Stub:hasUniform() return false end
function Stub:getWidth() return self._w or W end
function Stub:getHeight() return self._h or H end
function Stub:getDimensions() return self._w or W, self._h or H end
Stub.getPixelWidth = Stub.getWidth; Stub.getPixelHeight = Stub.getHeight; Stub.getPixelDimensions = Stub.getDimensions
function Stub:setFilter() end
function Stub:getFilter() return "linear", "linear" end
function Stub:release() end
function Stub:play() end
function Stub:pause() end
function Stub:isPlaying() return false end
function Stub:getSource() return nil end
function Stub:getDuration() return 0 end
function Stub:rewind() end
function Stub:seek() end
function Stub:tell() return 0 end
function Stub:setLooping() end
function Stub:newImageData() return {} end
function Stub:getWarnings() return "" end
g.newShader = function() return setmetatable({ _stub = true }, Stub) end
g.newVideo = function() return setmetatable({ _stub = true }, Stub) end
g.setShader = noop
g.getShader = function() return nil end
-- Canvas: render-to-texture in spare VRAM (native.canvas_*). Two 512x<=256 RGBA targets fit next to the screen buffers;
-- a canvas that does not fit (too big, or VRAM exhausted) is "null": setCanvas on it leaves the current target
-- unchanged (content goes wherever it was going) and drawing the canvas itself draws nothing (the old stub behaviour).
local Canvas = setmetatable({}, { __index = Image }); Canvas.__index = Canvas
g._Canvas = Canvas
local current_canvas = nil
function g.newCanvas(w, h)
    if type(w) ~= "number" then w, h = 480, 272 end
    h = type(h) == "number" and h or w
    local tex = N.canvas_new(w, h)
    if tex then N.tex_filter(tex, default_linear) end
    return setmetatable({ _tex = tex, w = w, h = h, linear = default_linear, _null = tex == nil }, Canvas)
end
function Canvas:type() return "Canvas" end
function Canvas:typeOf(t) return t == "Canvas" or t == "Texture" or t == "Drawable" or t == "Object" end
function Canvas:getMSAA() return 0 end
function Canvas:getFormat() return "normal" end
function Canvas:newImageData() return setmetatable({ w = self.w, h = self.h }, ImageData) end   -- CPU readback: not supported
function Canvas:renderTo(fn) local prev = current_canvas; g.setCanvas(self); fn(); g.setCanvas(prev) end
function g.setCanvas(c, ...)
    if type(c) == "table" and getmetatable(c) ~= Canvas then c = c[1] end   -- {canvas, stencil = true}
    current_canvas = c
    if c == nil then N.canvas_set(nil)
    elseif not c._null then N.canvas_set(c._tex) end
    if scissor_rect then N.scissor(scissor_rect[1], scissor_rect[2], scissor_rect[3], scissor_rect[4]) else N.scissor() end
end
function g.getCanvas() return current_canvas end

local present_n, draws_n = 0, 0   -- frame log (PSP_FRAMELOG)
-- draw: (drawable, [quad,] x, y, r, sx, sy, ox, oy)
local nativedraw, font_width = N.draw, N.font_width

function g.draw(obj, a, b, c, d, e, f, h, i)
    draws_n = draws_n + 1
    local mt = getmetatable(obj)
    if mt == Image or mt == Canvas then
        if obj._null then return end
        if getmetatable(a) == Quad then
            nativedraw(obj._tex, a.x, a.y, a.w, a.h, b, c, d, e, f, h, i)
        else
            nativedraw(obj._tex, 0, 0, obj.w, obj.h, a, b, c, d, e, f, h)
        end
    elseif mt == Text then
        obj:_draw(a, b, c, d, e, f, h)
    elseif obj ~= nil and lv1lua and lv1lua.util.isDrawObject(obj) then   -- SpriteBatch, ParticleSystem (shared)
        obj:_draw(a, b, c, d, e, f, h)
    end
    -- Canvas / Video / Shader stubs draw nothing
end
-- The engine draws images, canvases, quads (native/src/sprite.c) and Text objects (native/src/text.c) itself and calls the function
-- above for the rest.
g.draw = N.draw_object(Image, Canvas, Quad, g.draw, Text)

-- fonts
local font_cache = {}
function g.newFont(path, size)
    if type(path) == "number" then size = path; path = DEFAULT_FONT end
    size = size or 12
    local p = resolve(path)
    if not p then error("Could not open font " .. tostring(path), 2) end
    local nf, asc, desc, lh = N.font_load(p, size)
    if not nf then error("font load failed: " .. tostring(asc), 2) end
    return setmetatable({ _f = nf, size = size, asc = asc, desc = desc, lh = lh, lineheight = 1 }, Font)
end
function g.setFont(f) cur_font = f; N.print_font(f and f._f) end
function g.setNewFont(path, size) g.setFont(g.newFont(path, size)); return cur_font end
function g.getFont()
    if not cur_font then g.setFont(g.newFont(DEFAULT_FONT, 12)) end
    return cur_font
end
local function plain(text)
    if type(text) == "string" then return text end
    if type(text) == "table" then
        local parts = {}
        for i = 1, #text do if type(text[i]) ~= "table" then parts[#parts + 1] = tostring(text[i]) end end
        return table.concat(parts)
    end
    return tostring(text)
end
local CHAR = "[%z\1-\127\194-\244][\128-\191]*"
-- An image font keeps `_g` (character -> {x, width} in the image) and draws quads of `_img`; a TTF font keeps `_f`.
local function imgwidth(font, text)
    local gl, extra, best = font._g, font.extra, 0
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local w = 0
        for ch in line:gmatch(CHAR) do local q = gl[ch]; if q then w = w + q[2] + extra end end
        if w > best then best = w end
    end
    return best
end
local function imgdraw(font, text, x, y, r, sx, sy, ox, oy, penx, peny, cr, cg, cb, ca)
    r = r or 0; sx = sx or 1; sy = sy or sx; ox = ox or 0; oy = oy or 0
    local gl, tex, h, extra = font._g, font._img._tex, font.h, font.extra
    local lh = h * font.lineheight
    local cs, sn = 1, 0
    if r ~= 0 then cs, sn = cos(r), sin(r) end
    local r0, g0, b0, a0
    if cr then
        r0, g0, b0, a0 = N.get_color()
        N.set_color(r0 * cr, g0 * cg, b0 * cb, a0 * (ca or 1))
    end
    local py = peny
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local px = penx
        for ch in line:gmatch(CHAR) do
            local q = gl[ch]
            if q then
                local lx, ly = (px - ox) * sx, (py - oy) * sy
                nativedraw(tex, q[1], 0, q[2], h, x + lx * cs - ly * sn, y + lx * sn + ly * cs, r, sx, sy, 0, 0)
                px = px + q[2] + extra
            end
        end
        py = py + lh
    end
    if cr then N.set_color(r0, g0, b0, a0) end
end
function g.newImageFont(src, glyphs, extra)
    local img
    if type(src) == "string" or getmetatable(src) == ImageData then img = g.newImage(src)
    elseif getmetatable(src) == Image then img = src
    else error("newImageFont: expected a filename, an Image or an ImageData", 2) end
    local tex, w, h = img._tex, img.w, img.h
    local sr, sg, sb, sa = N.tex_pixel(tex, 0, 0)
    local function spacer(x)
        local r, gr, b, a = N.tex_pixel(tex, x, 0)
        return r == sr and gr == sg and b == sb and a == sa
    end
    local ranges, x = {}, 0
    while x < w do
        while x < w and spacer(x) do x = x + 1 end
        if x >= w then break end
        local start = x
        while x < w and not spacer(x) do x = x + 1 end
        ranges[#ranges + 1] = { start, x - start }
    end
    local gl, n = {}, 0
    for ch in glyphs:gmatch(CHAR) do
        n = n + 1
        if not ranges[n] then break end
        gl[ch] = ranges[n]
    end
    local total = select(2, glyphs:gsub(CHAR, ""))
    if total ~= #ranges then
        error(("Number of glyphs in the ImageFont image (%d) does not match the glyph string (%d)"):format(#ranges, total), 2)
    end
    return setmetatable({ _g = gl, _img = img, h = h, size = h, asc = h, desc = 0, lh = h, extra = extra or 0, lineheight = 1 }, Font)
end
function Font:getWidth(text)
    if self._g then return imgwidth(self, plain(text)) end
    return font_width(self._f, plain(text))
end
function Font:getHeight() return floor(self.asc - self.desc + 0.5) end
function Font:getAscent() return self.asc end
function Font:getDescent() return self.desc end
function Font:getBaseline() return self.asc end
function Font:getLineHeight() return self.lineheight end
function Font:setLineHeight(h) self.lineheight = h end
function Font:hasGlyphs(text)
    if self._g then
        for ch in plain(text):gmatch(CHAR) do if ch ~= "\n" and not self._g[ch] then return false end end
        return true
    end
    return N.font_has(self._f, plain(text))
end
function Font:setFilter() end
function Font:getFilter() return "linear", "linear" end
function Font:getDPIScale() return 1 end
function Font:setFallbacks() end
function Font:type() return "Font" end
function Font:typeOf(t) return t == "Font" or t == "Object" end
function Font:getWrap(text, limit)
    text = plain(text)
    if self._f then return N.font_wrap(self._f, text, limit) end
    local lines, maxw = {}, 0
    for para in (text .. "\n"):gmatch("([^\n]*)\n") do
        local line = ""
        for word in para:gmatch("%S+") do
            local try = line == "" and word or (line .. " " .. word)
            if line ~= "" and self:getWidth(try) > limit then
                lines[#lines + 1] = line; maxw = max(maxw, self:getWidth(line)); line = word
            else line = try end
        end
        lines[#lines + 1] = line; maxw = max(maxw, self:getWidth(line))
    end
    return maxw, lines
end

-- Text in an image font: a string or a coloured text, on lines wrapped to limit or, without one, broken at "\n" only.
local function imglines(font, text, limit)
    local whole = plain(text)
    if limit then return font:getWrap(whole, limit) end
    local lines = {}
    for line in (whole .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    return imgwidth(font, whole), lines
end
local function imgtext(font, text, limit, align, x, y, r, sx, sy, ox, oy)
    local _, lines = imglines(font, text, limit)
    local lh = font:getHeight() * font.lineheight
    local whole, ends = plain(text), {}   -- ends: { last byte, colour } of each part of a coloured text
    if type(text) == "table" then
        local col, n = nil, 0
        for i = 1, #text do
            if type(text[i]) == "table" then col = text[i] else n = n + #tostring(text[i]); ends[#ends + 1] = { n, col } end
        end
    end
    local at, part = 1, 1
    for i, line in ipairs(lines) do
        local dx, dy = 0, (i - 1) * lh
        if limit and align == "center" then dx = (limit - imgwidth(font, line)) / 2 elseif limit and align == "right" then dx = limit - imgwidth(font, line) end
        if #ends == 0 then imgdraw(font, line, x, y, r, sx, sy, ox, oy, dx, dy)
        else
            local run = ""
            local function flush()
                local col = ends[part][2] or {}
                if run ~= "" then imgdraw(font, run, x, y, r, sx, sy, ox, oy, dx, dy, col[1], col[2], col[3], col[4]) end
                dx = dx + imgwidth(font, run); run = ""
            end
            for ch in line:gmatch(CHAR) do
                if ch ~= " " or not limit then   -- wrapping changes the blanks, the rest is in the same order
                    if limit then at = whole:find("%S", at) or at end
                    while part < #ends and at > ends[part][1] do flush(); part = part + 1 end
                    at = at + #ch
                end
                run = run .. ch
            end
            flush()
            if not limit then at = at + 1 end   -- the line break
        end
    end
end

-- Text objects. In a TTF font the engine keeps the glyphs, already placed, in _text (native/src/text.c). `only` is the text of the
-- last set, or `items` lists what was added: setFont lays it out again, and an image font draws from it.
function g.newText(font, text)
    if not font._f then
        local t = setmetatable({ font = font, w = 0, h = 0 }, Text)
        if text ~= nil then t:set(text) end
        return t
    end
    local glyphs, w, lines = N.text_new(font._f, text)
    return setmetatable({ font = font, _text = glyphs, only = text, w = w or 0, h = lines and floor(font.asc - font.desc + 0.5) * lines or 0 }, Text)
end
g.newTextBatch = g.newText
local function place(self, text, limit, align, ...)
    local font, w, lines = self.font, nil, nil
    local lh = font:getHeight()
    if limit then lh = lh * font.lineheight end
    if self._text then w, lines = N.text_add(self._text, text, limit, align, limit and lh, ...)
    else w, lines = imglines(font, text, limit); lines = #lines end
    self.w = w; self.h = lh * lines
end
local function add(self, text, limit, align, ...)
    local items = self.items
    if not items then
        items = {}; self.items = items
        if self.only ~= nil then items[1] = { self.only, w = self.w, h = self.h } end
        self.only = nil
    end
    place(self, text, limit, align, ...)
    items[#items + 1] = { text, limit, align, w = self.w, h = self.h, ... }
    return #items
end
function Text:clear()
    if self._text then N.text_clear(self._text) end
    self.items = nil; self.only = nil; self.w = 0; self.h = 0
end
function Text:set(text)
    if text == nil then return self:clear() end
    local glyphs, font = self._text, self.font
    if glyphs then
        local w, lines = N.text_set(glyphs, text)
        self.w = w; self.h = floor(font.asc - font.desc + 0.5) * lines
    else place(self, text) end
    self.items = nil; self.only = text
end
function Text:setf(text, limit, align) self:clear(); add(self, text, limit, align) end
function Text:add(text, ...) return add(self, text, nil, nil, ...) end
function Text:addf(text, limit, align, ...) return add(self, text, limit, align, ...) end
function Text:setFont(font)
    local items, only = self.items, self.only
    self:clear()
    self.font = font
    if not font._f then self._text = nil
    elseif self._text then N.text_font(self._text, font._f)
    else self._text = N.text_new(font._f) end
    if only ~= nil then self:set(only) end
    for _, it in ipairs(items or {}) do add(self, unpack(it, 1, 10)) end
end
function Text:getFont() return self.font end
-- of the text with that index, the last one without it
function Text:getDimensions(index)
    if not index or index == 1 and self.only ~= nil then return self.w, self.h end
    local it = self.items and self.items[index]
    if it then return it.w, it.h end
    return 0, 0
end
function Text:getWidth(index) if index then return (self:getDimensions(index)) end return self.w end
function Text:getHeight(index) if index then return (select(2, self:getDimensions(index))) end return self.h end
function Text:type() return "Text" end
function Text:typeOf(t) return t == "Text" or t == "Drawable" or t == "Object" end
function Text:release() self:clear(); return true end
-- the engine draws a Text that has a _text without coming here
function Text:_draw(x, y, r, sx, sy, ox, oy)
    if self.only ~= nil then return imgtext(self.font, self.only, nil, nil, x or 0, y or 0, r, sx, sy, ox, oy) end
    if not self.items then return end
    g.push()
    g.translate(x or 0, y or 0); g.rotate(r or 0); g.scale(sx or 1, sy or sx or 1); g.translate(-(ox or 0), -(oy or 0))
    for _, it in ipairs(self.items) do imgtext(self.font, it[1], it[2], it[3], it[4] or 0, it[5] or 0, unpack(it, 6, 10)) end
    g.pop()
end
g.print = N.print_object(function(text, x, y, r, sx, sy, ox, oy)
    local font = g.getFont()
    if type(text) ~= "table" then text = tostring(text) end
    if font._g then imgtext(font, text, nil, nil, x or 0, y or 0, r, sx, sy, ox, oy)
    else N.text_print(font._f, text, nil, nil, nil, x, y, r, sx, sy, ox, oy) end
end)
function g.printf(text, x, y, limit, align, r, sx, sy, ox, oy)
    local font = g.getFont()
    local lh = font:getHeight() * font.lineheight
    if type(text) ~= "table" then text = tostring(text) end
    if font._g then imgtext(font, text, limit, align, x or 0, y or 0, r, sx, sy, ox, oy)
    elseif type(text) == "table" or align == "justify" then N.text_print(font._f, text, limit, align, lh, x, y, r, sx, sy, ox, oy)
    else N.font_printf(font._f, text, limit, align, lh, x, y, r, sx, sy, ox, oy) end
end

-- primitives (transform + colour applied in C)
local fill_rect, round_rect, polygon, polyline, ellipse, arc = N.fill_rect, N.round_rect, N.polygon, N.polyline, N.ellipse, N.arc
function g.rectangle(mode, x, y, w, h, rx, ry)
    if mode == "fill" and not (rx and rx > 0) then return fill_rect(x, y, w, h) end
    round_rect(mode == "fill", linew, x, y, w, h, rx, ry)
end
function g.polygon(mode, ...) polygon(mode == "fill", linew, ...) end
function g.line(...) polyline(linew, ...) end
function g.circle(mode, x, y, r, segs) ellipse(mode == "fill", linew, x, y, r, r, segs or 24) end
function g.ellipse(mode, x, y, rx, ry, segs) ellipse(mode == "fill", linew, x, y, rx, ry or rx, segs or 24) end
-- arc(drawmode, arctype, x, y, radius, angle1, angle2 [, segments]); arctype "pie" (default), "open", "closed", or left out.
function g.arc(mode, arctype, x, y, radius, a1, a2, segments)
    if type(arctype) == "number" then arctype, x, y, radius, a1, a2, segments = "pie", arctype, x, y, radius, a1, a2 end
    arc(mode == "fill", linew, arctype or "pie", x, y, radius, a1, a2, segments or 20)
end
function g.points() end

-- frame handling
local screenshots = {}
function g.captureScreenshot(target)
    if type(target) ~= "string" and type(target) ~= "function" then
        error("captureScreenshot expects a filename or a callback function", 2)
    end
    screenshots[#screenshots + 1] = target
end
local function flushScreenshots()
    local list = screenshots; screenshots = {}
    local rgba = N.screen_rgba()
    if not rgba then return end
    for _, target in ipairs(list) do
        if type(target) == "string" then
            local png = N.png_encode(W, H, rgba)
            if png then love.filesystem.write(target, png) end
        else
            target(ImageData._fromRGBA(W, H, rgba))
        end
    end
end
function g.present()
    present_n = present_n + 1
    if PSP_FRAMELOG and present_n % PSP_FRAMELOG == 0 then
        if N.draw_calls then draws_n = draws_n + N.draw_calls() / PSP_FRAMELOG end
        PSP_LOG(string.format("present #%d t=%.1f lua=%dKB tex=%dKB draws/frame~%d canvas=%s", present_n, love.timer.getTime(), collectgarbage("count"), (N.tex_mem and N.tex_mem() or 0) / 1024, draws_n, tostring(current_canvas ~= nil)))
    end
    draws_n = 0
    if N.exit_wanted() then finish_writes() end
    N.end_frame(true)
    if screenshots[1] then flushScreenshots() end
    N.begin_frame()
    N.reset_stack()
    N.blend(0); N.scissor(); scissor_rect = nil; current_canvas = nil
end
love._begin = function() N.begin_frame() end

-- ------------------------------------------------------------------------ audio / sound
-- Sources are C voices mixed by the engine's audio thread (native/src/audio.c): .mp3 only, decoded on the Media Engine,
-- with pitch, volume, looping and seek. `lovepsp package` converts a game's .ogg and .wav files to .mp3, and a name
-- ending in .ogg or .wav plays its .mp3 sibling. A file that cannot be played (other formats, missing, unreadable, an
-- .ogg or .wav that was not converted) gives a silent source and a
-- line in psp_log.txt, so a game that loads its sounds at start keeps running.
local Source = {}; Source.__index = Source
local all_sources = setmetatable({}, { __mode = "k" })

local function wrap_source(h, kind)
    local s = setmetatable({ _h = h, _kind = kind, _vol = 1, _pitch = 1, _loop = false }, Source)
    all_sources[s] = true
    return s
end

love.audio = {}
local NOAUDIO = loadfile("noaudio.flag") ~= nil   -- noaudio.flag next to the EBOOT: every source is silent (A/B runs)
function love.audio.newSource(path, kind)
    if NOAUDIO then return setmetatable({ _stub = true }, Stub) end
    if type(path) ~= "string" then
        PSP_LOG("audio: newSource needs a file name, got " .. type(path) .. "; silent source")
        return setmetatable({ _stub = true }, Stub)
    end
    local sibling = path:gsub("%.[oO][gG][gG]$", ".mp3")
    sibling = sibling:gsub("%.[wW][aA][vV]$", ".mp3")
    local p = resolve(sibling) or resolve(path)
    if not p then
        PSP_LOG("audio: " .. path .. " not found; silent source")
        return setmetatable({ _stub = true }, Stub)
    end
    local h, err = N.audio_new(p, kind == "stream")
    if not h then
        PSP_LOG("audio: " .. path .. ": " .. tostring(err) .. "; silent source")
        return setmetatable({ _stub = true }, Stub)
    end
    return wrap_source(h, kind or "static")
end
local function each(list, fn, ...)
    if #list == 1 and type(list[1]) == "table" and not getmetatable(list[1]) then list = list[1] end
    for i = 1, #list do local s = list[i]; if s and s[fn] then s[fn](s, ...) end end
end
function love.audio.play(...) each({ ... }, "play") end
function love.audio.pause(...)
    if select("#", ...) == 0 then for s in pairs(all_sources) do if s:isPlaying() then s:pause() end end
    else each({ ... }, "pause") end
end
function love.audio.stop(...)
    if select("#", ...) == 0 then for s in pairs(all_sources) do s:stop() end
    else each({ ... }, "stop") end
end
function love.audio.resume(...) each({ ... }, "play") end
function love.audio.setVolume(v) N.audio_master(v) end
function love.audio.getVolume() return N.audio_master() end
function love.audio.getActiveSourceCount() return N.audio_count() end
love.audio.setPosition = noop
love.audio.getPosition = function() return 0, 0, 0 end
love.audio.setOrientation = noop
love.audio.setVelocity = noop
love.audio.setDistanceModel = noop
love.audio.getDistanceModel = function() return "inverseclamped" end
love.audio.setDopplerScale = noop
love.audio.getMaxSourceEffects = function() return 0 end
love.audio.isEffectsSupported = function() return false end
love.audio.getRecordingDevices = function() return {} end

function Source:play() return N.audio_play(self._h) end
function Source:pause() N.audio_pause(self._h) end
function Source:stop() N.audio_stop(self._h) end
function Source:resume() N.audio_play(self._h) end
function Source:rewind() N.audio_seek(self._h, 0) end
function Source:isPlaying() return N.audio_is_playing(self._h) end
function Source:isPaused() return N.audio_is_paused(self._h) end
function Source:isStopped() return not N.audio_is_playing(self._h) and not N.audio_is_paused(self._h) end
function Source:setVolume(v) self._vol = v; N.audio_volume(self._h, v) end
function Source:getVolume() return self._vol end
function Source:setPitch(p) self._pitch = p; N.audio_pitch(self._h, p) end
function Source:getPitch() return self._pitch end
function Source:setLooping(b) self._loop = b and true or false; N.audio_loop(self._h, self._loop) end
function Source:isLooping() return self._loop end
local function secs(self, v, unit)
    if unit == "samples" then local rate = N.audio_info(self._h); return v * rate end
    return v
end
function Source:seek(pos, unit)
    if unit == "samples" then local rate = N.audio_info(self._h); pos = pos / rate end
    N.audio_seek(self._h, pos)
end
function Source:tell(unit) return secs(self, N.audio_tell(self._h), unit) end
function Source:getDuration(unit) return secs(self, N.audio_duration(self._h), unit) end
function Source:getChannelCount() local _, ch = N.audio_info(self._h); return ch end
function Source:getType() return self._kind end
function Source:clone()
    local h = N.audio_clone(self._h)
    if not h then return setmetatable({ _stub = true }, Stub) end
    local c = wrap_source(h, self._kind)
    c:setVolume(self._vol); c:setPitch(self._pitch); c:setLooping(self._loop)
    return c
end
function Source:release() N.audio_stop(self._h); return true end
function Source:type() return "Source" end
function Source:typeOf(t) return t == "Source" or t == "Object" end
Source.setPosition = noop
function Source:getPosition() return 0, 0, 0 end
Source.setVelocity = noop
Source.setDirection = noop
Source.setCone = noop
Source.setRelative = noop
Source.setAttenuationDistances = noop
Source.setRolloff = noop
Source.setAirAbsorption = noop
Source.setEffect = noop
Source.setFilter = noop
function Source:getEffect() return false end

love.sound = { newSoundData = function() return setmetatable({ _stub = true }, Stub) end }
function Stub:setVolume() end
function Stub:setPitch() end
function Stub:stop() end
function Stub:setPosition() end
function Stub:isLooping() return false end
function Stub:clone() return setmetatable({ _stub = true }, Stub) end
-- audio is silent: queueable sources never ask for data (0 free buffers), sound data is empty
function Stub:getFreeBufferCount() return 0 end
function Stub:queue() return true end
function Stub:getSampleCount() return 0 end
function Stub:getSample() return 0 end
function Stub:setSample() end
function Stub:getSampleRate() return 44100 end
function Stub:getChannelCount() return 2 end
function Stub:getBitDepth() return 16 end
function Stub:getVolume() return 1 end
function Stub:getPitch() return 1 end
function Stub:isStopped() return true end
function Stub:isPaused() return false end
function Stub:getType() return "static" end
-- Quad/Image: an unknown public method is a harmless no-op too (release/flush-style calls)
for _, class in ipairs({ Quad, Image }) do
    setmetatable(class, { __index = function(_, k) if type(k) == "string" and k:sub(1, 1) ~= "_" then return function() end end end })
end
-- any other method a game calls on a stub object is a harmless no-op
setmetatable(Stub, { __index = function(_, k) if type(k) == "string" and k:sub(1, 1) ~= "_" then return function() end end end })

-- ----------------------------------------------------------------------- threads (cooperative coroutines)
-- love.thread is the shared module (LOVE-WrapLua/love-functions/thread.lua): coroutines the main loop resumes once
-- per frame. The hooks skip network threads (the PSP has no network), log errors and attach the debug watchers.
do
    local chunk = loadfile("LOVE-WrapLua/love-functions/thread.lua")
    if not chunk then error("love_psp.lua needs LOVE-WrapLua/love-functions/thread.lua next to the EBOOT", 0) end
    chunk()
end
local thread = love.thread
lv1lua.threadHooks = {
    copy = function(v, copy)
        local ok, c = N.table_copy(v)
        if ok then return c end
        return copy(v, {})
    end,
    accept = function(code) return not (code and code:find("https", 1, true)) end,
    started = function(co, t)
        if PSP_MEMWATCH then debug.sethook(co, PSP_MEMWATCH, "", 20000) end
        if PSP_HOOK then debug.sethook(co, function() PSP_LOG("[thread " .. t.name:sub(1, 40) .. "]"); PSP_HOOK() end, "", 30000000) end
    end,
    failed = function(t, err) PSP_LOG("thread error (" .. t.name:sub(1, 40) .. "): " .. tostring(err)) end,
}

-- require("love.xxx") inside thread code
-- (love.image/joystick/keyboard/mouse/touch are filled in later by the stubs section; resolve lazily)
for _, name in ipairs({ "system", "timer", "thread", "filesystem", "audio", "sound", "data", "window", "graphics", "event", "math" }) do
    package.loaded["love." .. name] = love[name] or true
end
for _, name in ipairs({ "image", "joystick", "keyboard", "mouse", "touch", "video", "font", "physics" }) do
    package.preload["love." .. name] = function() love[name] = love[name] or {}; return love[name] end
end
package.loaded["bit"] = package.loaded["bit"] or bit
love.math = love.math or { random = math.random, setRandomSeed = math.randomseed }

-- ----------------------------------------------------------------------- utf8 (LÖVE 11 ships the Lua 5.3 module)
do
    local u = {}
    u.charpattern = "[\0-\x7F\xC2-\xF4][\x80-\xBF]*"
    local function enc(c)
        if c < 0x80 then return string.char(c)
        elseif c < 0x800 then return string.char(0xC0 + math.floor(c / 0x40), 0x80 + c % 0x40)
        elseif c < 0x10000 then return string.char(0xE0 + math.floor(c / 0x1000), 0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40)
        else return string.char(0xF0 + math.floor(c / 0x40000), 0x80 + math.floor(c / 0x1000) % 0x40, 0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40) end
    end
    function u.char(...)
        local t = { ... }
        for i = 1, #t do t[i] = enc(t[i]) end
        return table.concat(t)
    end
    -- decode the sequence at byte i: returns codepoint, next index (or nil on invalid)
    local function dec(s, i)
        local c = s:byte(i); if not c then return nil end
        if c < 0x80 then return c, i + 1 end
        local n, cp
        if c >= 0xF0 and c <= 0xF4 then n, cp = 3, c - 0xF0 elseif c >= 0xE0 then n, cp = 2, c - 0xE0
        elseif c >= 0xC2 and c < 0xE0 then n, cp = 1, c - 0xC0 else return nil end
        for k = 1, n do
            local b = s:byte(i + k); if not b or b < 0x80 or b > 0xBF then return nil end
            cp = cp * 64 + (b - 0x80)
        end
        return cp, i + n + 1
    end
    local function posrel(i, len) if i >= 0 then return i elseif -i > len then return 0 else return len + i + 1 end end
    function u.len(s, i, j)
        local len = #s; i = posrel(i or 1, len); j = posrel(j or -1, len); local n = 0
        while i <= j do
            local cp, nx = dec(s, i); if not cp then return nil, i end
            i = nx; n = n + 1
        end
        return n
    end
    function u.codepoint(s, i, j)
        local len = #s; i = posrel(i or 1, len); j = posrel(j or i, len); local out = {}
        while i <= j do
            local cp, nx = dec(s, i); if not cp then error("invalid UTF-8 code", 2) end
            out[#out + 1] = cp; i = nx
        end
        return unpack(out)
    end
    function u.offset(s, n, i)
        local len = #s
        i = i and posrel(i, len) or (n > 0 and 1 or len + 1)
        local function cont(p) local b = s:byte(p); return b and b >= 0x80 and b < 0xC0 end
        if n == 0 then while i > 1 and cont(i) do i = i - 1 end return i end
        if cont(i) then error("initial position is a continuation byte", 2) end
        if n < 0 then
            while n < 0 and i > 1 do repeat i = i - 1 until i <= 1 or not cont(i); n = n + 1 end
        else
            n = n - 1
            while n > 0 and i <= len do repeat i = i + 1 until not cont(i); n = n - 1 end
        end
        if n == 0 then return i end
    end
    function u.codes(s)
        return function(_, i)
            if i > 0 then local _, nx = dec(s, i); i = nx or (i + 1) else i = 1 end
            if i > #s then return nil end
            local cp = dec(s, i); if not cp then error("invalid UTF-8 code", 2) end
            return i, cp
        end, s, 0
    end
    package.loaded.utf8 = u; love.utf8 = u
    if rawget(_G, "utf8") == nil then utf8 = u end
end

-- ----------------------------------------------------------------------- joystick + events
local J = {}; J.__index = J
local joy = setmetatable({}, J)
local gp = { name = "PSP", down = {}, axes = { leftx = 0, lefty = 0, rightx = 0, righty = 0, triggerleft = 0, triggerright = 0 } }
function J:isGamepad() return true end
function J:getName() return "PSP" end
function J:getGUID() return "psp" end
function J:getID() return 1, 1 end
function J:isConnected() return true end
-- Games pick their button pictures by the name in the mapping: this one makes them show cross, circle, square and triangle.
local PAD_MAPPING = ",PlayStation Portable,a:b0,b:b1,x:b2,y:b3,back:b4,start:b5,leftshoulder:b6,rightshoulder:b7,dpup:h0.1,dpright:h0.2,dpdown:h0.4,dpleft:h0.8,leftx:a0,lefty:a1,"
function J:getGamepadMappingString() return "0" .. PAD_MAPPING end
function J:isGamepadDown(...)
    for i = 1, select("#", ...) do if gp.down[(select(i, ...))] then return true end end
    return false
end
function J:getGamepadAxis(a) return gp.axes[a] or 0 end
function J:getAxis(i) return 0 end
function J:getAxisCount() return 0 end
function J:getButtonCount() return 0 end
function J:getHatCount() return 0 end
function J:setVibration() return true end
function J:isVibrationSupported() return false end
love.joystick = {
    getJoysticks = function() return { joy } end,
    getJoystickCount = function() return 1 end,
    loadGamepadMappings = noop,
}

local event = {}
love.event = event
local queue, qh = {}, 1
function event.push(name, ...) queue[#queue + 1] = { name, ... } end
function event.quit(code) event.push("quit", code) end
function event.clear() queue = {}; qh = 1 end
function event.poll()
    return function()
        if qh > #queue then queue = {}; qh = 1; return nil end
        local e = queue[qh]; queue[qh] = false; qh = qh + 1
        return unpack(e)
    end
end

local BUTTONS = {
    { 0x1, "back" }, { 0x8, "start" }, { 0x10, "dpup" }, { 0x20, "dpright" }, { 0x40, "dpdown" }, { 0x80, "dpleft" },
    { 0x100, "leftshoulder" }, { 0x200, "rightshoulder" }, { 0x1000, "y" }, { 0x2000, "b" }, { 0x4000, "a" }, { 0x8000, "x" },
}
local prev_mask, frame_no = 0, 0
-- autoplay.lua returns either a list {frame, "press"|"release", button} or a function(api) run as a
-- coroutine, one step per pump: api.tap(btn), api.wait(frames), api.wait_until(fn), api.log(msg)
local autoplay, autoplay_co
local btn_event
do
    local f = loadfile("autoplay.lua")
    if f then
        local r = f()
        if type(r) == "function" then
            local api = {}
            function api.wait(n) for _ = 1, n do coroutine.yield() end end
            function api.wait_until(fn, max) local n = 0; while not fn() do coroutine.yield(); n = n + 1; if max and n > max then return false end end return true end
            function api.press(b) btn_event(b, true) end
            function api.release(b) btn_event(b, false) end
            function api.tap(b) btn_event(b, true); api.wait(4); btn_event(b, false); api.wait(4) end
            api.log = PSP_LOG
            autoplay_co = coroutine.create(function() r(api) end)
        else autoplay = r end
    end
end
-- lv1lua.joystickState feeds the shared joystick.lua (PSPNative/shared.lua): raw buttons by its index, the d-pad
-- as hat 1 (LOVE names put the horizontal part first: "lu", "rd"), the stick as axes 1 and 2
local jstate = { axes = { 0, 0, 0, 0, 0, 0 }, buttons = {}, hats = { "c" } }
lv1lua.joystickState = jstate
local BTN_INDEX = { a = 1, b = 2, x = 3, y = 4, back = 5, start = 7, leftshoulder = 10, rightshoulder = 11,
                    dpup = 12, dpdown = 13, dpleft = 14, dpright = 15 }
btn_event = function(name, down)
    gp.down[name] = down or nil
    local i = BTN_INDEX[name]
    if i then
        jstate.buttons[i] = down or nil
        local d = gp.down
        local hat = (d.dpleft and "l" or d.dpright and "r" or "") .. (d.dpup and "u" or d.dpdown and "d" or "")
        jstate.hats[1] = hat == "" and "c" or hat
    end
    event.push(down and "gamepadpressed" or "gamepadreleased", joy, name)
end
local function axis_event(name, v)
    v = floor(v * 20 + 0.5) / 20
    if abs(v) < 0.2 then v = 0 end
    if gp.axes[name] ~= v then
        gp.axes[name] = v; jstate.axes[name == "leftx" and 1 or 2] = v
        event.push("gamepadaxis", joy, name, v)
    end
end
local sent_added = false
function event.pump()
    if not sent_added then sent_added = true; event.push("joystickadded", joy) end
    frame_no = frame_no + 1
    local mask, lx, ly = N.pad()
    for _, b in ipairs(BUTTONS) do
        local was, now = bit.band(prev_mask, b[1]) ~= 0, bit.band(mask, b[1]) ~= 0
        if was ~= now then btn_event(b[2], now) end
    end
    prev_mask = mask
    axis_event("leftx", lx); axis_event("lefty", ly)
    if autoplay_co and coroutine.status(autoplay_co) ~= "dead" then
        local ok, err = coroutine.resume(autoplay_co)
        if not ok then PSP_LOG("autoplay error: " .. tostring(err)); autoplay_co = nil end
    end
    if autoplay then
        for _, a in ipairs(autoplay) do
            if a[1] == frame_no then btn_event(a[3], a[2] == "press") end
        end
    end
    thread._step()
end


-- ----------------------------------------------------------------------- extra API (third-party games)
do
    local g, noop = love.graphics, function() end
    g.stencil, g.setStencilTest, g.getStencilTest = noop, noop, function() return "always", 0 end   -- no stencil buffer: everything draws
    g.flushBatch = noop
    -- an inert fallback for a host that does not load extras.lua; extras.lua replaces it with the shared ParticleSystem
    g.newParticleSystem = function() return setmetatable({ _stub = true }, { __index = function() return noop end }) end
    -- the ffi shim (psp_ffi.lua) takes a Lua string as a pointer
    local newFileData = love.filesystem.newFileData
    love.filesystem.newFileData = function(...)
        local fd = newFileData(...)
        fd.getPointer = fd.getString
        return fd
    end
    love.image = love.image or {}
    love.image.newImageData = function(a, h)
        if type(a) == "string" or (type(a) == "table" and a.getString) then   -- path or FileData
            local p = type(a) == "string" and (love.filesystem.getInfo(a) and resolve(a)) or nil
            if not p then error("Could not open file " .. tostring(a), 2) end
            local tex, w, ht = N.image_load(p)
            if not tex then error("Could not decode image " .. p .. ": " .. tostring(w), 2) end
            return setmetatable({ _tex = tex, w = w, h = ht }, love.graphics._ImageData)
        end
        return setmetatable({ w = a, h = h }, love.graphics._ImageData)      -- blank: size only
    end
    love.window.minimize = noop
    love.mouse.isCursorSupported = function() return false end
    love.keyboard.getKeyFromScancode = function(sc) return sc end
    love.keyboard.getScancodeFromKey = function(k) return k end
    -- the PSP pad is always a known gamepad: report a mapping so games skip their "unsupported device" setup
    love.joystick.getGamepadMappingString = function(guid) return tostring(guid) .. PAD_MAPPING end
    love.joystick.setGamepadMapping = function() return true end
    love.joystick.loadGamepadMappings = noop
    love.joystick.saveGamepadMappings = function() return "" end
    love.audio.newQueueableSource = function() return setmetatable({ _stub = true }, Stub) end
    -- love.data.encode/decode: base64 and hex
    love.data.encode = function(_, fmt, data) if fmt == "hex" then return (data:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end return N.b64encode(data) end
    love.data.decode = function(_, fmt, data) if fmt == "hex" then return (data:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)) end return N.b64decode(data) end
end

love.handlers = setmetatable({}, { __index = function(_, name)
    return function(...) local f = love[name]; if f then return f(...) end end
end })

love.quit = nil
function love.run_unused() end
