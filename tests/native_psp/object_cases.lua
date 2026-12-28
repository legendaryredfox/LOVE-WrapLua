-- The methods of LÖVE's smaller objects, as cases that hold in LÖVE 11.5, on the shared Lua and on the native engine.
-- Returns function(env), where env has
--   it(name, fn)
--   image(w, h): an image
--   source: a static Source, or nil to leave out its cases
--   zip: the compression formats that are the same bytes as on the desktop, or nil when nothing is really compressed
--   drawn(fn): how many sprites fn draws, or nil to leave out that check
return function(env)
    local it = env.it
    local g = love.graphics
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got, n = { ... }, select("#", ...)
        if n ~= #want then fail(2, "want %d values, got %d", #want, n) end
        for i = 1, #want do
            if type(want[i]) == "number" and type(got[i]) == "number" then
                if math.abs(got[i] - want[i]) > 0.003 then fail(2, "value %d: want %g, got %g", i, want[i], got[i]) end
            elseif want[i] ~= got[i] then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end
        end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function is(object, name, ...)
        eq(object:type(), name); eq(object:typeOf(name), true); eq(object:typeOf("Object"), true); eq(object:typeOf("Nothing"), false)
        for _, parent in ipairs({ ... }) do eq(object:typeOf(parent), true) end
    end

    -- ── love.math ────────────────────────────────────────────────
    it("BezierCurve: points, segments and derivative", function()
        local c = love.math.newBezierCurve(0, 0, 10, 20, 30, 0)
        is(c, "BezierCurve"); eq(c:getDegree(), 2); eq(c:getControlPointCount(), 3)
        all({ 0, 0, 2.5, 5, 5.625, 7.5, 8.75, 10, 12.5, 10, 16.25, 10, 20.625, 7.5, 25, 5, 30, 0 }, unpack(c:render(2)))
        eq(#c:render(), 130); all({ 0, 0, 10, 20, 30, 0 }, unpack(c:render(0)))
        all({ 2.5, 5, 5.625, 7.5, 8.75, 10, 12.5, 10, 16.25, 10 }, unpack(c:renderSegment(0.2, 0.7, 2)))
        eq(#c:renderSegment(0.2, 0.2, 2), 0); eq(#c:renderSegment(0.7, 0.2, 2), 18); eq(#c:renderSegment(0, 1), 130)
        all({ 5.625, 7.5 }, c:evaluate(0.25)); all({ 0, 0 }, c:evaluate(0)); all({ 30, 0 }, c:evaluate(1))
        all({ 20, 40, 40, -40 }, unpack(c:getDerivative():render(0)))
        all({ 5.625, 7.5, 11.875, 12.5, 20.625, 7.5 }, unpack(c:getSegment(0.25, 0.75):render(0)))
        refuses("Invalid evaluation parameter: must be between 0 and 1", c.evaluate, c, 2)
        refuses("Invalid segment parameters: t1 must be smaller than t2", c.getSegment, c, 0.5, 0.5)
        refuses("Invalid segment parameters: must be between 0 and 1", c.getSegment, c, -1, 0.5)
    end)
    it("BezierCurve: control points go round, move, turn and grow", function()
        local c = love.math.newBezierCurve({ 0, 0, 10, 20, 30, 0 })
        all({ 30, 0 }, c:getControlPoint(-1)); all({ 0, 0 }, c:getControlPoint(4)); all({ 0, 0 }, c:getControlPoint(0))
        c:insertControlPoint(1, 2); all({ 0, 0, 10, 20, 1, 2, 30, 0 }, unpack(c:render(0)))
        c:insertControlPoint(5, 6, 1); all({ 5, 6, 0, 0, 10, 20, 1, 2, 30, 0 }, unpack(c:render(0)))
        c:removeControlPoint(1); c:removeControlPoint(-1); all({ 0, 0, 10, 20, 1, 2 }, unpack(c:render(0)))
        c:insertControlPoint(7, 8, 4); all({ 7, 8 }, c:getControlPoint(4)); c:removeControlPoint(4)
        c:setControlPoint(-1, 31, 1); c:translate(1, 2); all({ 1, 2, 11, 22, 32, 3 }, unpack(c:render(0)))
        c:rotate(math.pi / 2); all({ -2, 1, -22, 11, -3, 32 }, unpack(c:render(0)))
        c:rotate(math.pi / 2, 1, 1); c:scale(2); all({ 2, -4, -18, -44, -60, -6 }, unpack(c:render(0)))
        c:scale(0.5, 1, 1); all({ 1.5, -1.5 }, c:getControlPoint(1))
        c:removeControlPoint(1); c:removeControlPoint(1)
        refuses("Not enough control points", c.render, c); refuses("Not enough control points", c.evaluate, c, 0); eq((pcall(c.getDerivative, c)), false)
        c:removeControlPoint(1); eq(c:getControlPointCount(), 0)
        refuses("Curve contains no control points.", c.getControlPoint, c, 1); refuses("No control points to remove.", c.removeControlPoint, c, 1)
        c:insertControlPoint(3, 4); all({ 3, 4 }, c:getControlPoint(1))
    end)
    it("Transform:inverse undoes the transform", function()
        local t = love.math.newTransform(3, 4, 0.7, 2, 4, 1, 1, 0.2, 0)
        is(t, "Transform")
        local i = t:inverse()
        all({ 5, 6 }, i:transformPoint(t:transformPoint(5, 6))); all({ 5, 6 }, t:transformPoint(i:transformPoint(5, 6)))
        is(love.math.newRandomGenerator(1), "RandomGenerator")
    end)

    -- ── love.data, love.thread, love.filesystem ─────────────────
    it("Data objects: ByteData, DataView, CompressedData, FileData", function()
        local b = love.data.newByteData("abcdef")
        is(b, "ByteData", "Data"); eq(b:clone():getString(), "abcdef"); eq(b:getSize(), 6)
        eq(love.data.newByteData(b, 1, 2):getString(), "bc"); eq(love.data.newByteData(3):getString(), "\0\0\0")
        refuses("Data size must be a positive number.", love.data.newByteData, 0)
        local v = love.data.newDataView(b, 1, 3)
        is(v, "DataView", "Data"); eq(v:getString(), "bcd"); eq(v:getSize(), 3)
        refuses("Offset and size of Data View must fit within the original Data's size.", love.data.newDataView, b, 4, 9)
        for _, format in ipairs({ "zlib", "deflate" }) do
            local c = love.data.compress("data", format, "hello hello hello")
            is(c, "CompressedData", "Data"); eq(c:getFormat(), format); eq(c:getSize(), #c:getString()); eq(c:clone():getFormat(), format)
            eq(love.data.decompress("string", c), "hello hello hello"); eq(love.data.decompress("data", c):getString(), "hello hello hello")
            eq(love.data.decompress("string", format, c:getString()), "hello hello hello")
        end
        local f = love.filesystem.newFileData("abc", "x/y.tar.gz")
        is(f, "FileData", "Data"); eq(f:getExtension(), "gz"); eq(f:clone():getFilename(), "x/y.tar.gz"); eq(f:clone():getString(), "abc")
    end)
    it("compressed data from the desktop is read, damaged data refused", function()
        local desktop = {
            zlib = "789ccb48cdc9c957c820910400276713d5", gzip = "1f8b0800000000000003cb48cdc9c957c820910400d580649836000000",
            deflate = "cb48cdc9c957c820910400", lz4 = "360000006f68656c6c6f2006001850656c6c6f20",
        }
        for _, format in ipairs(env.zip or {}) do
            local bytes = desktop[format]:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)
            eq(love.data.decompress("string", format, bytes), ("hello "):rep(9))
            local long = ("abc%d "):rep(500):gsub("%%d", { ["%d"] = "7" }) .. ("x"):rep(300)
            eq(love.data.decompress("string", format, love.data.compress("string", format, long)), long)
            refuses("Could not decompress", love.data.decompress, "string", format, "garbage!")
        end
        refuses("Invalid compressed data format 'x', expected one of: 'lz4', 'zlib', 'gzip', 'deflate'", love.data.compress, "string", "x", "a")
    end)
    it("Channel and Thread know their type", function()
        is(love.thread.newChannel(), "Channel"); is(love.thread.newThread("local a = 1\nreturn a"), "Thread")
    end)

    -- ── love.graphics ────────────────────────────────────────────
    it("SpriteBatch: a draw range", function()
        local sb = g.newSpriteBatch(env.image(4, 4), 10)
        is(sb, "SpriteBatch", "Drawable"); eq((sb:getDrawRange()), nil)
        for i = 1, 5 do sb:add(i, i) end
        local function draws(want) if env.drawn then eq(env.drawn(function() g.draw(sb) end), want) end end
        draws(5); sb:setDrawRange(2, 3); all({ 2, 3 }, sb:getDrawRange()); draws(3)
        sb:setDrawRange(4, 99); draws(2); sb:setDrawRange(9, 1); draws(0); sb:setDrawRange(); draws(5)
        refuses("Invalid draw range.", sb.setDrawRange, sb, 0, 1); refuses("Invalid draw range.", sb.setDrawRange, sb, 1, 0)
    end)
    it("Mesh: the default format", function()
        local m = g.newMesh(4)
        is(m, "Mesh", "Drawable"); eq(m:getVertexCount(), 4); eq(m:getDrawMode(), "fan")
        local format = m:getVertexFormat()
        eq(#format, 3); all({ "VertexPosition", "float", 2 }, unpack(format[1]))
        all({ "VertexTexCoord", "float", 2 }, unpack(format[2])); all({ "VertexColor", "byte", 4 }, unpack(format[3]))
        all({ 0, 0, 0, 0, 0, 0, 0, 0 }, m:getVertex(1)); m:setVertex(2, 1, 2, 3, 4, 0.4, 0.6, 0.8, 0.2)
        all({ 1, 2 }, m:getVertexAttribute(2, 1)); all({ 0.4, 0.6, 0.8, 0.2 }, m:getVertexAttribute(2, 3))
        m:setVertexAttribute(2, 2, 9, 8); all({ 1, 2, 9, 8, 0.4, 0.6, 0.8, 0.2 }, m:getVertex(2))
        m:setVertexAttribute(2, 2, 9); all({ 9, 0 }, m:getVertexAttribute(2, 2))
        refuses("Invalid vertex attribute index: 4", m.getVertexAttribute, m, 2, 4)
        refuses("Invalid vertex index: 9", m.getVertexAttribute, m, 9, 1); refuses("Invalid vertex index: 0", m.getVertex, m, 0)
        eq(m:isAttributeEnabled("VertexColor"), true)
        refuses("Mesh does not have an attached vertex attribute named 'x'", m.isAttributeEnabled, m, "x")
        refuses("Mesh does not have an attached vertex attribute named 'x'", m.setAttributeEnabled, m, "x", true)
    end)
    it("Mesh: a format of its own", function()
        local format = { { "VertexPosition", "float", 3 }, { "VertexColor", "byte", 4 }, { "Weight", "float", 1 } }
        local m = g.newMesh(format, { { 1, 2, 3, 0.2, 0.4, 0.6, 1, 7 }, { 4, 5 }, { 6 } }, "triangles")
        all({ 1, 2, 3, 0.2, 0.4, 0.6, 1, 7 }, m:getVertex(1)); all({ 4, 5, 0, 1, 1, 1, 1, 0 }, m:getVertex(2))
        eq((m:getVertexAttribute(1, 3)), 7); m:setVertexAttribute(1, 3, 8); all({ 1, 2, 3, 0.2, 0.4, 0.6, 1, 8 }, m:getVertex(1))
        all({ "Weight", "float", 1 }, unpack(m:getVertexFormat()[3]))
        m:setVertex(1, { 9 }); all({ 9, 0, 0, 1, 1, 1, 1, 0 }, m:getVertex(1))
        m:setVertices({ { 5 } }, 2); eq((m:getVertex(2)), 5)
        m:setVertices({ { 1 }, { 2 } }, 1, 1); eq((m:getVertex(1)), 1); eq((m:getVertex(2)), 5)
        refuses("Too many vertices (expected at most 3, got 4)", m.setVertices, m, { { 1 }, { 2 }, { 3 }, { 4 } })
        eq(m:isAttributeEnabled("Weight"), true); m:setAttributeEnabled("Weight", false); eq(m:isAttributeEnabled("Weight"), false)
        eq(m:detachAttribute("zz"), false); g.draw(m)
    end)
    it("Mesh: map, range, modes and what is refused", function()
        local m = g.newMesh({ { 1, 2 }, { 3, 4 }, { 5, 6 } })
        m:setVertexMap({ 1, 2, 2 }); all({ 1, 2, 2 }, unpack(m:getVertexMap())); m:setVertexMap(2, 1, 3); all({ 2, 1, 3 }, unpack(m:getVertexMap()))
        refuses("Invalid vertex map value: 5", m.setVertexMap, m, 1, 5)
        m:setDrawRange(1, 99); all({ 1, 99 }, m:getDrawRange()); refuses("Invalid draw range.", m.setDrawRange, m, 0, 1)
        m:setDrawMode("points"); eq(m:getDrawMode(), "points"); g.draw(m)
        local modes = "expected one of: 'triangles', 'strip', 'fan', 'points'"
        refuses("Invalid mesh draw mode 'x', " .. modes, m.setDrawMode, m, "x")
        refuses("Invalid mesh draw mode 'x', " .. modes, g.newMesh, { { 1, 2 }, { 1, 2 }, { 1, 2 } }, "x")
        refuses("Invalid Mesh vertex data type name 'x', expected one of: 'byte', 'unorm16', 'float'", g.newMesh, { { "a", "x", 1 } }, 1)
        refuses("Number of vertex attribute components must be between 1 and 4 (got 5)", g.newMesh, { { "a", "float", 5 } }, 1)
        refuses("Vertex attributes must have enough components to be a multiple of 32 bits.", g.newMesh, { { "a", "byte", 3 } }, 1)
        refuses("Invalid number of vertices (0).", g.newMesh, 0)
    end)

    -- ── love.audio ───────────────────────────────────────────────
    if env.source then
        it("Source: the settings of its place read back", function()
            local s = env.source
            all({ 0, 0, 0 }, s:getPosition()); all({ 0, 0, 0 }, s:getVelocity()); all({ 0, 0, 0 }, s:getDirection())
            all({ 2 * math.pi, 2 * math.pi, 0, 1 }, s:getCone()); eq((s:getAttenuationDistances()), 1); eq(s:isRelative(), false)
            eq(s:getRolloff(), 1); eq(s:getAirAbsorption(), 0); all({ 0, 1 }, s:getVolumeLimits()); eq(s:getFilter(), nil)
            eq(#s:getActiveEffects(), 0); eq(s:getFreeBufferCount(), 0); eq(s:getChannels(), s:getChannelCount())
            s:setPosition(1, 2); all({ 1, 2, 0 }, s:getPosition()); s:setVelocity(1, 2, 3); all({ 1, 2, 3 }, s:getVelocity())
            s:setRelative(true); eq(s:isRelative(), true); s:setAttenuationDistances(2, 3); all({ 2, 3 }, s:getAttenuationDistances())
            s:setRolloff(2); eq(s:getRolloff(), 2); s:setVolumeLimits(0.25, 0.5); all({ 0.25, 0.5 }, s:getVolumeLimits())
            refuses("Invalid volume limits: [-1:2]. Must be in [0:1]", s.setVolumeLimits, s, -1, 2)
            refuses("Only queueable Sources can be queued with sound data.", s.queue, s, env.sound)
            s:setPosition(0, 0, 0); s:setRelative(false)
        end)
    end
end
