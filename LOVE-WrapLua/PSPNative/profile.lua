-- Where the time of a game goes: profile.txt next to the EBOOT. run.lua loads this file when there is a profile.flag, which
-- `lovepsp.lua run --profile` and `package --profile` make. native/src/profile.c does the counting.
--
-- The game is measured while it loads, and again from its first frame on. The report is written when the game ends, and in PPSSPP every few
-- seconds too, because closing the window of the emulator ends nothing.

local N = native
local SHOWN, WRITE_EVERY = 15, 5
local frames, began, written, loading = 0, 0, 0, nil

local sources = {}
-- the text of a line of the game, for the report
local function source(file, line)
    local lines = sources[file]
    if not lines then
        lines = {}
        local f = io.open("game/" .. file, "rb")
        if f then
            for s in f:lines() do lines[#lines + 1] = s:match("^%s*(.-)%s*$"):sub(1, 70) end
            f:close()
        end
        sources[file] = lines
    end
    return lines[line] or ""
end

local function report(title, data, seconds, count)
    -- looks at the game become milliseconds: of a frame, or of the whole
    local unit = seconds * 1000 / math.max(1, data.all) / count
    local each = count > 1 and "ms a frame" or "ms"
    local out = { title, "" }
    local function put(...) out[#out + 1] = string.format(...) end
    local waiting = data.screen + data.gpu + data.sleep + data.collector
    put("%8.2f  %s in all", data.all * unit, each)
    put("%8.2f  Lua and the functions of LÖVE", (data.all - waiting) * unit)
    put("%8.2f      of it outside the functions of the game: the loop, the end of a frame, screenshots", data.other * unit)
    put("%8.2f  garbage collection", data.collector * unit)
    put("%8.2f  waiting for the GPU to finish drawing", data.gpu * unit)
    put("%8.2f  waiting for the screen or asleep: time to spare", (data.screen + data.sleep) * unit)
    local function by(key) return function(a, b) if a[key] ~= b[key] then return a[key] > b[key] end return a.file .. a.line < b.file .. b.line end end
    local function list(places, key, text)
        table.sort(places, by(key))
        for i = 1, math.min(SHOWN, #places) do
            if places[i][key] * unit < 0.005 then break end
            put(text(places[i]))
        end
    end
    put("\nFunctions of the game, %s: alone (with the functions of LÖVE), and with the functions of the game they call", each)
    list(data.functions, "total", function(p)
        return "%8.2f %8.2f  %s  %s:%d", p.self * unit, p.total * unit, p.line == 0 and "main chunk" or p.name or "function", p.file, p.line
    end)
    put("\nLines of the game, %s, with the functions of LÖVE they call", each)
    list(data.lines, "self", function(p) return "%8.2f  %s:%d  %s", p.self * unit, p.file, p.line, source(p.file, p.line) end)
    return table.concat(out, "\n") .. "\n"
end

function lv1lua.writeProfile()
    local data = N.profile_read()
    if not data then return end
    local seconds = N.time() - began
    local text
    if frames == 0 then text = report(string.format("LOADING, %.1f seconds, no frame yet", seconds), data, seconds, 1)
    else
        text = loading .. "\n" .. report(string.format("PLAYING, %d frames in %.1f seconds, %.1f frames a second", frames, seconds, frames / seconds), data, seconds, frames)
    end
    local f = io.open("profile.txt", "wb")
    if f then f:write(text); f:close() end
end

-- The first call, after the first frame, ends the part that loads.
function lv1lua.profileFrame()
    local now = N.time()
    if not loading then
        local data = N.profile_read()
        if not data then return end
        loading = report(string.format("LOADING and the first frame, %.1f seconds", now - began), data, now - began, 1)
        N.profile_start()
        began, written = N.time(), now
        return
    end
    frames = frames + 1
    if now - written >= WRITE_EVERY and N.emulator() then
        lv1lua.writeProfile()
        written = now
    end
end

began = N.time()
if not N.profile_start() then PSP_LOG("no profile: not enough memory") end
