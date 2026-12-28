-- How the native PSP backend plays a Source in its place and through its filter (native/src/place.c, native/src/mix.c, no platform headers),
-- compiled with the host C compiler and checked against what desktop LÖVE played. Skipped when there is no cc.
local T = dofile("tests/runner.lua")

local function ok(cmd)
    local r = os.execute(cmd)
    return r == 0 or r == true
end

io.write("\n=== native PSP places and filters (C) ===\n")
if not ok("command -v cc >/dev/null 2>&1") then
    io.write("  skipped: no C compiler\n")
    return T.summary()
end

local exe = os.tmpname()
T.describe("place_heard and shelves_run", function()
    T.it("play as LÖVE does", function()
        T.ok(ok("cc -O2 -Wall -Werror -o '" .. exe .. "' tests/native_c/place_test.c native/src/place.c native/src/mix.c -lm 2>&1"), "cc failed")
        local p = io.popen("'" .. exe .. "' 2>&1")
        local out = p:read("*a")
        p:close()
        T.ok(out:match("place: %d+ cases ok"), out)
    end)
end)
os.remove(exe)
return T.summary()
