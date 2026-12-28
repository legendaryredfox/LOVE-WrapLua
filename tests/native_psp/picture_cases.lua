-- What love.graphics draws, read back through Canvas:newImageData, as cases that hold in LÖVE 11.5 and on the native engine.
-- Returns function(it), where it(name, fn) runs a case.
return function(it)
    local g = love.graphics
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local LETTER = { ["0000"] = " ", ["0001"] = ".", ["1111"] = "W", ["1001"] = "R", ["0101"] = "G", ["0011"] = "B", ["1101"] = "Y" }
    -- the pixels as rows of letters: "." is black, " " is transparent, "?" is any other colour
    local function letters(data)
        local rows = {}
        for y = 0, data:getHeight() - 1 do
            local row = {}
            for x = 0, data:getWidth() - 1 do
                local key = ""
                for _, v in ipairs({ data:getPixel(x, y) }) do key = key .. (v < 0.02 and "0" or v > 0.98 and "1" or "?") end
                row[#row + 1] = LETTER[key] or "?"
            end
            rows[#rows + 1] = table.concat(row)
        end
        return table.concat(rows, "|")
    end
    -- runs fn on a new canvas, transparent at first, with the state LÖVE starts with
    local function drawn(w, h, fn)
        local canvas = g.newCanvas(w, h)
        g.push("all"); g.reset(); g.setDefaultFilter("nearest", "nearest"); g.setCanvas(canvas); g.clear(0, 0, 0, 0)
        local ok, err = pcall(fn, canvas)
        g.pop()
        if not ok then error(err, 0) end
        local text = letters(canvas:newImageData())
        canvas:release()
        return text
    end
    local function image(...)
        local rows, colors = { ... }, { W = { 1, 1, 1, 1 }, R = { 1, 0, 0, 1 }, G = { 0, 1, 0, 1 }, B = { 0, 0, 1, 1 }, [" "] = { 0, 0, 0, 0 } }
        local data = love.image.newImageData(#rows[1], #rows)
        data:mapPixel(function(x, y) return unpack(colors[rows[y + 1]:sub(x + 1, x + 1)]) end)
        return g.newImage(data)
    end

    it("Canvas:newImageData reads what was drawn", function()
        local canvas = g.newCanvas(5, 3)
        g.push("all"); g.reset(); g.setCanvas(canvas); g.clear(0, 0, 0, 1)
        refuses("Canvas:newImageData cannot be called while that Canvas is currently active.", canvas.newImageData, canvas)
        g.setColor(1, 0, 0); g.rectangle("fill", 1, 1, 2, 2); g.setColor(0, 0, 1); g.rectangle("fill", 4, 0, 1, 1)
        g.setCanvas()
        eq(letters(canvas:newImageData()), "....B|.RR..|.RR..")
        eq(letters(canvas:newImageData(nil, nil, 2, 0, 3, 2)), "..B|R..")
        refuses("Invalid rectangle dimensions.", canvas.newImageData, canvas, nil, nil, 3, 0, 3, 1)
        g.setCanvas(canvas); g.setColor(0, 1, 0); g.points(0.5, 0.5); g.setCanvas()
        eq(letters(canvas:newImageData()), "G...B|.RR..|.RR..")
        g.pop()
    end)
    it("a new canvas is transparent, whatever was drawn before", function()
        for _ = 1, 3 do
            local canvas = g.newCanvas(3, 2)
            eq(letters(canvas:newImageData()), "   |   ")
            g.push("all"); g.setScissor(1, 0, 1, 1); g.setColorMask(false, true, false, true); g.newCanvas(3, 2):release()
            g.setCanvas(canvas); g.setScissor(); g.setColorMask(); g.clear(1, 0, 0, 1); g.pop(); canvas:release()
        end
    end)
    it("drawing goes on after a canvas was read", function()
        local other = g.newCanvas(2, 2)
        eq(drawn(4, 2, function(canvas)
            g.setColor(1, 0, 0); g.rectangle("fill", 0, 0, 1, 2)
            other:newImageData()
            g.rectangle("fill", 1, 0, 1, 1); g.setCanvas(); canvas:newImageData(); g.setCanvas(canvas)
            g.setColor(0, 1, 0); g.rectangle("fill", 2, 1, 2, 1)
        end), "RR  |R GG")
    end)
    it("canvases of several sizes keep their own pixels", function()
        local list = {}
        g.push("all"); g.reset()
        for i, size in ipairs({ { 70, 3 }, { 8, 8 }, { 130, 2 }, { 33, 5 } }) do
            list[i] = g.newCanvas(size[1], size[2]); g.setCanvas(list[i]); g.clear(0, 0, 0, 1)
            g.setColor(1, 0, 0); g.rectangle("fill", size[1] - 1, size[2] - 1, 1, 1)
        end
        g.setCanvas(); g.pop()
        for _, canvas in ipairs(list) do
            local w = canvas:getWidth()
            eq(letters(canvas:newImageData()), (("."):rep(w) .. "|"):rep(canvas:getHeight() - 1) .. ("."):rep(w - 1) .. "R")
        end
    end)
    it("culling leaves out the triangles that face away", function()
        local clockwise, other = { { 0, 0 }, { 4, 0 }, { 4, 4 }, { 0, 4 } }, { { 0, 0 }, { 0, 4 }, { 4, 4 }, { 4, 0 } }
        local function shown(points, mode, winding, cull, sx)
            return drawn(4, 4, function()
                g.setFrontFaceWinding(winding); g.setMeshCullMode(cull); g.draw(g.newMesh(points, mode), sx < 0 and 4 or 0, 0, 0, sx, 1)
            end):sub(2, 2) == "W"
        end
        for _, case in ipairs({ { "ccw", "back", false }, { "ccw", "front", true }, { "cw", "back", true }, { "cw", "front", false }, { "ccw", "none", true, true } }) do
            local winding, cull, front, back = unpack(case)
            if back == nil then back = not front end
            eq(shown(clockwise, "fan", winding, cull, 1), front); eq(shown(other, "fan", winding, cull, 1), back); eq(shown(clockwise, "fan", winding, cull, -1), back)
        end
        eq(drawn(4, 4, function()
            g.setMeshCullMode("front"); g.draw(g.newMesh({ { 0, 0 }, { 4, 0 }, { 0, 4 }, { 4, 4 } }, "strip"))
        end), "WWWW|WWWW|WWWW|WWWW")
    end)
    it("getStats counts the draws of a frame", function()
        local before = g.getStats()
        eq(drawn(2, 2, function() g.rectangle("fill", 0, 0, 1, 1) end), "W |  ")
        local after = { mine = true }
        eq(g.getStats(after), after); eq(after.drawcalls > before.drawcalls, true); eq(after.canvasswitches > before.canvasswitches, true)
        local canvas = g.newCanvas(2, 2); eq(g.getStats().canvases, after.canvases + 1); canvas:release(); eq(g.getStats().canvases, after.canvases)
    end)
    it("lines wrap where LÖVE wraps them", function()
        local data = love.image.newImageData(17, 5)
        data:mapPixel(function(x) if x == 0 or x == 6 or x == 12 or x == 16 then return 1, 0, 1, 1 end return 1, 1, 1, 1 end)
        local font = g.newImageFont(data, "ab ")   -- 5, 5 and 3 wide
        font:setFilter("nearest", "nearest")
        eq(font:getWidth("\t"), 12); eq(font:getWidth("a\rb"), 10)
        for _, case in ipairs({ { "a b a b", 18, 13, "a b |a b" }, { "a  b", 11, 5, "a  |b" }, { "a   b", 7, 5, "a   |b" }, { "  a b", 9, 5, "  |a |b" },
            { "abab a", 12, 10, "ab|ab |a" }, { "abab", 3, 0, "||||" }, { "a\nb", 50, 5, "a|b" }, { "a\n", 50, 5, "a|" }, { "\n\n", 50, 0, "||" },
            { "", 50, 0, "" }, { " ", 0, 0, " " }, { "a\r\nb", 50, 5, "a|b" }, { "a b ", 10, 5, "a |b " }, { "a abab", 10, 10, "a |ab|ab" },
            { "a a a b b", 34, 29, "a a a b |b" }, { "a\tb", 50, 22, "a\tb" }, { "   abab", 9, 5, "   |a|b|a|b" } }) do
            local width, lines = font:getWrap(case[1], case[2])
            eq(table.concat(lines, "|"), case[4]); eq(width, case[3])
        end
        local function row(text, limit, align, y)
            return (drawn(limit, 6 * 5, function() g.setFont(font); g.printf(text, 0, 0, limit, align) end):gsub("|", "\n"):match((".-\n"):rep(y) .. "(.-)\n"))
        end
        eq(row("a a a b b", 34, "justify", 0), "WWWWWWWW WWWWWWWW WWWWWWWW WWWWWWW"); eq(row("a ab", 12, "right", 0), "       WWWWW")
        eq(row("a ab", 12, "center", 5), " WWWWWWWWWW ")
        local text = g.newText(font); text:setf({ { 1, 0, 0 }, "ab\r", { 0, 1, 0 }, "a", { 0, 0, 1 }, "b" }, 12, "left")
        eq((drawn(12, 10, function() g.draw(text) end)), (("RRRRRRRRRR  |"):rep(5) .. ("GGGGGBBBBB  |"):rep(5)):sub(1, -2))
    end)
    it("a quad beyond the edge of its image shows what the wrap mode says", function()
        local function wrapped(picture, mode, x, y, w, h)
            picture:setWrap(mode)
            return drawn(w, h, function() g.draw(picture, g.newQuad(x, y, w, h, picture)) end)
        end
        local small = image("RG", "BW")
        eq(small:getWrap(), "clamp"); eq(select("#", small:getWrap()), 3)
        eq(wrapped(small, "clamp", -2, -1, 6, 4), "RRRGGG|RRRGGG|BBBWWW|BBBWWW")
        eq(wrapped(small, "clampzero", -2, -1, 6, 4), "      |  RG  |  BW  |      ")
        eq(wrapped(small, "repeat", -1, -1, 6, 4), "WBWBWB|GRGRGR|WBWBWB|GRGRGR")
        eq(wrapped(small, "mirroredrepeat", -2, -1, 6, 4), "GRRGGR|GRRGGR|WBBWWB|WBBWWB")
        eq(wrapped(small, "repeat", 7, 0, 3, 2), "GRG|WBW"); eq(wrapped(small, "clamp", 7, 0, 3, 2), "GGG|WWW")
        local eight = image("R       ", " G      ", "  B     ", "   W    ", "    R   ", "     G  ", "      B ", "       W")
        eq(wrapped(eight, "repeat", 6, 6, 12, 3), "B       B   | W       W  |  R       R ")
        eight:setWrap("repeat", "clamp")
        eq(drawn(10, 2, function() g.draw(eight, g.newQuad(0, 7, 10, 2, 8, 8)) end), "       W  |       W  ")
        refuses("Invalid wrap mode 'tile'", small.setWrap, small, "tile")
    end)
    it("wide images repeat too", function()
        local data = love.image.newImageData(600, 1)
        data:mapPixel(function(x) if x == 0 then return 1, 0, 0, 1 elseif x == 511 then return 0, 1, 0, 1 elseif x == 599 then return 0, 0, 1, 1 end return 0, 0, 0, 1 end)
        local wide = g.newImage(data); wide:setWrap("repeat")
        eq(drawn(4, 1, function() g.draw(wide, g.newQuad(598, 0, 4, 1, 600, 1)) end), ".BR.")
        eq(drawn(4, 1, function() g.draw(wide, g.newQuad(-90, 0, 4, 1, 600, 1)) end), ".G..")
    end)
    it("setColorMask picks the channels", function()
        eq(drawn(3, 1, function()
            g.clear(0, 0, 0, 1); g.setColorMask(true, false, false, true); eq(select(2, g.getColorMask()), false)
            g.rectangle("fill", 0, 0, 2, 1); g.setColorMask(); g.setColor(0, 1, 0); g.rectangle("fill", 1, 0, 1, 1)
            g.setColorMask(false, false, true, true); g.setColor(1, 1, 1); g.points(2.5, 0.5); g.setColorMask()
        end), "RGB")
    end)
    it("an image drawn larger is smooth or blocky as its filter says", function()
        local pair = image("RB")
        pair:setFilter("nearest"); eq(pair:getFilter(), "nearest"); eq(select(2, pair:getFilter()), "nearest"); eq(select(3, pair:getFilter()), 1)
        eq(drawn(8, 1, function() g.draw(pair, 0, 0, 0, 4, 1) end), "RRRRBBBB")
        pair:setFilter("nearest", "linear")
        eq(drawn(8, 1, function() g.draw(pair, 0, 0, 0, 4, 1) end), "RR????BB")
        refuses("Invalid filter mode 'blurry', expected one of: 'none', 'linear', 'nearest'", pair.setFilter, pair, "blurry")
    end)
    it("transparent pixels of an image leave a transparent canvas as it is", function()
        local picture = image("R  R", " WW ")
        eq(drawn(5, 3, function() g.draw(picture, 1, 1) end), "     | R  R|  WW ")
        eq(drawn(4, 2, function() g.clear(0, 0, 1, 1); g.setBlendMode("add"); g.draw(picture) end), "?BB?|BWWB")
        local canvas = g.newCanvas(4, 2)
        g.push("all"); g.reset(); g.setCanvas(canvas); g.clear(0, 0, 0, 0); g.draw(picture); g.pop()
        eq(drawn(4, 2, function() g.clear(0, 1, 0, 1); g.setBlendMode("alpha", "premultiplied"); g.draw(canvas) end), "RGGR|GWWG")
        eq(drawn(4, 2, function() g.setBlendMode("alpha", "premultiplied"); g.draw(canvas) end), "R  R| WW ")
        eq(drawn(4, 2, function(target)
            g.setColor(1, 0, 0); g.rectangle("fill", 0, 0, 2, 2); g.setBlendMode("add"); g.setColor(0, 1, 0); g.rectangle("fill", 1, 0, 2, 2)
            g.setCanvas(); eq(select(4, target:newImageData():getPixel(2, 0)), 0); g.setCanvas(target)
        end):sub(1, 2), "RY")
        eq(drawn(4, 2, function() g.clear(0, 1, 0, 1); g.setBlendMode("replace"); g.setColor(0, 0, 0, 1); g.rectangle("fill", 0, 0, 2, 2) end), "..GG|..GG")
    end)
end
