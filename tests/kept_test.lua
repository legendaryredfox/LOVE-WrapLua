-- core/kept.lua on every backend, with the cases that also hold in LÖVE 11.5.
local T = dofile("tests/runner.lua")

for _, mode in ipairs({ "OneLua", "PSP", "lpp-vita", "PS3", "3DS" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    function love.getVersion() return 11, 5, 0 end
    lv1lua.load("LOVE-WrapLua/core/input.lua")
    lv1lua.load("LOVE-WrapLua/" .. (mode == "PSP" and "OneLua" or mode) .. "/audio.lua")
    lv1lua.load("LOVE-WrapLua/system.lua")
    lv1lua.load("LOVE-WrapLua/window.lua")
    lv1lua.load("LOVE-WrapLua/filesystem.lua")
    lv1lua.load("LOVE-WrapLua/joystick.lua")
    lv1lua.load("LOVE-WrapLua/core/kept.lua")
    T.describe("kept settings [" .. mode .. "]", function() dofile("tests/native_psp/kept_cases.lua")(T.it) end)
end
__MODE = nil

return T.summary()
