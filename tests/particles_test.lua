-- ParticleSystem on every backend: the cases of tests/native_psp/particle_cases.lua, seen through the draw calls a system replays.

local T = dofile("tests/runner.lua")
local GFX = {
    PSP = "LOVE-WrapLua/OneLua/graphics_psp.lua", OneLua = "LOVE-WrapLua/OneLua/graphics.lua", PS3 = "LOVE-WrapLua/PS3/graphics.lua",
    ["lpp-vita"] = "LOVE-WrapLua/lpp-vita/graphics.lua", ["3DS"] = "LOVE-WrapLua/3DS/graphics.lua",
}
unpack = unpack or table.unpack
local cases, see = dofile("tests/native_psp/particle_cases.lua"), dofile("tests/native_psp/particle_draws.lua")

local Image = {}
Image.__index = Image
function Image:getWidth() return self.w end
function Image:getHeight() return self.h end

for _, mode in ipairs({ "PSP", "PS3", "OneLua", "lpp-vita", "3DS" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    dofile(GFX[mode])
    love.graphics.origin()
    T.describe("ParticleSystem [" .. mode .. "]", function()
        cases({ it = T.it, see = see, image = function(w, h) return setmetatable({ w = w, h = h }, Image) end })
        T.it("draw replays the particles through the backend", function()
            local img = love.graphics.newImage("sheet.png")
            local ps = love.graphics.newParticleSystem(img, 10)
            ps:setParticleLifetime(1); ps:setPosition(40, 40); ps:emit(3)
            local n, real = 0, love.graphics.draw
            love.graphics.draw = function(d, ...) if d == img then n = n + 1 end return real(d, ...) end
            local ok, err = pcall(love.graphics.draw, ps, 0, 0)
            love.graphics.draw = real
            T.ok(ok, err); T.eq(n, 3)
        end)
    end)
end

return T.summary()
