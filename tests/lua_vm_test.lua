-- The interpreter of the native PSP backend: Lua 5.1.5 with our patch, built with the host C compiler, Lua's own assertions and the
-- address sanitizer, runs tests/native_c/lua_vm.lua and language.lua, and
-- native/src/profile.c over it. Skipped when there is no cc.

local T = dofile("tests/runner.lua")

local function ok(cmd)
    local r = os.execute(cmd)
    return r == 0 or r == true
end

io.write("\n=== native PSP interpreter (C) ===\n")
if not ok("command -v cc >/dev/null 2>&1 && command -v patch >/dev/null 2>&1") then
    io.write("  skipped: no C compiler or no patch\n")
    return T.summary()
end

local dir = os.tmpname()
os.remove(dir)
local src = dir .. "/lua-5.1.5/src"
T.describe("Lua 5.1.5 with native/third_party/lua-5.1.5-psp.patch", function()
    T.it("compiles", function()
        T.ok(ok("mkdir '" .. dir .. "' && tar xzf native/third_party/lua-5.1.5.tar.gz -C '" .. dir .. "'"
            .. " && patch -s -p0 -d '" .. dir .. "/lua-5.1.5' --strip=1 < native/third_party/lua-5.1.5-psp.patch"), "the patch does not apply")
        T.ok(ok("cd '" .. src .. "' && rm -f luac.c print.c && ls *.c | xargs -P 4 -n 4 cc -c -O1 -w -fsanitize=address,undefined"
            .. " -fno-sanitize-recover=undefined -DLUA_USE_POSIX -include assert.h -Dlua_assert=assert && cc -fsanitize=address,undefined *.o -o lua -lm"), "cc failed")
    end)
    T.it("behaves as Lua 5.1", function()
        local p = io.popen("ASAN_OPTIONS=detect_leaks=0 '" .. src .. "/lua' tests/native_c/lua_vm.lua 2>&1")
        local out = p:read("*a")
        p:close()
        T.ok(out:match("lua: ok"), out)
    end)
    T.it("has what LuaJIT adds to the language", function()
        local p = io.popen("ASAN_OPTIONS=detect_leaks=0 '" .. src .. "/lua' tests/native_c/language.lua 2>&1")
        local out = p:read("*a")
        p:close()
        T.ok(out:match("language: %d+ passed, 0 failed"), out)
    end)
    T.it("the profiler finds where the time goes", function()
        T.ok(ok("cc -O1 -w -fsanitize=address,undefined -fno-sanitize-recover=undefined -DLUA_USE_POSIX -DPROFILE_NO_THREAD -include assert.h -Dlua_assert=assert -I'" .. src
            .. "' native/src/profile.c tests/native_c/profile_test.c $(ls '" .. src .. "'/*.o | grep -v '/lua.o') -o '" .. dir .. "/profile' -lm"), "cc failed")
        local p = io.popen("ASAN_OPTIONS=detect_leaks=0 '" .. dir .. "/profile' tests/native_c/profile.lua 2>&1")
        local out = p:read("*a")
        p:close()
        T.ok(out:match("profile: ok"), out)
    end)
end)
os.execute("rm -rf '" .. dir .. "'")
return T.summary()
