-- The life of a game, as LÖVE's own boot.lua has it: conf.lua, main.lua, love.run, and the screen of an error. boot.lua calls
-- lv1lua.runGame().

local fs = love.filesystem

-- Standard LÖVE 11 main loop, until the game defines its own.
function love.run()
    if love.load then love.load(love.arg.parseGameArguments(arg), arg) end
    if love.timer then love.timer.step() end
    local dt = 0
    return function()
        if love.event then
            love.event.pump()
            for name, a, b, c, d, e, f in love.event.poll() do
                if name == "quit" then if not love.quit or not love.quit() then return a or 0 end end
                love.handlers[name](a, b, c, d, e, f)
            end
        end
        if love.timer then dt = love.timer.step() end
        if love.update then love.update(dt) end
        love.graphics.origin()
        love.graphics.clear(love.graphics.getBackgroundColor())
        if love.draw then love.draw() end
        love.graphics.present()
        if love.timer then love.timer.sleep(0.001) end
    end
end

-- The screen of an error is a life of its own: main.c ends the Lua state of the game and starts one with the text in PSP_ERROR. So it has
-- memory when the game took all of it, and nothing the game did to the window, the canvas or the sound is in its way.
local MARGIN, SCROLL = 16, 4
local function error_screen(text)
    lv1luaconf = { pointer = false }
    local g = love.graphics
    local font = g.newFont(12)
    g.setFont(font)
    text = "Error\n\n" .. text .. "\n\nSTART leaves the game. The error is in psp_log.txt too."
    local _, lines = font:getWrap(text, 480 - 2 * MARGIN)
    local hidden = math.max(0, #lines * font:getHeight() + 2 * MARGIN - 272)
    local top, step = 0, 0
    return function()
        love.event.pump()
        for name, _, button in love.event.poll() do
            if name == "quit" or name == "gamepadpressed" and button == "start" then return 1 end
            if button == "dpdown" or button == "dpup" then step = name == "gamepadreleased" and 0 or button == "dpdown" and SCROLL or -SCROLL end
        end
        top = math.max(0, math.min(hidden, top + step))
        g.clear(89 / 255, 157 / 255, 220 / 255)
        g.printf(text, MARGIN, MARGIN - top, 480 - 2 * MARGIN)
        g.present()
    end
end

local report, reported   -- the text for it, and the error it is about
-- LÖVE's handler, for a game that does not have its own, or that calls this one from it.
function love.errhand(msg)
    msg = tostring(msg)
    if not report then
        reported = msg
        local lines = { msg }
        for line in debug.traceback("", 2):gsub("^%s*stack traceback:", ""):gmatch("[^\n]+") do
            if not line:find("run.lua:", 1, true) and not line:find("boot.lua:", 1, true) and not line:find("'xpcall'", 1, true) then
                if #lines == 1 then lines[2] = "\nTraceback" end
                lines[#lines + 1] = (line:gsub("\t", ""))
            end
        end
        report = table.concat(lines, "\n")
    elseif msg ~= reported then report = report .. "\n\nThen, in the error handler:\n" .. msg end
    return function() return "error" end
end
local own_handler = love.errhand

local function log(msg)
    if PSP_LINES then PSP_LOG("LAST LINES:\n" .. PSP_LINES()) end
    local free, block = native.mem()
    PSP_LOG("FATAL: " .. msg .. string.format("  [lua %dKB, free %dKB, largest block %dKB, tex %dKB]", collectgarbage("count"), free / 1024, block / 1024,
        (native.tex_mem and native.tex_mem() or 0) / 1024))
    lv1lua.flushLog()
end

-- Loads conf.lua and main.lua and gives back what love.run returns.
local function start()
    arg = arg or { [0] = "EBOOT.PBP" }
    local conf = { window = {}, modules = {}, audio = {}, version = love._version }
    if fs.getInfo("conf.lua") then require("conf") end
    if love.conf then love.conf(conf) end
    lv1lua.openWindow(conf.window, conf.title)
    if conf.identity then fs.setIdentity(conf.identity) end
    if not fs.getInfo("main.lua") then error("No code to run\nThere is no main.lua in the folder \"game\" next to the EBOOT.", 0) end
    PSP_LOG("conf ok; running main.lua")
    require("main")
    PSP_LOG("main.lua ok")
    return love.run()
end

-- Runs the game to its end and returns what ended it: an exit code, "restart", or "error" and the text for the error screen.
--
-- An error calls love.errorhandler (or love.errhand) where it happened, so a traceback shows it, and what that returns is the loop from then
-- on. A handler that fails itself ends the game with the error screen, and so does an error that Lua calls no handler for: no memory.
function lv1lua.runGame()
    local loop, in_error, handled
    local function failed(msg)
        if in_error then   -- in the game's own handler, or in the loop it gave
            log(debug.traceback(tostring(msg), 2))
            loop = own_handler(msg)
        else
            in_error = true
            log(debug.traceback(tostring(msg), 2))
            local handler = love.errorhandler or love.errhand
            if handler ~= own_handler then own_handler(msg) end   -- the report begins where the first error is
            loop = handler(msg)
        end
        handled = true
    end
    local function call(f)
        handled = false
        local ok, result = xpcall(f, failed)
        if ok then return result end
        if not handled then
            if not report then log(tostring(result)); own_handler(result)
            else own_handler(result) end
            loop = function() return "error" end
        end
    end

    if PSP_ERROR then loop = error_screen(PSP_ERROR)
    else
        if loadfile("profile.flag") then dofile("profile.lua") end
        loop = false
        local main = call(start)
        if loop == false then loop = main end
    end
    local frames = 0
    while type(loop) == "function" do
        local result = call(loop)
        if result then return result, result == "error" and report or nil end
        frames = frames + 1
        if lv1lua.profileFrame then lv1lua.profileFrame() end
        if frames == 1 or frames % 300 == 0 then
            PSP_LOG(string.format("frame %d t=%.1f lua=%dKB free=%dKB tex=%dKB", frames, love.timer.getTime(), collectgarbage("count"), native.mem() / 1024, (native.tex_mem and native.tex_mem() or 0) / 1024))
        end
        -- the flags of boot.lua look for what stops a game dead: their lines are written at once
        if frames == 1 and not (native.emulator() or PSP_HOOK or PSP_MEMWATCH or PSP_FRAMELOG) then lv1lua.keepLog() end
    end
    return 1
end
