-- Generic PSP boot for any LÖVE 11 game placed in game/ (main.lua, conf.lua optional).
-- Optional psp_config.lua next to the EBOOT: return { identity=, title=, os=, font= }.
package.path = "game/?.lua;game/?/init.lua;./?.lua"
if (PSP_LIVES or 0) == 0 then local f = io.open("psp_log.txt", "w"); if f then f:close() end end
-- watchdog.flag next to the EBOOT: log a traceback every 30M VM instructions (finds stalls)
if loadfile("watchdog.flag") then
    local n = 0
    PSP_HOOK = function() n = n + 1; if n <= 8 then PSP_LOG("WATCHDOG #" .. n .. " " .. debug.traceback("", 2)) end end
end
if loadfile("framelog.flag") then PSP_FRAMELOG = 120 end   -- framelog.flag: log every 120 presents
dofile("love_psp.lua")
dofile("shared.lua")
dofile("extras.lua")
dofile("run.lua")
-- There is no console to print to: the lines go to psp_log.txt, which `lovepsp.lua run` shows.
function print(...)
    local t = { ... }
    for i = 1, select("#", ...) do t[i] = tostring(t[i]) end
    PSP_LOG(table.concat(t, "\t"))
end
do
    -- io.write to the standard output too
    local write, output, stdout, line = io.write, io.output, io.stdout, ""
    function io.write(...)
        if output() ~= stdout then return write(...) end
        for i = 1, select("#", ...) do
            local v = select(i, ...)
            if type(v) ~= "string" and type(v) ~= "number" then
                error("bad argument #" .. i .. " to 'write' (string expected, got " .. (v == nil and "nil" or type(v)) .. ")", 2)
            end
            line = line .. v
        end
        local text, rest = line:match("^(.*)\n(.*)$")
        if text then line = rest; PSP_LOG(text) end
        return true
    end
end
-- ffi/jit/table.new shim for games written for LuaJIT (psp_ffi.lua is shipped with the backend)
local ffi_shim = loadfile("psp_ffi.lua"); if ffi_shim then package.preload.ffi = ffi_shim; ffi_shim() end
-- trace_require.flag next to the EBOOT: log every require (enter/leave) to find where a boot stops
if loadfile("trace_require.flag") then
    local real, depth = require, 0
    local gi = love.filesystem.getInfo
    love.filesystem.getInfo = function(path, ...)
        local r = gi(path, ...)
        if r == nil then PSP_LOG("getInfo MISSING: " .. tostring(path)) end
        return r
    end
    local rl = love.filesystem.load
    love.filesystem.load = function(path, ...)
        local before = collectgarbage("count")
        local fn, err = rl(path, ...)
        if not fn then return fn, err end
        return function(...)
            PSP_LOG("load> " .. tostring(path) .. string.format(" [lua %dKB]", collectgarbage("count")))
            local b = collectgarbage("count")
            local r = { fn(...) }
            local d = collectgarbage("count") - b
            if d > 256 then PSP_LOG(string.format("load %s: +%dKB (now %dKB)", tostring(path), d, collectgarbage("count"))) end
            return unpack(r)
        end
    end
    -- memory watch: every 200k VM instructions, log a traceback when the heap grew by more than 6 MB
    local rr = love.filesystem.read
    love.filesystem.read = function(path, ...)
        PSP_LOG("fs.read " .. tostring(path) .. string.format(" [lua %dKB]", collectgarbage("count")))
        return rr(path, ...)
    end
    local last = collectgarbage("count")
    local function memwatch()
        local c = collectgarbage("count")
        if c - last > 2048 then PSP_LOG(string.format("MEMWATCH heap %dKB (+%dKB)\n%s", c, c - last, debug.traceback("", 2))) end
        last = c
    end
    -- ring buffer of the last executed lines: "not enough memory" carries no traceback, this shows where it happened
    local ring, rn = {}, 0
    PSP_LINES = function() local t = {}; for i = 1, 40 do local e = ring[(rn + i) % 40 + 1]; if e then t[#t + 1] = e end end return table.concat(t, "\n") end
    local getinfo = debug.getinfo
    PSP_MEMWATCH = function(ev, line)
        if ev == "line" then local i = getinfo(2, "S"); rn = (rn + 1) % 40; ring[rn + 1] = i.short_src .. ":" .. line else memwatch() end
    end
    debug.sethook(PSP_MEMWATCH, "", 20000)
    function require(name)
        PSP_LOG(string.rep(" ", depth) .. "require> " .. tostring(name) .. string.format("  [lua %dKB free %dKB]", collectgarbage("count"), native.mem() / 1024)); depth = depth + 1
        local ok, r = pcall(real, name); depth = depth - 1
        PSP_LOG(string.rep(" ", depth) .. "require< " .. tostring(name) .. (ok and "" or (" ERR " .. tostring(r))))
        if not ok then error(r, 0) end
        return r
    end
end
if PSP_HOOK then debug.sethook(PSP_HOOK, "", 30000000) end
if native.palette and loadfile("nopalette.flag") then native.palette(false) end   -- A/B: RGBA8888 textures only
native.cpu(333)
native.begin_frame()

-- main.c starts the program over when it gets "restart" from here, and with the text in PSP_ERROR when it gets "error" and a text
local ended, text = lv1lua.runGame()
if ended == "restart" or ended == "error" then
    lv1lua.finishWrites()
    return ended, text
end
native.exit()
