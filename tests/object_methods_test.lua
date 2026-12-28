-- The methods of LÖVE's smaller objects on every backend: the cases of tests/native_psp/object_cases.lua.

local T = dofile("tests/runner.lua")
local GFX = {
    PSP = "LOVE-WrapLua/OneLua/graphics_psp.lua", OneLua = "LOVE-WrapLua/OneLua/graphics.lua", PS3 = "LOVE-WrapLua/PS3/graphics.lua",
    ["lpp-vita"] = "LOVE-WrapLua/lpp-vita/graphics.lua", ["3DS"] = "LOVE-WrapLua/3DS/graphics.lua",
}
unpack = unpack or table.unpack
local cases, imageCases = dofile("tests/native_psp/object_cases.lua"), dofile("tests/native_psp/image_cases.lua")

for _, mode in ipairs({ "PSP", "PS3", "OneLua", "lpp-vita", "3DS" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    dofile(GFX[mode])
    for _, file in ipairs({ "math", "data", "love-functions/thread", "filesystem" }) do dofile("LOVE-WrapLua/" .. file .. ".lua") end
    lv1lua.audio = { hooks = { load = function() return {} end } }
    dofile("LOVE-WrapLua/core/audio.lua")
    love.graphics.origin()
    local img = love.graphics.newImage("sheet.png")
    T.describe("objects [" .. mode .. "]", function()
        cases({
            it = T.it, zip = { "zlib", "deflate" }, image = function() return img end, source = love.audio.newSource("tone.wav"),
            drawn = function(fn)
                local n, real = 0, love.graphics.draw
                love.graphics.draw = function(d, ...) if d == img then n = n + 1 end return real(d, ...) end
                local ok, err = pcall(fn)
                love.graphics.draw = real
                if not ok then error(err, 0) end
                return n
            end,
        })
        -- every file has the size of the mock's image
        imageCases(T.it, function(_, _, _, _, _, source) return source and "sheet.png" or love.graphics.newImage("sheet.png") end)
    end)
end

return T.summary()
