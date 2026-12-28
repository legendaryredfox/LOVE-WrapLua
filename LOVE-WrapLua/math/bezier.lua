-- love.math.newBezierCurve. The control points are one flat array, x and y in turn, in _pts.

local cos, sin, floor = math.cos, math.sin, math.floor

local BezierCurve = lv1lua.util.class("BezierCurve")

local function curve(points) return setmetatable({ _pts = points }, BezierCurve) end

-- newBezierCurve(x1, y1, x2, y2, ...) or a table of them
function love.math.newBezierCurve(...)
    local first = ...
    local source, points = type(first) == "table" and first or { ... }, {}
    for i = 1, #source + #source % 2 do
        points[i] = tonumber(source[i])
        if not points[i] then
            error(("bad argument #%d to 'newBezierCurve' (number expected, got %s)"):format(i, source[i] == nil and "no value" or type(source[i])), 2)
        end
    end
    return curve(points)
end

local function atLeastTwo(points)
    if #points < 4 then error("Invalid Bezier curve: Not enough control points.", 3) end
end

-- One step of de Casteljau: every point of p moves a part t of the way to the next one; the last of the n points is left over.
local function step(p, n, t)
    for i = 1, n * 2 - 2 do p[i] = p[i] + (p[i + 2] - p[i]) * t end
end

-- the control points of the curve before t and of the one after it
local function split(points, t)
    local p, n, left, right = {}, #points / 2, {}, {}
    for i = 1, n * 2 do p[i] = points[i] end
    for k = n, 1, -1 do
        local at = (n - k) * 2
        left[at + 1], left[at + 2] = p[1], p[2]
        right[k * 2 - 1], right[k * 2] = p[k * 2 - 1], p[k * 2]
        step(p, k, t)
    end
    return left, right
end

-- Appends the points of the curve cut in half `depth` times. Both halves have the point they meet in, so all but the first leave out theirs.
local function subdivide(points, depth, out)
    if depth <= 0 then
        for i = #out == 0 and 1 or 3, #points do out[#out + 1] = points[i] end
        return out
    end
    local left, right = split(points, 0.5)
    subdivide(left, depth - 1, out)
    return subdivide(right, depth - 1, out)
end

function BezierCurve:render(depth)
    atLeastTwo(self._pts)
    return subdivide(self._pts, depth or 5, {})
end

-- The part of the points render gives between two places on the curve, 0 to 1; all of them when the first is the larger, as in LÖVE.
function BezierCurve:renderSegment(from, to, depth)
    atLeastTwo(self._pts)
    local points = subdivide(self._pts, depth or 5, {})
    if from > to then return points end
    local part, n = {}, #points / 2
    if from == to then return part end
    for i = floor(from * n) * 2 + 1, math.min(floor(to * n + 0.5), n) * 2 do part[#part + 1] = points[i] end
    return part
end

function BezierCurve:evaluate(t)
    if t < 0 or t > 1 then error("Invalid evaluation parameter: must be between 0 and 1", 2) end
    atLeastTwo(self._pts)
    local p, n = {}, #self._pts / 2
    for i = 1, n * 2 do p[i] = self._pts[i] end
    for k = n, 2, -1 do step(p, k, t) end
    return p[1], p[2]
end

function BezierCurve:getSegment(from, to)
    if from < 0 or to > 1 then error("Invalid segment parameters: must be between 0 and 1", 2) end
    if to <= from then error("Invalid segment parameters: t1 must be smaller than t2", 2) end
    local _, part = split((split(self._pts, to)), from / to)
    return curve(part)
end

function BezierCurve:getDerivative()
    local p, d = self._pts, {}
    local degree = #p / 2 - 1
    if degree < 1 then error("Cannot derive a curve of degree < 1.", 2) end
    for i = 1, degree * 2 do d[i] = (p[i + 2] - p[i]) * degree end
    return curve(d)
end

-- Where control point i starts in the array. Indices go round: -1 is the last point.
local function place(i, count)
    if i > 0 then i = i - 1 end
    return i % count * 2 + 1
end

function BezierCurve:getControlPoint(i)
    local p = self._pts
    if #p == 0 then error("Curve contains no control points.", 2) end
    local at = place(i, #p / 2)
    return p[at], p[at + 1]
end
function BezierCurve:setControlPoint(i, x, y)
    local p = self._pts
    if #p == 0 then error("Curve contains no control points.", 2) end
    local at = place(i, #p / 2)
    p[at], p[at + 1] = x, y
end
-- Puts the point before point i, before the last one without i. The place after the last point is one more than their number.
function BezierCurve:insertControlPoint(x, y, i)
    local p = self._pts
    local count = #p / 2
    i = i or -1
    local at = i == count + 1 and #p + 1 or count == 0 and 1 or place(i, count)
    table.insert(p, at, y)
    table.insert(p, at, x)
end
function BezierCurve:removeControlPoint(i)
    local p = self._pts
    if #p == 0 then error("No control points to remove.", 2) end
    local at = place(i, #p / 2)
    table.remove(p, at)
    table.remove(p, at)
end
function BezierCurve:getControlPointCount() return #self._pts / 2 end
function BezierCurve:getDegree() return #self._pts / 2 - 1 end

function BezierCurve:translate(dx, dy)
    local p = self._pts
    for i = 1, #p, 2 do p[i], p[i + 1] = p[i] + dx, p[i + 1] + dy end
end
function BezierCurve:rotate(angle, ox, oy)
    ox, oy = ox or 0, oy or 0
    local p, c, s = self._pts, cos(angle), sin(angle)
    for i = 1, #p, 2 do
        local x, y = p[i] - ox, p[i + 1] - oy
        p[i], p[i + 1] = c * x - s * y + ox, s * x + c * y + oy
    end
end
function BezierCurve:scale(factor, ox, oy)
    ox, oy = ox or 0, oy or 0
    local p = self._pts
    for i = 1, #p, 2 do p[i], p[i + 1] = (p[i] - ox) * factor + ox, (p[i + 1] - oy) * factor + oy end
end
