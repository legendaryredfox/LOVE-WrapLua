-- The settings core/kept.lua keeps for games, as cases that hold in LÖVE 11.5 and on every backend.
-- Returns function(it), where it(name, fn) runs a case.
return function(it)
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got, n = { ... }, select("#", ...)
        if n ~= #want then fail(2, "want %d values, got %d", #want, n) end
        for i = 1, #want do
            local near = type(want[i]) == "number" and type(got[i]) == "number" and math.abs(got[i] - want[i]) <= 0.0001 * math.max(1, math.abs(want[i]))
            if want[i] ~= got[i] and not near then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end
        end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end

    it("the listener of love.audio and its settings are kept", function()
        local a = love.audio
        all({ 0, 0, 0 }, a.getPosition()); all({ 0, 0, -1, 0, 1, 0 }, a.getOrientation()); all({ 0, 0, 0 }, a.getVelocity())
        a.setPosition(1, 2, 3); all({ 1, 2, 3 }, a.getPosition()); a.setPosition(4, 5); all({ 4, 5, 0 }, a.getPosition()); a.setPosition(0, 0, 0)
        a.setVelocity(1, 2, 3); all({ 1, 2, 3 }, a.getVelocity()); a.setVelocity(0, 0, 0)
        a.setOrientation(1, 2, 3, 4, 5, 6); all({ 1, 2, 3, 4, 5, 6 }, a.getOrientation()); a.setOrientation(0, 0, -1, 0, 1, 0)
        refuses("number expected, got no value", a.setPosition, 1); refuses("number expected, got no value", a.setOrientation, 1, 2, 3)
        eq(a.getDistanceModel(), "inverseclamped"); a.setDistanceModel("linear"); eq(a.getDistanceModel(), "linear"); a.setDistanceModel("inverseclamped")
        refuses("Invalid distance model 'x', expected one of: 'none', 'inverse', 'inverseclamped'", a.setDistanceModel, "x")
        eq(a.getDopplerScale(), 1); a.setDopplerScale(0.5); a.setDopplerScale(-1); eq(a.getDopplerScale(), 0.5); a.setDopplerScale(1)
        eq(type(a.setMixWithSystem(true)), "boolean"); eq(#a.getActiveEffects(), 0); eq(a.getEffect("none"), nil); eq(#a.pause(), 0); eq(a.play({}), true)
    end)
    it("mouse, window, keyboard and clipboard settings are kept", function()
        local m, w = love.mouse, love.window
        eq(m.isVisible(), true); m.setVisible(false); eq(m.isVisible(), false); m.setVisible(true)
        eq(m.isGrabbed(), false); eq(m.getRelativeMode(), false); eq(m.setRelativeMode(true), true); eq(m.getRelativeMode(), true); m.setRelativeMode(false)
        local hand = m.getSystemCursor("hand"); eq(hand:type(), "Cursor"); eq(hand:getType(), "hand"); eq(m.getSystemCursor("hand"), hand)
        eq(m.getCursor(), nil); m.setCursor(hand); eq(m.getCursor(), hand); m.setCursor(); eq(m.getCursor(), nil)
        refuses("Invalid system cursor type: x", m.getSystemCursor, "x")
        m.setPosition(10, 11); all({ 10, 11 }, m.getPosition()); eq(m.getX(), 10); eq(m.getY(), 11)
        local title, icon = w.getTitle(), love.image and love.image.newImageData and love.image.newImageData(2, 2) or {}
        w.setTitle("a game"); eq(w.getTitle(), "a game"); w.setTitle(title)
        eq(w.setIcon(icon), true); eq(w.getIcon(), icon); refuses("ImageData expected", w.setIcon)
        eq(w.isDisplaySleepEnabled(), false); w.setDisplaySleepEnabled(true); eq(w.isDisplaySleepEnabled(), true); w.setDisplaySleepEnabled(false)
        eq(love.keyboard.hasKeyRepeat(), false); love.keyboard.setKeyRepeat(true); eq(love.keyboard.hasKeyRepeat(), true); love.keyboard.setKeyRepeat(false)
        love.system.setClipboardText("some text"); eq(love.system.getClipboardText(), "some text")
    end)
    it("versions and the deprecation switch", function()
        eq(love.isVersionCompatible(11, 5), true); eq(love.isVersionCompatible("11.4"), true); eq(love.isVersionCompatible(11, 0, 0), true)
        eq(love.isVersionCompatible(10, 2), false); eq(love.isVersionCompatible(12, 0), false); eq(love.isVersionCompatible(11, 9), false)
        eq(love.hasDeprecationOutput(), true); love.setDeprecationOutput(false); eq(love.hasDeprecationOutput(), false); love.setDeprecationOutput(true)
    end)
    it("loadGamepadMappings refuses what is no mapping", function()
        refuses("Invalid gamepad mappings.", love.joystick.loadGamepadMappings, "fakefile.txt")
        love.joystick.loadGamepadMappings(""); eq(love.joystick.getGamepadMappingString("faker"), nil)
    end)
end
