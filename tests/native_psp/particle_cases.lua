-- What a ParticleSystem does, as cases that hold in LÖVE 11.5, on the shared Lua version and on the native engine.
-- Returns function(env), where env has
--   it(name, fn)
--   image(w, h): a white image, its right half green when w is over 8
--   see(ps, ...): what drawing the system with these arguments covers, as { x1, y1, x2, y2, n, r, g, b }: the box of every pixel that is
--   not black, edges included at x1, y1 and excluded at x2, y2, and the colour in its middle; nil when nothing is drawn
--   pixels: true when see reads real pixels, so that places are rounded and the arguments after ps count
return function(env)
    local it, image, see = env.it, env.image, env.see
    local g = love.graphics
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function near(got, want, off) if not (math.abs(got - want) <= (off or 1e-4)) then fail(2, "want %g, got %g", want, got) end end
    local function all(want, ...)
        local got = { ... }
        if #got ~= #want then fail(2, "want %d values, got %d", #want, #got) end
        for i = 1, #want do
            if type(want[i]) == "number" then
                if math.abs(got[i] - want[i]) > 1e-4 then fail(2, "value %d: want %g, got %g", i, want[i], got[i]) end
            elseif want[i] ~= got[i] then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end
        end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function box(b, x1, y1, x2, y2, off)
        if not b then fail(2, "nothing drawn") end
        off = off or (env.pixels and 1.01 or 1e-3)
        for i, v in ipairs({ x1, y1, x2, y2 }) do
            if math.abs(b[i] - v) > off then fail(2, "want the box %g %g %g %g, got %g %g %g %g", x1, y1, x2, y2, b[1], b[2], b[3], b[4]) end
        end
    end
    -- a system at 50, 50 whose particles live 1 second
    local function system(w, h, buffer)
        local ps = g.newParticleSystem(image(w or 4, h or 4), buffer or 100)
        ps:setPosition(50, 50); ps:setParticleLifetime(1)
        return ps
    end
    local function steps(ps, n, dt) for _ = 1, n do ps:update(dt) end end

    it("a new system has the defaults of LOVE and is active", function()
        local img = image(8, 4)
        local ps = g.newParticleSystem(img)
        eq(ps:getTexture(), img); eq(ps:getBufferSize(), 1000); eq(ps:getInsertMode(), "top"); eq(ps:getEmissionRate(), 0)
        eq(ps:getEmitterLifetime(), -1); all({ 0, 0 }, ps:getParticleLifetime()); all({ 0, 0 }, ps:getPosition())
        all({ "none", 0, 0, 0, false }, ps:getEmissionArea()); eq(ps:getDirection(), 0); eq(ps:getSpread(), 0)
        all({ 0, 0 }, ps:getSpeed()); all({ 0, 0, 0, 0 }, ps:getLinearAcceleration()); all({ 0, 0 }, ps:getRadialAcceleration())
        all({ 0, 0 }, ps:getTangentialAcceleration()); all({ 0, 0 }, ps:getLinearDamping()); all({ 1 }, ps:getSizes())
        eq(ps:getSizeVariation(), 0); all({ 0, 0 }, ps:getRotation()); all({ 0, 0 }, ps:getSpin()); eq(ps:getSpinVariation(), 0)
        all({ 4, 2 }, ps:getOffset()); eq(#ps:getQuads(), 0); eq(ps:hasRelativeRotation(), false); eq(ps:getCount(), 0)
        eq(ps:isActive(), true); eq(ps:isPaused(), false); eq(ps:isStopped(), false)
        eq(select("#", ps:getColors()), 1); all({ 1, 1, 1, 1 }, unpack((ps:getColors())))
        eq(ps:type(), "ParticleSystem"); eq(ps:typeOf("Drawable"), true); eq(ps:typeOf("Object"), true); eq(ps:typeOf("Image"), false)
    end)
    it("every setting reads back, a missing high end is the low one", function()
        local ps = system()
        ps:setSpeed(3); all({ 3, 3 }, ps:getSpeed()); ps:setSpeed(3, 5); all({ 3, 5 }, ps:getSpeed())
        ps:setLinearAcceleration(1, 2); all({ 1, 2, 1, 2 }, ps:getLinearAcceleration())
        ps:setLinearAcceleration(1, 2, 3, 4); all({ 1, 2, 3, 4 }, ps:getLinearAcceleration())
        ps:setRadialAcceleration(1, 2); all({ 1, 2 }, ps:getRadialAcceleration()); ps:setTangentialAcceleration(4); all({ 4, 4 }, ps:getTangentialAcceleration())
        ps:setLinearDamping(0.5, 1); all({ 0.5, 1 }, ps:getLinearDamping()); ps:setRotation(1); all({ 1, 1 }, ps:getRotation())
        ps:setSpin(1, 2); all({ 1, 2 }, ps:getSpin()); ps:setSpinVariation(0.5); eq(ps:getSpinVariation(), 0.5)
        ps:setParticleLifetime(2, 0); all({ 2, 2 }, ps:getParticleLifetime()); ps:setParticleLifetime(1, 3); all({ 1, 3 }, ps:getParticleLifetime())
        ps:setEmissionArea("uniform", 3, 4); all({ "uniform", 3, 4, 0, false }, ps:getEmissionArea())
        ps:setEmissionArea("ellipse", 3, 4, 1, true); all({ "ellipse", 3, 4, 1, true }, ps:getEmissionArea())
        ps:setEmissionArea("none", 3, 4); all({ "none", 0, 0, 0, false }, ps:getEmissionArea()); ps:setEmissionArea()
        ps:setSizes(1, 2, 3); all({ 1, 2, 3 }, ps:getSizes()); ps:setSizeVariation(1); eq(ps:getSizeVariation(), 1)
        ps:setInsertMode("bottom"); eq(ps:getInsertMode(), "bottom"); ps:setRelativeRotation(true); eq(ps:hasRelativeRotation(), true)
        ps:setDirection(2); eq(ps:getDirection(), 2); ps:setSpread(3); eq(ps:getSpread(), 3); ps:setEmissionRate(7); eq(ps:getEmissionRate(), 7)
        ps:setColors({ 2, -1, 0.5 }, { 0, 1, 0, 0.5 }); local a, b = ps:getColors(); all({ 1, 0, 0.5, 1 }, unpack(a)); all({ 0, 1, 0, 0.5 }, unpack(b))
        ps:setColors(1, 0, 0, 1, 0, 0, 1, 0); a, b = ps:getColors(); all({ 1, 0, 0, 1 }, unpack(a)); all({ 0, 0, 1, 0 }, unpack(b))
    end)
    it("wrong values are refused with LOVE's messages", function()
        local ps = system()
        local many = {}; for i = 1, 36 do many[i] = 1 end
        refuses("number expected, got no value", ps.setSizes, ps); refuses("number expected, got string", ps.setSizes, ps, "a")
        refuses("At most eight (8) sizes may be used.", ps.setSizes, ps, 1, 2, 3, 4, 5, 6, 7, 8, 9)
        refuses("Size variation has to be between 0 and 1, inclusive.", ps.setSizeVariation, ps, 2)
        refuses("Expected red, green, blue, and alpha. Only got 0 of 4 components.", ps.setColors, ps)
        refuses("Only got 2 of 4 components.", ps.setColors, ps, 1, 2); refuses("Only got 1 of 4", ps.setColors, ps, 1, 1, 1, 1, 1)
        refuses("number expected, got no value", ps.setColors, ps, 1, 1, 1); refuses("expected 4 color components", ps.setColors, ps, { 1, 2 })
        refuses("At most eight (8) colors may be used.", ps.setColors, ps, unpack(many))
        refuses("Invalid emission rate", ps.setEmissionRate, ps, -1); refuses("Invalid particle lifetime (must be >= 0)", ps.setParticleLifetime, ps, -1)
        refuses("Invalid buffer size", ps.setBufferSize, ps, 0); refuses("Invalid ParticleSystem size", g.newParticleSystem, image(4, 4), 0)
        refuses("Invalid insert mode 'x', expected one of: 'top', 'bottom', 'random'", ps.setInsertMode, ps, "x")
        refuses("Invalid particle distribution 'x', expected one of: 'none', 'uniform', 'normal', 'ellipse', 'borderellipse', 'borderrectangle'", ps.setEmissionArea, ps, "x", 1, 1)
        refuses("Invalid area spread parameters (must be >= 0)", ps.setEmissionArea, ps, "uniform", -1, 1)
        refuses("number expected, got no value", ps.setEmissionArea, ps, "uniform"); refuses("boolean expected, got number", ps.setRelativeRotation, ps, 1)
        refuses("Quad expected, got number", ps.setQuads, ps, 1); refuses("Quad expected, got number", ps.setQuads, ps, { 1 })
        refuses("number expected, got string", ps.emit, ps, "a"); refuses("number expected, got no value", ps.setSpeed, ps)
        refuses("number expected, got no value", ps.update, ps); refuses("number expected, got no value", ps.setPosition, ps, 1)
        refuses("Texture expected, got no value", g.newParticleSystem); refuses("Texture expected, got number", ps.setTexture, ps, 1)
    end)

    it("a particle stands with its centre, or the offset, on its place", function()
        local ps = system(8, 4); ps:emit(1); box(see(ps), 46, 48, 54, 52)
        ps:setTexture(image(4, 8)); box(see(ps), 48, 46, 52, 54)
        ps:setOffset(0, 1); all({ 0, 1 }, ps:getOffset()); box(see(ps), 50, 49, 54, 57)
        ps:setTexture(image(8, 4)); box(see(ps), 50, 49, 58, 53)
    end)
    it("only an active system emits, up to its buffer, and a negative count fills it", function()
        local ps = system(4, 4, 10)
        ps:emit(3); eq(ps:getCount(), 3); ps:pause(); ps:emit(3); eq(ps:getCount(), 3); ps:start(); ps:emit(20); eq(ps:getCount(), 10)
        ps:update(2); eq(ps:getCount(), 0); ps:emit(-1); eq(ps:getCount(), 10); ps:reset(); eq(ps:getCount(), 0); eq(ps:isActive(), true)
        ps:emit(2); ps:stop(); eq(ps:getCount(), 2); ps:update(0.5); eq(ps:getCount(), 2); ps:start(); ps:setBufferSize(4); eq(ps:getCount(), 0); ps:emit(9); eq(ps:getCount(), 4)
    end)
    it("paused is not stopped, and the emitter's lifetime stops it", function()
        local ps = system()
        ps:pause(); eq(ps:isPaused(), false); eq(ps:isStopped(), true)
        ps:start(); ps:update(0.1); ps:pause(); eq(ps:isPaused(), true); eq(ps:isStopped(), false); ps:stop(); eq(ps:isPaused(), false); eq(ps:isStopped(), true)
        ps = system(); ps:setEmitterLifetime(0.3); ps:setParticleLifetime(9); ps:setEmissionRate(10)
        ps:update(0.25); eq(ps:getCount(), 2); eq(ps:isActive(), true); ps:update(0.1); eq(ps:getCount(), 3); eq(ps:isActive(), false); eq(ps:isStopped(), true)
        ps:update(1); eq(ps:getCount(), 3)
    end)
    it("emits at its rate, along the way it moved", function()
        local ps = system(4, 4)
        ps:setEmissionRate(20); ps:setParticleLifetime(9); ps:setPosition(10, 50)
        ps:update(0); eq(ps:getCount(), 0); ps:update(0.03); eq(ps:getCount(), 0); ps:update(0.03); eq(ps:getCount(), 1); box(see(ps), 8, 48, 12, 52)
        ps:moveTo(90, 50); all({ 90, 50 }, ps:getPosition()); ps:update(1)
        near(ps:getCount(), 21, 1); local b = see(ps); near(b[1], 8, 1.01); near(b[3], 90, 6)
        ps:reset(); ps:update(0.06); box(see(ps), 88, 48, 92, 52)
        ps:setPosition(20, 20); ps:reset(); ps:update(0.06); box(see(ps), 18, 18, 22, 22)
        ps = system(); ps:setParticleLifetime(9); ps:update(0.9); ps:setEmissionRate(100); ps:update(0.001); near(ps:getCount(), 0, 1)
    end)

    it("speed, direction and linear acceleration", function()
        local ps = system(); ps:setSpeed(20); ps:setDirection(math.pi / 2); ps:emit(1); ps:update(0.5); box(see(ps), 48, 58, 52, 62)
        ps:update(0.4); box(see(ps), 48, 66, 52, 70); ps:update(0.2); eq(ps:getCount(), 0); eq(see(ps), nil)
        ps = system(); ps:setLinearAcceleration(100, -60); ps:emit(1); steps(ps, 8, 0.1); box(see(ps), 84, 26.4, 88, 30.4)
    end)
    it("radial and tangential acceleration work from where the particle was emitted", function()
        local ps = system(); ps:setSpeed(100); ps:setRadialAcceleration(500); ps:emit(1); ps:update(0.1); box(see(ps), 58, 48, 62, 52)
        ps:update(0.1); box(see(ps), 73, 48, 77, 52)
        ps = system(); ps:setSpeed(100); ps:setTangentialAcceleration(1000); ps:emit(1); steps(ps, 2, 0.1); box(see(ps), 68, 58, 72, 62)
        ps:update(0.1)   -- away from the centre along (2, 1)
        box(see(ps), 78 - 10 / 5 ^ 0.5, 68 + 20 / 5 ^ 0.5, 82 - 10 / 5 ^ 0.5, 72 + 20 / 5 ^ 0.5)
    end)
    it("damping slows a particle down", function()
        local ps = system(); ps:setSpeed(200); ps:setLinearDamping(10); ps:emit(1); ps:update(0.1); box(see(ps), 58, 48, 62, 52); ps:update(0.1); box(see(ps), 63, 48, 67, 52)
    end)
    it("rotation, spin along the life, and rotation relative to the way it flies", function()
        local ps = system(40, 2); ps:emit(1); box(see(ps), 30, 49, 70, 51)
        ps = system(40, 2); ps:setRotation(math.pi / 2); ps:emit(1); box(see(ps), 49, 30, 51, 70)
        ps = system(40, 2); ps:setSpin(math.pi); ps:emit(1); ps:update(0.5); box(see(ps), 49, 30, 51, 70)
        ps = system(40, 2); ps:setSpin(0, 2 * math.pi); ps:emit(1); ps:update(0.5); box(see(ps), 49, 30, 51, 70)
        ps = system(40, 2); ps:setDirection(math.pi / 2); ps:setSpeed(20); ps:setRelativeRotation(true); ps:emit(1); box(see(ps), 49, 30, 51, 70)
        ps:update(0.5); box(see(ps), 49, 40, 51, 80); ps:setRelativeRotation(false); ps:update(0.1); box(see(ps), 30, 61, 70, 63)
        ps = system(40, 2); ps:setSpin(math.pi); ps:setSpinVariation(0); ps:setRotation(math.pi / 2); ps:emit(1); ps:update(0.5); box(see(ps), 30, 49, 70, 51)
    end)
    it("sizes run along the life, each particle on its own part of them with a variation", function()
        local ps = system(4, 4); ps:setSizes(1, 5, 1); ps:emit(1); box(see(ps), 48, 48, 52, 52)
        ps:update(0.25); box(see(ps), 44, 44, 56, 56); ps:update(0.25); box(see(ps), 40, 40, 60, 60); ps:update(0.25); box(see(ps), 44, 44, 56, 56)
        ps = system(4, 4); ps:setSizes(2, 6); ps:setSizeVariation(1); ps:emit(60); box(see(ps), 46, 46, 54, 54)
        ps:update(0.001); local b = see(ps); if b[3] < 57 or b[3] > 62.1 then fail(1, "largest right edge %g, want 57 to 62", b[3]) end
        ps = system(4, 4); ps:setSizes(3); ps:emit(1); box(see(ps), 44, 44, 56, 56)
    end)
    it("colours run along the life and multiply the current colour", function()
        local ps = system(4, 4); ps:setColors(1, 0, 0, 1, 0, 1, 0, 1); ps:emit(1); local b = see(ps); all({ 1, 0, 0 }, b[5], b[6], b[7])
        ps:update(0.5); b = see(ps); near(b[5], 0.5, 0.01); near(b[6], 0.5, 0.01); near(b[7], 0, 0.01)
        g.setColor(0.5, 1, 1, 1); b = see(ps); near(b[5], 0.25, 0.01); near(b[6], 0.5, 0.01); near((g.getColor()), 0.5); g.setColor(1, 1, 1, 1)
        ps:setColors(1, 1, 1, 1); ps:update(0.001); b = see(ps); all({ 1, 1, 1 }, b[5], b[6], b[7])
    end)
    it("quads follow one another along the life and give the centre", function()
        local ps, w, gr = system(16, 4), nil, nil
        w, gr = g.newQuad(0, 0, 4, 4, 16, 4), g.newQuad(10, 0, 6, 2, 16, 4)
        ps:setQuads(w, gr); all({ 2, 2 }, ps:getOffset()); eq(#ps:getQuads(), 2); eq(ps:getQuads()[2], gr); ps:emit(1)
        local b = see(ps); box(b, 48, 48, 52, 52); all({ 1, 1, 1 }, b[5], b[6], b[7]); ps:update(0.4); box(see(ps), 48, 48, 52, 52)
        ps:update(0.2); b = see(ps); box(b, 48, 48, 54, 50); all({ 0, 1, 0 }, b[5], b[6], b[7])
        ps:setQuads({ gr, w }); all({ 3, 1 }, ps:getOffset()); box(see(ps), 47, 49, 51, 53)
        ps:setQuads(); all({ 8, 2 }, ps:getOffset()); box(see(ps), 42, 48, 58, 52)
        ps:setOffset(0, 0); ps:setQuads(w); all({ 0, 0 }, ps:getOffset()); box(see(ps), 50, 50, 54, 54)
    end)
    it("emission areas: the box, the ellipse, their borders, turned, and outward", function()
        local function spread(area, x, y, angle, outward, speed)
            local ps = system(2, 2, 1000); ps:setEmissionArea(area, x, y, angle, outward)
            if speed then ps:setSpeed(speed) end
            ps:emit(1000); if speed then ps:update(0.1) end
            return see(ps)
        end
        box(spread("uniform", 30, 10), 19, 39, 81, 61, 1.6); box(spread("uniform", 30, 10, math.pi / 2), 39, 19, 61, 81, 1.6)
        box(spread("ellipse", 30, 10), 19, 39, 81, 61, 4); box(spread("borderellipse", 30, 10), 19, 39, 81, 61, 1.6)
        box(spread("borderrectangle", 30, 10), 19, 39, 81, 61, 1.6); box(spread("borderellipse", 10, 10, 0, true, 200), 19, 19, 81, 81, 1.6)
        local b = spread("normal", 5, 0); if b[1] > 41 or b[3] < 59 then fail(1, "a normal area of 5 covers only %g to %g", b[1], b[3]) end
        near(b[2], 49, 1.01); near(b[4], 51, 1.01)
    end)
    it("spread opens the direction to both sides", function()
        local ps = system(2, 2, 1000); ps:setSpeed(40); ps:setSpread(math.pi); ps:emit(1000); ps:update(0.5); local b = see(ps)
        near(b[1], 49, 2.6); near(b[3], 71, 1.6); near(b[2], 29, 1.6); near(b[4], 71, 1.6)
    end)
    it("a new particle is drawn over the others or under them", function()
        local function last(mode)
            local ps = system(4, 4); ps:setColors(1, 0, 0, 1, 0, 1, 0, 1); ps:setInsertMode(mode)
            ps:emit(2); ps:update(0.9); ps:emit(2)
            return see(ps)[5]
        end
        near(last("top"), 1, 0.01); near(last("bottom"), 0.1, 0.01)
        local r = last("random"); if math.abs(r - 1) > 0.01 and math.abs(r - 0.1) > 0.01 then fail(1, "red %g", r) end
    end)
    it("a clone has the settings and no particles", function()
        local ps = system(8, 4); ps:setSpeed(20); ps:setSizes(1, 2); ps:setEmitterLifetime(5); ps:emit(3); ps:update(0.5)
        local copy = ps:clone(); eq(copy:getCount(), 0); eq(ps:getCount(), 3); all({ 20, 20 }, copy:getSpeed()); all({ 1, 2 }, copy:getSizes()); eq(copy:getEmitterLifetime(), 5)
        copy:setSpeed(1); all({ 20, 20 }, ps:getSpeed()); copy:emit(1); eq(ps:getCount(), 3); eq(copy:getCount(), 1); box(see(copy), 46, 48, 54, 52)
    end)
    if env.pixels then
        it("the draw places the whole system", function()
            local ps = system(4, 4); ps:setPosition(10, 5); ps:emit(1)
            box(see(ps, 20, 30), 28, 33, 32, 37); box(see(ps, 20, 30, 0, 3, 2), 44, 36, 56, 44); box(see(ps, 60, 30, math.pi / 2), 53, 38, 57, 42)
            box(see(ps, 20, 30, 0, 2, 2, 10, 5), 16, 26, 24, 34)
        end)
    end
end
