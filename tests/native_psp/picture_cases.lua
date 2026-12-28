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
