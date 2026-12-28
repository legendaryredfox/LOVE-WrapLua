-- love.math: polygon helpers, by LÖVE's own rules, so that the triangles come out the same and in the same order.

-- The corners of a polygon given as a table or as numbers.
local function corners(name, first, ...)
    local flat = type(first) == "table" and first or { first, ... }
    local xs, ys, n = {}, {}, 0
    for i = 1, #flat, 2 do
        local x, y = tonumber(flat[i]), tonumber(flat[i + 1])
        if not (x and y) then
            local at = x and i + 1 or i
            error(("bad argument #%d to '%s' (number expected, got %s)"):format(at, name, type(flat[at])), 3)
        end
        n = n + 1
        xs[n], ys[n] = x, y
    end
    return xs, ys, n
end

-- True when all corners turn the same way; corners on a straight line turn neither way.
function love.math.isConvex(...)
    local xs, ys, n = corners("isConvex", ...)
    if n < 3 then return false end
    local px, py = xs[n] - xs[n - 1], ys[n] - ys[n - 1]
    local winding, from
    from = n
    for to = 1, n do
        local qx, qy = xs[to] - xs[from], ys[to] - ys[from]
        local turn = px * qy - py * qx
        winding = winding or turn
        if turn * winding < 0 then return false end
        px, py, from = qx, qy, to
    end
    return true
end

-- det(b - a, c - a) >= 0
local function turnsLeft(xs, ys, a, b, c)
    return (xs[b] - xs[a]) * (ys[c] - ys[a]) - (ys[b] - ys[a]) * (xs[c] - xs[a]) >= 0
end
-- p and a are on the same side of the line from c to d, or on it
local function sameSide(xs, ys, p, a, c, d)
    local dx, dy = xs[d] - xs[c], ys[d] - ys[c]
    return (dx * (ys[p] - ys[c]) - dy * (xs[p] - xs[c])) * (dx * (ys[a] - ys[c]) - dy * (xs[a] - xs[c])) >= 0
end

-- Ear clipping (Kong): cut off a corner that turns outwards and holds none of the corners that turn inwards.
function love.math.triangulate(...)
    local xs, ys, n = corners("triangulate", ...)
    if n < 3 then error("Need at least 3 vertices to triangulate", 2) end
    local triangles = {}
    local function cut(a, b, c) triangles[#triangles + 1] = { xs[a], ys[a], xs[b], ys[b], xs[c], ys[c] } end
    if n == 3 then cut(1, 2, 3) return triangles end

    local after, before, leftmost = {}, {}, 1
    for i = 1, n do
        if xs[i] < xs[leftmost] or (xs[i] == xs[leftmost] and ys[i] < ys[leftmost]) then leftmost = i end
        after[i], before[i] = i % n + 1, (i - 2) % n + 1
    end
    if not turnsLeft(xs, ys, before[leftmost], leftmost, after[leftmost]) then after, before = before, after end
    local inward = {}
    for i = 1, n do
        if not turnsLeft(xs, ys, before[i], i, after[i]) then inward[i] = true end
    end
    local function isEar(a, b, c)
        if not turnsLeft(xs, ys, a, b, c) then return false end
        for p in pairs(inward) do
            if p ~= a and p ~= b and p ~= c and sameSide(xs, ys, p, a, b, c) and sameSide(xs, ys, p, b, a, c)
                and sameSide(xs, ys, p, c, a, b) then return false end
        end
        return true
    end

    local left, at, skipped = n, 2, 0
    while left > 3 do
        local a, c = before[at], after[at]
        if isEar(a, at, c) then
            cut(a, at, c)
            after[a], before[c], inward[at] = c, a, nil
            left, skipped = left - 1, 0
        else
            skipped = skipped + 1
            if skipped > left then error("Cannot triangulate polygon.", 2) end
        end
        at = c
    end
    cut(before[at], at, after[at])
    return triangles
end
