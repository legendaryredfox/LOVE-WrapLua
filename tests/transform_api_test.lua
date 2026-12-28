-- love.graphics transform surface (core/transformapi.lua) on every backend.
--
-- Nested push levels used to compose in the wrong order: the flatten step
-- multiplied the accumulated offset by each inner level's scale, so
-- `scale(2) push() translate(-10)` (the usual pixel-art camera) mapped x to
-- 2x - 10 instead of 2(x - 10). applyTransform also kept only a Transform's
-- translation and diagonal, dropping any rotation.

local T = dofile("tests/runner.lua")

local GFX = {
    ["OneLua"]   = "LOVE-WrapLua/OneLua/graphics.lua",
    ["PSP"]      = "LOVE-WrapLua/OneLua/graphics_psp.lua",
    ["lpp-vita"] = "LOVE-WrapLua/lpp-vita/graphics.lua",
    ["PS3"]      = "LOVE-WrapLua/PS3/graphics.lua",
    ["3DS"]      = "LOVE-WrapLua/3DS/graphics.lua",
}

for _, mode in ipairs({ "PSP", "PS3", "OneLua", "lpp-vita", "3DS" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    dofile(GFX[mode])
    dofile("LOVE-WrapLua/math.lua")
    local lg = love.graphics

    T.describe("transform surface [" .. mode .. "]", function()
        T.it("an outer scale applies to a nested translate", function()
            lg.origin()
            lg.scale(2)
            lg.push()
            lg.translate(-10, 0)
            T.eq((lg.transformPoint(15, 0)), 10)
            lg.pop()
            lg.origin()
        end)

        T.it("a nested scale leaves the outer translate alone", function()
            lg.origin()
            lg.translate(100, 0)
            lg.push()
            lg.scale(2)
            T.eq((lg.transformPoint(10, 0)), 120)
            lg.pop()
            lg.origin()
        end)

        T.it("inverseTransformPoint undoes a nested transform", function()
            lg.origin()
            lg.scale(2)
            lg.push()
            lg.translate(-10, 5)
            local x, y = lg.inverseTransformPoint(lg.transformPoint(7, 3))
            T.near(x, 7, 1e-9)
            T.near(y, 3, 1e-9)
            lg.pop()
            lg.origin()
        end)

        T.it("applyTransform keeps translation and scale", function()
            lg.origin()
            lg.applyTransform(love.math.newTransform(5, 6, 0, 2, 3))
            local x, y = lg.transformPoint(1, 1)
            T.near(x, 7, 1e-9)
            T.near(y, 9, 1e-9)
            lg.origin()
        end)

        T.it("shear(kx, ky) maps x' = x + kx*y and y' = y + ky*x", function()
            lg.origin()
            lg.shear(0.5, 0.25)
            local x, y = lg.transformPoint(4, 8)
            T.near(x, 8, 1e-9)
            T.near(y, 9, 1e-9)
            lg.origin()
            x, y = lg.transformPoint(4, 8)
            T.eq(x, 4)
            T.eq(y, 8)
        end)

        T.it("translate after shear moves along the sheared axes", function()
            lg.origin()
            lg.shear(1, 0)
            lg.translate(0, 10)
            local x, y = lg.transformPoint(0, 0)
            T.near(x, 10, 1e-9)
            T.near(y, 10, 1e-9)
            lg.origin()
        end)

        T.it("scale after shear scales the input axes, scale before shear does not", function()
            lg.origin()
            lg.scale(2, 1)
            lg.shear(1, 0)
            local x = lg.transformPoint(0, 3)
            T.near(x, 6, 1e-9)
            lg.origin()
            lg.shear(1, 0)
            lg.scale(2, 1)
            x = lg.transformPoint(0, 3)
            T.near(x, 3, 1e-9)
            lg.origin()
        end)

        T.it("a nested level shears inside the outer scale", function()
            lg.origin()
            lg.scale(2)
            lg.push()
            lg.shear(0.5, 0)
            local x, y = lg.transformPoint(0, 4)
            T.near(x, 4, 1e-9)
            T.near(y, 8, 1e-9)
            lg.pop()
            lg.origin()
        end)

        T.it("inverseTransformPoint undoes a shear", function()
            lg.origin()
            lg.translate(10, 20)
            lg.scale(2, 3)
            lg.shear(0.5, 0.2)
            local sx, sy = lg.transformPoint(7, -3)
            local x, y = lg.inverseTransformPoint(sx, sy)
            T.near(x, 7, 1e-9)
            T.near(y, -3, 1e-9)
            lg.origin()
        end)

        T.it("applyTransform keeps shear", function()
            lg.origin()
            local t = love.math.newTransform()
            t:shear(0.5, 0)
            lg.applyTransform(t)
            local x, y = lg.transformPoint(0, 4)
            T.near(x, 2, 1e-9)
            T.near(y, 4, 1e-9)
            lg.origin()
        end)

        T.it("push all saves the state the pop restores, a plain push does not", function()
            lg.origin(); lg.setColor(0.5, 0.25, 1, 1); lg.setLineWidth(2); lg.setBackgroundColor(0, 0, 0, 1); lg.setBlendMode("alpha")
            local font = lg.getFont()
            lg.push("all")
            lg.setColor(1, 0, 0, 0.5); lg.setLineWidth(7); lg.setBackgroundColor(1, 1, 1, 1); lg.setBlendMode("add"); lg.setPointSize(3)
            lg.setScissor(1, 2, 3, 4); lg.translate(5, 5)
            lg.push("all"); lg.setLineWidth(9); lg.pop()
            T.eq(lg.getLineWidth(), 7)
            lg.pop()
            local r, g, b, a = lg.getColor()
            T.eq(r, 0.5); T.eq(g, 0.25); T.eq(b, 1); T.eq(a, 1)
            T.eq(lg.getLineWidth(), 2); T.eq((lg.getBackgroundColor()), 0); T.eq((lg.getBlendMode()), "alpha"); T.eq(lg.getPointSize(), 1)
            T.eq(lg.getScissor(), nil); T.eq((lg.transformPoint(0, 0)), 0); T.eq(lg.getFont(), font)
            lg.push(); lg.setLineWidth(4); lg.pop(); T.eq(lg.getLineWidth(), 4)
            lg.push("transform"); lg.pop(); lg.setLineWidth(1); lg.setColor(1, 1, 1, 1)
            T.nok(pcall(lg.push, "x"))
        end)

        T.it("a batch is placed by a Transform as by numbers", function()
            lg.origin(); lg.translate(1, 1)
            local x, y, x2, y2
            lv1lua.core.withDrawTransform(love.math.newTransform(10, 20, 0, 2, 3), nil, nil, nil, nil, nil, nil, function() x, y = lg.transformPoint(1, 1) end)
            lv1lua.core.withDrawTransform(10, 20, 0, 2, 3, 0, 0, function() x2, y2 = lg.transformPoint(1, 1) end)
            T.near(x, x2, 1e-9); T.near(y, y2, 1e-9); T.near(x, 13, 1e-9); T.near(y, 24, 1e-9)
            lg.origin()
        end)

        T.it("applyTransform keeps rotation", function()
            lg.origin()
            lg.applyTransform(love.math.newTransform(0, 0, math.pi / 2))
            lv1lua.gfx.transform:updateTransform()
            T.near(lv1lua.gfx.transform.transform._rotation, math.pi / 2, 1e-9)
            lg.origin()
        end)
    end)
end

-- print follows the stack. PS3 and the 3DS already did; the Vita and PSP
-- builds dropped the translation (and lpp-vita the scale too), so a world
-- label drifted away from the sprite it belonged to.
local PRINT = { ["OneLua"] = "screen.print", ["PSP"] = "screen.print",
                ["lpp-vita"] = "Font.print" }

for _, mode in ipairs({ "PSP", "OneLua", "lpp-vita" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    dofile(GFX[mode])
    local lg = love.graphics

    T.describe("print follows the stack [" .. mode .. "]", function()
        T.it("translate moves the text", function()
            lg.origin()
            lg.translate(50, 0)
            __rec.reset()
            lg.print("hi", 10, 0)
            T.eq(__rec.last(PRINT[mode]).args[2], 60)
            lg.origin()
        end)

        T.it("scale moves the text", function()
            lg.origin()
            lg.scale(2)
            __rec.reset()
            lg.print("hi", 10, 0)
            T.eq(__rec.last(PRINT[mode]).args[2], 20)
            lg.origin()
        end)
    end)
end

T.describe("print scales the glyphs [lpp-vita]", function()
    T.it("a scaled print sets the pixel size for the call and restores it", function()
        love.graphics.origin()
        love.graphics.scale(2)
        __rec.reset()
        love.graphics.print("hi", 0, 0)
        local sizes = __rec.all("Font.setPixelSizes")
        T.ok(#sizes >= 2, "size set and restored")
        T.eq(sizes[1].args[2], 24)
        T.eq(sizes[#sizes].args[2], 12)
        love.graphics.origin()
    end)

    T.it("a fractional scaled size reaches the SDK as an integer", function()
        love.graphics.origin()
        love.graphics.scale(1.1)
        __rec.reset()
        love.graphics.print("hi", 0, 0)
        local px = __rec.all("Font.setPixelSizes")[1].args[2]
        T.eq(px, math.floor(px))
        love.graphics.origin()
    end)
end)

io.write("\n=== transform surface ===\n")
return T.summary()
