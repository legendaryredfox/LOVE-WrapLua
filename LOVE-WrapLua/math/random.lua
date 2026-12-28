-- love.math: randomness.
--
-- The generator is L'Ecuyer's combined multiple recursive generator: two
-- Lehmer streams with different prime moduli, combined by subtraction.
--
--   s1 = s1 * 40014 mod 2147483563
--   s2 = s2 * 40692 mod 2147483399
--   z  = (s1 - s2) mod (m1 - 1)
--
-- Why this one:
--   * Every intermediate product stays below 2^53 (the largest is about
--     8.6e13), so it is exact in a double and gives the *same* sequence on
--     Lua 5.1, 5.3, 5.4 and LuaJIT. A 32-bit LCG (state * 1103515245)
--     overflows that range and gives a different stream per Lua version.
--   * It needs no bitwise operators, which the console SDKs' Lua 5.1 lacks.
--   * It has two independent state words, so LÖVE's setSeed(low, high) can
--     actually use both instead of dropping the second.
--   * Period is about 2.3e18.

-- Where Lua numbers are single precision (the native PSP build: 24 exact bits), the products above are not exact
-- and the stream degenerates, so a Wichmann-Hill generator takes over: three Lehmer streams whose products all
-- stay below 2^24, combined as the fractional part of the sum of their ratios. Period about 7e12.
local EXACT53 = ((2 ^ 52 + 1) - 2 ^ 52) == 1
if lv1lua.singlePrecision ~= nil then EXACT53 = not lv1lua.singlePrecision end   -- tests force the console path

local M1, M2 = 2147483563, 2147483399
local A1, A2 = 40014, 40692
local M3, A3 = 30323, 170
if not EXACT53 then M1, M2, A1, A2 = 30269, 30307, 171, 172 end

local function _normaliseSeed(seed, modulus)
    seed = math.floor(math.abs(tonumber(seed) or 0))
    -- 0 is a fixed point of a Lehmer stream, so it must never be a seed.
    return (seed % (modulus - 1)) + 1
end

-- Builds the state. A missing second seed is derived from the first, so a
-- single-seed call is still fully deterministic.
local function _seedState(seed1, seed2)
    seed1 = tonumber(seed1) or os.time()
    if seed2 == nil then
        -- Offset the first seed by a prime so the two streams do not start in
        -- lockstep (which would make z small for the first few draws).
        seed2 = math.floor(seed1) + 131071
    end
    local s3
    if not EXACT53 then s3 = _normaliseSeed(math.floor(seed1) + math.floor(seed2) + 8191, M3) end
    return _normaliseSeed(seed1, M1), _normaliseSeed(seed2, M2), s3
end

-- One generator instance. Everything below is built on top of this.
local function _newState(seed1, seed2)
    local s = {}
    s.s1, s.s2, s.s3 = _seedState(seed1, seed2)
    return s
end

-- Advances the state and returns a float in [0, 1).
local function _nextFloat(s)
    s.s1 = (s.s1 * A1) % M1
    s.s2 = (s.s2 * A2) % M2
    if not EXACT53 then
        s.s3 = (s.s3 * A3) % M3
        local u = s.s1 / M1 + s.s2 / M2 + s.s3 / M3
        return u - math.floor(u)
    end
    local z = (s.s1 - s.s2) % (M1 - 1)
    return z / (M1 - 1)
end

-- LÖVE's three call forms: random(), random(max), random(min, max).
local function _next(s, a, b)
    local r = _nextFloat(s)
    if not a then return r end
    if not b then a, b = 1, a end
    return math.floor(r * (b - a + 1)) + a
end

local function _normal(s, stddev, mean)
    stddev = stddev or 1
    mean   = mean   or 0
    -- Box-Muller transform.
    local u1 = _nextFloat(s)
    local u2 = _nextFloat(s)
    if u1 == 0 then u1 = 1e-10 end
    local z = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
    return z * stddev + mean
end

-- ── the global generator (love.math.*) ───────────────────────────
-- LÖVE keeps one built-in generator behind love.math.random; it is independent
-- of Lua's own math.random, whose algorithm differs between Lua versions.
local _global = _newState(os.time())

function love.math.setRandomSeed(seed, seed2)
    _global.s1, _global.s2, _global.s3 = _seedState(seed, seed2)
    -- Keep Lua's RNG in step for any game code that calls math.random directly.
    math.randomseed(math.floor(tonumber(seed) or 0))
end

function love.math.random(a, b)
    return _next(_global, a, b)
end

function love.math.randomNormal(stddev, mean)
    return _normal(_global, stddev, mean)
end

-- ── RandomGenerator objects ──────────────────────────────────────
-- The state words are fields of the object, so a backend can put a faster method in the class.
local RandomGenerator = lv1lua.util.class("RandomGenerator")

function love.math.newRandomGenerator(seed1, seed2)
    return setmetatable(_newState(seed1, seed2), RandomGenerator)
end

function RandomGenerator:setSeed(seed1, seed2)
    self.s1, self.s2, self.s3 = _seedState(seed1, seed2)
end

function RandomGenerator:getSeed()
    return self.s1, self.s2
end

RandomGenerator.random = _next
RandomGenerator.randomNormal = _normal

-- Both state words have to survive a round-trip, so the state is a pair.
function RandomGenerator:getState()
    if self.s3 then return self.s1 .. "," .. self.s2 .. "," .. self.s3 end
    return self.s1 .. "," .. self.s2
end

function RandomGenerator:setState(str)
    local a, b, c = tostring(str):match("^(%-?%d+),(%-?%d+),?(%-?%d*)$")
    if a then
        -- Restore verbatim (a saved state is already in range); only guard
        -- against the zero fixed point.
        self.s1 = tonumber(a) % M1
        self.s2 = tonumber(b) % M2
        if self.s1 == 0 then self.s1 = 1 end
        if self.s2 == 0 then self.s2 = 1 end
        if not EXACT53 then
            self.s3 = (tonumber(c) or (self.s1 + self.s2)) % M3
            if self.s3 == 0 then self.s3 = 1 end
        end
    else
        -- Older saves stored a single number.
        local n = tonumber(str)
        if n then self.s1, self.s2, self.s3 = _seedState(n) end
    end
end

function love.math.getRandomSeed() return RandomGenerator.getSeed(_global) end
function love.math.getRandomState() return RandomGenerator.getState(_global) end
function love.math.setRandomState(state) RandomGenerator.setState(_global, state) end
