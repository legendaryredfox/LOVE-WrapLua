-- love.math, as cases that hold in LÖVE 11.5 and on every backend.
-- Returns function(it, exact): it(name, fn) runs a case, and exact says that the random numbers are LÖVE's own, as on the native engine.
return function(it, exact)
    local m, unpack = love.math, table.unpack or unpack
    local SINGLE = 2 ^ 24 + 1 == 2 ^ 24
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got, n = { ... }, select("#", ...)
        if n ~= #want then fail(2, "want %d values, got %d", #want, n) end
        for i = 1, #want do
            local near = type(want[i]) == "number" and type(got[i]) == "number" and math.abs(got[i] - want[i]) <= 0.00001 * math.max(1, math.abs(want[i]))
            if want[i] ~= got[i] and not near then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end
        end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function triangles(...)
        local list = m.triangulate(...)
        for i, t in ipairs(list) do
            for k = 1, 6 do t[k] = ("%g"):format(t[k]) end
            list[i] = table.concat(t, ",")
        end
        return table.concat(list, " ")
    end

    it("triangulate cuts a polygon as LÖVE does", function()
        eq(triangles({ 0, 0, 4, 0, 4, 4, 0, 4 }), "0,0,4,0,4,4 0,0,4,4,0,4"); eq(triangles({ 0, 0, 0, 4, 4, 4, 4, 0 }), "4,4,0,4,0,0 4,4,0,0,4,0")
        eq(triangles(0, 0, 4, 0, 4, 4), "0,0,4,0,4,4"); eq(triangles({ 0, 0, 2, 0, 4, 0, 4, 4, 0, 4 }), "0,0,2,0,4,0 0,0,4,0,4,4 0,0,4,4,0,4")
        eq(triangles({ 0, 0, 4, 0, 4, 4, 2, 1, 0, 4 }), "4,0,4,4,2,1 2,1,0,4,0,0 2,1,0,0,4,0")
        eq(triangles({ 0, 4, 2, 1, 4, 4, 4, 0, 0, 0 }), "2,1,0,4,0,0 2,1,0,0,4,0 2,1,4,0,4,4")
        eq(triangles({ 0, 0, 4, 0, 8, 0, 12, 0 }), "0,0,4,0,8,0 0,0,8,0,12,0"); eq(triangles({ 0, 0, 0, 0, 4, 0, 4, 4 }), "0,0,0,0,4,0 0,0,4,0,4,4")
        refuses("Need at least 3 vertices to triangulate", m.triangulate, { 0, 0, 1, 1 })
        refuses("number expected", m.triangulate, { 0, 0, 4, 0, 4 }); refuses("number expected", m.triangulate, "x")
    end)
    it("isConvex takes corners on a line and any direction", function()
        for _, case in ipairs({ { true, 0, 0, 4, 0, 4, 4, 0, 4 }, { true, 0, 4, 4, 4, 4, 0, 0, 0 }, { true, 0, 0, 2, 0, 4, 0, 4, 4, 0, 4 },
            { false, 0, 0, 4, 0, 4, 4, 2, 1, 0, 4 }, { false, 0, 0, 1, 1 }, { true, 0, 0, 4, 0, 8, 0 }, { false, 0, 0, 4, 0, 8, 0, 8, 8, 4, 2, 0, 8 } }) do
            local want = table.remove(case, 1)
            eq(m.isConvex(case), want); eq(m.isConvex(unpack(case)), want)
        end
        refuses("number expected", m.isConvex, { 0, 0, 1 }); refuses("number expected", m.isConvex, "x")
    end)
    it("a seed or a state gives the same numbers again", function()
        local r = m.newRandomGenerator(5)
        eq(r:type(), "RandomGenerator"); eq(r:typeOf("Object"), true)
        local state, first = r:getState(), { r:random(), r:random(6), r:random(-3, 3), r:randomNormal(2, 5) }
        for i = 1, 100 do
            local v, whole = r:random(), r:random(3, 7)
            if not (v >= 0 and v < 1) then fail(1, "%g at %d", v, i) end
            if whole < 3 or whole > 7 or whole % 1 ~= 0 then fail(1, "%g at %d", whole, i) end
        end
        r:setState(state); all(first, r:random(), r:random(6), r:random(-3, 3), r:randomNormal(2, 5))
        r:setSeed(5); all(first, r:random(), r:random(6), r:random(-3, 3), r:randomNormal(2, 5))
        m.setRandomSeed(7); local a = m.random(); state = m.getRandomState(); local b = m.random(1000)
        m.setRandomState(state); eq(m.random(1000), b); m.setRandomSeed(7); eq(m.random(), a)
    end)
    it("noise has LÖVE's values", function()
        for _, p in ipairs({ { -1.73, 40.61, 16.9, 0.23, 0.268711, 0.527549, 0.472310, 0.648681 }, { -0.36, 41.22, 3.8, 0.46, 0.250326, 0.805122, 0.619365, 0.562190 },
            { 1.01, 41.83, -9.3, 0.69, 0.501974, 0.575724, 0.475317, 0.458819 }, { 2.38, 42.44, -22.4, 0.92, 0.489903, 0.519540, 0.435128, 0.790415 },
            { 3.75, 43.05, -35.5, 1.15, 0.592716, 0.045677, 0.513339, 0.701542 }, { 5.12, 43.66, -48.6, 1.38, 0.319287, 0.423009, 0.500980, 0.376521 } }) do
            for n = 1, 4 do
                local got = m.noise(unpack(p, 1, n))
                if math.abs(got - p[4 + n]) > 0.0002 then fail(1, "%d numbers from %g: want %g, got %g", n, p[1], p[4 + n], got) end
            end
        end
        all({ 0.5, 0.5, 0.5 }, m.noise(0), m.noise(3), m.noise(1, 2, 3)); eq(m.noise(0.3, 0.7, nil), m.noise(0.3, 0.7))
        eq(pcall(m.noise), false); eq(pcall(m.noise, "x"), false)
    end)
    if not exact then return end
    it("the random numbers are LÖVE's", function()
        local r = m.newRandomGenerator()
        all({ 3418323524, 20529293 }, r:getSeed()); eq(r:getState(), "0x0c2ea4bab1fa6908")
        all({ 0.689803867, 0.516258059, 4, 441, 6.5, 1, 4 }, r:random(), r:random(), r:random(6), r:random(-3, 1000), r:random(0.5, 9.25), r:random(0), r:random(5, 1))
        r = m.newRandomGenerator(42)
        all({ 42, 0 }, r:getSeed()); eq(r:getState(), "0x0f3db82f1e7b6f7a")
        all({ 63, 83, 22, 333281, 4.84191959e+11 }, r:random(100), r:random(100), r:random(100), r:random(1000000), r:random(1, 2 ^ 40))
        all({ 0.784452059, 5.90993841, 0.412352389 }, r:randomNormal(), r:randomNormal(2, 5), r:randomNormal(1, 0)); eq(r:getState(), "0xb9f2d09bdf76a799")
        r:setSeed(1, 2); all({ 1, 2 }, r:getSeed()); eq(r:getState(), "0xf8627d4b12707c80"); eq(r:random(1000), 370)
        if not SINGLE then r:setSeed(2 ^ 33 + 5); all({ 5, 2 }, r:getSeed()); eq(r:getState(), "0xe6863e946eb7feeb") end
        r:setSeed(-1); all({ 4294967295, 4294967295 }, r:getSeed()); eq(r:getState(), "0x1f89206e3f8ec794")
        r:setSeed(1.75); all({ 1, 0 }, r:getSeed()); eq(r:getState(), "0x5bca7c69b794f8ce")
        r:setState("0x1"); eq(r:getState(), "0x0000000000000001"); eq(r:random(1000), 281); eq(r:getState(), "0x0000000002000001")
        m.setRandomSeed(42)
        all({ 63, 83, 22 }, m.random(100), m.random(100), m.random(100)); all({ 42, 0 }, m.getRandomSeed()); eq(m.getRandomState(), "0x30e0781b3243a69f")
        all({ -0.329522823 }, m.randomNormal(1, 0))
    end)
    it("wrong seeds, states and ranges raise", function()
        local r = m.newRandomGenerator()
        for _, state in ipairs({ "nope", "0x", "0xzz", "12" }) do refuses("Invalid random state: " .. state, r.setState, r, state) end
        refuses("invalid random seed", r.setSeed, r, 0 / 0); refuses("number expected", r.setSeed, r, "x"); refuses("number expected", r.setSeed, r)
        refuses("bad argument #1 to 'random' (number expected)", r.random, r, "3"); refuses("bad argument #2 to 'random' (number expected)", r.random, r, {}, 1)
        refuses("bad argument #1 to 'random' (number expected)", m.random, "x"); eq(pcall(r.random, r, 1, {}), false); eq(pcall(r.random), false)
        refuses("number expected", m.newRandomGenerator, "x")
    end)
end
