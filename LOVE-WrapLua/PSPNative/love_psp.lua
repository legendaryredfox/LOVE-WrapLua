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

local DEFAULT_FONT = (PSP_CONFIG or {}).font or "default.ttf"
local GAME, SAVE = "game/", "save/"

-- A write to the Memory Stick stops the game for a moment, so on a console the lines of a game that plays are kept in memory until it ends.
local kept, first, last, KEEP = nil, 1, 0, 1000
local function write_log(text)
    local f = io.open("psp_log.txt", "a")
    if f then f:write(text, "\n"); f:close() end
end
function PSP_LOG(msg)
    msg = tostring(msg)
    if not kept then return write_log(msg) end
    last = last + 1
    kept[last] = msg
    if last - first >= KEEP then kept[first] = nil; first = first + 1 end
end
local function flush_log()
    if not kept or last < first then return end
    local lost = first > 1 and "(" .. first - 1 .. " lines lost)\n" or ""
    write_log(lost .. table.concat(kept, "\n", first, last))
    kept, first, last = {}, 1, 0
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

-- Shared files sit under LOVE-WrapLua/ next to the EBOOT. The capability record is core/capabilities.lua, key "PSPNative".
lv1lua = lv1lua or {}
lv1lua.dataloc = lv1lua.dataloc or ""
do
    local loader = loadfile("LOVE-WrapLua/core/loader.lua")
    if not loader then error("love_psp.lua needs the folder LOVE-WrapLua next to the EBOOT", 0) end
    loader()
end
lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")
lv1lua.loadOnce("LOVE-WrapLua/core/capabilities.lua")
love._backend = lv1lua.core.capabilities("PSPNative")

-- ------------------------------------------------------------------ filesystem
-- love.filesystem is the shared module (LOVE-WrapLua/filesystem.lua) over these hooks: one stat answers existence,
-- kind, size and date, and the game folder is listed from the build manifest, which keeps the real file-name case.
-- The PSP lists a name of 8.3 letters in upper case whatever case it was made with: such a name comes back as the game
-- wrote it, or in lower case when an earlier run did.
lv1lua.mode = lv1lua.mode or "PSPNative"
lv1lua.loveconf = lv1lua.loveconf or { identity = CFG.identity or "love" }
local manifest
do local f = loadfile("manifest.lua"); if f then manifest = f() end end
local written = {}
local function note_case(path) written[path:lower()] = path:match("[^/]*$") end
local function listed(dir)
    local names = N.listdir(dir)
    for i, name in ipairs(names or {}) do
        if #name <= 12 and name == name:upper() then names[i] = written[(dir:gsub("/*$", "/", 1) .. name):lower()] or name:lower() end
    end
    return names
end
local open = io.open   -- not the one of classes.lua, which also looks in the game folder
lv1lua.fileio = {
    open = function(path, mode)
        if mode ~= "rb" then note_case(path) end
        local f, err = open(path, mode)
        -- the emulator host FS cannot append to a missing file
        if not f and mode == "ab" then f, err = open(path, "wb") end
        return f, err
    end,
    loadfile = loadfile,
    stat = N.stat,
    exists = function(path) return N.stat(path) ~= nil end,
    isDir = function(path) return N.stat(path) == "directory" end,
    list = function(dir)
        local rel = manifest and dir:match("^" .. GAME .. "(.*)$")
        if rel then return manifest[(rel:gsub("/+$", ""))] or {} end
        return listed(dir)
    end,
    mkdir = function(path) note_case(path); N.mkdir(path); return N.stat(path) == "directory" end,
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
    note_case(path)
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
    if lv1lua.writeProfile then lv1lua.writeProfile() end
    local t = N.time()
    love.thread._step()
    while writing > 0 and N.time() - t < 4 do
        N.file_wait()
        love.thread._step()
    end
    lv1lua.core.closeOpenFiles()
    flush_log()
end
lv1lua.finishWrites = finish_writes
lv1lua.flushLog = flush_log
function lv1lua.keepLog() kept = kept or {} end
-- The last line tells `lovepsp.lua run` to close the emulator.
local function leave() finish_writes(); write_log("The game has ended.") end
do
    local exit = N.exit
    N.exit = function() leave(); return exit() end
end
lv1lua.exists = lv1lua.fileio.exists
love.filesystem = {}
lv1lua.load("LOVE-WrapLua/filesystem.lua")
local fs = love.filesystem
-- After the game folder, a module is looked for in the save folder and in mounted folders and archives, as LÖVE does.
local loaders = package.loaders or package.searchers
loaders[#loaders + 1] = function(name)
    local chunk, where = lv1lua.core.findModule(name)
    return chunk or where
end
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
    -- inside a love.thread coroutine, sleeping hands control back to the main loop until the time is over
    function timer.sleep(s)
        if not love.thread._inThread() then return N.sleep(s) end
        local start = N.time()
        repeat coroutine.yield() until N.time() - start >= s
    end
end

-- ----------------------------------------------------------------------- system
love.system = {
    getOS = function() return CFG.os or "PSP" end,
    getProcessorCount = function() return 1 end,
    openURL = function() return false end,
    getPowerInfo = N.power,
}
do
    local clipboard = ""   -- the PSP has none: the text lasts as long as the game
    function love.system.getClipboardText() return clipboard end
    function love.system.setClipboardText(text) clipboard = tostring(text) end
end
love.arg = { parseGameArguments = function() return {} end }
love.data = {
    compress = function(_, _, data, level) return N.deflate(data, level) end,
    decompress = function(_, _, data) return N.inflate(data) end,
}

-- ----------------------------------------------------------------------- window/mouse/touch/keyboard stubs
love.window = {}   -- window.lua, which also has the size of love.graphics
local noop = function() end
love.mouse = {}   -- core/kept.lua, pointer.lua
love.touch = { getTouches = function() return {} end, getPosition = function() return 0, 0 end }
local key_repeat = false
love.keyboard = {
    isDown = function() return false end, isScancodeDown = function() return false end, setKeyRepeat = function(on) key_repeat = on and true or false end,
    hasKeyRepeat = function() return key_repeat end, setTextInput = noop, hasTextInput = function() return false end,
    hasKeyboard = function() return false end,
}

-- ----------------------------------------------------------------------- graphics
local g = {}
love.graphics = g
local bg = { 0, 0, 0, 1 }
local linew = 1
local default_filter = { "linear", "linear", 1 }
local FILTERS = { linear = true, nearest = true }
-- the filter LÖVE's setFilter functions take: min, mag (as min without it) and anisotropy, which the GPU does not have
local function filter_args(min, mag, anisotropy)
    if mag == nil then mag = min end
    for _, name in ipairs({ min, mag }) do
        if not FILTERS[name] then error("Invalid filter mode '" .. tostring(name) .. "', expected one of: 'none', 'linear', 'nearest'", 3) end
    end
    return min, mag, anisotropy or 1
end
local cur_font

local Image = {}; Image.__index = Image
local Quad = {}; Quad.__index = Quad
local Font = {}; Font.__index = Font
local Text = {}; Text.__index = Text
local Stub = {}; Stub.__index = Stub

function g.isActive() return true end
function g.isCreated() return true end
function g.isGammaCorrect() return false end
function g.getSystemLimits() return love._backend.limits end
function g.getRendererInfo() return "PSP", "GE", "Sony", "1.0" end
function g.getSupported() return love._backend.supported end
function g.setDefaultFilter(...) default_filter = { filter_args(...) } end
function g.getDefaultFilter() return unpack(default_filter) end
function g.setLineStyle() end
function g.setLineJoin() end
function g.setLineWidth(w) linew = w; N.line_width(w) end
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
-- The engine keeps the blend mode and the scissor (native/src/gstate.c) and the matrix stack. push("all") keeps the rest of the
-- state here, by the depth it opens (core/savestate.lua, which extras.lua loads).
do
    local saved = {}
    g.push, g.pop = N.stack_methods(
        function(depth) saved[depth] = lv1lua.core.saveGraphics() end,
        function(depth) local state = saved[depth]; saved[depth] = nil; lv1lua.core.restoreGraphics(state) end)
end
g.setBlendMode, g.getBlendMode = N.blend, N.get_blend
g.setScissor, g.getScissor, g.intersectScissor = N.scissor, N.get_scissor, N.intersect_scissor
g.origin, g.translate, g.scale, g.rotate = N.origin, N.translate, N.scale, N.rotate
g.shear = N.shear
g.transformPoint, g.inverseTransformPoint = N.transform_point, N.inverse_transform_point
g.applyTransform, g.replaceTransform = N.apply_transform, N.replace_transform
function g.reset()
    g.setCanvas(); g.origin(); g.setColor(1, 1, 1, 1); g.setBackgroundColor(0, 0, 0, 1)
    g.setBlendMode("alpha"); g.setScissor(); g.setLineWidth(1); g.setFont(nil); g.setShader(); g.setDefaultFilter("linear", "linear")
end

-- images
local ImageData = {}; ImageData.__index = ImageData
-- What LÖVE loads an image or a font from: a file name, a File, or a Data. Returns the path, or nil and the bytes, and the name.
local function file_source(from)
    if type(from) == "table" and from.getString then
        return nil, from:getString(), from.getFilename and from:getFilename() or ""
    end
    local name = tostring(type(from) == "table" and from.getFilename and from:getFilename() or from)
    local path, bytes = lv1lua.core.locateFile(name)
    if not path then error("Could not open file " .. name .. ". Does not exist.", 0) end
    return not bytes and path or nil, bytes, name
end
local function load_image(from)
    local path, bytes, name = file_source(from)
    local tex, w, h = N.image_load(path, bytes)
    if not tex then error("Could not decode file '" .. name .. "' to ImageData: " .. tostring(w), 0) end
    return tex, w, h
end
local function filtered(object) object:setFilter(unpack(default_filter)); return object end
g._file_source, g._filtered = file_source, filtered   -- for images.lua, which has newImage
function ImageData:getWidth() return self.w end
function ImageData:getHeight() return self.h end
function ImageData:getDimensions() return self.w, self.h end
-- The pixels are in the engine (native/src/pixels.c), in _px once something is written; a file image has only its texture until then.
ImageData.getPixel, ImageData.setPixel, ImageData.mapPixel, ImageData.paste = N.pixels_get, N.pixels_set, N.pixels_map, N.pixels_paste
ImageData.getString = N.pixels_string
function ImageData:clone()
    local copy = setmetatable({ w = self.w, h = self.h }, ImageData)
    copy:paste(self, 0, 0)
    return copy
end
function ImageData:getFormat() return "rgba8" end
function ImageData._fromRGBA(w, h, str)
    local d = setmetatable({ w = w, h = h }, ImageData)
    N.pixels_load(d, str)
    return d
end
function ImageData:encode(format, filename)
    if format ~= "png" then error("Unsupported image format: " .. tostring(format) .. " (png only)", 2) end
    local png = N.png_encode(self.w, self.h, self:getString())
    if not png then error("Could not encode the image", 2) end
    if filename then love.filesystem.write(filename, png) end
    return love.filesystem.newFileData(png, filename or "Image.png")
end
ImageData.getPointer = noop   -- no FFI: the ffi shim reads what it needs from the string
ImageData.getFFIPointer = noop
function ImageData:getSize() return self.w * self.h * 4 end
function ImageData:release() return true end            -- an unmodified file ImageData shares its texture with the Image
function ImageData:type() return "ImageData" end
function ImageData:typeOf(t) return t == "ImageData" or t == "Data" or t == "Object" end
g._ImageData = ImageData
g._Image = Image
function Image:getDPIScale() return 1 end
function Image:setFilter(...)
    self.min, self.mag, self.anisotropy = filter_args(...)
    if self._tex then N.tex_filter(self._tex, self.min == "linear", self.mag == "linear") end
end
function Image:getFilter() return self.min, self.mag, self.anisotropy end
-- What a quad shows beyond the edge of its image.
local WRAPS = { clamp = 0, ["repeat"] = 1, mirroredrepeat = 2, clampzero = 3 }
function Image:setWrap(across, down, depth)
    down = down or across; depth = depth or across
    for _, name in ipairs({ across, down, depth }) do
        if not WRAPS[name] then error("Invalid wrap mode '" .. tostring(name) .. "', expected one of: 'clamp', 'clampzero', 'repeat', 'mirroredrepeat'", 2) end
    end
    self.wrap = { across, down, depth }
    if self._tex then N.tex_wrap(self._tex, WRAPS[across], WRAPS[down]) end
    return true
end
function Image:getWrap()
    local wrap = rawget(self, "wrap")   -- the class answers any missing name
    if wrap then return unpack(wrap) end
    return "clamp", "clamp", "clamp"
end
function Image:getTextureType() return "2d" end
function Image:getLayerCount() return 1 end
function Image:getDepth() return 1 end
function Image:type() return "Image" end
function Image:typeOf(t) return t == "Image" or t == "Texture" or t == "Drawable" end

-- (x, y, w, h, [layer,] then the size of the texture or the texture)
function g.newQuad(x, y, w, h, a, b, c)
    local layer
    if type(a) == "table" then a, b = a:getDimensions()
    elseif type(b) == "table" then layer = a; a, b = b:getDimensions()
    elseif c ~= nil then layer, a, b = a, b, c end
    return setmetatable({ x = x, y = y, w = w, h = h, sw = a, sh = b, layer = layer }, Quad)
end
function Quad:getViewport() return self.x, self.y, self.w, self.h end
function Quad:setViewport(x, y, w, h, sw, sh)
    self.x, self.y, self.w, self.h = x, y, w, h
    if sw ~= nil then self.sw, self.sh = sw, sh end
end
function Quad:getTextureDimensions() return self.sw, self.sh end
function Quad:getLayer() return rawget(self, "layer") or 1 end   -- the class answers any missing name
function Quad:setLayer(layer) self.layer = layer end
function Quad:type() return "Quad" end
function Quad:release() return true end
function Quad:typeOf(t) return t == "Quad" or t == "Object" end

-- stubs for features the PSP lacks: video
function Stub:type() return self._type or "Object" end
function Stub:typeOf(name) return name == "Object" or name == self:type() end
function Stub:getWidth() return self._w or g.getWidth() end
function Stub:getHeight() return self._h or g.getHeight() end
function Stub:getDimensions() return self:getWidth(), self:getHeight() end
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
local function stub(name) return function() return setmetatable({ _stub = true, _type = name }, Stub) end end
g.newVideo = stub("Video")
-- Canvas: the engine draws into video memory, where 960 KB are free next to the screen (480x272 takes 546 KB), and keeps the canvases that do
-- not fit there at the moment in RAM. One that never fits, or that is over 1024 wide or high, is "null": setCanvas on it leaves the
-- current target unchanged (content goes wherever it was going) and drawing the canvas itself draws nothing.
local Canvas = setmetatable({}, { __index = Image }); Canvas.__index = Canvas
g._Canvas = Canvas
local current_canvas, current_stencil = nil, nil
function g.newCanvas(w, h)
    if type(w) ~= "number" then w, h = g.getDimensions() end
    h = type(h) == "number" and h or w
    local tex, why = N.canvas_new(w, h, lv1lua.canvasUnit(w, h))
    if not tex then PSP_LOG("canvas " .. w .. "x" .. h .. ": " .. tostring(why)) end
    return filtered(setmetatable({ _tex = tex, w = w, h = h, _null = tex == nil }, Canvas))
end
function Canvas:type() return "Canvas" end
function Canvas:release()
    if self._tex == nil or self == current_canvas then return self._tex ~= nil end   -- LÖVE keeps a canvas that is drawn to
    N.canvas_free(self._tex)
    self._tex, self._null = nil, true
    return true
end
function Canvas:typeOf(t) return t == "Canvas" or t == "Texture" or t == "Drawable" or t == "Object" end
function Canvas:getMSAA() return 0 end
function Canvas:getFormat() return "normal" end
-- (slice, mipmap, x, y, width, height), the first two for kinds of canvas that are not here
function Canvas:newImageData(_, _, x, y, w, h)
    if x == nil then x, y, w, h = 0, 0, self.w, self.h end
    if x < 0 or y < 0 or w <= 0 or h <= 0 or x + w > self.w or y + h > self.h then error("Invalid rectangle dimensions.", 2) end
    if current_canvas == self then error("Canvas:newImageData cannot be called while that Canvas is currently active.", 2) end
    local d = setmetatable({ w = w, h = h }, ImageData)
    if self._tex then N.pixels_canvas(d, self._tex, x, y) end
    return d
end
function Canvas:renderTo(fn, ...) local prev = g._canvasTarget(); g.setCanvas(self); fn(...); g.setCanvas(prev) end
-- a canvas, {canvas, stencil = true} or {{canvas}, depthstencil = true}
function g.setCanvas(c)
    local stencil
    if type(c) == "table" and getmetatable(c) ~= Canvas then
        stencil = (c.stencil or c.depthstencil) and true or nil
        c = c[1]
        if type(c) == "table" and getmetatable(c) ~= Canvas then c = c[1] end
    end
    if c == nil then N.canvas_set(nil)
    elseif not c._null then N.canvas_set(c._tex, stencil) end
    current_canvas, current_stencil = c, stencil
end
-- what setCanvas takes to come back to the target of now, for push("all")
function g._canvasTarget() return current_stencil and { current_canvas, stencil = true } or current_canvas end
function g.getCanvas() return current_canvas end

local present_n, draws_n = 0, 0   -- frame log (PSP_FRAMELOG)
-- draw(drawable, [quad,] x, y, r, sx, sy, ox, oy, kx, ky) or draw(drawable, [quad,] transform). The engine draws images, canvases,
-- quads (native/src/sprite.c) and Text objects (native/src/text.c) itself; a SpriteBatch, a ParticleSystem or a Mesh comes here.
g.draw = N.draw_object(Image, Canvas, Quad, function(obj, ...)
    draws_n = draws_n + 1
    if obj ~= nil and lv1lua and lv1lua.util.isDrawObject(obj) then obj:_draw(...) end
end, Text)

-- fonts
local font_cache = {}
function g.newFont(path, size)
    if type(path) == "number" then size = path; path = DEFAULT_FONT end
    size = floor(size or 12)
    if size <= 0 then error("Invalid TrueType font size: " .. size, 2) end
    local file, bytes, name = file_source(path or DEFAULT_FONT)
    local nf, asc, desc, height = N.font_load(file, size, bytes)
    if not nf then error("TrueType Font loading error: " .. tostring(asc) .. " (" .. name .. ")", 2) end
    return filtered(setmetatable({ _f = nf, size = size, asc = asc, desc = desc, height = height, lineheight = 1 }, Font))
end
lv1lua.nativeFont = { wrap = function(fields) return filtered(setmetatable(fields, Font)) end, source = file_source, newFont = g.newFont }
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
function g.newImageFont(src, glyphs, extra)
    local img
    if getmetatable(src) == Image then img = src else img = g.newImage(src) end
    local font = N.font_image(img._tex, glyphs, extra or 0)
    local h = img.h
    return filtered(setmetatable({ _f = font, _img = img, size = h, asc = h, desc = 0, height = h, lineheight = 1 }, Font))
end
-- The engine measures strings and numbers itself (native/src/text.c).
Font.getWidth = N.font_width_method(function(self, text) return N.font_width(self._f, plain(text)) end)
function Font:getHeight() return self.height end
function Font:getAscent() return self.asc end
function Font:getDescent() return self.desc end
function Font:getBaseline() return self.asc end
function Font:getLineHeight() return self.lineheight end
function Font:setLineHeight(h) self.lineheight = h; N.font_line_height(self._f, h) end
-- each argument is a string or the number of a character
function Font:hasGlyphs(...)
    for i = 1, select("#", ...) do
        local text = select(i, ...)
        if not N.font_has(self._f, type(text) == "number" and love.utf8.char(text) or plain(text)) then return false end
    end
    return true
end
-- Text is made of glyphs of the size it is drawn at, so the filter shows where it is turned or stretched, and "nearest" where it is
-- drawn larger than the font.
function Font:setFilter(...)
    self.min, self.mag, self.anisotropy = filter_args(...)
    if self._img then N.tex_filter(self._img._tex, self.min == "linear", self.mag == "linear")
    else N.font_filter(self._f, self.mag == "linear") end
end
function Font:getFilter() return self.min, self.mag, self.anisotropy end
function Font:getDPIScale() return 1 end
-- Characters the font lacks come from these fonts, in this order.
function Font:setFallbacks(...)
    local list = { ... }
    for i, font in ipairs(list) do
        if (font._img == nil) ~= (self._img == nil) then error("Font fallbacks must be of the same font type.", 2) end
        list[i] = font._f
    end
    N.font_fallbacks(self._f, list)
    self._fallbacks = { ... }
end
-- the space a pair of characters gets beyond their widths; characters may be numbers, as in LÖVE
function Font:getKerning(a, b)
    if type(a) == "number" then a = love.utf8.char(a) end
    if type(b) == "number" then b = love.utf8.char(b) end
    return self:getWidth(a .. b) - self:getWidth(a) - self:getWidth(b)
end
function Font:release() return true end
function Font:type() return "Font" end
function Font:typeOf(t) return t == "Font" or t == "Object" end
function Font:getWrap(text, limit)
    return N.font_wrap(self._f, plain(text), limit)
end

-- Text objects. The engine keeps the glyphs, already placed, in _text (native/src/text.c). `only` is the text of the last set, or
-- `items` lists what was added: setFont lays it out again.
function g.newText(font, text)
    local glyphs, w, lines = N.text_new(font._f, text)
    return setmetatable({ font = font, _text = glyphs, only = text, w = w or 0, h = lines and font:getHeight() * lines or 0 }, Text)
end
g.newTextBatch = g.newText
local function place(self, text, limit, align, ...)
    local font, w, lines = self.font
    local lh = font:getHeight()
    if limit then lh = lh * font.lineheight end
    w, lines = N.text_add(self._text, text, limit, align, limit and lh, ...)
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
    N.text_clear(self._text)
    self.items = nil; self.only = nil; self.w = 0; self.h = 0
end
function Text:set(text)
    if text == nil then return self:clear() end
    local w, lines = N.text_set(self._text, text)
    self.w = w; self.h = self.font:getHeight() * lines
    self.items = nil; self.only = text
end
function Text:setf(text, limit, align) self:clear(); add(self, text, limit, align) end
function Text:add(text, ...) return add(self, text, nil, nil, ...) end
function Text:addf(text, limit, align, ...) return add(self, text, limit, align, ...) end
function Text:setFont(font)
    local items, only = self.items, self.only
    self:clear()
    self.font = font
    N.text_font(self._text, font._f)
    if only ~= nil then self:set(only) end
    for _, it in ipairs(items or {}) do add(self, unpack(it, 1, 12)) end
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
g.print = N.print_object(function(text, ...)
    local font = g.getFont()
    if type(text) ~= "table" then text = tostring(text) end
    N.text_print(font._f, text, nil, nil, nil, ...)
end)
function g.printf(text, x, y, limit, align, r, sx, sy, ox, oy, kx, ky)
    if type(x) == "table" then limit, align, y = y, limit, nil end   -- (text, transform, limit, align)
    local font = g.getFont()
    local lh = font:getHeight() * font.lineheight
    if type(text) ~= "table" then text = tostring(text) end
    if type(text) == "table" or align == "justify" then N.text_print(font._f, text, limit, align, lh, x, y, r, sx, sy, ox, oy, kx, ky)
    else N.font_printf(font._f, text, limit, align, lh, x, y, r, sx, sy, ox, oy, kx, ky) end
end

-- Shapes are functions of the engine (native/src/shapes.c), which also keeps the line width, the line join and the point size.
g.rectangle, g.circle, g.ellipse, g.arc = N.rectangle, N.circle, N.ellipse, N.arc
g.polygon, g.line, g.points = N.polygon, N.line, N.points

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
    local rgba, w, h = N.screen_rgba()
    if not rgba then return end
    for _, target in ipairs(list) do
        if type(target) == "string" then
            local png = N.png_encode(w, h, rgba)
            if png then love.filesystem.write(target, png) end
        else
            target(ImageData._fromRGBA(w, h, rgba))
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
    if N.exit_due() then leave() end
    if not screenshots[1] then lv1lua.pointer.draw() end   -- a screenshot has no cursor
    N.end_frame(true)
    if screenshots[1] then flushScreenshots() end
    if lv1lua.padkeys.text then lv1lua.padkeys.text() end
    N.begin_frame()
    N.reset_stack()
    current_canvas, current_stencil = nil, nil
end
love._begin = function() N.begin_frame() end

-- ------------------------------------------------------------------------ audio / sound
-- Sources are C voices mixed by the engine's audio thread (native/src/audio.c): .mp3 files, decoded on the Media Engine, SoundData, WAV
-- files and what a queueable Source gets. `lovepsp package` converts a game's .ogg and .wav files to .mp3, and a name ending in .ogg or
-- .wav plays its .mp3 sibling. A file that cannot be played (other formats, missing, unreadable, an .ogg that was not converted)
-- gives a silent source and a line in psp_log.txt, so a game that loads its sounds at start keeps running.
love.audio = {}

-- the path of the .mp3 file behind a sound's name, or nil; a file in a mounted archive has its bytes as a second value
local function mp3Path(name)
    local sibling = name:gsub("%.[oO][gG][gG]$", ".mp3"):gsub("%.[wW][aA][vV]$", ".mp3")
    if not sibling:lower():match("%.mp3$") then return nil end
    return lv1lua.core.locateFile(sibling)
end
lv1lua.soundEngine = {
    block = N.sound_block, get = N.sound_get, set = N.sound_set, string = N.sound_string, read = N.decoder_read, seek = N.decoder_seek,
    open = function(name, bytes)
        if bytes then return N.decoder_open(nil, bytes) end
        local path
        path, bytes = mp3Path(name)
        if not path then return nil, "it has no .mp3 file" end
        if bytes then return N.decoder_open(nil, bytes) end
        return N.decoder_open(path)
    end,
}
lv1lua.load("LOVE-WrapLua/sound.lua")
lv1lua.loadOnce("LOVE-WrapLua/core/sourceplace.lua")

local Source = lv1lua.util.class("Source")
local all_sources = setmetatable({}, { __mode = "k" })
local timeUnit, checkPitch, checkFormat = lv1lua.core.timeUnit, lv1lua.core.checkPitch, lv1lua.core.checkFormat

local function wrap_source(h, kind)
    local rate, channels, _, samples = N.audio_info(h)
    local s = setmetatable({ _h = h, _kind = kind, _vol = 1, _pitch = 1, _loop = false, _rate = rate, _channels = channels, _samples = samples }, Source)
    all_sources[s] = true
    return s
end

local NOAUDIO = loadfile("noaudio.flag") ~= nil   -- noaudio.flag next to the EBOOT: every source is silent (A/B runs)
local function silent(why)
    if why then PSP_LOG("audio: " .. why .. "; silent source") end
    return stub("Source")()
end
local function is(v, name) return type(v) == "table" and v.typeOf and v:typeOf(name) end

-- newSource(file name, File, FileData, Decoder or SoundData [, "static" or "stream"])
function love.audio.newSource(from, kind)
    if NOAUDIO then return silent() end
    if kind ~= nil and kind ~= "static" and kind ~= "stream" then
        if kind == "queue" then error("Cannot create queueable sources using newSource. Use newQueueableSource instead.", 2) end
        error(("Invalid source type '%s', expected one of: 'static', 'stream', 'queue'"):format(tostring(kind)), 2)
    end
    if is(from, "SoundData") then
        checkFormat(from:getBitDepth(), from:getChannelCount())
        return wrap_source(N.audio_sound(from), "static")
    end
    local name, bytes = from, nil
    if is(from, "Decoder") then
        kind, name, bytes = "stream", from._name, from._data
        if from._wav then return wrap_source(N.audio_sound(love.sound.newSoundData(from:clone())), kind) end
    elseif is(from, "FileData") then name, bytes = from:getFilename(), from:getString()
    elseif is(from, "File") then name = from:getFilename()
    elseif type(from) ~= "string" then return silent("newSource needs a file name, got " .. type(from)) end
    local h, err
    local path
    if not bytes then
        path, bytes = mp3Path(name)
        if bytes then path = nil end
    end
    if path then h, err = N.audio_new(path, kind == "stream")
    elseif bytes and bytes:sub(1, 4) ~= "RIFF" then h, err = N.audio_new(nil, kind == "stream", bytes)
    else
        local ok, result = pcall(love.sound.newSoundData, from)
        if ok then h = N.audio_sound(result) else err = result end
    end
    if not h then return silent(tostring(name) .. ": " .. tostring(err)) end
    return wrap_source(h, kind or "static")
end
-- newQueueableSource(rate, bits, channels [, buffers]): plays the SoundData its queue method gets
function love.audio.newQueueableSource(rate, bits, channels, buffers)
    checkFormat(bits, channels)
    if NOAUDIO then return silent() end
    buffers = buffers or 0
    local s = wrap_source(N.audio_queueable(rate, channels, buffers < 1 and 8 or buffers), "queue")
    s._bits = bits
    return s
end
-- true when every call answers true
local function each(list, fn, ...)
    if #list == 1 and type(list[1]) == "table" and not getmetatable(list[1]) then list = list[1] end
    local all = true
    for i = 1, #list do local s = list[i]; if s and s[fn] and not s[fn](s, ...) then all = false end end
    return all
end
function love.audio.play(...) return each({ ... }, "play") end
-- with no source: pauses what plays and returns it
function love.audio.pause(...)
    if select("#", ...) > 0 then each({ ... }, "pause") return end
    local paused = {}
    for s in pairs(all_sources) do if s:isPlaying() then s:pause(); paused[#paused + 1] = s end end
    return paused
end
function love.audio.stop(...)
    if select("#", ...) == 0 then for s in pairs(all_sources) do s:stop() end
    else each({ ... }, "stop") end
end
function love.audio.resume(...) each({ ... }, "play") end
function love.audio.setVolume(v) N.audio_master(v) end
function love.audio.getVolume() return N.audio_master() end
function love.audio.getActiveSourceCount() return N.audio_count() end

function Source:play() return N.audio_play(self._h) end
function Source:pause() N.audio_pause(self._h) end
function Source:stop() N.audio_stop(self._h) end
function Source:resume() N.audio_play(self._h) end
function Source:rewind() N.audio_seek(self._h, 0) end
function Source:isPlaying() return N.audio_is_playing(self._h) end
function Source:isPaused() return N.audio_is_paused(self._h) end
function Source:isStopped() return not N.audio_is_playing(self._h) and not N.audio_is_paused(self._h) end
function Source:setVolume(v) N.audio_place(self._h, "Volume", v); self._vol = v end
function Source:getVolume() return self._vol end
function Source:setPitch(p) checkPitch(p); self._pitch = p; N.audio_pitch(self._h, p) end
function Source:getPitch() return self._pitch end
function Source:setLooping(b)
    if self._kind == "queue" then error("Queueable Sources can not be looped.", 2) end
    self._loop = b and true or false
    N.audio_loop(self._h, self._loop)
end
function Source:isLooping() return self._loop end
function Source:seek(pos, unit)
    if type(pos) == "number" and pos < 0 then error("bad argument #1 to 'seek' (can't seek to a negative position)", 2) end
    N.audio_seek(self._h, timeUnit(unit) and pos or pos * self._rate)
end
function Source:tell(unit)
    local seconds, samples = N.audio_tell(self._h)
    if timeUnit(unit) then return samples end
    return seconds
end
function Source:getDuration(unit)
    local samples = self._samples
    if self._kind == "queue" then samples = select(2, N.audio_queued(self._h)) end
    if timeUnit(unit) then return samples end
    return samples / self._rate
end
function Source:getChannelCount() return self._channels end
function Source:getType() return self._kind end
function Source:release() N.audio_stop(self._h); return true end
lv1lua.core.placeSources(Source)
function Source:_place(name, ...) N.audio_place(self._h, name, ...) end
function Source:clone()
    local h, err = N.audio_clone(self._h)
    if not h then return silent(err) end
    local c = wrap_source(h, self._kind)
    c._vol, c._pitch, c._loop, c._bits = self._vol, self._pitch, self._loop, self._bits
    lv1lua.core.copyPlace(self, c)
    return c
end
function Source:getFreeBufferCount()
    if self._kind == "queue" then return (N.audio_queued(self._h)) end
    return 0
end
-- queue(SoundData [, bytes]) or queue(SoundData, first byte, bytes); false when no buffer is free
function Source:queue(data, offset, length)
    if self._kind ~= "queue" then error("Only queueable Sources can be queued with sound data.", 2) end
    if not is(data, "SoundData") then error("bad argument #1 to 'queue' (SoundData expected, got " .. (data == nil and "no value" or type(data)) .. ")", 2) end
    if length == nil then offset, length = 0, offset or data:getSize() end
    if offset < 0 or length < 0 or length > data:getSize() - offset then error("Data region out of bounds.", 2) end
    if data:getSampleRate() ~= self._rate or data:getBitDepth() ~= self._bits or data:getChannelCount() ~= self._channels then
        error("Queued sound data must have same format as sound Source.", 2)
    end
    local frame = self._bits / 8 * self._channels
    if length % frame ~= 0 then error(("Data length must be a multiple of sample size (%d bytes)."):format(frame), 2) end
    if length == 0 then return true end
    return N.audio_queue(self._h, data, math.floor(offset / frame), length / frame)
end
lv1lua.audioListener = N.audio_listener

function Stub:setVolume() end
function Stub:setPitch() end
function Stub:stop() end
function Stub:setPosition() end
function Stub:isLooping() return false end
function Stub:clone() return stub(self._type)() end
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
lv1lua.load("LOVE-WrapLua/love-functions/thread.lua")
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
        if N.thread_slice and not PSP_MEMWATCH and not PSP_HOOK then N.thread_slice(co) end
        if PSP_HOOK then debug.sethook(co, function() PSP_LOG("[thread " .. t.name:sub(1, 40) .. "]"); PSP_HOOK() end, "", 30000000) end
    end,
    -- a thread gets 8 ms of a frame; while the main thread waits, all it needs
    resuming = N.slice_start and function() N.slice_start(not love.thread._waiting and 0.008 or nil) end,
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
    u.charpattern = "[%z\1-\127\194-\244][\128-\191]*"
    local byte, char = string.byte, string.char
    local function bad(n, name, why) error(("bad argument #%d to '%s' (%s)"):format(n, name, why), 3) end
    local function enc(c)
        if c < 0x80 then return char(c)
        elseif c < 0x800 then return char(0xC0 + floor(c / 0x40), 0x80 + c % 0x40)
        elseif c < 0x10000 then return char(0xE0 + floor(c / 0x1000), 0x80 + floor(c / 0x40) % 0x40, 0x80 + c % 0x40)
        else return char(0xF0 + floor(c / 0x40000), 0x80 + floor(c / 0x1000) % 0x40, 0x80 + floor(c / 0x40) % 0x40, 0x80 + c % 0x40) end
    end
    function u.char(...)
        local t = { ... }
        for i = 1, select("#", ...) do
            local c = tonumber(t[i])
            if not c then bad(i, "char", "number expected, got " .. type(t[i])) end
            if c < 0 or c > 0x10FFFF then bad(i, "char", "value out of range") end
            t[i] = enc(floor(c))
        end
        return table.concat(t)
    end
    -- decode the sequence at byte i: returns codepoint, next index (or nil on invalid)
    local function dec(s, i)
        local c = byte(s, i); if not c then return nil end
        if c < 0x80 then return c, i + 1 end
        local n, cp, least
        if c < 0xC0 or c >= 0xF8 then return nil
        elseif c >= 0xF0 then n, cp, least = 3, c - 0xF0, 0x10000
        elseif c >= 0xE0 then n, cp, least = 2, c - 0xE0, 0x800
        else n, cp, least = 1, c - 0xC0, 0x80 end
        for k = 1, n do
            local b = byte(s, i + k); if not b or b < 0x80 or b > 0xBF then return nil end
            cp = cp * 64 + (b - 0x80)
        end
        if cp < least or cp > 0x10FFFF then return nil end
        return cp, i + n + 1
    end
    local function cont(s, p) local b = byte(s, p); return b and b >= 0x80 and b < 0xC0 end
    local function posrel(i, len) if i >= 0 then return i elseif -i > len then return 0 else return len + i + 1 end end
    function u.len(s, i, j)
        local len = #s; i = posrel(i or 1, len); j = posrel(j or -1, len); local n = 0
        if i < 1 or i > len + 1 then bad(2, "len", "initial position out of string") end
        if j > len then bad(3, "len", "final position out of string") end
        while i <= j do
            local cp, nx = dec(s, i); if not cp then return nil, i end
            i = nx; n = n + 1
        end
        return n
    end
    function u.codepoint(s, i, j)
        local len = #s; i = posrel(i or 1, len); j = posrel(j or i, len); local out = {}
        if i < 1 then bad(2, "codepoint", "out of range") end
        if j > len then bad(3, "codepoint", "out of range") end
        while i <= j do
            local cp, nx = dec(s, i); if not cp then error("invalid UTF-8 code", 2) end
            out[#out + 1] = cp; i = nx
        end
        return unpack(out)
    end
    function u.offset(s, n, i)
        local len = #s
        i = posrel(i or (n >= 0 and 1 or len + 1), len)
        if i < 1 or i > len + 1 then bad(3, "offset", "position out of range") end
        if n == 0 then while i > 1 and cont(s, i) do i = i - 1 end return i end
        if cont(s, i) then error("initial position is a continuation byte", 2) end
        if n < 0 then
            while n < 0 and i > 1 do repeat i = i - 1 until i <= 1 or not cont(s, i); n = n + 1 end
        else
            n = n - 1
            while n > 0 and i <= len do repeat i = i + 1 until not cont(s, i); n = n - 1 end
        end
        if n ~= 0 then return nil end
        return i
    end
    local function next_code(s, i)
        if i > 0 then repeat i = i + 1 until not cont(s, i) else i = 1 end
        if i > #s then return nil end
        local cp, nx = dec(s, i); if not cp or cont(s, nx) then error("invalid UTF-8 code", 2) end
        return i, cp
    end
    function u.codes(s) return next_code, s, 0 end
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
function J:getGamepadMappingString() return self:getGUID() .. PAD_MAPPING end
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
local stick_x, stick_y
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
            function api.stick(x, y) stick_x, stick_y = x, y end   -- until the next call; no x: the console's own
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
    lv1lua.padkeys.button(name, down)
end
local function axis_event(name, v)
    v = floor(v * 20 + 0.5) / 20
    if abs(v) < 0.2 then v = 0 end
    if gp.axes[name] ~= v then
        gp.axes[name] = v; jstate.axes[name == "leftx" and 1 or 2] = v
        event.push("gamepadaxis", joy, name, v)
        lv1lua.padkeys.stick(name, v)
    end
end
local sent_added = false
local leaving = false   -- the player chose to leave with HOME: love.quit can save, but not stay
function event.pump()
    if not leaving and N.exit_wanted() then leaving = true; event.push("quit") end
    if not sent_added then sent_added = true; event.push("joystickadded", joy) end
    frame_no = frame_no + 1
    local mask, lx, ly = N.pad()
    if stick_x then lx, ly = stick_x, stick_y end
    lv1lua.pointer.move(lx, ly)
    for _, b in ipairs(BUTTONS) do
        local was, now = bit.band(prev_mask, b[1]) ~= 0, bit.band(mask, b[1]) ~= 0
        if was ~= now then btn_event(b[2], now) end
    end
    prev_mask = mask
    axis_event("leftx", lx); axis_event("lefty", ly)
    lv1lua.padkeys.repeats()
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
    g.stencil, g.setStencilTest, g.getStencilTest = N.stencil, N.set_stencil_test, N.get_stencil_test
    g.flushBatch = noop
    -- an inert fallback for a host that does not load extras.lua; extras.lua replaces it with the shared ParticleSystem
    g.newParticleSystem = function() return setmetatable({ _stub = true }, { __index = function() return noop end }) end
    -- the ffi shim (psp_ffi.lua) takes a Lua string as a pointer
    local newFileData = love.filesystem.newFileData
    love.filesystem.newFileData = function(...)
        local fd, err = newFileData(...)
        if fd then fd.getPointer = fd.getString end
        return fd, err
    end
    love.image = love.image or {}
    -- newImageData(width, height [, format [, bytes]]), or from a file. The pixels are rgba8 whatever format is asked for.
    local PIXEL_FORMATS = {}
    for name in ("r8 rg8 rgba8 srgba8 r16 rg16 rgba16 r16f rg16f rgba16f r32f rg32f rgba32f la8 rgba4 rgb5a1 rgb565 rgb10a2 rg11b10f"):gmatch("%S+") do
        PIXEL_FORMATS[name] = true
    end
    love.image.newImageData = function(a, h, format, bytes)
        if type(a) ~= "number" then   -- a file name, a File or a Data
            local tex, w, ht = load_image(a)
            return setmetatable({ _tex = tex, w = w, h = ht }, ImageData)
        end
        if not h or a < 1 or h < 1 then error("Invalid image size.", 2) end
        if format ~= nil and not PIXEL_FORMATS[format] then error("Invalid pixel format: " .. tostring(format), 2) end
        local data = setmetatable({ w = a, h = h }, ImageData)      -- blank: size only
        if bytes ~= nil then
            if type(bytes) ~= "string" then bytes = bytes:getString() end
            if #bytes ~= a * h * 4 then error("The size of the raw byte string must match the ImageData's actual size in bytes.", 2) end
            N.pixels_load(data, bytes)
        end
        return data
    end
    love.window.minimize = noop
    love.keyboard.getKeyFromScancode = function(sc) return sc end
    love.keyboard.getScancodeFromKey = function(k) return k end
    -- the PSP pad is always a known gamepad: report a mapping so games skip their "unsupported device" setup
    love.joystick.getGamepadMappingString = function(guid) if guid == love.joystick.getJoysticks()[1]:getGUID() then return guid .. PAD_MAPPING end end
    love.joystick.setGamepadMapping = function() return true end
    love.joystick.saveGamepadMappings = function() return "" end
    -- love.data.encode/decode: base64 and hex
    love.data.encode = function(_, fmt, data) if fmt == "hex" then return (data:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end return N.b64encode(data) end
    love.data.decode = function(_, fmt, data) if fmt == "hex" then return (data:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)) end return N.b64decode(data) end
end

local function handler(_, name)
    return function(...) local f = love[name]; if f then return f(...) end end
end
love.handlers = setmetatable({}, { __index = handler })
for name in ("keypressed keyreleased textinput textedited mousemoved mousepressed mousereleased wheelmoved touchpressed touchreleased "
    .. "touchmoved joystickpressed joystickreleased joystickaxis joystickhat gamepadpressed gamepadreleased gamepadaxis joystickadded "
    .. "joystickremoved focus mousefocus visible quit threaderror resize filedropped directorydropped lowmemory displayrotated"):gmatch("%a+") do
    love.handlers[name] = handler(nil, name)
end
love.handlers.quit = noop   -- love.run asks love.quit itself

love.quit = nil
