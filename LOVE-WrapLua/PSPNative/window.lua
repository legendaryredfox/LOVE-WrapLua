-- love.window, and the size of love.graphics. The screen has 480x272 pixels. A game that asks for a window of another size, in conf.lua or
-- with love.window.setMode, gets it: all its sizes and places are in units of that window, and the engine (native.window) draws them as large
-- as the window fits on the screen. Text and shapes are drawn at the size they end up with, not made smaller afterwards.
-- A window the player could resize, or one that fills the desktop, is 480x272: love.resize tells the game when it asked for another size.
-- lv1luaconf.window, set in the game's conf.lua, comes first: { width, height }, or false for always 480x272.

local N, w, g = native, love.window, love.graphics
local CFG = PSP_CONFIG
local SCREEN_W, SCREEN_H = 480, 272

local width, height, scale = SCREEN_W, SCREEN_H, 1
lv1lua.windowScale = scale
local DEFAULTS = {
    fullscreen = false, fullscreentype = "desktop", vsync = 1, msaa = 0, resizable = false, borderless = false, centered = true, display = 1,
    minwidth = 1, minheight = 1, highdpi = false, refreshrate = 60, x = 0, y = 0,
}
local flags = setmetatable({ fullscreen = true }, { __index = DEFAULTS })
local asked_w, asked_h      -- the size the game asked for last

local function size_for(aw, ah)
    local conf = lv1luaconf and lv1luaconf.window
    if type(conf) == "table" then return conf[1], conf[2] end
    if conf == false or aw < 1 or ah < 1 or flags.fullscreen and flags.fullscreentype ~= "exclusive" then return SCREEN_W, SCREEN_H end
    if flags.resizable and flags.minwidth <= SCREEN_W and flags.minheight <= SCREEN_H then return SCREEN_W, SCREEN_H end
    return aw, ah
end
-- `known`: the size the game takes the window to have
local function apply(known_w, known_h)
    width, height = size_for(asked_w, asked_h)
    scale = N.window(width, height)
    lv1lua.windowScale = scale
    if known_w > 0 and known_h > 0 and (known_w ~= width or known_h ~= height) then love.event.push("resize", width, height) end
end
local function read_flags(settings, base)
    local new = {}
    for name, default in pairs(DEFAULTS) do
        local v = settings and settings[name]
        if v == nil then v = base[name] end
        if type(v) ~= type(default) then v = name == "vsync" and (v and 1 or 0) or default end
        new[name] = v
    end
    return new
end
local function side(value, name, n)
    return math.floor(tonumber(value) or error(("bad argument #%d to '%s' (number expected, got %s)"):format(n, name, value == nil and "no value" or type(value)), 3))
end

function w.setMode(aw, ah, settings)
    aw, ah = side(aw, "setMode", 1), side(ah, "setMode", 2)
    flags = read_flags(settings, DEFAULTS)
    asked_w, asked_h = aw, ah
    apply(aw, ah)
    return true
end
function w.updateMode(aw, ah, settings)
    if type(aw) == "table" then aw, ah, settings = nil, nil, aw end
    flags = read_flags(settings, flags)
    if aw ~= nil then asked_w, asked_h = side(aw, "updateMode", 1), side(ah, "updateMode", 2) end
    if asked_w then apply(aw and asked_w or width, aw and asked_h or height) end
    return true
end
function w.getMode()
    local copy = {}
    for name in pairs(DEFAULTS) do copy[name] = flags[name] end
    return width, height, copy
end
function w.setFullscreen(on, kind)
    if kind ~= nil and kind ~= "desktop" and kind ~= "exclusive" then
        error("Invalid fullscreen type '" .. tostring(kind) .. "', expected one of: 'desktop', 'exclusive'", 2)
    end
    flags = read_flags({ fullscreen = on and true or false, fullscreentype = kind }, flags)
    if asked_w then apply(width, height) end
    return true
end
function w.getFullscreen() return flags.fullscreen, flags.fullscreentype end
function w.setVSync(vsync) flags.vsync = vsync end
function w.getVSync() return flags.vsync end

-- for run.lua: the `window` table of love.conf, and its title. Without a size in it the window is the screen.
function lv1lua.openWindow(conf, title)
    if type(conf) ~= "table" then conf = {} end
    if conf.title or title then w.setTitle(conf.title or title) end
    if not tonumber(conf.width) and not tonumber(conf.height) and not (lv1luaconf and lv1luaconf.window) then return end
    w.setMode(tonumber(conf.width) or 800, tonumber(conf.height) or 600, conf)
end
-- Pixels to a unit for a canvas. In a window larger than the screen it needs no more pixels than the screen has, and video memory has no room
-- for more. One that is smaller than the screen keeps all of them: a game that draws large pixels makes such a canvas and enlarges it.
function lv1lua.canvasUnit(cw, ch)
    if scale >= 1 then return 1 end
    return math.min(1, math.max(scale, math.min(SCREEN_W / cw, SCREEN_H / ch)))
end

function w.getDesktopDimensions() return SCREEN_W, SCREEN_H end
function w.getFullscreenModes() return { { width = SCREEN_W, height = SCREEN_H } } end
function w.getSafeArea() return 0, 0, width, height end
function w.getDisplayCount() return 1 end
function w.toPixels(...) return ... end
function w.fromPixels(...) return ... end
function w.getDPIScale() return 1 end
function w.getPixelScale() return 1 end
function w.isOpen() return true end
function w.isVisible() return true end
function w.hasFocus() return true end
function w.getTitle() return CFG.title or "LOVE" end
function w.setTitle(title) CFG.title = title end
function w.showMessageBox() return true end

function g.getWidth() return width end
function g.getHeight() return height end
function g.getDimensions() return width, height end
g.getPixelWidth, g.getPixelHeight, g.getPixelDimensions = g.getWidth, g.getHeight, g.getDimensions
function g.getDPIScale() return 1 end
