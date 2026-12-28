-- Canvases: how many there can be, how large, and stencils in them, as cases that hold in LÖVE 11.5 and on the native engine.
-- Returns function(it), where it(name, fn) runs a case.
return function(it)
    local g = love.graphics
    local function eq(got, want, what) if got ~= want then error(("%s: want %s, got %s"):format(what or "value", tostring(want), tostring(got)), 2) end end
    local function letter(r, gg, b, a)
        if a < 0.02 then return " " end
        local function level(v) return v < 0.02 and "0" or v > 0.98 and "1" or "?" end
        return ({ ["000"] = ".", ["111"] = "W", ["100"] = "R", ["010"] = "G", ["001"] = "B" })[level(r) .. level(gg) .. level(b)] or "?"
    end
    local function letters(canvas, x, y, w, h)
        local data, rows = canvas:newImageData(nil, nil, x or 0, y or 0, w or canvas:getWidth(), h or canvas:getHeight()), {}
        for j = 0, data:getHeight() - 1 do
            local row = {}
            for i = 0, data:getWidth() - 1 do row[i + 1] = letter(data:getPixel(i, j)) end
            rows[j + 1] = table.concat(row)
        end
        return table.concat(rows, "|")
    end
    local function rect(color, ...) g.setColor(color); g.rectangle("fill", ...); g.setColor(1, 1, 1) end
    local red, green, blue, white = { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }, { 1, 1, 1 }
    local function clean(fn) return function() g.push("all"); g.reset(); local ok, err = pcall(fn); g.pop(); if not ok then error(err, 0) end end end
    local function case(name, fn) it(name, clean(fn)) end

    case("six canvases of the size of the screen keep what was drawn on each", function()
        local list = {}
        for i = 1, 6 do
            list[i] = g.newCanvas(480, 272); g.setCanvas(list[i]); g.clear(0, 0, 0, 1); rect(red, i, 0, 1, 1); rect(blue, 479, 271, 1, 1)
        end
        for i = 6, 1, -1 do g.setCanvas(list[i]); rect(green, 0, 0, 1, 1); rect(white, 470 + i, 271, 1, 1) end   -- on top of what they had
        g.setCanvas()
        for i, canvas in ipairs(list) do
            eq(letters(canvas, 0, 0, 8, 2), "G" .. ("."):rep(i - 1) .. "R" .. ("."):rep(7 - i) .. "|........", "canvas " .. i)
            eq(letters(canvas, 470, 270, 10, 2), "..........|" .. ("."):rep(i) .. "W" .. ("."):rep(8 - i) .. "B", "the end of canvas " .. i)
        end
        for _, canvas in ipairs(list) do canvas:release() end
    end)
    case("canvases can be drawn on each other in any order", function()
        local list = {}
        for i = 1, 4 do list[i] = g.newCanvas(480, 272) end
        for round = 1, 3 do
            for i = 1, 4 do
                g.setCanvas(list[i]); g.clear(0, 0, 0, 1); rect(({ red, green, blue, white })[i], 0, 0, round, 1)
                if i > 1 then g.draw(list[i - 1], 0, 1) end
            end
        end
        g.setCanvas()
        eq(letters(list[4], 0, 0, 4, 5), "WWW.|BBB.|GGG.|RRR.|....")
        for i = 1, 4 do list[i]:release() end
    end)
    case("a canvas that nothing is drawn on keeps its pixels, and a clear with a scissor the rest of them", function()
        local a, b, c = g.newCanvas(480, 272), g.newCanvas(480, 272), g.newCanvas(480, 272)
        for _, canvas in ipairs({ a, b, c }) do g.setCanvas(canvas); g.clear(1, 0, 0, 1) end
        g.setCanvas(a); g.setCanvas(b); g.setScissor(1, 0, 1, 1); g.clear(0, 1, 0, 1); g.setScissor(); g.setCanvas(c); g.setCanvas()
        eq(letters(a, 0, 0, 3, 2), "RRR|RRR"); eq(letters(b, 0, 0, 3, 2), "RGR|RRR"); eq(letters(c, 0, 0, 3, 2), "RRR|RRR")
        a:release(); b:release(); c:release()
    end)
    case("a hundred small canvases", function()
        local list = {}
        for i = 1, 100 do list[i] = g.newCanvas(60, 40); g.setCanvas(list[i]); g.clear(0, 0, 0, 1); rect(green, i % 7, i % 5, 1, 1) end
        g.setCanvas()
        for i = 1, 100 do
            local rows = {}
            for y = 0, 4 do rows[y + 1] = y == i % 5 and ("."):rep(i % 7) .. "G" .. ("."):rep(6 - i % 7) or "......." end
            eq(letters(list[i], 0, 0, 7, 5), table.concat(rows, "|"), "canvas " .. i); list[i]:release()
        end
    end)
    case("a canvas wider than 512 pixels", function()
        local canvas, small = g.newCanvas(640, 360), g.newCanvas(8, 2)
        canvas:setFilter("nearest", "nearest")
        g.setCanvas(canvas); g.clear(0, 0, 0, 1); rect(red, 510, 0, 4, 1); rect(green, 639, 359, 1, 1); rect(blue, 0, 300, 640, 1)
        g.setCanvas(small); g.clear(); g.draw(canvas, -508, 0); g.setCanvas()
        eq(letters(canvas, 508, 0, 8, 2), "..RRRR..|........"); eq(letters(canvas, 636, 358, 4, 2), "....|...G"); eq(letters(canvas, 636, 299, 4, 3), "....|BBBB|....")
        eq(letters(small), "..RRRR..|........")
        g.setCanvas(small); g.clear(); g.draw(canvas, g.newQuad(632, 358, 8, 2, 640, 360)); g.setCanvas()
        eq(letters(small), "........|.......G")
        canvas:release(); small:release()
    end)
    case("a smoothed canvas has no blank edge", function()
        for _, size in ipairs({ { 3, 3 }, { 64, 3 }, { 100, 60 }, { 192, 5 } }) do
            local w, h = size[1], size[2]
            local canvas, large = g.newCanvas(w, h), g.newCanvas(16, 16)
            g.setCanvas(canvas); g.clear(1, 0, 0, 1); g.setCanvas(large); g.clear(0, 0, 1, 1)
            g.draw(canvas, 12, 12, 0, 4, 4, w, h); g.setCanvas()
            eq(letters(large, 8, 8, 6, 6), "RRRRBB|RRRRBB|RRRRBB|RRRRBB|BBBBBB|BBBBBB", w .. "x" .. h)
            canvas:release(); large:release()
        end
    end)

    -- a row of 10 pixels in a canvas with a stencil: what is let through is red
    local function masked(mask, compare, value)
        local canvas = g.newCanvas(10, 1)
        g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 0)
        mask(function(x, w) g.rectangle("fill", x, 0, w, 1) end)
        g.setStencilTest(compare, value); rect(red, 0, 0, 10, 1); g.setStencilTest(); g.setCanvas()
        local text = letters(canvas); canvas:release()
        return text
    end
    case("a stencil in a canvas", function()
        local function middle(bar) g.stencil(function() bar(3, 4) end) end
        eq(masked(middle, "greater", 0), "   RRRR   "); eq(masked(middle, "equal", 0), "RRR    RRR"); eq(masked(middle, "less", 1), "RRR    RRR")
        eq(masked(middle, "gequal", 1), "   RRRR   "); eq(masked(middle, "notequal", 1), "RRR    RRR"); eq(masked(middle, "never", 0), "          ")
        eq(masked(middle, "lequal", 1), "RRRRRRRRRR"); eq(masked(middle, "greater", 1), "          ")
        eq(masked(function(bar) middle(bar); g.stencil(function() bar(5, 4) end, "replace", 7, true) end, "equal", 7), "     RRRR ")
        eq(masked(function(bar) middle(bar); g.stencil(function() bar(5, 4) end, "replace", 7, true) end, "equal", 1), "   RR     ")
        eq(masked(function(bar) middle(bar); g.stencil(function() bar(5, 4) end, "replace", 2) end, "greater", 0), "     RRRR ")
        eq(masked(function(bar) middle(bar); g.stencil(function() bar(5, 4) end, "replace", 2, 5) end, "equal", 5), "RRRRR    R")
    end)
    case("a stencil finds its memory whatever canvases came before", function()
        collectgarbage(); collectgarbage()
        for _, size in ipairs({ { 256, 200 }, { 256, 120 }, { 480, 100 }, { 300, 250 } }) do
            local small, canvas = g.newCanvas(size[1], size[2]), g.newCanvas(480, 272)
            g.setCanvas(small); g.clear(1, 0, 0, 1)
            g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 1); rect(green, 0, 0, 1, 1)
            g.stencil(function() g.rectangle("fill", 1, 0, 2, 1) end); g.setStencilTest("greater", 0); rect(blue, 0, 0, 4, 1); g.setStencilTest(); g.setCanvas()
            eq(letters(canvas, 0, 0, 5, 1), "GBB..", size[1] .. "x" .. size[2]); eq(letters(small, 0, 0, 3, 1), "RRR"); canvas:release(); small:release()
        end
    end)
    case("nested stencils count up and down in a canvas", function()
        local function step(bar, x, w, action) g.stencil(function() bar(x, w) end, action, 1, true) end
        local function two(bar) g.stencil(function() bar(1, 8) end, "increment"); step(bar, 3, 4, "increment") end
        eq(masked(two, "equal", 2), "   RRRR   "); eq(masked(two, "equal", 1), " RR    RR "); eq(masked(two, "gequal", 1), " RRRRRRRR ")
        eq(masked(function(bar) two(bar); step(bar, 3, 4, "decrement") end, "equal", 1), " RRRRRRRR ")
        eq(masked(function(bar) two(bar); step(bar, 3, 4, "decrement"); step(bar, 1, 8, "decrement") end, "greater", 0), "          ")
    end)
    case("a stencil leaves the colours of a canvas alone and cuts images, text and turned shapes too", function()
        local canvas, data = g.newCanvas(8, 4), love.image.newImageData(8, 4)
        data:mapPixel(function() return 0, 1, 0, 1 end)
        local image = g.newImage(data)
        g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 1)
        g.stencil(function() g.rectangle("fill", 2, 1, 4, 2) end); g.setStencilTest("greater", 0)
        g.draw(image); g.setStencilTest("equal", 0); g.translate(8, 0); g.rotate(math.pi / 2); rect(blue, 0, 0, 1, 8); g.setStencilTest()
        g.setCanvas()
        eq(letters(canvas), "BBBBBBBB|..GGGG..|..GGGG..|........")
        g.origin(); g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 1)
        g.stencil(function() end); g.setStencilTest("greater", 0); g.print("WWWW", -3, -6); g.setCanvas(); g.setStencilTest()
        eq(letters(canvas), "........|........|........|........"); canvas:release()
    end)
    case("a clear empties the stencil of a canvas, and push keeps it", function()
        local canvas, other = g.newCanvas(4, 1), g.newCanvas(4, 1)
        g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 1)
        g.stencil(function() g.rectangle("fill", 1, 0, 2, 1) end); g.setStencilTest("greater", 0)
        g.push("all"); g.setCanvas(other); g.setStencilTest(); g.clear(0, 1, 0, 1); g.pop()
        g.stencil(function() g.rectangle("fill", 1, 0, 2, 1) end)
        rect(red, 0, 0, 4, 1); g.clear(0, 0, 0, 1); rect(blue, 3, 0, 1, 1); g.setStencilTest("equal", 0); rect(white, 1, 0, 1, 1)
        g.setCanvas(); g.setStencilTest(); eq(letters(canvas), ".W.."); eq(letters(other), "GGGG"); canvas:release(); other:release()
    end)
    case("a stencil needs stencil=true, a test does not", function()
        local canvas = g.newCanvas(4, 1)
        g.setCanvas(canvas); g.clear(0, 0, 0, 1)
        local ok, err = pcall(g.stencil, function() end); eq(ok, false)
        eq(tostring(err):find("requires either stencil=true", 1, true) ~= nil, true, "the message")
        g.setStencilTest("greater", 0); rect(red, 0, 0, 2, 1); g.setStencilTest(); g.setCanvas(); eq(letters(canvas), "RR..")
        g.setCanvas({ { canvas }, depthstencil = true }); g.stencil(function() g.rectangle("fill", 0, 0, 1, 1) end); g.setStencilTest("greater", 0)
        rect(blue, 0, 0, 4, 1); g.setStencilTest(); g.setCanvas(); eq(letters(canvas), "BR.."); canvas:release()
    end)
    case("renderTo comes back to the canvas and its stencil", function()
        local canvas, other = g.newCanvas(4, 1), g.newCanvas(4, 1)
        g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 1)
        other:renderTo(function() g.clear(1, 0, 0, 1) end); eq(g.getCanvas(), canvas)
        g.stencil(function() g.rectangle("fill", 0, 0, 1, 1) end); g.setCanvas(); canvas:release(); other:release()
    end)
end
