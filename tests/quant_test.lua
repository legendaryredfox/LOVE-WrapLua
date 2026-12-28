-- The colours of mipmaps in the native PSP backend (native/src/quant.c, no platform headers), compiled with the host C compiler.
-- Skipped when there is no cc.

local T = dofile("tests/runner.lua")

local function ok(cmd)
    local r = os.execute(cmd)
    return r == 0 or r == true
end

io.write("\n=== native PSP mipmap colours (C) ===\n")
if not ok("command -v cc >/dev/null 2>&1") then
    io.write("  skipped: no C compiler\n")
    return T.summary()
end

local exe = os.tmpname()
T.describe("quantize", function()
    T.it("compiles", function()
        T.ok(ok("cc -O2 -Wall -Werror -o '" .. exe .. "' tests/native_c/quant_test.c native/src/quant.c -lm 2>&1"), "cc failed")
    end)
    T.it("keeps few colours and reduces many to 256", function()
        local p = io.popen("'" .. exe .. "' 2>&1")
        local out = p:read("*a")
        p:close()
        T.ok(out:match("quant: ok"), out)
    end)
end)
os.remove(exe)
return T.summary()
