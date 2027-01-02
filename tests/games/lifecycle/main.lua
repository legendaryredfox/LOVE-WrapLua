-- One life after another: each changes what a game can change, or fails in its own way, and the next one looks at what it finds. The
-- number of the life is in the save folder, and every result is a line "LIFE ..." in psp_log.txt. tests/native_psp/lifecycle.lua runs
-- it on the engine, tests/native_lifecycle_test.lua on the mock.
local life = tonumber(love.filesystem.read("life.txt") or "") or 1
love.filesystem.write("life.txt", tostring(life + 1))

local function say(...) PSP_LOG("LIFE " .. life .. " " .. table.concat({ ... }, " ")) end
local function check(name, got, want)
    if got ~= want then say("FAIL", name .. ": want " .. tostring(want) .. ", got " .. tostring(got)) end
end
local g = love.graphics
local RESTARTS = 6   -- lives that only restart, to see that no memory is lost

local function defaults()
    check("identity", love.filesystem.getIdentity(), "lifecycle")
    check("title", love.window.getTitle(), "Life & Cycle")
    check("width", g.getWidth(), 960)
    check("line width", g.getLineWidth(), 1)
    check("line join", g.getLineJoin(), "miter")
    check("point size", g.getPointSize(), 1)
    check("blend mode", table.concat({ g.getBlendMode() }, " "), "alpha alphamultiply")
    check("scissor", g.getScissor(), nil)
    check("stencil test", table.concat({ g.getStencilTest() }, " "), "always 0")
    check("colour", table.concat({ g.getColor() }, " "), "1 1 1 1")
    check("canvas", g.getCanvas(), nil)
    check("shader", g.getShader(), nil)
    check("volume", love.audio.getVolume(), 1)
    check("sources", love.audio.getActiveSourceCount(), 0)
    check("depth", g.getStackDepth(), 0)
    check("place of the origin", table.concat({ g.transformPoint(0, 0) }, " "), "0 0")
end

local kept = {}
local function change()
    g.setLineWidth(5); g.setLineJoin("none"); g.setPointSize(4); g.setBlendMode("add"); g.setScissor(10, 10, 20, 20)
    g.setColor(0.5, 0, 0, 0.5); g.setStencilTest("greater", 3); g.setColorMask(true, false, false, true)
    g.push("all"); g.translate(30, 40)
    for i = 1, 20 do
        local data = love.image.newImageData(128, 128)
        kept[i] = g.newImage(data)
        g.draw(kept[i], i, i)
    end
    g.print("drawn with a font that goes away", 10, 10)
    g.print("drawn with a font that goes away", 10, 10)
    love.audio.setVolume(0.25)
    for i = 1, 80 do
        local source = love.audio.newSource(love.sound.newSoundData(2000, 44100, 16, 1))
        source:setLooping(true)
        if i < 9 then source:play() end
        kept[#kept + 1] = source
    end
    if love.physics then
        local world = love.physics.newWorld(0, 100)
        world:setCallbacks(function() end, function() end)
        for i = 1, 10 do
            local body = love.physics.newBody(world, i, i, "dynamic")
            love.physics.newFixture(body, love.physics.newCircleShape(2)):setUserData({ i })
        end
        world:update(0.1)
        kept[#kept + 1] = world
    end
    kept[#kept + 1] = g.newShader("extern number k; vec4 effect(vec4 c, Image t, vec2 p, vec2 s) { return Texel(t, p) * c * k; }")
    kept[#kept]:send("k", 0.5)
    g.setShader(kept[#kept])
    love.thread.newThread("love.filesystem.write('thread.txt', ('x'):rep(3000))"):start()
    local file = love.filesystem.newFile("open.txt", "w")
    file:write("not closed by the game")
    kept[#kept + 1] = file
    local canvas = g.newCanvas(100, 100)
    g.setCanvas(canvas)
    g.circle("fill", 5, 5, 5)
end

local frames = 0
local function restart_soon() if frames == 3 then love.event.quit("restart") end end
function love.draw() g.print("life " .. life, 20, 20) end

if life <= RESTARTS then
    function love.load(args, raw)
        check("arguments", type(args) .. " " .. type(raw), "table table")
        collectgarbage(); collectgarbage()
        say("memory", string.format("%d", native.heap() / 1024))
        defaults()
        if life > 1 then
            check("open file", love.filesystem.read("open.txt"), "not closed by the game")
            check("file of a thread", #(love.filesystem.read("thread.txt") or ""), 3000)
        end
    end
    function love.update()
        frames = frames + 1
        if frames == 3 then change() end
        restart_soon()
    end
    function love.quit() say("quit") return false end
elseif life == RESTARTS + 1 then
    -- the game's own screen for errors, called where the error is
    function love.update() local function broken() error("broken on purpose") end broken() end
    function love.errorhandler(msg)
        say("errorhandler", msg, tostring(debug.traceback():find("broken") ~= nil))
        return function() frames = frames + 1; g.present(); if frames == 3 then return "restart" end end
    end
elseif life == RESTARTS + 2 then
    -- a handler that fails: the wrapper's screen has both errors
    love.errhand = function() error("the handler is broken too") end
    function love.load() error("the first error") end
end
