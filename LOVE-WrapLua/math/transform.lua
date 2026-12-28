-- love.math.newTransform: 2D affine transform object.
--
-- The matrix is stored by columns as a flat 3x3 (`_m`): (1, 2) and (4, 5) turn and scale, (7, 8) move. LÖVE's get/setMatrix speak
-- the 16-element row-major form, so those two convert.

local _unpack = table.unpack or unpack

local Transform = lv1lua.util.class("Transform")

function love.math.newTransform(x, y, angle, sx, sy, ox, oy, kx, ky)
    local t = setmetatable({}, Transform)
    t._m = {1,0,0, 0,1,0, 0,0,1}
    if x then t:setTransformation(x, y, angle, sx, sy, ox, oy, kx, ky) end
    return t
end

function Transform:setTransformation(x, y, angle, sx, sy, ox, oy, kx, ky)
    x   = x   or 0; y   = y   or 0
    angle = angle or 0
    sx  = sx  or 1; sy  = sy  or sx
    ox  = ox  or 0; oy  = oy  or 0
    kx  = kx  or 0; ky  = ky  or 0
    local c, s = math.cos(angle), math.sin(angle)
    -- Combine: translate * rotate * scale * shear * origin-offset
    self._m[1] = c * sx - ky * s * sy
    self._m[2] = s * sx + ky * c * sy
    self._m[3] = 0
    self._m[4] = kx * c * sx - s * sy
    self._m[5] = kx * s * sx + c * sy
    self._m[6] = 0
    self._m[7] = x - ox * self._m[1] - oy * self._m[4]
    self._m[8] = y - ox * self._m[2] - oy * self._m[5]
    self._m[9] = 1
    return self
end

function Transform:clone()
    local t = setmetatable({}, Transform)
    t._m = {_unpack(self._m)}
    return t
end

function Transform:reset()
    self._m = {1,0,0, 0,1,0, 0,0,1}
    return self
end

function Transform:translate(x, y)
    self._m[7] = self._m[7] + self._m[1]*x + self._m[4]*y
    self._m[8] = self._m[8] + self._m[2]*x + self._m[5]*y
    return self
end

function Transform:rotate(angle)
    local c, s = math.cos(angle), math.sin(angle)
    local m = self._m
    -- Cache the original columns: the second must use the OLD first, otherwise
    -- two successive rotates compose wrongly.
    local m1, m2, m4, m5 = m[1], m[2], m[4], m[5]
    m[1], m[2] = m1*c + m4*s, m2*c + m5*s
    m[4], m[5] = m4*c - m1*s, m5*c - m2*s
    return self
end

function Transform:scale(sx, sy)
    sy = sy or sx
    self._m[1] = self._m[1] * sx
    self._m[2] = self._m[2] * sx
    self._m[4] = self._m[4] * sy
    self._m[5] = self._m[5] * sy
    return self
end

function Transform:shear(kx, ky)
    local m = self._m
    -- Cache the original columns; each output column mixes the OLD other one.
    local m1, m2, m4, m5 = m[1], m[2], m[4], m[5]
    m[1], m[2] = m1 + m4*ky, m2 + m5*ky
    m[4], m[5] = m4 + m1*kx, m5 + m2*kx
    return self
end

function Transform:apply(other)
    local a, b = self._m, other._m
    self._m = {
        a[1]*b[1]+a[4]*b[2]+a[7]*b[3],
        a[2]*b[1]+a[5]*b[2]+a[8]*b[3],
        0,
        a[1]*b[4]+a[4]*b[5]+a[7]*b[6],
        a[2]*b[4]+a[5]*b[5]+a[8]*b[6],
        0,
        a[1]*b[7]+a[4]*b[8]+a[7]*b[9],
        a[2]*b[7]+a[5]*b[8]+a[8]*b[9],
        1,
    }
    return self
end

function Transform:transformPoint(x, y)
    local m = self._m
    return m[1]*x + m[4]*y + m[7], m[2]*x + m[5]*y + m[8]
end

function Transform:inverseTransformPoint(x, y)
    local m = self._m
    local det = m[1]*m[5] - m[2]*m[4]
    if det == 0 then return x, y end
    local ix = (m[5]*(x-m[7]) - m[4]*(y-m[8])) / det
    local iy = (m[1]*(y-m[8]) - m[2]*(x-m[7])) / det
    return ix, iy
end

-- the Transform that undoes this one; that of a flat one is the unit
function Transform:inverse()
    local m, t = self._m, love.math.newTransform()
    local det, i = m[1]*m[5] - m[2]*m[4], t._m
    if det ~= 0 then
        i[1], i[2], i[4], i[5] = m[5]/det, -m[2]/det, -m[4]/det, m[1]/det
        i[7], i[8] = -(i[1]*m[7] + i[4]*m[8]), -(i[2]*m[7] + i[5]*m[8])
    end
    return t
end

function Transform:getMatrix()
    local m = self._m
    return m[1],m[4],0,m[7], m[2],m[5],0,m[8], 0,0,1,0, 0,0,0,1
end

-- setMatrix([layout,] e1_1, e1_2, ...), or a table of the 16 numbers or of four rows (columns with the "column" layout).
function Transform:setMatrix(layout, ...)
    local v
    if type(layout) == "string" then v = {...} else v = {layout, ...}; layout = "row" end
    if layout ~= "row" and layout ~= "column" then error("Invalid matrix layout: " .. layout, 2) end
    if type(v[1]) == "table" then v = v[1] end
    if type(v[1]) == "table" then
        local flat = {}
        for i = 1, 4 do for k = 1, 4 do flat[i * 4 - 4 + k] = v[i][k] end end
        v = flat
    end
    local m = self._m
    m[1], m[5] = v[1] or 1, v[6] or 1
    if layout == "row" then m[2], m[4], m[7], m[8] = v[5] or 0, v[2] or 0, v[4] or 0, v[8] or 0
    else m[2], m[4], m[7], m[8] = v[2] or 0, v[5] or 0, v[13] or 0, v[14] or 0 end
    return self
end

function Transform:isAffine2DTransform() return true end
