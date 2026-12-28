-- Shared Mesh: the vertices and everything a game sets on them, with LÖVE's rules for vertex formats.
--
-- What a default vertex has is one flat array, x, y, u, v, r, g, b, a for each (_flat), whatever the format of the mesh; a format
-- without one of these leaves its default there. Other attributes, and a third or fourth number of these, go to arrays of their own:
-- no fixed-function GPU here uses them, but they read back. _parts has, for each number of a vertex in the order of the format,
-- { array, numbers from one vertex to the next, place in a vertex, value when missing }.
--
-- Drawing needs vertices to reach the GPU, which only the native PSP engine does: PSPNative/extras.lua puts _draw in the class,
-- lv1lua.core.Mesh. Here a mesh draws nothing.

local unpack = table.unpack or unpack
local floor = math.floor

local Mesh = lv1lua.util.class("Mesh", "Drawable")
lv1lua.core = lv1lua.core or {}
lv1lua.core.Mesh = Mesh

local MODES = { triangles = true, strip = true, fan = true, points = true }
local BYTES = { byte = 1, unorm16 = 2, float = 4 }
local DEFAULT_FORMAT = { { "VertexPosition", "float", 2 }, { "VertexTexCoord", "float", 2 }, { "VertexColor", "byte", 4 } }
-- where the attributes of a default vertex are in it, and how many numbers they have there
local STANDARD = { VertexPosition = { 0, 2 }, VertexTexCoord = { 2, 2 }, VertexColor = { 4, 4 } }
local BLANK = { 0, 0, 0, 0, 1, 1, 1, 1 }

local function checkMode(mode)
    if not MODES[mode] then
        error(("Invalid mesh draw mode '%s', expected one of: 'triangles', 'strip', 'fan', 'points'"):format(tostring(mode)), 3)
    end
    return mode
end

-- fills _format, _parts and _first (the place in _parts of an attribute's first number, by its index)
local function useFormat(self, format)
    local parts, first, own = {}, {}, {}
    for i, attribute in ipairs(format) do
        local name, kind, size = attribute[1], attribute[2], attribute[3]
        if not BYTES[kind] then
            error(("Invalid Mesh vertex data type name '%s', expected one of: 'byte', 'unorm16', 'float'"):format(tostring(kind)), 3)
        end
        if type(size) ~= "number" or size < 1 or size > 4 then
            error(("Number of vertex attribute components must be between 1 and 4 (got %s)"):format(tostring(size)), 3)
        end
        if BYTES[kind] * size % 4 ~= 0 then error("Vertex attributes must have enough components to be a multiple of 32 bits.", 3) end
        own[i] = { name, kind, size }
        first[i] = #parts + 1
        local place, extra = STANDARD[name], nil
        for k = 1, size do
            local missing = kind == "float" and 0 or 1
            if place and k <= place[2] then
                parts[#parts + 1] = { self._flat, 8, place[1] + k, missing }
            else
                extra = extra or {}
                parts[#parts + 1] = { extra, size, k, missing }
            end
        end
    end
    self._format, self._parts, self._first = own, parts, first
end

local function writeVertex(self, i, v)
    for k, part in ipairs(self._parts) do
        local x = v[k]
        if x == nil then x = part[4] end
        part[1][(i - 1) * part[2] + part[3]] = x
    end
end

local function checkIndex(self, i)
    if type(i) ~= "number" or i < 1 or i > self._n then error("Invalid vertex index: " .. tostring(i), 3) end
    return floor(i)
end

-- drawInstanced(mesh, count, x, y, r, sx, sy, ox, oy): what tells the instances apart is a vertex shader, which no backend here runs,
-- so they all lie on one another.
function love.graphics.drawInstanced(mesh, count, ...)
    if type(mesh) ~= "table" or not mesh.typeOf or not mesh:typeOf("Mesh") then
        error("bad argument #1 to 'drawInstanced' (Mesh expected)", 2)
    end
    for _ = 1, count do love.graphics.draw(mesh, ...) end
end

-- newMesh([format,] vertices or count [, mode [, usage]])
function love.graphics.newMesh(a, b, c)
    local format, vertices, mode = DEFAULT_FORMAT, a, b
    if type(a) == "table" and type(a[1]) == "table" and type(a[1][1]) == "string" then format, vertices, mode = a, b, c end
    local count = type(vertices) == "table" and #vertices or vertices
    if type(count) ~= "number" then error("love.graphics.newMesh: expected a vertex table or a vertex count", 2) end
    if count < 1 then error(("Invalid number of vertices (%d)."):format(count), 2) end
    count = floor(count)
    local self = setmetatable({ _flat = {}, _n = count, _mode = checkMode(mode or "fan"), _disabled = {}, _attached = {} }, Mesh)
    useFormat(self, format)
    local flat = self._flat
    for i = 0, count - 1 do for k = 1, 8 do flat[i * 8 + k] = BLANK[k] end end
    if type(vertices) == "table" then
        for i = 1, count do writeVertex(self, i, vertices[i]) end
    else   -- every number of the format starts at 0, the colour too
        for _, part in ipairs(self._parts) do for i = 0, count - 1 do part[1][i * part[2] + part[3]] = 0 end end
    end
    return lv1lua.util.registerDrawObject(self)
end

function Mesh:getVertexCount() return self._n end
function Mesh:getVertexFormat()
    local out = {}
    for i, attribute in ipairs(self._format) do out[i] = { unpack(attribute) } end
    return out
end
function Mesh:setDrawMode(mode) self._mode = checkMode(mode) end
function Mesh:getDrawMode() return self._mode end
function Mesh:setTexture(texture) self._tex = texture end
function Mesh:getTexture() return self._tex end

function Mesh:setVertex(i, ...)
    i = checkIndex(self, i)
    local v = ...
    if type(v) ~= "table" then v = { ... } end
    writeVertex(self, i, v)
end
function Mesh:getVertex(i)
    i = checkIndex(self, i)
    local out, parts = {}, self._parts
    for k, part in ipairs(parts) do out[k] = part[1][(i - 1) * part[2] + part[3]] end
    return unpack(out, 1, #parts)
end
function Mesh:setVertices(list, start, count)
    start = start or 1
    count = math.min(count or #list, #list)
    if start < 1 or start + count - 1 > self._n then
        error(("Too many vertices (expected at most %d, got %d)"):format(self._n - start + 1, count), 2)
    end
    for i = 1, count do writeVertex(self, start + i - 1, list[i]) end
end
function Mesh:getVertices()
    local out = {}
    for i = 1, self._n do out[i] = { self:getVertex(i) } end
    return out
end

-- the place in _parts and the size of attribute k
local function attributeOf(self, k)
    local attribute = self._format[k]
    if not attribute then error("Invalid vertex attribute index: " .. tostring(k), 3) end
    return self._first[k], attribute[3]
end
function Mesh:setVertexAttribute(i, k, ...)
    i = checkIndex(self, i)
    local first, size = attributeOf(self, k)
    local v = { ... }
    for at = 1, size do
        local part = self._parts[first + at - 1]
        part[1][(i - 1) * part[2] + part[3]] = v[at] or part[4]
    end
end
function Mesh:getVertexAttribute(i, k)
    i = checkIndex(self, i)
    local first, size = attributeOf(self, k)
    local out = {}
    for at = 1, size do
        local part = self._parts[first + at - 1]
        out[at] = part[1][(i - 1) * part[2] + part[3]]
    end
    return unpack(out, 1, size)
end

local function hasAttribute(self, name)
    for _, attribute in ipairs(self._format) do if attribute[1] == name then return end end
    if not self._attached[name] then
        error(("Mesh does not have an attached vertex attribute named '%s'"):format(tostring(name)), 3)
    end
end
-- Kept for the getter: every draw uses the position, texture coordinates and colour the vertices have.
function Mesh:setAttributeEnabled(name, on)
    hasAttribute(self, name)
    self._disabled[name] = not on or nil
end
function Mesh:isAttributeEnabled(name)
    hasAttribute(self, name)
    return not self._disabled[name]
end
function Mesh:attachAttribute(name, mesh) self._attached[name] = mesh end
function Mesh:detachAttribute(name)
    local had = self._attached[name] ~= nil
    self._attached[name] = nil
    return had
end

function Mesh:setVertexMap(map, ...)
    if map == nil then self._map = nil; return end
    if type(map) ~= "table" then map = { map, ... } end
    local copy = {}
    for i = 1, #map do
        local vi = map[i]
        if vi < 1 or vi > self._n then error("Invalid vertex map value: " .. tostring(vi), 2) end
        copy[i] = vi
    end
    self._map = copy
end
function Mesh:getVertexMap()
    if not self._map then return nil end
    return { unpack(self._map, 1, #self._map) }
end
function Mesh:setDrawRange(first, count)
    if first == nil then self._min, self._count = nil, nil; return end
    if first < 1 or (count or 0) < 1 then error("Invalid draw range.", 2) end
    self._min, self._count = first, count
end
function Mesh:getDrawRange() return self._min, self._count end
function Mesh:flush() end
function Mesh:release() self._flat, self._n = {}, 0; return true end
function Mesh:_draw() end
