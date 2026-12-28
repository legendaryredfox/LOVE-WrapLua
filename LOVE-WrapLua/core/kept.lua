-- Settings with nothing behind them on a console (cursor, window title, the listener of love.audio, ...). They are kept, so
-- the getters answer with what the game set, as in LÖVE. Loaded after the backend, whose pointer functions stay.
local class, unpack = lv1lua.util.class, table.unpack or unpack

-- `name` is the LÖVE function a wrong argument is reported for.
local function number(name, n, value, default)
    if value == nil and default then return default end
    local v = tonumber(value)
    if not v then
        error(("bad argument #%d to '%s' (number expected, got %s)"):format(n, name, value == nil and "no value" or type(value)), 3)
    end
    return v
end

local function oneOf(what, value, names)
    for i = 1, #names do if names[i] == value then return value end end
    error(("Invalid %s '%s', expected one of: '%s'"):format(what, tostring(value), table.concat(names, "', '")), 3)
end

-- ── love ─────────────────────────────────────────────────────────
local deprecationOutput = true
function love.hasDeprecationOutput() return deprecationOutput end
function love.setDeprecationOutput(enable) deprecationOutput = enable and true or false end

-- isVersionCompatible("11.4") or (11, 4, 0): any 11.x up to this one.
function love.isVersionCompatible(major, minor)
    if type(major) == "string" then major, minor = major:match("^(%d+)%.(%d+)") end
    local ownMajor, ownMinor = love.getVersion()
    return tonumber(major) == ownMajor and number("isVersionCompatible", 2, minor) <= ownMinor
end

-- ── love.window ──────────────────────────────────────────────────
local w = love.window
local icon, displaySleep = nil, false
function w.setIcon(imagedata)
    if type(imagedata) ~= "table" and type(imagedata) ~= "userdata" then error("bad argument #1 to 'setIcon' (ImageData expected)", 2) end
    icon = imagedata
    return true
end
function w.getIcon() return icon end
function w.setDisplaySleepEnabled(enable)
    displaySleep = enable and true or false
    if lv1lua.displaySleep then lv1lua.displaySleep(displaySleep) end
end
function w.isDisplaySleepEnabled() return displaySleep end

-- ── love.mouse ───────────────────────────────────────────────────
local m = love.mouse
local visible, grabbed, relative, cursor = true, false, false, nil
function m.isVisible() return visible end
function m.setVisible(on) visible = on and true or false end
function m.isGrabbed() return grabbed end
function m.setGrabbed(on) grabbed = on and true or false end
function m.getRelativeMode() return relative end
function m.setRelativeMode(on) relative = on and true or false; return true end

local Cursor = class("Cursor")
function Cursor:getType() return self._kind end
local CURSORS = {}
for _, name in ipairs({ "arrow", "ibeam", "wait", "crosshair", "waitarrow", "sizenwse", "sizenesw", "sizewe", "sizens", "sizeall", "no", "hand" }) do
    CURSORS[name] = setmetatable({ _kind = name }, Cursor)
end
function m.isCursorSupported() return false end
function m.newCursor() return setmetatable({ _kind = "image" }, Cursor) end
function m.getSystemCursor(name) return CURSORS[name] or error("Invalid system cursor type: " .. tostring(name), 2) end
function m.setCursor(new) cursor = new end
function m.getCursor() return cursor end

-- A backend with a pointer has its own.
if not m.getPosition then
    local x, y = 0, 0
    function m.getPosition() return x, y end
    function m.getX() return x end
    function m.getY() return y end
    function m.setPosition(newX, newY) x, y = number("setPosition", 1, newX), number("setPosition", 2, newY) end
    function m.setX(newX) x = number("setX", 1, newX) end
    function m.setY(newY) y = number("setY", 1, newY) end
    function m.isDown() return false end
end
m.setPosition, m.setX, m.setY = m.setPosition or function() end, m.setX or function() end, m.setY or function() end

-- ── love.audio ───────────────────────────────────────────────────
-- Effects answer as LÖVE does where the sound system has none. lv1lua.audioListener(what, ...), of a backend that plays sources in
-- their place, gets the listener's settings.
local a = love.audio
local function listener(what, ...) if lv1lua.audioListener then lv1lua.audioListener(what, ...) end end
local position, velocity, orientation = { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, -1, 0, 1, 0 }
local distanceModel, dopplerScale = "inverseclamped", 1

function a.setPosition(x, y, z) position = { number("setPosition", 1, x), number("setPosition", 2, y), number("setPosition", 3, z, 0) }; listener("Position", unpack(position)) end
function a.getPosition() return position[1], position[2], position[3] end
function a.setVelocity(x, y, z) velocity = { number("setVelocity", 1, x), number("setVelocity", 2, y), number("setVelocity", 3, z, 0) }; listener("Velocity", unpack(velocity)) end
function a.getVelocity() return velocity[1], velocity[2], velocity[3] end
function a.setOrientation(...)
    local given, new = { ... }, {}
    for i = 1, 6 do new[i] = number("setOrientation", i, given[i]) end
    orientation = new
    listener("Orientation", unpack(new, 1, 6))
end
function a.getOrientation() return unpack(orientation, 1, 6) end
function a.setDistanceModel(model)
    distanceModel = oneOf("distance model", model, { "none", "inverse", "inverseclamped", "linear", "linearclamped", "exponent", "exponentclamped" })
    listener("DistanceModel", model)
end
function a.getDistanceModel() return distanceModel end
function a.setDopplerScale(scale)
    scale = number("setDopplerScale", 1, scale)
    if scale >= 0 then dopplerScale = scale; listener("DopplerScale", scale) end
end
function a.getDopplerScale() return dopplerScale end
function a.setMixWithSystem() return false end
function a.isEffectsSupported() return false end
function a.getMaxSceneEffects() return 0 end
function a.getMaxSourceEffects() return 0 end
function a.setEffect() return false end
function a.getEffect() return nil end
function a.getActiveEffects() return {} end
function a.getRecordingDevices() return {} end
