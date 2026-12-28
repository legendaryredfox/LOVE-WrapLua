-- ImageData on the native PSP backend: a generated gradient, a copy edited after upload, a PNG written and read back, paste, and
-- noise. It saves imagedata.png and quits: the pictures of two engine versions must be equal. PPSSPP needs its software renderer.
local grad, edited, data, saved, pasted, clouds

function love.load()
    love.graphics.setBackgroundColor(0.1, 0.1, 0.15)
    data = love.image.newImageData(64, 64)
    for y = 0, 63 do
        for x = 0, 63 do data:setPixel(x, y, x / 63, y / 63, 0.5, 1) end
    end
    grad = love.graphics.newImage(data)
    data:mapPixel(function(x, y, r, g, b, a) return g, r, b, a end)
    edited = love.graphics.newImage(data)
    data:encode("png", "roundtrip.png")
    saved = love.graphics.newImage("roundtrip.png")
    local canvas = love.image.newImageData(96, 48)
    canvas:paste(data, 0, 0, 0, 0, 48, 48)
    canvas:paste(data, 48, 0, 16, 16, 48, 48)
    pasted = love.graphics.newImage(canvas:clone())
    local cloud = love.image.newImageData(64, 64)
    cloud:mapPixel(function(x, y)
        local n = love.math.noise
        return n(x / 9), n(x / 9 - 5, y / 9), x < 32 and n(x / 9, y / 9, 0.4) or n(x / 9, y / 9, 0.4, 2.7), 1
    end)
    clouds = love.graphics.newImage(cloud)
end

local frames = 0

function love.draw()
    love.graphics.draw(grad, 40, 60)
    love.graphics.draw(edited, 140, 60)
    love.graphics.draw(grad, 260, 60, 0, 2, 2)
    love.graphics.draw(saved, 40, 160)
    love.graphics.draw(pasted, 140, 160)
    love.graphics.draw(clouds, 260, 200)
    frames = frames + 1
    if frames == 3 then love.graphics.captureScreenshot("imagedata.png") elseif frames == 6 then love.event.quit() end
end
