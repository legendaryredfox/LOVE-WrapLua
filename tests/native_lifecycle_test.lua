-- The start, the end and the errors of a game on the native PSP backend (LOVE-WrapLua/PSPNative/boot.lua and run.lua), on the mock:
-- tests/games/lifecycle, which tests/native_psp/lifecycle.lua runs on the engine, and small games that fail while they load.

local T = dofile("tests/runner.lua")

if _VERSION ~= "Lua 5.1" then
    io.write("\n=== native PSP lifecycle: skipped on " .. _VERSION .. " ===\n")
    return T.summary()
end

local interpreter = (arg and arg[-1]) or "lua"
local root = io.popen("pwd"):read("*l")
local scratch = os.tmpname()
os.remove(scratch)
local function sh(cmd) local r = os.execute(cmd); return r == true or r == 0 end
local function put(path, data) local f = assert(io.open(path, "wb")); f:write(data); f:close() end
local function read(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end

-- main.c's part: a new Lua state for every life, until boot.lua does not answer "restart"
sh("mkdir -p '" .. scratch .. "'")
put(scratch .. "/host.lua", [[
bit = { band = function(a, b) local r, m = 0, 1; while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + m end; a, b, m = math.floor(a / 2), math.floor(b / 2), m * 2 end return r end }
native = dofile("]] .. root .. [[/tests/native_psp/mock_native.lua")
PSP_LIVES = tonumber(arg[1])
local error_file = io.open("error.txt", "rb")
if error_file then PSP_ERROR = error_file:read("*a"); error_file:close(); os.remove("error.txt") end
arg = nil
function native.exit() os.exit(0) end
if HOME then HOME() end
local ok, answer, text = pcall(dofile, "boot.lua")
if not ok then io.stderr:write(tostring(answer), "\n"); os.exit(1) end
if answer == "error" then local f = io.open("error.txt", "wb"); f:write(text); f:close() end
os.exit((answer == "restart" or answer == "error") and 3 or 1)
]])
local function play(game, before)
    local pkg = scratch .. "/pkg"
    sh(interpreter .. " tools/lovepsp.lua stage '" .. game .. "' '" .. pkg .. "' >/dev/null")
    local host = read(scratch .. "/host.lua")
    put(pkg .. "/host.lua", (before or "") .. "\n" .. host)
    sh("cd '" .. pkg .. "' && n=0; while [ $n -lt 20 ]; do TESTDIR='" .. root .. "/tests/native_psp' timeout 20 " .. interpreter .. " host.lua $n 2>>err.txt; [ $? -eq 3 ] || break; n=$((n+1)); done")
    return (read(pkg .. "/psp_log.txt") or "no log") .. (read(pkg .. "/err.txt") or ""), pkg
end
local function game(files)
    local dir = scratch .. "/game"
    sh("rm -rf '" .. dir .. "' && mkdir -p '" .. dir .. "'")
    for name, data in pairs(files) do put(dir .. "/" .. name, data) end
    return dir
end
-- what the error screen shows, and START
local SHOW = [[
HOME = function()
    local shown = false
    native.pad = function() return shown and 0x8 or 0, 0, 0 end
    local printf = native.font_printf
    native.font_printf = function(f, text, ...) PSP_LOG("SHOWN " .. tostring(text)); shown = true; return printf(f, text, ...) end
end
]]

T.describe("the lives of a game on the native PSP backend", function()
    T.it("restarts, its own error screen and the wrapper's", function()
        local log = play("tests/games/lifecycle", SHOW)
        local problems = dofile("tests/native_psp/lifecycle_judge.lua")(log)
        if problems[1] then error(table.concat(problems, "\n") .. "\n" .. log, 0) end
        T.ok(log:find("SHOWN Error.-the first error.-in function 'load'.-Then, in the error handler:\n"), log:sub(-1500))
    end)
    T.it("a syntax error in main.lua is on the screen", function()
        local log = play(game({ ["main.lua"] = "love.draw = = 1\n" }), SHOW)
        T.ok(log:find("SHOWN Error.-main%.lua:1:"), log)
    end)
    T.it("so are one in conf.lua and an error in love.conf", function()
        local log = play(game({ ["main.lua"] = "", ["conf.lua"] = "x = = 1\n" }), SHOW)
        T.ok(log:find("SHOWN Error.-conf%.lua:1:"), log)
        log = play(game({ ["main.lua"] = "", ["conf.lua"] = "function love.conf(t) t.none.width = 1 end\n" }), SHOW)
        T.ok(log:find("SHOWN Error.-conf%.lua:1:"), log)
    end)
    T.it("a game without main.lua says so", function()
        T.ok(play(game({ ["readme.txt"] = "x" }), SHOW):find("SHOWN Error.-No code to run"))
    end)
    T.it("a stack overflow reaches the screen", function()
        local log = play(game({ ["main.lua"] = "function love.update() local function f() return 1 + f() end f() end\n" }), SHOW)
        T.ok(log:find("SHOWN Error.-stack overflow"), log:sub(-1500))
    end)
    T.it("a handler of the game that ends in LÖVE's", function()
        local log = play(game({ ["main.lua"] = [[
            local usual = love.errorhandler or love.errhand
            function love.errorhandler(msg) PSP_LOG("MINE " .. msg); return usual(msg) end
            function love.load() error("once") end
        ]] }), SHOW)
        T.ok(log:find("MINE game/main.lua:3: once", 1, true) and log:find("SHOWN Error.-once.-Traceback"), log)
        T.ok(not log:find("Then, in the error handler", 1, true), log)
    end)
    T.it("an error that is not a text does too", function()
        T.ok(play(game({ ["main.lua"] = "function love.load() error({}) end\n" }), SHOW):find("SHOWN Error.-table: "))
    end)
    T.it("love.run that plays the whole game and returns nothing ends it", function()
        local log = play(game({ ["main.lua"] = "function love.run() PSP_LOG('PLAYED') end\nfunction love.update() PSP_LOG('AGAIN') end\n" }))
        T.ok(log:find("PLAYED", 1, true) and not log:find("AGAIN", 1, true), log)
    end)
    T.it("HOME asks love.quit, which cannot refuse", function()
        local log, pkg = play(game({ ["main.lua"] = [[
            local n = 0
            function love.update() n = n + 1; if n == 3 then native.leaving = true end end
            function love.quit() love.filesystem.write("saved.txt", "yes"); PSP_LOG("QUIT " .. n); return true end
        ]] }), "HOME = function() native.end_frame = function() if native.exit_due() then PSP_LOG('LEFT'); os.exit(0) end end end")
        T.ok(log:find("QUIT 3", 1, true), log)
        T.ok(log:find("QUIT 3\nLEFT", 1, true), log)
        T.eq(read(pkg .. "/save/saved.txt"), "yes")
    end)
end)

sh("rm -rf '" .. scratch .. "'")
io.write("\n=== native PSP lifecycle ===\n")
return T.summary()
