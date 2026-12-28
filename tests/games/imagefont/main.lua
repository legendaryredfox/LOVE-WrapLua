-- One still scene of image fonts: plain, scaled, turned, wrapped, coloured, spaced, on fractions of a pixel, cut by the edges, a
-- scissor and a canvas, and a font wider than a texture tile. It saves imagefont.png and quits: the pictures of two engine
-- versions must be equal. PPSSPP needs its software renderer for the screenshot.
local g = love.graphics
local LETTERS = " abcdefghijklmnopqrstuvwxyz"
local font, wide, long, smooth, text, canvas

-- a font with a drawn picture for each letter, the blank too; every glyph is `size` to `size + 4` pixels wide
local function drawn(size, height)
    local width = 1
    for i = 1, #LETTERS do width = width + size + i % 5 + 1 end
    local d, x = love.image.newImageData(width, height), 0
    for i = 1, #LETTERS do
        for y = 0, height - 1 do d:setPixel(x, y, 1, 0, 1, 1) end
        local w = size + i % 5
        for gx = 1, w do for y = 0, height - 1 do
            local on = i > 1 and (gx == 1 or y == i % height or (gx + y) % (i % 4 + 2) == 0)
            d:setPixel(x + gx, y, on and gx / w or 0, on and 1 or 0, on and y / height or 0, on and 1 or i == 1 and y == height - 1 and 0.5 or 0)
        end end
        x = x + w + 1
    end
    d:setPixel(x, 0, 1, 0, 1, 1)
    return d
end

function love.load()
    font, wide = g.newImageFont("font.png", "ABC123"), g.newImageFont("font.png", "ABC123", 3)
    long = g.newImageFont(drawn(20, 12), LETTERS)
    smooth = g.newImage(drawn(6, 9)); smooth:setFilter("linear", "linear"); smooth = g.newImageFont(smooth, LETTERS, 1)
    text = g.newText(font, { { 1, 0.3, 0.3, 1 }, "AB", { 0.3, 1, 0.3, 1 }, "C1", { 0.4, 0.5, 1, 1 }, "23" })
    canvas = g.newCanvas(100, 40)
end

local frames = 0
function love.draw()
    g.setCanvas(canvas); g.clear(0, 0, 0, 0); g.setFont(smooth); g.print("on a canvas", -4, -3); g.print("low", 80, 35); g.setCanvas()
    g.clear(0.1, 0.1, 0.15, 1); g.setColor(1, 1, 1, 1)
    g.setFont(font); g.print("ABC123", 20, 5); g.print("A1B2\nC3", 20, 20, 0, 3, 3); g.print("ABC123", 90.5, 5.25); g.print("A?B", 160, 5)
    g.print("ABC123", -7, 14); g.print("ABC123", 470, 14); g.print("ABC", 200, -3); g.print("ABC", 200, 268.5); g.print("ABC", -5000, 14)
    g.setFont(wide); g.print("ABC123", 20, 80)
    g.setFont(font); g.printf("ABC123", 240, 5, 200, "center", 0, 2, 2); g.print("123ABC", 400, 60, math.pi / 6, 2, 2); g.draw(text, 90, 30, 0, 3, 3); g.draw(text, 90, 60)
    g.setColor(1, 1, 0.4, 0.6); g.print("C2B1", 90, 75, 0, 2, 2); g.setColor(1, 1, 1, 1)
    g.setFont(long); g.print("the quick brown fox", 5, 100); g.print("jumps over", 5, 114, 0, 1.5, 0.75); g.print("lazy dog", 250, 114, 0, -1, 1, 120)
    g.setFont(smooth); g.print("jumps over the lazy dog", 5, 130); g.print("jumps over", 5.5, 142.5); g.print("smooth", 200, 130, 0.3, 1.4)
    for i, align in ipairs({ "left", "center", "right" }) do g.printf("the quick  brown fox\njumps over the lazy dog", i * 110 - 105, 160, 90, align) end
    g.printf({ { 1, 0.4, 0.4 }, "the quick ", { 0.4, 1, 0.4 }, "brown fox jumps", { 1, 1, 1, 0.5 }, " over the dog" }, 335, 160, 90, "center")
    smooth:setLineHeight(1.5); g.print("two\nlines", 430, 160); smooth:setLineHeight(1)
    g.setScissor(20, 225, 60, 8); g.print("cut by a scissor", 5, 222); g.setScissor()
    g.push(); g.translate(150, 225); g.rotate(-0.1); g.scale(1.3); g.print("under a transform", 0, 0); g.pop()
    g.draw(canvas, 300, 225)
    frames = frames + 1
    if frames == 3 then g.captureScreenshot("imagefont.png") elseif frames == 6 then love.event.quit() end
end
