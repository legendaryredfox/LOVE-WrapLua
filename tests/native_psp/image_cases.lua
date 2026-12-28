-- Array images, layers of a SpriteBatch, Image:replacePixels and the image formats, as cases that hold in LÖVE 11.5.
-- Returns function(it, image, pixels, drawn): image(w, h, r, g, b) makes an image, or what newImage takes when source is true as its sixth
-- argument; pixels: draw and look at the result (LÖVE and the engine); drawn(fn): how many sprites fn draws, or nil.
return function(it, image, pixels, drawn)
    local g = love.graphics
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got = { ... }
        for i = 1, #want do if want[i] ~= got[i] then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function source(across, down, r, gg, b) return image(across, down, r, gg, b, true) end
    local w, h = image(4, 4, 1, 1, 1):getDimensions()   -- a backend without ImageData has one size only
    local function rgb() return g.newArrayImage({ source(4, 4, 1, 0, 0), source(4, 4, 0, 1, 0), source(4, 4, 0, 0, 1) }) end

    it("an array image has layers of one size", function()
        local a = rgb()
        eq(a:type(), "Image"); eq(a:typeOf("Texture"), true); all({ w, h }, a:getDimensions())
        eq(a:getLayerCount(), 3); eq(a:getTextureType(), "array"); eq(a:getDepth(), 1); eq(a:getMipmapCount(), 1)
        eq(g.newArrayImage(source(4, 4, 1, 1, 1)):getLayerCount(), 1); eq(g.newArrayImage({ { source(4, 4, 1, 1, 1) }, { source(4, 4, 0, 0, 0) } }):getLayerCount(), 2)
        eq(image(4, 4, 1, 1, 1):getLayerCount(), 1); eq(image(4, 4, 1, 1, 1):getTextureType(), "2d")
        a:setFilter("nearest", "linear"); all({ "nearest", "linear" }, a:getFilter())
        refuses("ImageData expected, got nil", g.newArrayImage, {})
    end)
    it("drawLayer needs an array image and one of its layers", function()
        local a = rgb()
        refuses("Invalid layer: 4 (Texture has 3 layers)", g.drawLayer, a, 4, 0, 0); refuses("Invalid layer: 0 (Texture has 3 layers)", g.drawLayer, a, 0, 0, 0)
        refuses("drawLayer can only be used with Array Textures!", g.drawLayer, image(4, 4, 1, 1, 1), 1, 0, 0)
        if drawn then eq(drawn(function() g.drawLayer(a, 1, 0, 0); g.drawLayer(a, 3, g.newQuad(0, 0, 2, 2, 4, 4), 0, 0); g.draw(a, 0, 0) end), 3) end
    end)
    it("a SpriteBatch takes a layer for each sprite of an array image", function()
        local a, q = rgb(), g.newQuad(0, 0, 2, 2, 4, 4)
        local b, plain = g.newSpriteBatch(a), g.newSpriteBatch(image(4, 4, 1, 1, 1))
        all({ 1 }, b:add(0, 0)); all({ 2 }, b:addLayer(2, 4, 0)); all({ 3 }, b:addLayer(3, q, 8, 0)); all({ 4 }, b:add(q, 0, 4)); eq(b:getCount(), 4)
        b:setLayer(1, 2, 0, 0); b:setLayer(99, 1, 0, 0); eq(b:getCount(), 4)
        if drawn then eq(drawn(function() g.draw(b) end), 4) end
        refuses("Invalid layer: 9 (Texture has 3 layers)", b.addLayer, b, 9, 0, 0); eq(b:getCount(), 4)
        refuses("can only be called on a SpriteBatch that uses an Array Texture!", plain.addLayer, plain, 1, 0, 0)
        refuses("Texture must have the same texture type as the SpriteBatch's previous texture.", b.setTexture, b, image(4, 4, 1, 1, 1))
        eq(b:getTexture(), a); b:clear(); eq(b:addLayer(3, 0, 0), 1)
    end)
    it("drawInstanced draws a mesh", function()
        local mesh = g.newMesh({ { 0, 0 }, { 2, 0 }, { 2, 2 } })
        g.drawInstanced(mesh, 3, 1, 1); g.drawInstanced(mesh, 0)
        refuses("Mesh expected", g.drawInstanced, image(4, 4, 1, 1, 1), 1)
    end)
    if not pixels then return end

    local canvas = g.newCanvas(8, 4)
    local function look()
        local data, rows = canvas:newImageData(), {}
        for y = 0, 3 do
            local row = {}
            for x = 0, 7 do
                local r, gg, b, a = data:getPixel(x, y)
                row[#row + 1] = a == 0 and "." or r > 0.9 and "R" or gg > 0.9 and "G" or b > 0.9 and "B" or "?"
            end
            rows[#rows + 1] = table.concat(row)
        end
        return table.concat(rows, "|")
    end
    local function shows(want, fn) g.setCanvas(canvas); g.clear(0, 0, 0, 0); fn(); g.setCanvas(); local got = look(); if got ~= want then fail(2, "want %s, got %s", want, got) end end
    local function data(across, down, r, gg, b)
        local d = love.image.newImageData(across, down)
        d:mapPixel(function() return r, gg, b, 1 end)
        return d
    end
    it("layers show where they are drawn", function()
        local a = rgb(); a:setFilter("nearest", "nearest")
        local third, first = g.newQuad(0, 0, 2, 2, 3, 4, 4), g.newQuad(0, 0, 2, 2, 4, 4)
        shows("RRRRBB..|RRRRBB..|RRRR..RR|RRRR..RR", function() g.draw(a, 0, 0); g.draw(a, third, 4, 0); g.draw(a, first, 6, 2) end)
        shows("GGGGBB..|GGGGBB..|GGGG..GG|GGGG..GG", function() g.drawLayer(a, 2, 0, 0); g.drawLayer(a, 3, first, 4, 0); g.drawLayer(a, 2, third, 6, 2) end)
        local b = g.newSpriteBatch(a)
        b:add(0, 0); b:addLayer(2, 4, 0); b:addLayer(3, first, 0, 0); b:add(third, 6, 2)
        shows("BBRRGGGG|BBRRGGGG|RRRRGGBB|RRRRGGBB", function() g.draw(b) end)
        b:setLayer(1, 2, 0, 0); b:setLayer(2, 3, first, 4, 0); shows("BBGGBB..|BBGGBB..|GGGG..BB|GGGG..BB", function() g.draw(b) end)
        b:set(4, 0, 0); shows("RRRRBB..|RRRRBB..|RRRR....|RRRR....", function() g.draw(b) end)
        first:setLayer(2); shows("GG......|GG......|........|........", function() g.draw(a, first, 0, 0) end)
    end)
    it("replacePixels changes an image, what was drawn before stays", function()
        local red, blue = data(4, 4, 1, 0, 0), data(4, 4, 0, 0, 1)
        local i = g.newImage(red); i:setFilter("nearest", "nearest")
        shows("RRRRBBBB|RRRRBBBB|RRRRBBBB|RRRRBBBB", function() g.draw(i, 0, 0); i:replacePixels(blue); g.draw(i, 4, 0) end)
        shows("BBBB....|BGGB....|BGGB....|BBBB....", function() i:replacePixels(data(2, 2, 0, 1, 0), 1, 1, 1, 1); g.draw(i, 0, 0) end)
        all({ 1, 0, 0, 1 }, red:getPixel(1, 1)); all({ "nearest", "nearest" }, i:getFilter())
        refuses("Invalid rectangle dimensions (x=0, y=0, w=9, h=9) for 4x4 Image.", i.replacePixels, i, data(9, 9, 1, 1, 1))
        local a = rgb(); a:setFilter("nearest", "nearest"); a:replacePixels(blue, 2)
        shows("BBBBRRRR|BBBBRRRR|BBBBRRRR|BBBBRRRR", function() g.drawLayer(a, 2, 0, 0); g.drawLayer(a, 1, 4, 0) end)
        refuses("Invalid image slice index 9.", a.replacePixels, a, blue, 9)
    end)
    it("replacePixels reaches every part of a large image", function()
        local large = g.newImage(data(600, 20, 1, 0, 0)); large:setFilter("nearest", "nearest")
        large:replacePixels(data(4, 2, 0, 0, 1), 1, 1, 510, 1)
        shows("RRRRRRRR|RRBBBBRR|RRBBBBRR|RRRRRRRR", function() g.draw(large, -508, 0) end)
    end)
    it("JPEG, BMP and TGA files are images", function()
        local function decoded(name, text) return love.image.newImageData(love.filesystem.newFileData(love.data.decode("string", "base64", text), name)) end
        local jpg = decoded("a.jpg", "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/" ..
        "2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAIABADAREAAhEBAxEB/8QA" ..
        "FQABAQAAAAAAAAAAAAAAAAAABwj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAACQf/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oA" ..
        "DAMBAAIRAxEAPwCdEMKmAjjB0f/Z")
        all({ 16, 8 }, jpg:getDimensions())
        local r, _, b = jpg:getPixel(2, 2); eq(r > 0.9 and b < 0.1, true); r, _, b = jpg:getPixel(13, 5); eq(r < 0.1 and b > 0.9, true)
        all({ 1, 0, 0, 1 }, decoded("a.bmp", "Qk0+AAAAAAAAADYAAAAoAAAAAgAAAAEAAAABABgAAAAAAAgAAADEDgAAxA4AAAAAAAAAAAAAAAD/AAD/AAA="):getPixel(1, 0))
        all({ 1, 0, 0, 1 }, decoded("a.tga", "AAACAAAAAAAAAAAAAgABABgAAAD/AAD/AAAAAAAAAABUUlVFVklTSU9OLVhGSUxFLgA="):getPixel(1, 0))
    end)
end
