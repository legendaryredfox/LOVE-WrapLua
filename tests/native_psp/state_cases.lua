-- State that LÖVE keeps and gives back, as cases that hold in LÖVE 11.5, on the native engine and on its mock.
-- Returns function(it), where it(name, fn) runs a case.
return function(it)
    local g = love.graphics
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got, n = { ... }, select("#", ...)
        if n ~= #want then fail(2, "want %d values, got %d", #want, n) end
        for i = 1, #want do
            local near = type(want[i]) == "number" and type(got[i]) == "number" and math.abs(got[i] - want[i]) <= 0.0001 * math.max(1, math.abs(want[i]))
            if want[i] ~= got[i] and not near then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end
        end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end

    it("graphics.reset puts back what LÖVE starts with", function()
        g.push("all")
        local canvas = g.newCanvas(8, 8)
        g.setCanvas(canvas); g.setColor(1, 0, 0); g.setBackgroundColor(0, 1, 0); g.setLineWidth(3); g.setLineStyle("rough"); g.setLineJoin("bevel")
        g.setPointSize(4); g.setDefaultFilter("nearest", "nearest", 2); g.setColorMask(true, false, true, false); g.setScissor(1, 2, 3, 4)
        g.setBlendMode("add"); g.translate(3, 4); g.setWireframe(true); g.setFrontFaceWinding("cw"); g.setMeshCullMode("back")
        all({ "nearest", "nearest", 2 }, g.getDefaultFilter())
        g.reset()
        eq(g.getCanvas(), nil); all({ 1, 1, 1, 1 }, g.getColor()); all({ 0, 0, 0, 1 }, g.getBackgroundColor()); eq(g.getLineWidth(), 1)
        eq(g.getLineStyle(), "smooth"); eq(g.getLineJoin(), "miter"); eq(g.getPointSize(), 1); all({ "linear", "linear", 1 }, g.getDefaultFilter())
        all({ true, true, true, true }, g.getColorMask()); all({}, g.getScissor()); all({ "alpha", "alphamultiply" }, g.getBlendMode())
        all({ 5, 6 }, g.transformPoint(5, 6)); eq(g.isWireframe(), false); eq(g.getFrontFaceWinding(), "ccw"); eq(g.getMeshCullMode(), "none")
        eq(g.getFont():type(), "Font"); all({ "linear", 0 }, g.getDefaultMipmapFilter())
        g.pop()
    end)
    it("images, canvases and fonts start with the default filter and keep their own", function()
        local data = love.image.newImageData(2, 2)
        g.push("all"); g.setDefaultFilter("nearest", "linear")
        local made = { g.newImage(data), g.newCanvas(2, 2), g.newFont(12) }
        g.setDefaultFilter("linear")
        for _, object in ipairs(made) do
            all({ "nearest", "linear", 1 }, object:getFilter())
            object:setFilter("linear", "nearest", 1); all({ "linear", "nearest", 1 }, object:getFilter())
            refuses("Invalid filter mode 'soft', expected one of: 'none', 'linear', 'nearest'", object.setFilter, object, "soft")
        end
        all({ "linear", "linear", 1 }, g.newImage(data):getFilter())
        g.pop()
    end)
    it("names that do not exist raise LÖVE's error", function()
        refuses("Invalid cull mode 'x', expected one of: 'none', 'back', 'front'", g.setMeshCullMode, "x")
        refuses("Invalid vertex winding 'x', expected one of: 'cw', 'ccw'", g.setFrontFaceWinding, "x")
        refuses("Invalid line style 'x', expected one of: 'rough', 'smooth'", g.setLineStyle, "x")
        refuses("Invalid line join 'x', expected one of: 'none', 'miter', 'bevel'", g.setLineJoin, "x")
        refuses("Invalid compare mode 'x', expected one of: 'less', 'lequal', 'equal'", g.setDepthMode, "x", true)
    end)
    it("a Quad keeps its layer and the size of its texture", function()
        local image = g.newImage(love.image.newImageData(16, 8))
        local quad = g.newQuad(1, 2, 3, 4, image)
        all({ 1, 2, 3, 4 }, quad:getViewport()); all({ 16, 8 }, quad:getTextureDimensions()); eq(quad:getLayer(), 1)
        quad:setLayer(2); eq(quad:getLayer(), 2)
        quad:setViewport(5, 6, 7, 8); all({ 16, 8 }, quad:getTextureDimensions())
        quad:setViewport(5, 6, 7, 8, 32, 64); all({ 5, 6, 7, 8 }, quad:getViewport()); all({ 32, 64 }, quad:getTextureDimensions())
        quad = g.newQuad(0, 0, 1, 1, 3, image); all({ 16, 8 }, quad:getTextureDimensions()); eq(quad:getLayer(), 3)
        quad = g.newQuad(0, 0, 1, 1, 4, 10, 20); all({ 10, 20 }, quad:getTextureDimensions()); eq(quad:getLayer(), 4)
        all({ 10, 20 }, g.newQuad(0, 0, 1, 1, 10, 20):getTextureDimensions())
    end)
end
