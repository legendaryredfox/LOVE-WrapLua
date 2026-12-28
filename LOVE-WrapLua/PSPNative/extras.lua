-- API the native backend gains from the wrapper's shared modules and from small additions of its own, loaded
-- after love_psp.lua and shared.lua:
--   SpriteBatch, ParticleSystem    shared core/spritebatch.lua, core/particles.lua
--   line style, line join, point size, colour mask, depth mode, wireframe and friends, push("all"),
--   getStackDepth, getStats
--   love.event.wait, love.math.getRandomState / setRandomState
--   do-nothing answers for window, mouse, touch, audio effect, system and keyboard functions a game may probe

local N = native
local g = love.graphics
local noop = function() end

-- ── shared draw objects ──────────────────────────────────────────
lv1lua.load("LOVE-WrapLua/core/drawobject.lua")
lv1lua.load("LOVE-WrapLua/core/savestate.lua")   -- for push("all") in love_psp.lua
lv1lua.load("LOVE-WrapLua/core/spritebatch.lua")
lv1lua.load("LOVE-WrapLua/core/particles.lua")

-- ── SpriteBatch ──────────────────────────────────────────────────
-- The sprites live in the engine (native/src/sprite.c): adding one is a C call, and drawing the batch never enters Lua. The
-- shared version stays for a host without it.
if N.batch_new then
    local SpriteBatch = { add = N.batch_add, set = N.batch_set, clear = N.batch_clear, getCount = N.batch_count, _draw = N.batch_draw }
    SpriteBatch.__index = SpriteBatch
    function SpriteBatch:flush() end
    function SpriteBatch:attachAttribute() end
    function SpriteBatch:getImage() return self._image end
    function SpriteBatch:getTexture() return self._image end
    function SpriteBatch:setTexture(image) self._image = image end
    function SpriteBatch:getBufferSize() return self._maxsprites end
    function SpriteBatch:setColor(r, gr, b, a)
        if type(r) == "table" then r, gr, b, a = r[1], r[2], r[3], r[4] end
        self._color = r and { r, gr, b, a or 1 } or nil
        N.batch_color(self, r, gr, b, a)
    end
    function SpriteBatch:setDrawRange(first, count)
        if first ~= nil and (first < 1 or (count or 0) < 1) then error("Invalid draw range.", 2) end
        self._first, self._count = first, first and count
        N.batch_range(self, first or 0, count or 0)
    end
    function SpriteBatch:getDrawRange() return self._first, self._count end
    function SpriteBatch:getColor() if self._color then return unpack(self._color, 1, 4) end end
    function SpriteBatch:type() return "SpriteBatch" end
    function SpriteBatch:typeOf(t) return t == "SpriteBatch" or t == "Drawable" or t == "Object" end
    function SpriteBatch:release() N.batch_release(self); return true end
    function g.newSpriteBatch(image, maxsprites)
        return lv1lua.util.registerDrawObject(setmetatable({ _image = image, _maxsprites = maxsprites or 1000, _batch = N.batch_new() }, SpriteBatch))
    end
end

-- ── ParticleSystem ───────────────────────────────────────────────
-- The shared object keeps the settings; the particles live, move and are drawn in the engine (native/src/particles.c).
if N.particles_new then
    local class = lv1lua.core.ParticleSystem
    class._storage = N.particles_new
    class.getCount, class.emit, class.update, class._draw, class._clear =
        N.particles_count, N.particles_emit, N.particles_update, N.particles_draw, N.particles_clear
end

-- ── Mesh ─────────────────────────────────────────────────────────
-- The shared object (core/mesh.lua) keeps the vertices in the flat table native.draw_mesh reads. A texture must be a single tile (up to
-- 512x512).
lv1lua.load("LOVE-WrapLua/core/mesh.lua")
local MESH_MODES = { fan = 1, strip = 2, triangles = 3 }

local function meshPoints(flat, map, first, last)
    local list = {}
    for i = first, last do
        local at = ((map and map[i] or i) - 1) * 8
        list[#list + 1] = { flat[at + 1], flat[at + 2], flat[at + 5], flat[at + 6], flat[at + 7], flat[at + 8] }
    end
    g.points(list)
end

function lv1lua.core.Mesh:_draw(...)
    local tex = self._tex
    if tex ~= nil then
        if tex._null then return end
        tex = tex._tex
    end
    local map = self._map
    local total = map and #map or self._n
    local first, last = 1, total
    if self._min then first = self._min; last = math.min(total, first + (self._count or total) - 1) end
    g.push(); N.place(...)
    if self._mode == "points" then meshPoints(self._flat, map, first, last)
    else N.draw_mesh(tex, self._flat, MESH_MODES[self._mode], map, first, last) end
    g.pop()
end

-- ── graphics state kept for the getters ──────────────────────────
local st = {
    lineStyle = "smooth", lineJoin = "miter", pointSize = 1, wireframe = false, depthMode = "always",
    depthWrite = false, cullMode = "none", winding = "ccw", mask = { true, true, true, true },
}
local function one_of(what, value, ...)
    for i = 1, select("#", ...) do if value == select(i, ...) then return end end
    error(("Invalid %s '%s', expected one of: '%s'"):format(what, tostring(value), table.concat({ ... }, "', '")), 3)
end
function g.setLineStyle(s)
    one_of("line style", s, "rough", "smooth")
    st.lineStyle = s
end
function g.getLineStyle() return st.lineStyle end
function g.setLineJoin(j)
    one_of("line join", j, "none", "miter", "bevel")
    st.lineJoin = j; N.line_join(j)
end
function g.getLineJoin() return st.lineJoin end
function g.setPointSize(size) st.pointSize = size or 1; N.point_size(st.pointSize) end
function g.getPointSize() return st.pointSize end
do
    local reset = g.reset
    function g.reset()
        reset(); g.setLineStyle("smooth"); g.setLineJoin("miter"); g.setPointSize(1); g.setWireframe(false); g.setColorMask()
        g.setDepthMode(); g.setMeshCullMode("none"); g.setFrontFaceWinding("ccw"); g.setStencilTest(); g.setDefaultMipmapFilter("linear")
    end
end
function g.setWireframe(b) st.wireframe = b and true or false end
function g.isWireframe() return st.wireframe end
function g.setColorMask(r, gr, b, a)
    if r == nil then r, gr, b, a = true, true, true, true end
    st.mask = { r and true or false, gr and true or false, b and true or false, a and true or false }
    N.color_mask(r, gr, b, a)
end
function g.getColorMask() return st.mask[1], st.mask[2], st.mask[3], st.mask[4] end
function g.setDepthMode(mode, write)
    if mode == nil then mode = "always" end
    one_of("compare mode", mode, "less", "lequal", "equal", "gequal", "greater", "notequal", "always", "never")
    st.depthMode = mode; st.depthWrite = write and true or false
end
function g.getDepthMode() return st.depthMode, st.depthWrite end
local function cullMesh() N.mesh_cull(st.cullMode == "none" and 0 or (st.cullMode == "back") == (st.winding == "ccw") and 1 or -1) end
function g.setMeshCullMode(m) one_of("cull mode", m, "none", "back", "front"); st.cullMode = m; cullMesh() end
function g.getMeshCullMode() return st.cullMode end
function g.setFrontFaceWinding(w) one_of("vertex winding", w, "cw", "ccw"); st.winding = w; cullMesh() end
function g.getFrontFaceWinding() return st.winding end
function g.discard() end
function g.validateShader() return true, "" end
function g.getCanvasFormats() return { normal = true } end
function g.getImageFormats() return { normal = true } end
function g.getTextureTypes() return { ["2d"] = true, volume = false, array = false, cube = false } end

function g.getStackDepth() return N.stack_depth and N.stack_depth() or 0 end
function g.getStats(stats)
    stats = stats or {}
    stats.drawcallsbatched, stats.shaderswitches = 0, 0
    return N.stats(stats)
end

-- ── event.wait ───────────────────────────────────────────────────
-- Blocks until an event arrives; with no input source other than the pad, that means polling the queue.
function love.event.wait()
    for _ = 1, 600 do
        love.event.pump()
        local name, a, b, c, d, e, f = love.event.poll()()
        if name then return name, a, b, c, d, e, f end
        if love.timer and love.timer.sleep then love.timer.sleep(0.016) end
    end
end

-- ── random state ─────────────────────────────────────────────────
-- The C generator's state cannot be read, and counting draws would put a Lua call in front of every
-- love.math.random, so the state is the seed: setRandomState restarts the sequence from the seed it names.
do
    local seed = 0
    local setseed = love.math.setRandomSeed
    function love.math.setRandomSeed(s, s2)
        seed = (tonumber(s) or 0) + (tonumber(s2) or 0) * 4294967296
        return setseed(seed)
    end
    function love.math.getRandomState() return tostring(seed) end
    function love.math.setRandomState(state)
        local s = tonumber(state)
        if not s then error("Invalid random state: " .. tostring(state), 2) end
        seed = s
        setseed(s)
    end
end

-- ── love.physics ─────────────────────────────────────────────────
-- LÖVE 11.5's physics module and its Box2D, compiled into the engine (native/src/physics). Its 300 functions take 32 KB of Lua
-- memory, which the collector has to walk, so they are made when a game first reads love.physics.
if N.physics then
    setmetatable(love, { __index = function(_, name)
        if name ~= "physics" then return nil end
        love.physics = N.physics()
        return love.physics
    end })
end

-- ── graphics and image functions with one answer here ────────────
local mipmapFilter, mipmapSharpness = "linear", 0
function g.setDefaultMipmapFilter(filter, sharpness) mipmapFilter, mipmapSharpness = filter, sharpness or 0 end
function g.getDefaultMipmapFilter() return mipmapFilter, mipmapSharpness end
function love.image.isCompressed() return false end

-- ── stubs a game may probe ───────────────────────────────────────
local w = love.window
for _, name in ipairs({ "close", "maximize", "restore", "requestAttention", "setPosition", "setDisplaySleepEnabled" }) do
    w[name] = w[name] or noop
end
w.getPosition = w.getPosition or function() return 0, 0, 1 end
w.hasMouseFocus = w.hasMouseFocus or function() return false end
w.isMaximized = w.isMaximized or function() return false end
w.isMinimized = w.isMinimized or function() return false end
w.isDisplaySleepEnabled = w.isDisplaySleepEnabled or function() return false end
w.getDisplayName = w.getDisplayName or function() return "PSP" end
w.getDisplayOrientation = w.getDisplayOrientation or function() return "landscape" end
w.getNativeDPIScale = w.getNativeDPIScale or function() return 1 end
w.getIcon = w.getIcon or function() return nil end

local m = love.mouse
m.setX = m.setX or noop
m.setY = m.setY or noop
m.getCursor = m.getCursor or function() return nil end
m.getSystemCursor = m.getSystemCursor or function() return {} end

love.touch = love.touch or {}
love.touch.getPressure = love.touch.getPressure or function() return 0 end

local a = love.audio
for _, name in ipairs({ "getActiveEffects", "setEffect", "setMixWithSystem" }) do a[name] = a[name] or noop end
a.getSourceCount = a.getActiveSourceCount
a.getEffect = a.getEffect or function() return nil end
a.getDopplerScale = a.getDopplerScale or function() return 1 end
a.getMaxSceneEffects = a.getMaxSceneEffects or function() return 0 end
a.getOrientation = a.getOrientation or function() return 0, 0, -1, 0, 1, 0 end
a.getVelocity = a.getVelocity or function() return 0, 0, 0 end

love.system.vibrate = love.system.vibrate or noop
love.system.hasBackgroundMusic = love.system.hasBackgroundMusic or function() return false end
love.keyboard.hasScreenKeyboard = love.keyboard.hasScreenKeyboard or function() return false end
