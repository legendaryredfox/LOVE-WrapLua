-- What do the common parts of a 2D game cost? Each case is ordinary LÖVE code, drawn for some frames; the log gets its mean
-- time per frame and per item. The game needs no files and also runs on desktop LÖVE. On the native PSP backend:
--   lua tests/native_psp/bench.lua
local g = love.graphics
local log = PSP_LOG or print
local WARM, FRAMES = 5, 40
local W, H = 480, 272
local floor, sin = math.floor, math.sin

local sheet, quads, font = nil, {}, nil
local seed = 1
local function rnd(n) seed = (seed * 75 + 74) % 65537; return seed % n end   -- the same numbers on every platform

local cases = {}
local function case(name, items, setup, draw, update) cases[#cases + 1] = { name = name, items = items, setup = setup, draw = draw, update = update } end

-- ── sprites ──────────────────────────────────────────────────────
local spr
local function sprites(n)
    return function()
        spr = {}
        for i = 1, n do spr[i] = { x = rnd(W - 16), y = rnd(H - 16), vx = rnd(100) - 50, vy = rnd(100) - 50, r = rnd(628) / 100, quad = quads[rnd(#quads) + 1] } end
    end
end
case("sprites, whole image", 300, sprites(300), function() for i = 1, #spr do local s = spr[i]; g.draw(sheet, s.x, s.y) end end)
case("sprites, quad", 300, sprites(300), function() for i = 1, #spr do local s = spr[i]; g.draw(sheet, s.quad, s.x, s.y) end end)
case("sprites, quad turned and scaled", 300, sprites(300), function()
    for i = 1, #spr do local s = spr[i]; g.draw(sheet, s.quad, s.x, s.y, s.r, 1.5, 1.5, 8, 8) end
end)
case("sprites, own colour", 300, sprites(300), function()
    for i = 1, #spr do local s = spr[i]; g.setColor(1, s.r / 7, 0.5, 1); g.draw(sheet, s.quad, s.x, s.y) end
    g.setColor(1, 1, 1, 1)
end)
case("sprites, push and pop each", 300, sprites(300), function()
    for i = 1, #spr do local s = spr[i]; g.push(); g.translate(s.x, s.y); g.rotate(s.r); g.draw(sheet, s.quad, -8, -8); g.pop() end
end)
local shader, many, shade_at
local function flash(n)
    return function()
        sprites(n)(); shade_at = 0
        shader = g.newShader("extern number amount; vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { vec4 p = Texel(t, uv) * c; return vec4(mix(p.rgb, vec3(1.0), amount), p.a); }")
        local data = love.image.newImageData(16, 16)
        data:mapPixel(function(x, y) return x / 15, y / 15, 0.5, 1 end)
        many = g.newImage(data)
    end
end
case("shader, sprites in one palette", 300, flash(300), function()
    g.setShader(shader); shader:send("amount", 0.5)
    for i = 1, #spr do local s = spr[i]; g.draw(sheet, s.quad, s.x, s.y) end
    g.setShader()
end)
case("shader, one of 8 palettes a sprite", 100, flash(100), function()
    for i = 1, #spr do local s = spr[i]; g.setShader(shader); shader:send("amount", i % 8 / 8); g.draw(sheet, s.quad, s.x, s.y); g.setShader() end
end)
case("shader, a new palette of 16 colours", 20, flash(20), function()
    g.setShader(shader)
    for i = 1, #spr do local s = spr[i]; shade_at = shade_at + 1; shader:send("amount", shade_at / 4096); g.draw(sheet, s.quad, s.x, s.y) end
    g.setShader()
end)
case("shader, a new palette of 256 colours", 20, flash(20), function()
    g.setShader(shader)
    for i = 1, #spr do local s = spr[i]; shade_at = shade_at + 1; shader:send("amount", shade_at / 4096); g.draw(many, s.x, s.y) end
    g.setShader()
end)
local screen
case("shader, whole canvas in greyscale", 1, function()
    screen = g.newCanvas()
    shader = g.newShader("vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { vec4 p = Texel(t, uv); return vec4(vec3(dot(p.rgb, vec3(0.3, 0.6, 0.1))), p.a); }")
end, function() g.setShader(shader); g.draw(screen); g.setShader() end)
case("moving 300 objects (Lua only)", 300, sprites(300), function() end, function(dt)
    for i = 1, #spr do
        local s = spr[i]
        s.x, s.y = s.x + s.vx * dt, s.y + s.vy * dt
        if s.x < 0 or s.x > W - 16 then s.vx = -s.vx end
        if s.y < 0 or s.y > H - 16 then s.vy = -s.vy end
    end
end)

-- ── plain Lua ────────────────────────────────────────────────────
local Actor = {}; Actor.__index = Actor
function Actor:step(dt) self.x = self.x + self.vx * dt end
local Enemy = setmetatable({}, { __index = Actor }); Enemy.__index = Enemy
local function add(a, b) return a + b end
local function actors(class) return function() spr = {}; for i = 1, 300 do spr[i] = setmetatable({ x = i, vx = rnd(100) }, class) end end end
case("Lua: 1000 function calls", 1000, nil, function() local n = 0; for i = 1, 1000 do n = add(n, i) end end)
case("Lua: 300 method calls", 300, actors(Actor), function() for i = 1, #spr do spr[i]:step(0.1) end end)
case("Lua: 300 inherited method calls", 300, actors(Enemy), function() for i = 1, #spr do spr[i]:step(0.1) end end)
case("Lua: 300 objects in ipairs", 300, actors(Actor), function() local n = 0; for _, s in ipairs(spr) do n = n + s.x end end)
case("Lua: 300 objects in pairs", 300, actors(Actor), function() local n = 0; for _, s in pairs(spr) do n = n + s.x end end)
case("Lua: 300 objects, tests of fields", 300, actors(Actor), function()
    for i = 1, #spr do local s = spr[i]; if s.x and not s.hidden and s.kind ~= "wall" and s.y ~= nil then s.seen = true end end
end)
local function id(x) return x end
local function through(x) return id(x) end
case("Lua: 300 tail calls", 300, nil, function() local n = 0; for i = 1, 300 do n = n + through(i) end end)
case("Lua: 300 type and math.max", 300, nil, function() local n = 0; for i = 1, 300 do if type(i) == "number" then n = math.max(n, i) end end end)
case("Lua: 1000 array reads and writes", 1000, function() spr = {}; for i = 1, 1000 do spr[i] = i end end, function() for i = 1, 1000 do spr[i] = spr[i] + 1 end end)
case("Lua: 1000 math.floor", 1000, nil, function() local n = 0; for i = 1, 1000 do n = n + math.floor(i / 3) end end)
case("Lua: 200 small tables", 200, nil, function() for i = 1, 200 do spr = { x = i, y = i } end end)

-- ── a screen of 16x16 tiles ──────────────────────────────────────
local COLS, ROWS = 31, 18
local map, batch
local function tiles() map = {}; for i = 1, COLS * ROWS do map[i] = quads[rnd(#quads) + 1] end end
case("tile map, draw per tile", COLS * ROWS, tiles, function()
    local ox = -(love.timer.getTime() * 20 % 16)
    for y = 0, ROWS - 1 do for x = 0, COLS - 1 do g.draw(sheet, map[y * COLS + x + 1], ox + x * 16, y * 16) end end
end)
local function fill()
    batch:clear()
    for y = 0, ROWS - 1 do for x = 0, COLS - 1 do batch:add(map[y * COLS + x + 1], x * 16, y * 16) end end
end
case("tile map, SpriteBatch kept", COLS * ROWS, function() tiles(); batch = g.newSpriteBatch(sheet, COLS * ROWS); fill() end,
    function() g.draw(batch, -(love.timer.getTime() * 20 % 16), 0) end)
case("tile map, SpriteBatch refilled", COLS * ROWS, function() tiles(); batch = g.newSpriteBatch(sheet, COLS * ROWS) end, function() fill(); g.draw(batch, 0, 0) end)

-- ── particles ────────────────────────────────────────────────────
local ps
local function particles(rich)
    return function()
        ps = g.newParticleSystem(sheet, 300)
        ps:setParticleLifetime(100, 100); ps:setEmissionRate(0); ps:setSpeed(5, 40); ps:setSpread(6.28); ps:setPosition(W / 2, H / 2)
        if rich then ps:setSizes(0.5, 1, 0.2); ps:setColors(1, 1, 1, 1, 1, 0.5, 0, 1, 1, 0, 0, 0); ps:setSpin(-3, 3) end
        ps:start(); ps:emit(300)
    end
end
case("particles, plain, draw", 300, particles(false), function() g.draw(ps, 0, 0) end)
case("particles, size colour spin, draw", 300, particles(true), function() g.draw(ps, 0, 0) end)
case("particles, update", 300, particles(false), function() end, function(dt) ps:update(dt) end)

-- ── text ─────────────────────────────────────────────────────────
case("print, 20 fixed lines", 20, nil, function() for i = 1, 20 do g.print("The quick brown fox", 10, i * 12) end end)
local n = 0
case("print, 20 changing numbers", 20, nil, function() n = n + 1; for i = 1, 20 do g.print("Score " .. n * i, 10, i * 12) end end)
case("print, 20 lines at fractions", 20, nil, function() n = n + 0.3; for i = 1, 20 do g.print("The quick brown fox", 10 + n % 50, i * 12) end end)
local LONG = ("The quick brown fox jumps over the lazy dog. "):rep(6)
case("printf, one wrapped paragraph", 1, nil, function() g.printf(LONG, 10, 10, 300, "center") end)
local text
case("Text object, 20 lines", 20, function() text = g.newText(font, "The quick brown fox") end, function() for i = 1, 20 do g.draw(text, 10, i * 12) end end)

-- ── shapes ───────────────────────────────────────────────────────
case("rectangle fill", 200, nil, function() for i = 1, 200 do g.rectangle("fill", i, i, 20, 10) end end)
case("rectangle line", 100, nil, function() for i = 1, 100 do g.rectangle("line", i, i, 20, 10) end end)
case("rectangle fill, round corners", 40, nil, function() for i = 1, 40 do g.rectangle("fill", i * 4, i, 60, 30, 6, 6) end end)
case("circle fill", 50, nil, function() for i = 1, 50 do g.circle("fill", i * 8, 50, 12) end end)
case("circle line", 50, nil, function() for i = 1, 50 do g.circle("line", i * 8, 50, 12) end end)
case("arc fill", 50, nil, function() for i = 1, 50 do g.arc("fill", i * 8, 50, 12, 0, 4) end end)
case("line", 200, nil, function() for i = 1, 200 do g.line(i, 0, i + 50, 100) end end)
local poly = { 0, 0, 20, 0, 30, 15, 15, 30, 0, 20 }
case("polygon fill", 100, nil, function() for i = 1, 100 do g.polygon("fill", poly) end end)

-- ── the rest of a game ───────────────────────────────────────────
local GLYPHS = " abcdefghijklmnopqrstuvwxyzT0123456789"
local imgfont
local function imagefont()
    if imgfont then return end
    local n = #GLYPHS
    local d = love.image.newImageData(n * 6 + 1, 8)
    d:mapPixel(function(x, y) if x % 6 == 0 then return 1, 0, 1, 1 end return 1, 1, 1, (x + y) % 2 end)
    imgfont = g.newImageFont(d, GLYPHS)
end
case("image font, print 20 lines", 20, imagefont, function()
    g.setFont(imgfont)
    for i = 1, 20 do g.print("the quick brown fox", 10, i * 12) end
    g.setFont(font)
end)
case("image font, printf a paragraph", 1, imagefont, function() g.setFont(imgfont); g.printf(LONG, 10, 10, 300, "center"); g.setFont(font) end)
case("image font, getWidth", 100, imagefont, function() for _ = 1, 100 do imgfont:getWidth("the quick brown fox") end end)
case("Font:getWidth", 100, nil, function() for _ = 1, 100 do font:getWidth("The quick brown fox") end end)
case("Font:getWidth, changing numbers", 100, nil, function() n = n + 1; for i = 1, 100 do font:getWidth(n * 1000 + i) end end)
local dots
case("points, one call each", 200, nil, function() for i = 1, 200 do g.points(i, i) end end)
case("points, a table of 200", 200, function() dots = {}; for i = 1, 200 do dots[i] = { rnd(W), rnd(H) } end end, function() g.points(dots) end)
case("points, coloured table of 200", 200, function() dots = {}; for i = 1, 200 do dots[i] = { rnd(W), rnd(H), 1, 0.5, 0, 1 } end end, function() g.points(dots) end)
case("setScissor", 100, nil, function() for i = 1, 100 do g.setScissor(i, i, 50, 50) end; g.setScissor() end)
case("setScissor, the same again", 100, nil, function() for i = 1, 100 do g.setScissor(5, 5, 50, 50); g.rectangle("fill", i, i, 9, 9) end; g.setScissor() end)
case("setBlendMode, the same again", 100, nil, function() for i = 1, 100 do g.setBlendMode("alpha"); g.rectangle("fill", i, i, 9, 9) end end)
case("setBlendMode", 100, nil, function() for _ = 1, 50 do g.setBlendMode("add"); g.setBlendMode("alpha") end end)
case("transformPoint", 100, nil, function() for i = 1, 100 do g.transformPoint(i, i) end end)
case("love.math.random", 300, nil, function() for _ = 1, 300 do love.math.random(1, 100) end end)
local gen
case("RandomGenerator:random", 100, function() gen = love.math.newRandomGenerator(7) end, function() for _ = 1, 100 do gen:random(1, 100) end end)
case("love.math.noise, 2D", 100, nil, function() for i = 1, 100 do love.math.noise(i * 0.13, 0.7) end end)
case("love.math.noise, 3D", 100, nil, function() for i = 1, 100 do love.math.noise(i * 0.13, 0.7, 0.3) end end)
local tr
case("Transform:setTransformation, draw", 50, function() tr = love.math.newTransform() end, function()
    for i = 1, 50 do g.push(); g.applyTransform(tr:setTransformation(i, i, 0.5, 2, 2)); g.draw(sheet, quads[1], 0, 0); g.pop() end
end)
local pixels
local function image() pixels = love.image.newImageData(32, 32); pixels:setPixel(0, 0, 1, 1, 1, 1) end
case("ImageData:getPixel", 256, image, function() for y = 0, 15 do for x = 0, 15 do pixels:getPixel(x, y) end end end)
case("ImageData:setPixel", 256, image, function() for y = 0, 15 do for x = 0, 15 do pixels:setPixel(x, y, 1, 0.5, 0, 1) end end end)
case("ImageData:mapPixel, 32x32", 1024, image, function() pixels:mapPixel(function(_, _, r, gr, b, a) return r, gr, b, a end) end)
case("newImage from ImageData, 32x32", 1, image, function() g.newImage(pixels) end)
local pad = love.joystick.getJoysticks()[1]
if pad then case("Joystick:isGamepadDown", 100, nil, function() for _ = 1, 100 do pad:isGamepadDown("a") end end) end
local canvas
-- ── love.physics ─────────────────────────────────────────────────
if love.physics then
    local world, bodies, total
    -- a pile that rests on the floor between two walls and never sleeps: every contact is solved in every step
    local function pile(count, shape, callback)
        return function()
            world, bodies = love.physics.newWorld(0, 600, false), {}
            local ground = love.physics.newBody(world, 0, 0)
            for _, e in ipairs({ { 0, 260, 480, 260 }, { 100, 0, 100, 260 }, { 380, 0, 380, 260 } }) do love.physics.newFixture(ground, love.physics.newEdgeShape(unpack(e))) end
            for i = 0, count - 1 do
                bodies[i + 1] = love.physics.newBody(world, 120 + i % 12 * 20, 250 - floor(i / 12) * 17, "dynamic")
                love.physics.newFixture(bodies[i + 1], shape(), 1)
            end
            for _ = 1, 30 do world:update(1 / 60) end
            if callback then world:setCallbacks(nil, nil, callback) end
        end
    end
    local function box() return love.physics.newRectangleShape(16, 16) end
    local function ball() return love.physics.newCircleShape(8) end
    local function step() world:update(1 / 60) end
    case("physics, 60 boxes in a pile, update", 60, pile(60, box), function() end, step)
    case("physics, 60 balls in a pile, update", 60, pile(60, ball), function() end, step)
    case("physics, 60 boxes, preSolve callback", 60, pile(60, box, function(a, b, contact) contact:isTouching() end), function() end, step)
    case("physics, read position and angle", 60, pile(60, box), function() for i = 1, #bodies do local b = bodies[i]; local x, y = b:getPosition(); total = x + y + b:getAngle() end end)
end

case("canvas, set and draw", 10, function() canvas = g.newCanvas(64, 64) end, function()
    for i = 1, 10 do g.setCanvas(canvas); g.rectangle("fill", i, i, 9, 9); g.setCanvas(); g.draw(canvas, i * 20, 0) end
end)

-- ── run ──────────────────────────────────────────────────────────
-- bench.lua splits the cases over several runs at the same time: part.lua says which share this one takes.
local first, last = 1, #cases
do
    local ok, part = pcall(require, "part")
    if ok and type(part) == "table" then first, last = floor(#cases * (part.at - 1) / part.of) + 1, floor(#cases * part.at / part.of) end
end
function love.load()
    local data = love.image.newImageData(64, 64)
    data:mapPixel(function(x, y)
        local edge = x % 16 == 0 or y % 16 == 0
        return edge and 1 or floor(x / 16) / 4 + 0.2, floor(y / 16) / 4 + 0.2, edge and 1 or 0.4, 1
    end)
    sheet = g.newImage(data)
    for i = 0, 15 do quads[i + 1] = g.newQuad(i % 4 * 16, floor(i / 4) * 16, 16, 16, 64, 64) end
    font = g.newFont(12)
    g.setFont(font)
end

local at, frame, spent, kb = first, 0, 0, 0
local now = love.timer.getTime
function love.update()
    local c = at <= last and cases[at]
    if not c then return end
    if frame == 0 then seed = 1; if c.setup then c.setup(); collectgarbage() end end
    if c.update then
        local t = now()
        c.update(1 / 60)
        if frame >= WARM then spent = spent + now() - t end
    end
end

function love.draw()
    local c = at <= last and cases[at]
    if not c then return end
    if frame == WARM then collectgarbage("stop"); kb = collectgarbage("count") end
    love.timer.sleep(0.02)   -- the last buffer flip is over by then: no draw below waits for the screen
    local t = now()
    c.draw()
    if frame >= WARM then spent = spent + now() - t end
    frame = frame + 1
    if frame == WARM + FRAMES then
        local ms = spent * 1000 / FRAMES
        log(string.format("BENCH %-34s %6.2f ms/frame %6.1f us/item %6.1f KB/frame", c.name, ms, ms * 1000 / c.items, (collectgarbage("count") - kb) / FRAMES))
        collectgarbage("restart")
        at, frame, spent = at + 1, 0, 0
        if at > last then log("BENCH end"); love.event.quit() end
    end
end
