-- Compressed images (DDS files with DXT1, DXT3 and DXT5) and mipmaps, as cases that hold in LÖVE 11.5.
-- Returns function(it, pixels); pixels: draw and look at the result (LÖVE and the engine).
return function(it, pixels)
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
    local function data(w, h, r, gg, b, a)
        local d = love.image.newImageData(w, h)
        d:mapPixel(type(r) == "function" and r or function() return r, gg, b, a or 1 end)
        return d
    end

    -- ── writing DDS files ────────────────────────────────────────
    local function le(n, bytes)
        local out = {}
        for i = 1, bytes do out[i] = string.char(n % 256); n = math.floor(n / 256) end
        return table.concat(out)
    end
    local function dds(four, w, h, mips, blocks, dx10)
        return "DDS " .. le(124, 4) .. le(0x81007, 4) .. le(h, 4) .. le(w, 4) .. le(#blocks, 4) .. le(0, 4) .. le(mips, 4) .. ("\0"):rep(44)
            .. le(32, 4) .. le(4, 4) .. four .. ("\0"):rep(20) .. le(0x1000, 4) .. ("\0"):rep(16)
            .. (dx10 and le(dx10, 4) .. le(3, 4) .. le(0, 4) .. le(1, 4) .. le(0, 4) or "") .. blocks
    end
    local RED, GREEN, BLUE = 0xF800, 0x07E0, 0x001F
    -- a DXT1 block: two colours, and for each of the four rows a byte with 2 bits per pixel, the leftmost lowest
    local function block(c0, c1, a, b, c, d) return le(c0, 2) .. le(c1, 2) .. string.char(a or 0, b or a or 0, c or a or 0, d or a or 0) end
    local function file(bytes, name) return love.filesystem.newFileData(bytes, name or "a.dds") end
    local function levels(four, before)
        return dds(four, 8, 8, 4, before .. block(RED, 0) .. before .. block(RED, 0) .. before .. block(RED, 0) .. before .. block(RED, 0)
            .. before .. block(GREEN, 0) .. before .. block(BLUE, 0) .. before .. block(0xFFFF, 0))
    end
    local solid = ("\255"):rep(8)   -- the alpha of a DXT3 block; in a DXT5 one two alphas of 255

    it("newCompressedData reads a DDS file with its mipmaps", function()
        local d = love.image.newCompressedData(file(levels("DXT1", "")))
        eq(d:type(), "CompressedImageData"); eq(d:typeOf("Data"), true); eq(d:getFormat(), "DXT1"); eq(d:getMipmapCount(), 4); eq(d:getSize(), 56)
        all({ 8, 8 }, d:getDimensions()); all({ 4, 4 }, d:getDimensions(2)); eq(d:getWidth(4), 1); eq(d:getHeight(3), 2)
        eq(d:getString(), levels("DXT1", ""):sub(129)); eq(d:clone():getString(), d:getString())
        refuses("Mipmap level 5 does not exist", d.getWidth, d, 5)
        eq(love.image.newCompressedData(file(levels("DXT3", solid))):getFormat(), "DXT3"); eq(love.image.newCompressedData(file(levels("DXT5", solid))):getSize(), 112)
        eq(love.image.newCompressedData(file(dds("DX10", 4, 4, 1, block(RED, 0), 71))):getFormat(), "DXT1")
        eq(love.image.newCompressedData(file(dds("ATI1", 4, 4, 1, block(RED, 0)))):getFormat(), "BC4")
        refuses("Could not parse compressed data: Unknown format.", love.image.newCompressedData, file("text"))
    end)
    it("isCompressed looks at what is in the file", function()
        eq(love.image.isCompressed(file(levels("DXT1", ""), "a.png")), true); eq(love.image.isCompressed(file("text")), false)
        eq(love.image.isCompressed(data(2, 2, 1, 1, 1):encode("png")), false)
    end)
    it("a compressed image", function()
        local d = love.image.newCompressedData(file(levels("DXT5", solid)))
        local i = g.newImage(d)
        eq(i:isCompressed(), true); eq(i:getFormat(), "DXT5"); all({ 8, 8 }, i:getDimensions()); eq(i:getMipmapCount(), 1); eq(i:type(), "Image")
        eq(g.newImage(d, { mipmaps = true }):getMipmapCount(), 4); eq(g.newImage(file(levels("DXT1", ""))):getFormat(), "DXT1")
        eq(g.newImage(file(dds("DXT1", 8, 4, 1, block(RED, 0) .. block(RED, 0))), { mipmaps = true }):getMipmapCount(), 1)
        refuses("Image does not have all required mipmap levels (expected 4, got 2)", g.newImage, file(dds("DXT1", 8, 4, 2, block(RED, 0):rep(3))), { mipmaps = true })
        refuses("Pixel formats must match.", i.replacePixels, i, data(8, 8, 1, 1, 1))
        local plain = g.newImage(data(4, 4, 1, 1, 1))
        eq(plain:isCompressed(), false); eq(plain:getFormat(), "rgba8")
        local formats = g.getImageFormats(); all({ true, true, true, true }, formats.DXT1, formats.DXT3, formats.DXT5, formats.rgba8)
    end)
    it("a compressed file by its name", function()
        love.filesystem.write("red.dds", levels("DXT1", ""))
        eq(love.image.isCompressed("red.dds"), true); eq(love.image.newCompressedData("red.dds"):getMipmapCount(), 4); all({ 8, 8 }, g.newImage("red.dds"):getDimensions())
        love.filesystem.remove("red.dds")
    end)
    it("an image has mipmaps when it is asked to", function()
        local d = data(20, 6, 1, 1, 1)
        local i, plain = g.newImage(d, { mipmaps = true }), g.newImage(d)
        eq(plain:getMipmapCount(), 1); eq(i:getMipmapCount(), 5); all({ 20, 6 }, i:getDimensions()); all({ 5, 1 }, i:getDimensions(3)); eq(i:getWidth(5), 1); eq(i:getPixelHeight(2), 3)
        refuses("Invalid mipmap index: 6", i.getWidth, i, 6); refuses("Invalid mipmap index: 2", plain.getHeight, plain, 2)
        all({ "linear", 0 }, i:getMipmapFilter()); eq(plain:getMipmapFilter(), "none")
        i:setMipmapFilter("nearest", 1); all({ "nearest", 1 }, i:getMipmapFilter()); i:setFilter("nearest"); eq(i:getMipmapFilter(), "nearest")
        i:setMipmapFilter(); all({ "none", 0 }, i:getMipmapFilter())
        refuses("Non-mipmapped texture cannot have mipmap filtering.", plain.setMipmapFilter, plain, "linear"); plain:setMipmapFilter()
        refuses("Invalid filter mode", i.setMipmapFilter, i, "best")
        refuses("Invalid image mipmap index 2.", i.replacePixels, i, d, 1, 2); refuses("Invalid image mipmap index 2.", plain.replacePixels, plain, d, 1, 2)
        g.setDefaultMipmapFilter("nearest", 1); i = g.newImage(d, { mipmaps = true }); g.setDefaultMipmapFilter("linear"); all({ "nearest", 1 }, i:getMipmapFilter())
    end)
    it("mipmaps of its own", function()
        local i = g.newImage({ data(4, 2, 1, 0, 0), data(2, 1, 0, 1, 0), data(1, 1, 0, 0, 1) })
        eq(i:getMipmapCount(), 3); all({ 4, 2 }, i:getDimensions()); eq(g.newImage({ data(4, 2, 1, 0, 0) }):getMipmapCount(), 1)
        i:replacePixels(data(2, 1, 1, 1, 1), 1, 2)
        refuses("Invalid rectangle dimensions (x=0, y=0, w=4, h=2) for 2x1 Image.", i.replacePixels, i, data(4, 2, 1, 1, 1), 1, 2)
        refuses("Image does not have all required mipmap levels (expected 3, got 2)", g.newImage, { data(4, 2, 1, 0, 0), data(2, 1, 0, 1, 0) })
        refuses("Width of image data (slice 1, mipmap level 2) is incorrect (expected 2, got 3)", g.newImage, { data(4, 2, 1, 0, 0), data(3, 1, 0, 1, 0), data(1, 1, 0, 1, 0) })
        refuses("Height of image data (slice 1, mipmap level 2) is incorrect (expected 1, got 2)", g.newImage, { data(4, 2, 1, 0, 0), data(2, 2, 0, 1, 0), data(1, 1, 0, 1, 0) })
        refuses("ImageData expected, got nil", g.newImage, {})
    end)
    it("an image can be released once", function()
        local i = g.newImage(data(4, 4, 1, 1, 1)); all({ true, false }, i:release(), i:release())
    end)
    if not pixels then return end

    local canvas = g.newCanvas(8, 4)
    local function drawn(fn)
        g.setCanvas(canvas); g.clear(0, 0, 0, 1); fn(); g.setCanvas()
        return canvas:newImageData()
    end
    local NAMES = { ["000"] = ".", ["100"] = "R", ["010"] = "G", ["001"] = "B", ["111"] = "W", ["110"] = "Y", ["011"] = "C", ["101"] = "M" }
    local function shows(want, fn)
        local d, rows = drawn(fn), {}
        for y = 0, 3 do
            local row = {}
            for x = 0, 7 do
                local key = ""
                for i = 1, 3 do local v = select(i, d:getPixel(x, y)); key = key .. (v > 0.97 and 1 or v < 0.03 and 0 or "?") end
                row[#row + 1] = NAMES[key] or "?"
            end
            rows[#rows + 1] = table.concat(row)
        end
        local got = table.concat(rows, "|")
        if got ~= want then fail(2, "want %s, got %s", want, got) end
    end
    -- the GE leaves the low bits of a DXT colour or alpha empty: 248 is its white, 240 its full DXT3 alpha
    local function near(want, got) if math.abs(want - got) > 0.09 then fail(2, "want %.3f, got %.3f", want, got) end end
    local function image(from, settings) local i = g.newImage(from, settings); i:setFilter("nearest", "nearest"); return i end

    it("the pixels of a DXT1 image", function()
        -- 1 is the second colour; a row of 0x44 has it in pixels 2 and 4, one of 0xF0 has colour 3 in the last two
        local i = image(file(dds("DXT1", 8, 4, 1, block(RED, BLUE, 0, 0x44, 0x55, 0x01) .. block(GREEN, 0, 0, 0, 0x55, 0x50))))
        shows("RRRRGGGG|RBRBGGGG|BBBB....|BRRRGG..", function() g.draw(i) end)
        shows("RRGG....|RBGG....|RR......|........", function() g.draw(i, g.newQuad(2, 0, 4, 4, 8, 4), 0, 0); g.setColor(0, 0, 0); g.rectangle("fill", 0, 3, 8, 1)
            g.rectangle("fill", 0, 2, 2, 1); g.setColor(1, 1, 1); g.draw(i, g.newQuad(0, 0, 2, 1, 8, 4), 0, 2) end)
        -- between them: two thirds and one third, or the half and nothing when the first is not the greater
        local d = drawn(function() g.draw(image(file(dds("DXT1", 4, 4, 1, block(0xF800, 0, 0xAA, 0xFF))))) end)
        near(0.667, (d:getPixel(0, 0))); near(0.333, (d:getPixel(0, 1)))
        d = drawn(function() g.clear(0, 0, 1, 1); g.draw(image(file(dds("DXT1", 4, 4, 1, block(0, 0xF800, 0xAA, 0xFF))))) end)
        near(0.5, (d:getPixel(0, 0))); near(0, (select(3, d:getPixel(0, 0)))); near(1, (select(3, d:getPixel(0, 1))))
    end)
    it("the alpha of DXT3 and DXT5 images", function()
        -- DXT3 has 4 bits for each pixel, the leftmost lowest
        local three = drawn(function() g.draw(image(file(dds("DXT3", 4, 4, 1, le(0xF840, 2) .. le(0xFFFF, 2) .. le(0, 2) .. le(0x000F, 2) .. block(0xFFFF, 0))))) end)
        near(0, (three:getPixel(0, 0))); near(4 / 15, (three:getPixel(1, 0))); near(8 / 15, (three:getPixel(2, 0))); near(1, (three:getPixel(3, 0)))
        near(1, (three:getPixel(0, 1))); near(0, (three:getPixel(2, 2))); near(1, (three:getPixel(0, 3))); near(0, (three:getPixel(1, 3)))
        -- DXT5 two alphas and 3 bits for each pixel: 0 and 1 are those, 2 to 7 lie between them
        local function five(a0, a1) return drawn(function() g.draw(image(file(dds("DXT5", 4, 4, 1, string.char(a0, a1, 0x88, 0xC6, 0xFA, 0, 0, 0x20) .. block(0xFFFF, 0))))) end) end
        local d = five(255, 0)   -- the first two rows are 0 1 2 3, 4 5 6 7, the last pixel is 1
        for n, want in ipairs({ 1, 0, 6 / 7, 5 / 7, 4 / 7, 3 / 7, 2 / 7, 1 / 7 }) do near(want, (d:getPixel((n - 1) % 4, math.floor((n - 1) / 4)))) end
        near(1, (d:getPixel(3, 2))); near(0, (d:getPixel(3, 3)))
        d = five(0, 255)
        for n, want in ipairs({ 0, 1, 0.2, 0.4, 0.6, 0.8, 0, 1 }) do near(want, (d:getPixel((n - 1) % 4, math.floor((n - 1) / 4)))) end
    end)
    it("large compressed images, and sizes that are no power of 2", function()
        local wide = image(file(dds("DXT1", 600, 4, 1, block(RED, 0):rep(127) .. block(RED, GREEN, 0x50) .. block(BLUE, 0):rep(21) .. block(BLUE, GREEN, 0x50))))
        shows("RRGGBBBB|RRGGBBBB|RRGGBBBB|RRGGBBBB", function() g.draw(wide, -508, 0) end); shows("BBBBBBGG|BBBBBBGG|BBBBBBGG|BBBBBBGG", function() g.draw(wide, -592, 0) end)
        -- 3 x 3 of a block whose other pixels are green: smoothing must not bring them in
        local small = g.newImage(file(dds("DXT1", 3, 3, 1, block(RED, GREEN, 0x40, 0x40, 0x40, 0x55))))
        shows("RRRRRRRR|RRRRRRRR|RRRRRRRR|RRRRRRRR", function() g.draw(small, -1, -2, 0, 3) end)
        local five = g.newImage(file(dds("DXT1", 5, 5, 1, block(RED, 0) .. block(RED, GREEN, 0x54) .. block(RED, GREEN, 0, 0x55, 0x55, 0x55) .. block(RED, GREEN, 0x54, 0x55, 0x55, 0x55))))
        shows("RRRRRRRR|RRRRRRRR|RRRRRRRR|RRRRRRRR", function() g.draw(five, -7, -11, 0, 3) end)
        wide:setWrap("repeat"); shows("GGRRRRRR|GGRRRRRR|GGRRRRRR|GGRRRRRR", function() g.draw(wide, g.newQuad(598, 0, 8, 4, 600, 4), 0, 0) end)
    end)
    it("a smaller image is drawn from its mipmaps", function()
        for _, i in ipairs({ g.newImage({ data(8, 8, 1, 0, 0), data(4, 4, 0, 1, 0), data(2, 2, 0, 0, 1), data(1, 1, 1, 1, 1) }), g.newImage(file(levels("DXT1", "")), { mipmaps = true }) }) do
            shows("RRRRRRRR|RRRRRRRR|RRRRRRRR|RRRRRRRR", function() g.draw(i) end); shows("RRRRRRRR|RRRRRRRR|RRRRRRRR|RRRRRRRR", function() g.draw(i, 0, 0, 0, 2) end)
            shows("GGGGBB.W|GGGGBB..|GGGG....|GGGG....", function() g.draw(i, 0, 0, 0, 0.5); g.draw(i, 4, 0, 0, 0.25); g.draw(i, 7, 0, 0, 0.125) end)
            shows("GGGGBB..|GGGGBB..|GGGG....|GGGG....", function() g.push(); g.scale(0.5); g.draw(i, 8, 8, math.pi, 1); g.scale(0.5); g.draw(i, 16, 0); g.pop() end)
            shows("GGGG....|GGGG....|........|........", function() g.draw(i, 0, 0, 0, 0.5, 0.25); g.setColor(0, 0, 0); g.rectangle("fill", 4, 0, 4, 4); g.setColor(1, 1, 1)
                i:setMipmapFilter("nearest", 0.6); g.setScissor(0, 0, 4, 2); g.draw(i, 0, 0, 0, 0.5, 0.25); g.setScissor(); i:setMipmapFilter("linear") end)
            local b = g.newSpriteBatch(i); b:add(0, 0, 0, 0.5); b:add(g.newQuad(0, 0, 4, 8, 8, 8), 4, 0); shows("GGGGRRRR|GGGGRRRR|GGGGRRRR|GGGGRRRR", function() g.draw(b) end)
            i:setMipmapFilter("nearest", 1); shows("RRRRG...|RRRRG...|RRRR....|RRRR....", function() g.draw(i, 0, 0, 0, 0.5); g.draw(i, g.newQuad(0, 0, 4, 8, 8, 8), 4, 0, 0, 0.25) end)
            i:setMipmapFilter(); shows("RRRRRR.R|RRRRRR..|RRRR....|RRRR....", function() g.draw(i, 0, 0, 0, 0.5); g.draw(i, 4, 0, 0, 0.25); g.draw(i, 7, 0, 0, 0.125) end)
        end
    end)
    it("the mipmaps of an array image", function()
        local a = g.newArrayImage({ { data(4, 4, 1, 0, 0), data(2, 2, 0, 1, 0), data(1, 1, 1, 1, 1) }, { data(4, 4, 0, 0, 1), data(2, 2, 1, 0, 0), data(1, 1, 1, 1, 1) } })
        eq(a:getMipmapCount(), 3); all({ 2, 2 }, a:getDimensions(2)); eq(g.newArrayImage({ data(4, 4, 1, 0, 0) }, { mipmaps = true }):getMipmapCount(), 3)
        shows("GGRR....|GGRR....|........|........", function() g.drawLayer(a, 1, 0, 0, 0, 0.5); g.drawLayer(a, 2, 2, 0, 0, 0.5) end)
        local c = g.newArrayImage({ file(levels("DXT1", "")) }); eq(c:isCompressed(), true); eq(c:getFormat(), "DXT1")
    end)
    it("mipmaps made from the image", function()
        local stripes = data(8, 8, function(x) if x % 2 == 0 then return 1, 0, 0, 1 end return 0, 0, 1, 1 end)
        local i = g.newImage(stripes, { mipmaps = true })
        local d = drawn(function() g.draw(i, 0, 0, 0, 0.5) end)
        for x = 0, 3 do local r, _, b = d:getPixel(x, 2); near(0.5, r); near(0.5, b) end
        i:replacePixels(data(8, 8, 0, 1, 0)); shows("GGGG....|GGGG....|GGGG....|GGGG....", function() g.draw(i, 0, 0, 0, 0.5) end)
        i:replacePixels(data(4, 8, 0, 0, 1), 1, 1, 4, 0); shows("GGBB....|GGBB....|GGBB....|GGBB....", function() g.draw(i, 0, 0, 0, 0.5) end)
        -- the level above has 5 pixels, this one 2: each takes its half of them
        i = g.newImage(data(5, 4, function(x) return x / 4, 0, 0, 1 end), { mipmaps = true }); i:setMipmapFilter("nearest")
        d = drawn(function() g.draw(i, 0, 0, 0, 0.4, 0.5) end)
        near(0.1875, (d:getPixel(0, 0))); near(0.8125, (d:getPixel(1, 0)))
        -- a large image whose levels have several textures
        local large = g.newImage(data(1200, 8, function(x) if x < 1100 then return 1, 0, 0, 1 end return 0, 1, 0, 1 end), { mipmaps = true })
        shows("RRRRGGGG|RRRRGGGG|RRRRGGGG|RRRRGGGG", function() g.draw(large, -546, 0, 0, 0.5) end)
    end)
    it("mipmaps follow the filter of the image", function()
        local i = g.newImage({ data(4, 4, 1, 0, 0), data(2, 2, function(x) return x, 0, 1 - x, 1 end), data(1, 1, 1, 1, 1) })
        i:setMipmapFilter("nearest"); i:setFilter("nearest", "nearest")
        shows("BR......|BR......|........|........", function() g.draw(i, 0, 0, 0, 0.5) end)
        local d = drawn(function() i:setFilter("linear", "nearest"); g.draw(i, 0.5, 0, 0, 0.5) end); near(0.5, (d:getPixel(1, 0)))
    end)
end
