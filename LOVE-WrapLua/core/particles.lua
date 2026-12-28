-- Shared ParticleSystem, with the settings, defaults, rules and messages of LÖVE 11.
--
-- The settings are fields of the object. Live particles sit in one array in drawing order, which update compacts in place, and a dead
-- particle's table goes to a pool the next emission takes from, so a steady system allocates nothing per frame. A particle holds the
-- fields of a force, a turn or a size variation only when the system had one as it was emitted: the others cost it nothing.
--
-- lv1lua.core.ParticleSystem is the class. A backend that moves particles itself (native/src/particles.c) replaces emit, update,
-- getCount, _clear and _draw in it and sets _storage, a function whose result each system keeps in its _particles field. It reads
-- the settings under the names set here.

local cos, sin, sqrt, log, pi = math.cos, math.sin, math.sqrt, math.log, math.pi
local random, floor, min, max = math.random, math.floor, math.min, math.max
local atan2 = math.atan2 or math.atan   -- math.atan takes both arguments where atan2 is gone
local unpack = table.unpack or unpack
local insert = table.insert

local MAX_STOPS, MAX_PARTICLES = 8, 2 ^ 29 - 1

lv1lua.loadOnce("LOVE-WrapLua/core/drawobject.lua")
local ParticleSystem = lv1lua.util.class("ParticleSystem", "Drawable")
lv1lua.core.ParticleSystem = ParticleSystem

local function badArgument(i, name, expected, v, level)
    local got = v == nil and "no value" or type(v)
    error(("bad argument #%d to '%s' (%s expected, got %s)"):format(i, name, expected, got), level or 3)
end
-- the number v, argument i of the method, or other when v is nil and there is another
local function number(v, i, name, other)
    if v == nil and other ~= nil then return other end
    local n = tonumber(v)
    if not n then badArgument(i, name, "number", v, 4) end
    return n
end
local function oneOf(names, v, what)
    for _, name in ipairs(names) do if v == name then return v end end
    error(("Invalid %s '%s', expected one of: '%s'"):format(what, tostring(v), table.concat(names, "', '")), 3)
end

-- ── settings ─────────────────────────────────────────────────────
-- A texture may be a canvas or an image of any backend; what they have in common is their size.
local function checkTexture(v, i, name)
    if type(v) ~= "table" and type(v) ~= "userdata" or not v.getWidth then badArgument(i, name, "Texture", v, 4) end
    return v
end

local function centre(self)
    local w, h
    if self._quads then
        local _
        _, _, w, h = self._quads[1]:getViewport()
    else
        w, h = self._image:getWidth(), self._image:getHeight()
    end
    self._ox, self._oy = w / 2, h / 2
end

function ParticleSystem:setTexture(texture)
    self._image = checkTexture(texture, 1, "setTexture")
    if self._centred then centre(self) end
end
function ParticleSystem:getTexture() return self._image end

function ParticleSystem:setBufferSize(size)
    size = number(size, 1, "setBufferSize")
    if size < 1 or size > MAX_PARTICLES then error("Invalid buffer size", 2) end
    self._buffer = floor(size)
    self:reset()
end
function ParticleSystem:getBufferSize() return self._buffer end

local INSERT_MODES = { "top", "bottom", "random" }
function ParticleSystem:setInsertMode(mode) self._insert = oneOf(INSERT_MODES, mode, "insert mode") end
function ParticleSystem:getInsertMode() return self._insert end

function ParticleSystem:setEmissionRate(rate)
    rate = number(rate, 1, "setEmissionRate")
    if rate < 0 then error("Invalid emission rate", 2) end
    self._rate = rate
    if rate > 0 then self._counter = min(self._counter, 1 / rate) end   -- a higher rate does not let out the time saved up at once
end
function ParticleSystem:getEmissionRate() return self._rate end

function ParticleSystem:setEmitterLifetime(life)
    self._lifetime = number(life, 1, "setEmitterLifetime")
    self._life = self._lifetime
end
function ParticleSystem:getEmitterLifetime() return self._lifetime end

function ParticleSystem:setParticleLifetime(low, high)
    low = number(low, 1, "setParticleLifetime"); high = number(high, 2, "setParticleLifetime", low)
    if low < 0 or high < 0 then error("Invalid particle lifetime (must be >= 0)", 2) end
    self._lifeMin, self._lifeMax = low, high == 0 and low or high
end
function ParticleSystem:getParticleLifetime() return self._lifeMin, self._lifeMax end

function ParticleSystem:setPosition(x, y)
    self._x, self._y = number(x, 1, "setPosition"), number(y, 2, "setPosition")
    self._fromX, self._fromY = self._x, self._y
end
function ParticleSystem:getPosition() return self._x, self._y end
-- The particles of the next update come out along the way from the last position to this one.
function ParticleSystem:moveTo(x, y) self._x, self._y = number(x, 1, "moveTo"), number(y, 2, "moveTo") end

local AREAS = { "none", "uniform", "normal", "ellipse", "borderellipse", "borderrectangle" }
function ParticleSystem:setEmissionArea(area, x, y, angle, outward)
    area = oneOf(AREAS, area or "none", "particle distribution")
    if area == "none" then
        x, y, angle, outward = 0, 0, 0, false
    else
        x, y = number(x, 2, "setEmissionArea"), number(y, 3, "setEmissionArea")
        if x < 0 or y < 0 then error("Invalid area spread parameters (must be >= 0)", 2) end
        angle, outward = number(angle, 4, "setEmissionArea", 0), outward and true or false
    end
    self._area, self._areaX, self._areaY, self._areaAngle, self._outward = area, x, y, angle, outward
end
function ParticleSystem:getEmissionArea() return self._area, self._areaX, self._areaY, self._areaAngle, self._outward end
ParticleSystem.setAreaSpread = ParticleSystem.setEmissionArea
function ParticleSystem:getAreaSpread() return self._area, self._areaX, self._areaY end

function ParticleSystem:setDirection(angle) self._direction = number(angle, 1, "setDirection") end
function ParticleSystem:getDirection() return self._direction end
function ParticleSystem:setSpread(angle) self._spread = number(angle, 1, "setSpread") end
function ParticleSystem:getSpread() return self._spread end

-- setX(low [, high]) and getX() -> low, high
local function range(name, lowField, highField)
    ParticleSystem["set" .. name] = function(self, low, high)
        low = number(low, 1, "set" .. name)
        self[lowField], self[highField] = low, number(high, 2, "set" .. name, low)
    end
    ParticleSystem["get" .. name] = function(self) return self[lowField], self[highField] end
end
range("Speed", "_speedMin", "_speedMax")
range("RadialAcceleration", "_radialMin", "_radialMax")
range("TangentialAcceleration", "_tangentialMin", "_tangentialMax")
range("LinearDamping", "_dampingMin", "_dampingMax")
range("Rotation", "_rotationMin", "_rotationMax")
range("Spin", "_spinStart", "_spinEnd")

function ParticleSystem:setLinearAcceleration(x1, y1, x2, y2)
    x1, y1 = number(x1, 1, "setLinearAcceleration"), number(y1, 2, "setLinearAcceleration")
    self._ax1, self._ay1 = x1, y1
    self._ax2, self._ay2 = number(x2, 3, "setLinearAcceleration", x1), number(y2, 4, "setLinearAcceleration", y1)
end
function ParticleSystem:getLinearAcceleration() return self._ax1, self._ay1, self._ax2, self._ay2 end

function ParticleSystem:setSpinVariation(v) self._spinVariation = number(v, 1, "setSpinVariation") end
function ParticleSystem:getSpinVariation() return self._spinVariation end

-- _sizes and _colors are nil while they change nothing.
function ParticleSystem:setSizes(...)
    local n = max(select("#", ...), 1)
    if n > MAX_STOPS then error("At most eight (8) sizes may be used.", 2) end
    local sizes = { ... }
    for i = 1, n do sizes[i] = number(sizes[i], i, "setSizes") end
    if n == 1 and sizes[1] == 1 then sizes, n = nil, 0 end
    self._sizes, self._sizeCount = sizes, n
end
function ParticleSystem:getSizes()
    if not self._sizes then return 1 end
    return unpack(self._sizes, 1, self._sizeCount)
end
function ParticleSystem:setSizeVariation(v)
    v = number(v, 1, "setSizeVariation")
    if v < 0 or v > 1 then error("Size variation has to be between 0 and 1, inclusive.", 2) end
    self._sizeVariation = v
end
function ParticleSystem:getSizeVariation() return self._sizeVariation end

function ParticleSystem:setColors(...)
    local count = select("#", ...)
    local v, flat, n = { ... }, {}, nil
    if type(v[1]) == "table" then
        n = count
        for i = 1, min(n, MAX_STOPS) do
            local c = v[i]
            if type(c) ~= "table" then badArgument(i, "setColors", "table", c) end
            if #c < 3 then error(("bad argument #%d to 'setColors' (expected 4 color components)"):format(i), 2) end
            for k = 1, 4 do flat[i * 4 - 4 + k] = number(c[k], i, "setColors", k == 4 and 1 or nil) end
        end
    else
        if count ~= 3 and (count == 0 or count % 4 ~= 0) then
            error(("Expected red, green, blue, and alpha. Only got %d of 4 components."):format(count % 4), 2)
        end
        n = floor((count + 3) / 4)
        for i = 1, min(n, MAX_STOPS) * 4 do flat[i] = number(v[i], i, "setColors") end
    end
    if n > MAX_STOPS then error("At most eight (8) colors may be used.", 2) end
    local plain = n == 1
    for i = 1, n * 4 do
        flat[i] = max(0, min(1, flat[i]))
        plain = plain and flat[i] == 1
    end
    if plain then flat, n = nil, 0 end
    self._colors, self._colorCount = flat, n
end
function ParticleSystem:getColors()
    local flat, stops = self._colors, {}
    if not flat then return { 1, 1, 1, 1 } end
    for i = 1, self._colorCount do stops[i] = { unpack(flat, i * 4 - 3, i * 4) } end
    return unpack(stops, 1, self._colorCount)
end

function ParticleSystem:setQuads(...)
    local first = ...
    local quads = { ... }
    if type(first) == "table" and not first.getViewport then quads = { unpack(first, 1, #first) } end
    for i = 1, max(#quads, select("#", ...) > 0 and first == nil and 1 or 0) do
        local q = quads[i]
        if type(q) ~= "table" and type(q) ~= "userdata" or not q.getViewport then badArgument(i, "setQuads", "Quad", q) end
    end
    self._quads = quads[1] and quads or nil
    if self._centred then centre(self) end
end
function ParticleSystem:getQuads()
    if not self._quads then return {} end
    return { unpack(self._quads, 1, #self._quads) }
end

function ParticleSystem:setOffset(x, y)
    self._ox, self._oy = number(x, 1, "setOffset"), number(y, 2, "setOffset")
    self._centred = false
end
function ParticleSystem:getOffset() return self._ox, self._oy end

function ParticleSystem:setRelativeRotation(on)
    if type(on) ~= "boolean" then badArgument(1, "setRelativeRotation", "boolean", on) end
    self._relative = on
end
function ParticleSystem:hasRelativeRotation() return self._relative end

-- ── the emitter ──────────────────────────────────────────────────
function ParticleSystem:start() self._active = true end
function ParticleSystem:pause() self._active = false end
function ParticleSystem:stop()
    self._active, self._life, self._counter = false, self._lifetime, 0
end
function ParticleSystem:reset()
    self:_clear()
    self._life, self._counter = self._lifetime, 0
end
function ParticleSystem:isActive() return self._active end
function ParticleSystem:isPaused() return not self._active and self._life < self._lifetime end
function ParticleSystem:isStopped() return not self._active and self._life >= self._lifetime end

-- ── particles in Lua ─────────────────────────────────────────────
function ParticleSystem:getCount() return self._count end

function ParticleSystem:_clear()
    local list, pool = self._list, self._pool
    for i = 1, self._count do pool[#pool + 1] = list[i]; list[i] = nil end
    self._count = 0
end

local function between(a, b)
    if a == b then return a end
    return a + random() * (b - a)
end
local function normal(deviation) return sqrt(-2 * log(1 - random())) * cos(2 * pi * random()) * deviation end

-- where a particle starts, from the centre of the emission area and before the area is turned
local PLACE = {}
function PLACE.uniform(x, y) return between(-x, x), between(-y, y) end
function PLACE.normal(x, y) return normal(x), normal(y) end
function PLACE.ellipse(x, y)
    local a, b = between(-1, 1), between(-1, 1)
    return x * a * sqrt(1 - 0.5 * b * b), y * b * sqrt(1 - 0.5 * a * a)
end
function PLACE.borderellipse(x, y)
    local a = between(0, 2 * pi)
    return cos(a) * x, sin(a) * y
end
function PLACE.borderrectangle(x, y)
    local at, side = between(-2 * (x + y), 2 * (x + y)), 2 * y
    if at < -side then return at + side + x, -y end
    if at < 0 then return -x, at + y end
    if at < side then return x, at - y end
    return at - side - x, y
end

-- one more particle, `part` of the way from the last position to the current one
local function addParticle(self, part)
    local count, pool, list = self._count, self._pool, self._list
    if count >= self._buffer then return end
    local p = pool[#pool]
    if p then pool[#pool] = nil else p = {} end
    local cx, cy = self._fromX + (self._x - self._fromX) * part, self._fromY + (self._y - self._fromY) * part
    local x, y = cx, cy
    p.life = between(self._lifeMin, self._lifeMax)
    p.lifetime = p.life
    local direction = self._direction
    if self._spread ~= 0 then direction = direction + (random() - 0.5) * self._spread end
    if self._area ~= "none" then
        local dx, dy = PLACE[self._area](self._areaX, self._areaY)
        local c, s = cos(self._areaAngle), sin(self._areaAngle)
        x, y = cx + c * dx - s * dy, cy + s * dx + c * dy
        if self._outward then direction = direction + atan2(y - cy, x - cx) end
    end
    p.x, p.y = x, y
    local speed = between(self._speedMin, self._speedMax)
    p.vx, p.vy = cos(direction) * speed, sin(direction) * speed
    if self._ax1 ~= 0 or self._ay1 ~= 0 or self._ax2 ~= 0 or self._ay2 ~= 0 or self._radialMin ~= 0 or self._radialMax ~= 0
        or self._tangentialMin ~= 0 or self._tangentialMax ~= 0 or self._dampingMin ~= 0 or self._dampingMax ~= 0 then
        p.cx, p.cy = cx, cy
        p.ax, p.ay = between(self._ax1, self._ax2), between(self._ay1, self._ay2)
        p.radial, p.tangential = between(self._radialMin, self._radialMax), between(self._tangentialMin, self._tangentialMax)
        p.damping = between(self._dampingMin, self._dampingMax)
    else
        p.cx = nil
    end
    local variation = self._sizeVariation
    if variation ~= 0 then
        p.sizeFrom = random() * variation
        p.sizeSpan = 1 - random() * variation - p.sizeFrom
    else
        p.sizeFrom = nil
    end
    local spin1, spin2 = self._spinStart, self._spinEnd
    if spin1 ~= 0 or spin2 ~= 0 or self._rotationMin ~= 0 or self._rotationMax ~= 0 then
        local vary = self._spinVariation
        p.turn = between(self._rotationMin, self._rotationMax)
        if vary ~= 0 then
            local a, b = spin2 / 2 * vary, spin1 / 2 * vary
            p.spin1, p.spin2 = between(spin1 - a, spin1 + a), between(spin2 - b, spin2 + b)
        else
            p.spin1, p.spin2 = spin1, spin2
        end
    else
        p.turn = nil
    end
    self._count = count + 1
    local mode = self._insert
    if mode == "top" then list[count + 1] = p
    elseif mode == "bottom" then insert(list, 1, p)
    else insert(list, random(count + 1), p) end
end

-- A stopped system emits nothing. A negative count fills the buffer, as it does in LÖVE.
function ParticleSystem:emit(n)
    n = floor(number(n, 1, "emit"))
    if not self._active then return end
    local room = self._buffer - self._count
    if n < 0 or n > room then n = room end
    for _ = 1, n do addParticle(self, 1) end
end

function ParticleSystem:update(dt)
    dt = number(dt, 1, "update")
    if dt == 0 then return end
    local list, pool, count, kept = self._list, self._pool, self._count, 0
    for i = 1, count do
        local p = list[i]
        local life = p.life - dt
        if life > 0 then
            p.life = life
            local cx = p.cx
            if cx then
                local dx, dy, radial, tangential = p.x - cx, p.y - p.cy, p.radial, p.tangential
                local length = sqrt(dx * dx + dy * dy)
                if length > 0 then dx, dy = dx / length, dy / length end
                local slow = 1 / (1 + p.damping * dt)
                p.vx = (p.vx + (dx * radial - dy * tangential + p.ax) * dt) * slow
                p.vy = (p.vy + (dy * radial + dx * tangential + p.ay) * dt) * slow
            end
            p.x = p.x + p.vx * dt
            p.y = p.y + p.vy * dt
            local turn = p.turn
            if turn then
                local t = 1 - life / p.lifetime
                p.turn = turn + (p.spin1 * (1 - t) + p.spin2 * t) * dt
            end
            kept = kept + 1
            if kept ~= i then list[kept] = p end
        else
            pool[#pool + 1] = p
        end
    end
    for i = kept + 1, count do list[i] = nil end
    self._count = kept
    if self._active then
        local rate = self._rate
        if rate > 0 then
            local each, counter = 1 / rate, self._counter + dt
            local total = counter - each
            while counter > each do
                addParticle(self, 1 - (counter - each) / total)
                counter = counter - each
            end
            self._counter = counter
        end
        self._life = self._life - dt
        if self._lifetime ~= -1 and self._life < 0 then self:stop() end
    end
    self._fromX, self._fromY = self._x, self._y
end

-- A curve's value at t, 0 to 1, over `n` stops of `width` numbers each, stored flat in `v`.
local function sample(v, n, width, t, k)
    local pos = t * (n - 1)
    local i = floor(pos)
    if i >= n - 1 then return v[(n - 1) * width + k] end
    local a = v[i * width + k]
    return a + (v[(i + 1) * width + k] - a) * (pos - i)
end

local drawn   -- the system replay draws
local function replay()
    local ps = drawn
    local draw = love.graphics.draw
    local image, list, count, ox, oy = ps._image, ps._list, ps._count, ps._ox, ps._oy
    local sizes, sizeCount, colors, colorCount = ps._sizes, ps._sizeCount, ps._colors, ps._colorCount
    local quads, relative = ps._quads, ps._relative
    local setColor = love.graphics.setColor
    local br, bg, bb, ba
    if colors then br, bg, bb, ba = love.graphics.getColor() end
    for i = 1, count do
        local p = list[i]
        local size, angle, t = 1, p.turn or 0, 0
        if relative then angle = angle + atan2(p.vy, p.vx) end
        if sizes or colors or quads then
            local life, lifetime = p.life, p.lifetime
            if life < lifetime then t = 1 - life / lifetime end
            if sizes then
                local from = t > 0 and p.sizeFrom
                size = sample(sizes, sizeCount, 1, from and from + t * p.sizeSpan or t, 1)
            end
            if colors then
                setColor(br * sample(colors, colorCount, 4, t, 1), bg * sample(colors, colorCount, 4, t, 2),
                         bb * sample(colors, colorCount, 4, t, 3), ba * sample(colors, colorCount, 4, t, 4))
            end
        end
        if quads then draw(image, quads[min(floor(t * #quads) + 1, #quads)], p.x, p.y, angle, size, size, ox, oy)
        elseif size == 1 and angle == 0 then draw(image, p.x - ox, p.y - oy)
        else draw(image, p.x, p.y, angle, size, size, ox, oy) end
    end
    if colors then setColor(br, bg, bb, ba) end
end
function ParticleSystem:_draw(x, y, r, sx, sy, ox, oy)
    drawn = self
    lv1lua.core.withDrawTransform(x, y, r, sx, sy, ox, oy, replay)
end

-- ── making one ───────────────────────────────────────────────────
local function start(self)
    self._list, self._pool, self._count = {}, {}, 0
    if ParticleSystem._storage then self._particles = ParticleSystem._storage() end
    return lv1lua.util.registerDrawObject(self)
end

-- a system with the same settings and no particles
function ParticleSystem:clone()
    local copy = setmetatable({}, ParticleSystem)
    for k, v in pairs(self) do copy[k] = v end
    copy._life, copy._counter = copy._lifetime, 0
    return start(copy)
end

function love.graphics.newParticleSystem(texture, buffer)
    checkTexture(texture, 1, "newParticleSystem")
    buffer = number(buffer, 2, "newParticleSystem", 1000)
    if buffer < 1 or buffer > MAX_PARTICLES then error("Invalid ParticleSystem size", 2) end
    local ps = setmetatable({
        _image = texture, _buffer = floor(buffer), _insert = "top",
        _active = true, _rate = 0, _counter = 0, _lifetime = -1, _life = -1,
        _x = 0, _y = 0, _fromX = 0, _fromY = 0,
        _area = "none", _areaX = 0, _areaY = 0, _areaAngle = 0, _outward = false,
        _lifeMin = 0, _lifeMax = 0, _direction = 0, _spread = 0, _speedMin = 0, _speedMax = 0,
        _ax1 = 0, _ay1 = 0, _ax2 = 0, _ay2 = 0, _radialMin = 0, _radialMax = 0, _tangentialMin = 0, _tangentialMax = 0,
        _dampingMin = 0, _dampingMax = 0,
        _sizeCount = 0, _sizeVariation = 0, _colorCount = 0,
        _rotationMin = 0, _rotationMax = 0, _spinStart = 0, _spinEnd = 0, _spinVariation = 0, _relative = false,
        _centred = true,
    }, ParticleSystem)
    centre(ps)
    return start(ps)
end
