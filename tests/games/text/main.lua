-- One still scene of text: sizes, colours, fractions of a pixel, text cut by the edges of the screen, a scissor and a canvas, and
-- text between other drawing. It saves text.png and quits: the pictures of two engine versions must be equal.
-- PPSSPP needs its software renderer for the screenshot.
local g = love.graphics
local fonts, canvas, tile = {}, nil, nil
local LINE = "AVATAR To, We. (quick) {brown} fox_jumps 0123456789 \195\129gua a\195\167\195\163o"

function love.load()
    for i, size in ipairs({ 8, 10, 12, 16, 21, 34, 60 }) do fonts[i] = g.newFont(size) end
    canvas = g.newCanvas(100, 40)
    local data = love.image.newImageData(8, 8)
    data:mapPixel(function(x, y) return x / 7, y / 7, 1, 1 end)
    tile = g.newImage(data)
end

local frames = 0
function love.draw()
    g.setCanvas(canvas); g.clear(0, 0, 0, 0); g.setColor(1, 1, 0.4, 1); g.setFont(fonts[4]); g.print("on a canvas, cut", -4, -5); g.print("low", 70.5, 28); g.setCanvas()
    g.clear(0.1, 0.2, 0.3, 1); g.setColor(1, 1, 1, 1)
    local y = 2
    for i = 1, 6 do g.setFont(fonts[i]); g.print(LINE, 3 + i / 7, y); y = y + fonts[i]:getHeight() + 0.3 end
    g.setFont(fonts[3])
    for i = 0, 9 do g.setColor(i / 9, 1, 1 - i / 9, 0.3 + i * 0.07); g.print(i * 1.25, 5 + i * 40.37, 122 + i * 0.13) end
    g.setColor(1, 1, 1, 1); g.print(LINE, -40.5, 140); g.print(LINE, 300, 140); g.print("top edge", 380, -7); g.print("bottom edge", 380, 265.6); g.print(LINE, -5000, 160)
    for i = 0, 5 do g.draw(tile, 5 + i * 50, 160); g.print("item " .. i, 15 + i * 50, 156); g.rectangle("fill", 5 + i * 50, 172, 40, 2) end
    g.setScissor(20, 180, 100, 20); g.setFont(fonts[5]); g.print("cut by a scissor", 5, 176); g.setScissor()
    g.setBlendMode("add"); g.print("added", 160, 176); g.setBlendMode("alpha")
    g.setFont(fonts[7]); g.print("Big", 330, 180); g.setFont(fonts[3])
    g.push(); g.translate(240, 180); g.scale(1.5); g.print("scaled", 0, 0); g.scale(0.5, 0.75); g.print("squeezed", 0, 30); g.pop()
    g.print("mirrored", 200, 230, 0, -1, 1); g.print("turned", 210, 225, 0.4); g.print("nearly upright", 100, 240, 0.01)
    g.print({ { 1, 0.3, 0.3 }, "red ", { 0.3, 1, 0.3, 0.5 }, "green ", { 1, 1, 1 }, "white" }, 5, 250)
    g.draw(canvas, 270, 225)
    frames = frames + 1
    if frames == 3 then g.captureScreenshot("text.png") elseif frames == 6 then love.event.quit() end
end
