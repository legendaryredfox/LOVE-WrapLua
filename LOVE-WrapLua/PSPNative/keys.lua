-- The pad as a keyboard, for a game that only knows the keyboard: love.keyboard.isDown, love.keypressed and love.keyreleased.
-- A game that defines a gamepad or joystick callback, or asks for the joysticks, gets no keys: it would act twice on one button.
-- lv1luaconf.keys, set in the game's conf.lua, changes that: false for never, or a table of button = key, { key, ... } or false over
-- the defaults below. The first key of a button is the one love.keypressed gets; isDown answers for all of them. The key "textinput" is
-- the console's on-screen keyboard (native/src/osk.c): triangle opens it in a game with love.textinput, because on a desktop the
-- player writes without the game asking. love.keyboard.setTextInput(true) opens it in any game.

local KEYS = {
    dpup = { "up", "w" }, dpdown = { "down", "s" }, dpleft = { "left", "a" }, dpright = { "right", "d" },
    a = { "space" }, b = { "x" }, x = { "z" }, y = { "c" }, leftshoulder = { "lshift" }, rightshoulder = { "lctrl" },
    start = { "return" }, back = { "escape" },
}
local CALLBACKS = { "gamepadpressed", "gamepadreleased", "gamepadaxis", "joystickpressed", "joystickreleased", "joystickaxis", "joystickhat", "joystickadded" }
local REPEAT_DELAY, REPEAT_INTERVAL = 0.4, 0.05
local STICK_ON, STICK_OFF = 0.5, 0.4

local padkeys = { asked = false, clock = love.timer.getTime }
lv1lua.padkeys = padkeys

local push = love.event.push
local writing = nil         -- nil until the game calls setTextInput
local held = {}             -- what holds keys down (a button, or a direction of the stick) = its keys
local down = {}             -- key = how many of them hold it
local last, repeat_at       -- the key pressed last, and when it repeats

local function keys_of(button)
    local conf = lv1luaconf and lv1luaconf.keys
    if conf == false then return nil end
    if type(conf) == "table" then
        local keys = conf[button]
        if keys == nil then return KEYS[button] end
        if type(keys) == "string" then return { keys } end
        return keys or nil
    end
    if padkeys.asked then return nil end
    if button == "y" and love.textinput and writing == nil then return { "textinput" } end
    for _, name in ipairs(CALLBACKS) do if love[name] then return nil end end
    return KEYS[button]
end

-- The keyboard stops the game, so it waits for the end of the frame: present() calls padkeys.text and the letters arrive as events.
local function write(title, text, limit)
    padkeys.text = function()
        padkeys.text = nil
        local written = native.osk(title, text, limit)
        if writing then writing = false end
        love.timer.step()   -- the time spent writing is not the game's
        for letter in (written or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do push("textinput", letter) end
    end
end

local function set(holder, button, on)
    if on then
        if held[holder] then return end
        local keys = keys_of(button)
        if not keys then return end
        if keys[1] == "textinput" then return write() end
        held[holder] = keys
        for i, key in ipairs(keys) do
            down[key] = (down[key] or 0) + 1
            if i == 1 and down[key] == 1 then
                last, repeat_at = key, padkeys.clock() + REPEAT_DELAY
                push("keypressed", key, key, false)
            end
        end
    elseif held[holder] then
        local keys = held[holder]
        held[holder] = nil
        for i, key in ipairs(keys) do
            down[key] = down[key] > 1 and down[key] - 1 or nil
            if i == 1 and not down[key] then
                if last == key then last = nil end
                push("keyreleased", key, key)
            end
        end
    end
end

function padkeys.button(name, on) set(name, name, on) end

local function direction(name, v) set("stick" .. name, name, v > (held["stick" .. name] and STICK_OFF or STICK_ON)) end
function padkeys.stick(axis, v)
    local before, after = "dpleft", "dpright"
    if axis == "lefty" then before, after = "dpup", "dpdown" end
    if v > 0 then direction(before, -v); direction(after, v) else direction(after, v); direction(before, -v) end
end

function padkeys.repeats()
    if not last or not love.keyboard.hasKeyRepeat() then return end
    local now = padkeys.clock()
    if now >= repeat_at then repeat_at = now + REPEAT_INTERVAL; push("keypressed", last, last, true) end
end

function love.keyboard.isDown(key, ...)
    if type(key) == "table" then return love.keyboard.isDown(unpack(key)) end
    if down[key] then return true end
    for i = 1, select("#", ...) do if down[select(i, ...)] then return true end end
    return false
end
love.keyboard.isScancodeDown = love.keyboard.isDown

for _, name in ipairs({ "getJoysticks", "getJoystickCount" }) do
    local fn = love.joystick[name]
    love.joystick[name] = function() padkeys.asked = true; return fn() end
end

-- setTextInput(enable, x, y, w, h); a table is what the other backends of the wrapper take: header, text, limit
function love.keyboard.setTextInput(on)
    writing = on and true or false
    if type(on) == "table" then write(on.header, on.text, on.limit) elseif on then write() else padkeys.text = nil end
end
function love.keyboard.showTextInput(options) if options then love.keyboard.setTextInput(options) end end
function love.keyboard.hasTextInput() return writing == true end
function love.keyboard.hasScreenKeyboard() return true end
