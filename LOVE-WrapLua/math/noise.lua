-- love.math.noise with LÖVE's values: simplex noise in one and two dimensions, Perlin noise in three and four, after Stefan
-- Gustavson's noise1234 (public domain), which LÖVE uses. A world made from noise looks the same here as on a PC.

local PERM = {
    151,160,137,91,90,15,131,13,201,95,96,53,194,233,7,225,140,36,103,30,69,142,8,99,37,240,21,10,23,190,6,148,247,120,234,75,0,26,
    197,62,94,252,219,203,117,35,11,32,57,177,33,88,237,149,56,87,174,20,125,136,171,168,68,175,74,165,71,134,139,48,27,166,77,146,
    158,231,83,111,229,122,60,211,133,230,220,105,92,41,55,46,245,40,244,102,143,54,65,25,63,161,1,216,80,73,209,76,132,187,208,89,
    18,169,200,196,135,130,116,188,159,86,164,100,109,198,173,186,3,64,52,217,226,250,124,123,5,202,38,147,118,126,255,82,85,212,
    207,206,59,227,47,16,58,17,182,189,28,42,223,183,170,213,119,248,152,2,44,154,163,70,221,153,101,155,167,43,172,9,129,22,39,253,
    19,98,108,110,79,113,224,232,178,185,112,104,218,246,97,228,251,34,242,193,238,210,144,12,191,179,162,241,81,51,145,235,249,14,
    239,107,49,192,214,31,181,199,106,157,184,84,204,176,115,121,50,45,127,4,150,254,138,236,205,93,222,114,67,29,24,72,243,141,128,
    195,78,66,215,61,156,180,
}
local perm = {}
-- From 0 and twice over, so that a sum of two places needs no wrapping.
for i = 0, 511 do perm[i] = PERM[i % 256 + 1] end
-- A backend may compute the noise natively over the same table.
lv1lua.noisePermutation = perm

local floor = math.floor
local function fade(t) return t * t * t * (t * (t * 6 - 15) + 10) end
local function lerp(t, a, b) return a + t * (b - a) end

local function corner1(h, x)
    local t = 1 - x * x
    t = t * t
    h = h % 16
    return t * t * (h < 8 and 1 + h or 7 - h) * x
end
local function noise1(x)
    local i = floor(x)
    x = x - i
    return 0.395 * (corner1(perm[i % 256], x) + corner1(perm[(i + 1) % 256], x - 1))
end

local function corner2(h, x, y)
    local t = 0.5 - x * x - y * y
    if t < 0 then return 0 end
    t = t * t
    h = h % 8
    if h >= 4 then x, y = y, x end
    return t * t * ((h % 2 == 0 and x or -x) + (h % 4 < 2 and 2 * y or -2 * y))
end
local F2, G2 = 0.366025403, 0.211324865
local function noise2(x, y)
    local s = (x + y) * F2
    local i, j = floor(x + s), floor(y + s)
    local t = (i + j) * G2
    x, y = x - (i - t), y - (j - t)
    local di, dj = 0, 1
    if x > y then di, dj = 1, 0 end
    i, j = i % 256, j % 256
    return 45.23 * (corner2(perm[i + perm[j]], x, y) + corner2(perm[i + di + perm[j + dj]], x - di + G2, y - dj + G2)
        + corner2(perm[i + 1 + perm[j + 1]], x - 1 + 2 * G2, y - 1 + 2 * G2))
end

local function grad3(h, x, y, z)
    h = h % 16
    local u = h < 8 and x or y
    local v = h < 4 and y or (h == 12 or h == 14) and x or z
    return (h % 2 == 0 and u or -u) + (h % 4 < 2 and v or -v)
end
local function noise3(x, y, z)
    local i, j, k = floor(x), floor(y), floor(z)
    x, y, z = x - i, y - j, z - k
    i, j, k = i % 256, j % 256, k % 256
    local r, t = fade(z), fade(y)
    local k0, k1 = perm[k], perm[k + 1]
    local a, b, c, d = perm[j + k0], perm[j + k1], perm[j + 1 + k0], perm[j + 1 + k1]
    local function side(at, fx)
        return lerp(t, lerp(r, grad3(perm[at + a], fx, y, z), grad3(perm[at + b], fx, y, z - 1)),
            lerp(r, grad3(perm[at + c], fx, y - 1, z), grad3(perm[at + d], fx, y - 1, z - 1)))
    end
    return 0.936 * lerp(fade(x), side(i, x), side(i + 1, x - 1))
end

local function grad4(h, x, y, z, w)
    h = h % 32
    local u = h < 24 and x or y
    local v = h < 16 and y or z
    local q = h < 8 and z or w
    return (h % 2 == 0 and u or -u) + (h % 4 < 2 and v or -v) + (h % 8 < 4 and q or -q)
end
local function noise4(x, y, z, w)
    local i, j, k, l = floor(x), floor(y), floor(z), floor(w)
    x, y, z, w = x - i, y - j, z - k, w - l
    i, j, k, l = i % 256, j % 256, k % 256, l % 256
    local q, r, t = fade(w), fade(z), fade(y)
    local function alongW(di, dj, dk)
        local fx, fy, fz = x - di, y - dj, z - dk
        return lerp(q, grad4(perm[i + di + perm[j + dj + perm[k + dk + perm[l]]]], fx, fy, fz, w),
            grad4(perm[i + di + perm[j + dj + perm[k + dk + perm[l + 1]]]], fx, fy, fz, w - 1))
    end
    local function alongZ(di, dj) return lerp(r, alongW(di, dj, 0), alongW(di, dj, 1)) end
    local function alongY(di) return lerp(t, alongZ(di, 0), alongZ(di, 1)) end
    return 0.87 * lerp(fade(x), alongY(0), alongY(1))
end

-- One to four coordinates; the result is around 0 to 1.
function love.math.noise(x, y, z, w)
    local n
    if y == nil then n = noise1(x) elseif z == nil then n = noise2(x, y) elseif w == nil then n = noise3(x, y, z) else n = noise4(x, y, z, w) end
    return n * 0.5 + 0.5
end
