-- One still scene with every way of placing a sprite: whole images, quads (also past the edge of the sheet), turned, mirrored and
-- sheared sprites, a sheet wider than one 512 pixel tile, nested transforms, a canvas, SpriteBatch with colours, set and clear, and a
-- ParticleSystem. It saves sprites.png and quits: the pictures of two engine versions must be equal.
-- PPSSPP needs its software renderer for the screenshot.
local g = love.graphics
local sheet, wide, quads, batch, whole, canvas, ps = nil, nil, {}, nil, nil, nil, nil

function love.load()
    local function picture(w, h)
        local data = love.image.newImageData(w, h)
        data:mapPixel(function(x, y) return (x * 7 % 64) / 63, (y * 5 % 64) / 63, ((x + y) % 16) / 15, (x + y) % 9 == 0 and 0 or 1 end)
        return g.newImage(data)
    end
    sheet, wide = picture(64, 64), picture(600, 20)
    for i = 0, 15 do quads[i + 1] = g.newQuad(i % 4 * 16, math.floor(i / 4) * 16, 16, 16, 64, 64) end
    quads[17] = g.newQuad(50, 50, 30, 30, 64, 64)
    batch = g.newSpriteBatch(sheet, 100)
    batch:add(quads[1], 999, 999); batch:clear()
    for i = 1, 40 do
        if i % 5 == 0 then batch:setColor(1, i / 40, 0.2, 0.8) elseif i % 5 == 3 then batch:setColor() end
        batch:add(quads[i % 16 + 1], (i % 10) * 18, math.floor(i / 10) * 18, i % 4 == 0 and i / 7 or nil, i % 3 == 0 and 1.3 or nil, nil, i % 2 * 8, 3)
    end
    batch:setColor(); batch:set(7, quads[17], 100, 40, 0.3); batch:set(99, quads[1], 0, 0)
    whole = g.newSpriteBatch(sheet); whole:add(0, 0); whole:add(30, 5, 0.5, 0.5, 0.5)
    canvas = g.newCanvas(64, 64)
    love.math.setRandomSeed(5)
    ps = g.newParticleSystem(sheet, 20)
    ps:setParticleLifetime(9, 9); ps:setSpeed(20, 60); ps:setSpread(6.28); ps:setSizes(0.3, 0.1); ps:setColors(1, 1, 1, 1, 1, 0, 0, 0.3)
    ps:emit(20); ps:update(0.5)
end

local frames = 0
function love.draw()
    g.setCanvas(canvas); g.clear(0, 0, 0, 0); g.draw(sheet, quads[3], 5, 5, 0.2, 2, 2); g.setCanvas()
    g.clear(0.1, 0.2, 0.3, 1)
    g.draw(sheet, 2, 2)
    g.draw(sheet, 70.4, 2.6, 0, 0.5)
    g.draw(sheet, 150, 40, 0.7, 1, -1, 32, 32)
    g.draw(sheet, quads[17], 190, 5, 0, 2, 1.5)
    g.draw(wide, -100, 80)
    g.draw(wide, 20, 105, 0.02, 0.7, 1)
    g.setColor(1, 0.5, 0.5, 0.6)
    g.draw(sheet, quads[6], 260, 10, 1, 2, 2, 8, 8)
    g.push(); g.translate(300, 40); g.scale(1.5, 0.8); g.rotate(0.4); g.shear(0.2, 0)
    g.draw(sheet, quads[2], 0, 0); g.draw(sheet, quads[9], 20, 0, 0, -1, 1); g.draw(batch, 0, 40, 0.1, 0.5)
    g.pop()
    g.setColor(1, 1, 1, 1)
    g.draw(canvas, 400, 5)
    g.draw(batch, 10, 140)
    g.setColor(0.5, 1, 0.5, 0.7); g.draw(batch, 220, 200, -0.2, 1.1, 0.9, 10, 10); g.setColor(1, 1, 1, 1)
    g.draw(whole, 400, 100)
    g.setScissor(300, 150, 60, 30); g.draw(sheet, 290, 140, 0, 2, 2); g.setScissor()
    g.draw(ps, 420, 220)
    frames = frames + 1
    if frames == 3 then g.captureScreenshot("sprites.png") elseif frames == 6 then love.event.quit() end
end
