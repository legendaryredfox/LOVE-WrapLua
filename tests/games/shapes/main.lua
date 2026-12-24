-- One still scene with every shape, wrapped and turned text and a ParticleSystem with curves, all of it also under a transform. It
-- saves shapes.png and quits: the pictures of two engine versions must be equal, or differ by a pixel on some edges.
-- PPSSPP needs its software renderer for the screenshot.
local g = love.graphics
local ps, small, big

local function shapes()
    g.setLineWidth(1)
    g.rectangle("fill", 0, 0, 30, 20); g.rectangle("line", 35, 0, 30, 20)
    g.setLineWidth(3)
    g.rectangle("fill", 70, 0, 30, 20, 6, 6); g.rectangle("line", 105, 0, 30, 20, 8); g.rectangle("line", 140, 0, 30, 20, 40, 4)
    g.circle("fill", 15, 40, 12); g.circle("line", 50, 40, 12); g.circle("fill", 85, 40, 12, 5); g.circle("line", 120, 40, 12, 90)
    g.ellipse("fill", 155, 40, 15, 8); g.ellipse("line", 15, 70, 15, 8, 12)
    g.arc("fill", 50, 70, 12, 0.3, 5); g.arc("line", 85, 70, 12, 0.3, 5); g.arc("line", "open", 120, 70, 12, 1, 4, 6)
    g.arc("line", "closed", 155, 70, 12, 5, 1)
    g.polygon("fill", 0, 90, 20, 85, 30, 100, 10, 105); g.polygon("line", { 40, 90, 60, 85, 70, 100, 50, 105 })
    g.line(80, 90, 100, 105); g.line({ 105, 90, 115, 105, 125, 90, 125, 90, 135, 105 }); g.line(140, 90, 150, 105, 160, 90, 170, 105)
    g.setLineWidth(1)
end

function love.load()
    small, big = g.newFont(12), g.newFont(21)
    math.randomseed(5)
    local data = love.image.newImageData(8, 8)
    data:mapPixel(function(x, y) return x / 7, y / 7, 1, 1 end)
    ps = g.newParticleSystem(g.newImage(data), 60)
    ps:setParticleLifetime(1, 3); ps:setPosition(20, 10); ps:setSpeed(10, 60); ps:setSpread(6.28); ps:setSizes(1, 3, 0.5); ps:setSizeVariation(0.5)
    ps:setColors(1, 1, 1, 1, 1, 0.5, 0, 1, 1, 0, 0, 0.2); ps:setRotation(0, 3); ps:setSpin(-3, 3)
    ps:emit(40); ps:update(0.5); ps:setEmissionRate(20); ps:start(); ps:update(0.7)
end

local frames = 0
local LONG = "The quick  brown fox\tjumps over the lazy dog. AVATAR To We\n\n  Second paragraph, supercalifragilistic word. \195\129gua, a\195\167\195\163o"
function love.draw()
    g.clear(0.1, 0.2, 0.3, 1)
    g.setColor(1, 0.9, 0.5, 1); g.push(); g.translate(5, 5); shapes(); g.pop()
    g.setColor(0.5, 1, 0.5, 0.6); g.push(); g.translate(215, 8); g.rotate(0.2); g.scale(0.8, 1.1); g.shear(0.1, 0); shapes(); g.pop()
    g.setColor(1, 1, 1, 1); g.setFont(small)
    g.printf(LONG, 5, 125, 130); g.printf(LONG, 140, 125, 130, "center"); g.printf(LONG, 275, 125, 100, "right")
    g.setFont(big); g.print("AVATAR To, We.\nline two", 5, 222); g.printf("Turned text goes on", 390, 120, 90, "center", 0.3, 0.8, 0.8)
    g.setFont(small); g.print("Turned", 200, 240, -0.3, 1.5, 1.5, 5, 5)
    g.draw(ps, 400, 40, 0.3, 1.2, 1); g.setColor(1, 1, 1, 0.5); g.draw(ps, 400, 220)
    frames = frames + 1
    if frames == 3 then g.captureScreenshot("shapes.png") elseif frames == 6 then love.event.quit() end
end
