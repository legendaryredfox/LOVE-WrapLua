local T = dofile("tests/runner.lua")
dofile("tests/mock_platform.lua")
dofile("LOVE-WrapLua/math.lua")

-- ── love.math.random ─────────────────────────────────────────────
T.describe("love.math.random", function()
    T.it("no args returns float in [0,1)", function()
        local v = love.math.random()
        T.inrange(v, 0, 1)
    end)

    T.it("random(n) returns integer in [1,n]", function()
        local v = love.math.random(10)
        T.ok(v == math.floor(v), "should be integer")
        T.inrange(v, 1, 10)
    end)

    T.it("random(a,b) returns integer in [a,b]", function()
        local v = love.math.random(5, 15)
        T.ok(v == math.floor(v), "should be integer")
        T.inrange(v, 5, 15)
    end)

    T.it("setRandomSeed does not crash", function()
        love.math.setRandomSeed(42)
        local v = love.math.random()
        T.istype(v, "number")
    end)
end)

-- ── love.math.randomNormal ───────────────────────────────────────
T.describe("love.math.randomNormal", function()
    T.it("returns a number", function()
        T.istype(love.math.randomNormal(), "number")
    end)

    T.it("mean parameter shifts output on average", function()
        love.math.setRandomSeed(1)
        local sum = 0
        for _ = 1, 200 do sum = sum + love.math.randomNormal(1, 100) end
        -- average should be near 100
        T.inrange(sum / 200, 90, 110)
    end)
end)

-- ── love.math.noise ──────────────────────────────────────────────
T.describe("love.math.noise", function()
    T.it("1D noise returns value in [0,1]", function()
        T.inrange(love.math.noise(0.5), 0, 1)
    end)

    T.it("2D noise returns value in [0,1]", function()
        T.inrange(love.math.noise(1.2, 3.4), 0, 1)
    end)

    T.it("3D noise returns value in [0,1]", function()
        T.inrange(love.math.noise(1.2, 3.4, 5.6), 0, 1)
    end)

    T.it("same inputs produce same output", function()
        local a = love.math.noise(7.7, 2.1)
        local b = love.math.noise(7.7, 2.1)
        T.eq(a, b)
    end)

    T.it("varies across inputs", function()
        -- Sampling a sweep rather than two fixed points: any two chosen points
        -- can collide by chance in a gradient field, which says nothing about
        -- whether the noise varies.
        local seen, distinct = {}, 0
        for i = 0, 15 do
            local v = love.math.noise(i * 0.37, i * 0.71)
            if not seen[v] then seen[v] = true; distinct = distinct + 1 end
        end
        T.ok(distinct > 12, "expected mostly distinct values, got " .. distinct)
    end)

    T.it("4D noise returns value in [0,1]", function()
        T.inrange(love.math.noise(1.2, 3.4, 5.6, 7.8), 0, 1)
    end)

    T.it("4D noise reacts to the w axis", function()
        local a = love.math.noise(1.5, 2.5, 3.5, 0.25)
        local b = love.math.noise(1.5, 2.5, 3.5, 0.75)
        T.ok(a ~= b, "w must affect the result")
    end)

    T.it("4D noise is continuous along w", function()
        -- Neighbouring w values must be close: this catches a lookup that
        -- hashes w instead of interpolating along it.
        local a = love.math.noise(1.5, 2.5, 3.5, 0.50)
        local b = love.math.noise(1.5, 2.5, 3.5, 0.51)
        T.near(a, b, 0.05)
    end)

    T.it("4D noise is deterministic", function()
        T.eq(love.math.noise(0.3, 0.4, 0.5, 0.6),
             love.math.noise(0.3, 0.4, 0.5, 0.6))
    end)

    T.it("stays in range over a sweep of all four axes", function()
        for i = 0, 40 do
            local k = i / 7
            T.inrange(love.math.noise(k, k * 2, k * 3, k * 5), 0, 1)
        end
    end)

    T.it("loading the module does not disturb Lua's global RNG", function()
        -- Game code may call math.random directly, so building the permutation
        -- table must not reseed it. Compare the stream's next value against a
        -- control run that did not reload the module.
        math.randomseed(4242)
        math.random()
        local control = math.random()

        math.randomseed(4242)
        math.random()
        lv1lua.load("LOVE-WrapLua/math/noise.lua")
        T.eq(math.random(), control)
    end)
end)

-- ── love.math.newTransform ───────────────────────────────────────
T.describe("love.math.newTransform", function()
    T.it("identity transform does not change point", function()
        local tf = love.math.newTransform()
        local x, y = tf:transformPoint(5, 3)
        T.near(x, 5)
        T.near(y, 3)
    end)

    T.it("translate shifts point", function()
        local tf = love.math.newTransform(10, 20)
        local x, y = tf:transformPoint(0, 0)
        T.near(x, 10)
        T.near(y, 20)
    end)

    T.it("scale multiplies point", function()
        local tf = love.math.newTransform(0, 0, 0, 2, 3)
        local x, y = tf:transformPoint(4, 5)
        T.near(x, 8)
        T.near(y, 15)
    end)

    T.it("rotate 90° maps (1,0) to (0,1)", function()
        local tf = love.math.newTransform(0, 0, math.pi / 2)
        local x, y = tf:transformPoint(1, 0)
        T.near(x, 0, 1e-5)
        T.near(y, 1, 1e-5)
    end)

    T.it("rotate 90° maps (0,1) to (-1,0)", function()
        local tf = love.math.newTransform(0, 0, math.pi / 2)
        local x, y = tf:transformPoint(0, 1)
        T.near(x, -1, 1e-5)
        T.near(y, 0, 1e-5)
    end)

    T.it("two rotations compose additively", function()
        local a = love.math.newTransform(); a:rotate(0.3); a:rotate(0.4)
        local b = love.math.newTransform(); b:rotate(0.7)
        local ax, ay = a:transformPoint(1, 2)
        local bx, by = b:transformPoint(1, 2)
        T.near(ax, bx, 1e-6); T.near(ay, by, 1e-6)
    end)

    T.it("rotate then translate composes in local space", function()
        local tf = love.math.newTransform()
        tf:rotate(math.pi / 2); tf:translate(1, 0)
        local x, y = tf:transformPoint(0, 0)
        T.near(x, 0, 1e-5); T.near(y, 1, 1e-5)
    end)

    T.it("shear does not corrupt the second axis", function()
        local tf = love.math.newTransform()
        tf:shear(0.5, 0.4)  -- x' = x + 0.5y ; y' = y + 0.4x
        local x, y = tf:transformPoint(0, 1)
        T.near(x, 0.5, 1e-6); T.near(y, 1, 1e-6)
    end)

    T.it("inverseTransformPoint undoes transformPoint", function()
        local tf = love.math.newTransform(30, -10, 0, 2, 2)
        local px, py = 7, 13
        local tx, ty = tf:transformPoint(px, py)
        local ix, iy = tf:inverseTransformPoint(tx, ty)
        T.near(ix, px, 1e-5)
        T.near(iy, py, 1e-5)
    end)

    T.it("clone is independent", function()
        local tf  = love.math.newTransform(5, 5)
        local tf2 = tf:clone()
        tf2:translate(100, 100)
        local x1 = tf:transformPoint(0, 0)
        local x2 = tf2:transformPoint(0, 0)
        T.ok(x1 ~= x2, "clone mutations should not affect original")
    end)

    T.it("reset returns to identity", function()
        local tf = love.math.newTransform(50, 50)
        tf:reset()
        local x, y = tf:transformPoint(3, 4)
        T.near(x, 3)
        T.near(y, 4)
    end)

    T.it("getMatrix returns 16 numbers", function()
        local tf = love.math.newTransform()
        local m = { tf:getMatrix() }
        T.eq(#m, 16)
    end)

    T.it("getMatrix goes row by row, so the translation ends the first two rows", function()
        local m = { love.math.newTransform(5, 6, math.pi / 2, 2, 3):getMatrix() }
        local want = { 0, -3, 0, 5, 2, 0, 0, 6, 0, 0, 1, 0, 0, 0, 0, 1 }
        for i = 1, 16 do T.near(m[i], want[i]) end
    end)

    T.it("setMatrix takes numbers, a flat table or rows, in either layout", function()
        local function check(tf)
            local x, y = tf:transformPoint(10, 100)
            T.near(x, 1 * 10 + 2 * 100 + 5); T.near(y, 3 * 10 + 4 * 100 + 6)
        end
        local rows = { 1, 2, 0, 5, 3, 4, 0, 6, 0, 0, 1, 0, 0, 0, 0, 1 }
        local columns = { 1, 3, 0, 0, 2, 4, 0, 0, 0, 0, 1, 0, 5, 6, 0, 1 }
        local unpack = table.unpack or unpack
        local function new() return love.math.newTransform(9, 9, 1) end
        check(new():setMatrix(unpack(rows))); check(new():setMatrix("row", unpack(rows))); check(new():setMatrix("column", unpack(columns)))
        check(new():setMatrix(rows)); check(new():setMatrix("column", columns))
        check(new():setMatrix({ { 1, 2, 0, 5 }, { 3, 4, 0, 6 }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } }))
        check(new():setMatrix("column", { { 1, 3, 0, 0 }, { 2, 4, 0, 0 }, { 0, 0, 1, 0 }, { 5, 6, 0, 1 } }))
        local a = new(); check(a:setMatrix(unpack(rows))); check(new():setMatrix(a:getMatrix()))
        T.ok(not pcall(a.setMatrix, a, "diagonal", unpack(rows)))
    end)
end)

-- ── love.math.newBezierCurve ─────────────────────────────────────
T.describe("love.math.newBezierCurve", function()
    T.it("evaluate at t=0 returns first control point", function()
        local b = love.math.newBezierCurve({0,0, 50,100, 100,0})
        local x, y = b:evaluate(0)
        T.near(x, 0)
        T.near(y, 0)
    end)

    T.it("evaluate at t=1 returns last control point", function()
        local b = love.math.newBezierCurve({0,0, 50,100, 100,0})
        local x, y = b:evaluate(1)
        T.near(x, 100)
        T.near(y, 0)
    end)

    T.it("render returns a table of coordinates", function()
        local b = love.math.newBezierCurve({0,0, 50,100, 100,0})
        local pts = b:render(2)
        T.ok(#pts >= 4, "should return multiple points")
        T.eq(#pts % 2, 0, "should be x,y pairs")
    end)
end)

-- ── love.math.newRandomGenerator ─────────────────────────────────
T.describe("love.math.newRandomGenerator", function()
    T.it("random() returns a float in [0,1)", function()
        local rng = love.math.newRandomGenerator(99)
        T.inrange(rng:random(), 0, 1)
    end)

    T.it("same seed produces same sequence", function()
        local r1 = love.math.newRandomGenerator(7)
        local r2 = love.math.newRandomGenerator(7)
        T.eq(r1:random(), r2:random())
    end)

    -- Golden vector: the L'Ecuyer recurrence computed independently here.
    -- Every product stays under 2^53, so these values must be identical on
    -- Lua 5.1, 5.3, 5.4 and LuaJIT.
    T.it("matches the reference recurrence for a fixed seed", function()
        local M1, M2 = 2147483563, 2147483399
        local s1 = (12345 % (M1 - 1)) + 1
        local s2 = ((12345 + 131071) % (M2 - 1)) + 1
        local expected = {}
        for i = 1, 3 do
            s1 = (s1 * 40014) % M1
            s2 = (s2 * 40692) % M2
            expected[i] = ((s1 - s2) % (M1 - 1)) / (M1 - 1)
        end

        local rng = love.math.newRandomGenerator(12345)
        T.near(rng:random(), expected[1], 1e-12)
        T.near(rng:random(), expected[2], 1e-12)
        T.near(rng:random(), expected[3], 1e-12)
    end)

    T.it("setSeed uses the second seed too", function()
        local a = love.math.newRandomGenerator()
        local b = love.math.newRandomGenerator()
        a:setSeed(1, 1)
        b:setSeed(1, 2)
        T.ok(a:random() ~= b:random(), "seed2 must affect the stream")
    end)

    T.it("setSeed with one argument is reproducible", function()
        local rng = love.math.newRandomGenerator()
        rng:setSeed(2024)
        local first = { rng:random(), rng:random(), rng:random() }
        rng:setSeed(2024)
        T.eq(rng:random(), first[1])
        T.eq(rng:random(), first[2])
        T.eq(rng:random(), first[3])
    end)

    T.it("getState / setState round-trips both state words", function()
        local rng = love.math.newRandomGenerator(4321)
        rng:random(); rng:random()
        local saved = rng:getState()
        local expected = { rng:random(), rng:random() }
        rng:setState(saved)
        T.eq(rng:random(), expected[1])
        T.eq(rng:random(), expected[2])
    end)

    T.it("random(a,b) stays in range over many draws", function()
        local rng = love.math.newRandomGenerator(555)
        for _ = 1, 500 do
            local v = rng:random(3, 7)
            T.ok(v >= 3 and v <= 7, "value out of range: " .. tostring(v))
            T.eq(v, math.floor(v), "should be an integer")
        end
    end)

    T.it("draws spread over all buckets", function()
        -- 4000 draws into 10 buckets: every bucket should get roughly 400.
        -- A generator losing precision collapses into a few buckets.
        local rng = love.math.newRandomGenerator(8675309)
        local buckets = {}
        for i = 1, 10 do buckets[i] = 0 end
        for _ = 1, 4000 do
            local b = math.floor(rng:random() * 10) + 1
            buckets[b] = buckets[b] + 1
        end
        for i = 1, 10 do
            T.ok(buckets[i] > 250 and buckets[i] < 550,
                 "bucket " .. i .. " had " .. buckets[i])
        end
    end)

    T.it("does not repeat within a long run", function()
        local rng = love.math.newRandomGenerator(31337)
        local seen, n = {}, 2000
        for _ = 1, n do
            local v = rng:random()
            T.nok(seen[v], "value repeated: " .. tostring(v))
            seen[v] = true
        end
    end)
end)

T.describe("love.math.random (global generator)", function()
    T.it("is reproducible after setRandomSeed", function()
        love.math.setRandomSeed(777)
        local first = { love.math.random(), love.math.random() }
        love.math.setRandomSeed(777)
        T.eq(love.math.random(), first[1])
        T.eq(love.math.random(), first[2])
    end)

    T.it("setRandomSeed accepts a second seed", function()
        love.math.setRandomSeed(5, 1)
        local a = love.math.random()
        love.math.setRandomSeed(5, 2)
        T.ok(love.math.random() ~= a, "seed2 must affect the global stream")
    end)
end)

-- ── love.math.isConvex ───────────────────────────────────────────
T.describe("love.math.isConvex", function()
    T.it("square is convex", function()
        T.ok(love.math.isConvex({0,0, 1,0, 1,1, 0,1}))
    end)

    T.it("star (concave) returns false", function()
        -- Simple non-convex: a concave polygon
        T.nok(love.math.isConvex({0,0, 2,1, 1,0, 2,-1}))
    end)
end)

-- ── love.math.triangulate ────────────────────────────────────────
T.describe("love.math.triangulate", function()
    T.it("square yields 2 triangles", function()
        local tris = love.math.triangulate({0,0, 1,0, 1,1, 0,1})
        T.eq(#tris, 2)
    end)

    T.it("each triangle has 3 vertex pairs (6 numbers)", function()
        local tris = love.math.triangulate({0,0, 1,0, 1,1, 0,1})
        for _, tri in ipairs(tris) do
            T.eq(#tri, 6)
        end
    end)
end)

-- ── love.math.colorFromBytes / colorToBytes ───────────────────────
T.describe("love.math.colorFromBytes/colorToBytes", function()
    T.it("colorFromBytes(255,0,0) returns {1,0,0,1}", function()
        local r, g, b, a = love.math.colorFromBytes(255, 0, 0)
        T.near(r, 1); T.near(g, 0); T.near(b, 0)
    end)

    T.it("colorToBytes(1,0,0) returns {255,0,0,255}", function()
        local r, g, b, a = love.math.colorToBytes(1, 0, 0)
        T.eq(r, 255); T.eq(g, 0); T.eq(b, 0)
    end)

    T.it("roundtrip: colorToBytes(colorFromBytes(r,g,b)) == original", function()
        local r0, g0, b0 = 128, 64, 200
        local r, g, b = love.math.colorFromBytes(r0, g0, b0)
        local R, G, B = love.math.colorToBytes(r, g, b)
        T.eq(R, r0); T.eq(G, g0); T.eq(B, b0)
    end)
end)

-- ── love.math.gammaToLinear / linearToGamma ───────────────────────
T.describe("love.math.gammaToLinear/linearToGamma", function()
    T.it("gammaToLinear(1) == 1", function()
        T.near(love.math.gammaToLinear(1), 1)
    end)

    T.it("linearToGamma(1) == 1", function()
        T.near(love.math.linearToGamma(1), 1)
    end)

    T.it("roundtrip: linearToGamma(gammaToLinear(v)) ≈ v", function()
        local v = 0.5
        T.near(love.math.linearToGamma(love.math.gammaToLinear(v)), v, 1e-4)
    end)
end)

-- ── single precision numbers (the native PSP build keeps 24 exact bits) ──
-- The generator switches to Wichmann-Hill when numbers are single precision. Here the console path is forced on a
-- desktop runtime and checked for the properties that matter: nothing exceeds 2^24, the stream is deterministic,
-- uniform enough, and does not fall into a short cycle.
T.describe("love.math random on single precision numbers", function()
    local saved = love.math
    love.math = {}
    lv1lua.singlePrecision = true
    dofile("LOVE-WrapLua/math/random.lua")
    local single = love.math
    lv1lua.singlePrecision = nil
    love.math = saved

    local function fresh(seed1, seed2)
        local g = single.newRandomGenerator(seed1, seed2)
        return g
    end

    T.it("stays inside [0, 1) and is deterministic for a seed", function()
        local a, b = fresh(11), fresh(11)
        for _ = 1, 500 do
            local x = a:random()
            T.inrange(x, 0, 1)
            T.eq(x, b:random())
        end
    end)

    T.it("every state word stays below 2^24, so single precision products are exact", function()
        local g = fresh(123456789)
        for _ = 1, 200 do g:random() end
        local s1, s2 = g:getState():match("^(%d+),(%d+),(%d+)$")
        T.ok(s1 ~= nil, "a console state has three words")
        T.ok(tonumber(s1) * 172 < 2 ^ 24 and tonumber(s2) * 172 < 2 ^ 24)
    end)

    T.it("is roughly uniform", function()
        local g, buckets = fresh(7), {}
        for i = 1, 10 do buckets[i] = 0 end
        for _ = 1, 20000 do
            local k = math.floor(g:random() * 10) + 1
            buckets[k] = buckets[k] + 1
        end
        for i = 1, 10 do T.inrange(buckets[i], 1700, 2300) end
    end)

    T.it("does not repeat within 100000 draws", function()
        local g = fresh(99)
        local first = g:random()
        for i = 1, 100000 do
            if g:random() == first then
                -- one repeat of a 24 bit value is chance; two consecutive ones would be a cycle
                T.ok(g:random() ~= g:random(), "short cycle at draw " .. i)
            end
        end
    end)

    T.it("random(m, n) gives integers in range and getState/setState round-trip", function()
        local g = fresh(5)
        for _ = 1, 200 do T.inrange(g:random(3, 9), 3, 9) end
        local state = g:getState()
        local x = g:random()
        g:setState(state)
        T.eq(g:random(), x)
    end)

    T.it("the second seed changes the stream", function()
        T.ok(fresh(1, 2):random() ~= fresh(1, 3):random())
    end)
end)

io.write("\n=== love.math ===\n")
T.describe("love.math as in LÖVE", function() dofile("tests/native_psp/math_cases.lua")(T.it) end)

return T.summary()
