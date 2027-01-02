-- What LuaJIT, which LÖVE runs games on, adds to Lua 5.1: the native PSP backend's interpreter has it through its patch.
-- Returns function(it), where it(name, fn) runs a case. Holds on LuaJIT 2.1, on the patched Lua on the desktop and on the engine. The code
-- under test is in strings, so that any Lua can read this file.

local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function eq(a, b) if a ~= b then error("got " .. show(a) .. ", want " .. show(b), 2) end end
local function run(code, ...) return assert(loadstring(code, "=c"))(...) end
local function refuses(code, why)
    local f, e = loadstring(code, "=c")
    if f then error("compiled: " .. code, 2) end
    if not e:find(why, 1, true) then error("got " .. show(e) .. ", want " .. show(why), 2) end
end
local function fails(why, f, ...)
    local good, e = pcall(f, ...)
    if good then error("no error, want " .. show(why), 2) end
    if not tostring(e):find(why, 1, true) then error("got " .. show(e) .. ", want " .. show(why), 2) end
end
local function temporary(text, f)
    local name = os.getenv and os.getenv("HOME") and os.tmpname() or "language.tmp"
    local file = assert(io.open(name, "wb")); file:write(text); file:close()
    local good, e = pcall(f, name)
    os.remove(name)
    if not good then error(e, 0) end
end

return function(it)
    it("goto continue in every loop", function()
        eq(run("local s = '' for i = 1, 5 do if i % 2 == 0 then goto continue end s = s .. i ::continue:: end return s"), "135")
        eq(run("local s = '' for _, v in ipairs({ 1, 2, 3 }) do if v == 2 then goto continue end s = s .. v ::continue:: end return s"), "13")
        eq(run("local s, i = '', 0 while i < 5 do i = i + 1 if i == 3 then goto continue end s = s .. i ::continue:: end return s"), "1245")
        eq(run("local s, i = '', 0 repeat i = i + 1 if i == 3 then goto continue end s = s .. i ::continue:: until i == 5 return s"), "1245")
        eq(run("local n = 0 for i = 1, 3 do for j = 1, 3 do if j == 2 then goto outer end n = n + 1 end ::outer:: end return n"), 3)
        eq(run("local n = 0 for i = 1, 3 do for j = 1, 3 do if i == 2 then goto done end n = n + 1 end end ::done:: return n"), 3)
        eq(run("for i = 1, 3 do local a = i if a == 2 then goto continue end local b = a ::continue:: end return 'ok'"), "ok")
    end)
    it("goto back, out of blocks and between labels", function()
        eq(run("local i = 1 ::top:: if i < 10 then i = i * 2 goto top end return i"), 16)
        eq(run("do goto a end ::b:: do return 'b' end ::a:: goto b"), "b")
        eq(run("do ::x:: end do goto x end ::x:: return 1"), 1)
        eq(run("local n = 0 ::a:: n = n + 1 do if n < 3 then goto a end goto b ::a:: n = 100 ::b:: end return n"), 100)
        eq(run("local function f(x) if x then goto yes end do return 'no' end ::yes:: return 'yes' end return f(true) .. f(false)"), "yesno")
        eq(run("local s = 0 for i = 1, 4 do ::again:: s = s + 1 if s == 2 then goto again end if s > 3 then break end end return s"), 4)
        eq(run("::a:: ::b:: local t = {} ::c:: t[#t + 1] = 1 if #t < 3 then goto c end return #t"), 3)
        eq(run("local x = 1 if x == 1 then goto e else x = 5 end x = 7 ::e:: return x"), 1)
    end)
    it("a local that a closure keeps is a new one after every goto", function()
        eq(run([[local t, i = {}, 0
            ::top:: local x = i  t[#t + 1] = function() x = x + 1 return x end  i = i + 1
            if i < 3 then goto top end
            t[1]() return t[1]() .. t[2]() .. t[3]()]]), "223")
        eq(run([[local t = {}
            for i = 1, 3 do local x = i * 10 t[i] = function() return x end if i == 2 then goto continue end x = x + 1 ::continue:: end
            return t[1]() .. ' ' .. t[2]() .. ' ' .. t[3]()]]), "11 20 31")
        -- the block is left before the closure in the text, after it in time
        eq(run([[local f, c
            do local x = 'kept' ::again:: if c then goto out end f = function() return x end c = true goto again end
            ::out:: local a, b = 'lost', 'lost' return f()]]), "kept")
        eq(run([[local f, c
            while true do local x = 'kept' ::again:: if c then break end f = function() return x end c = true goto again end
            local a, b = 'lost', 'lost' return f()]]), "kept")
        eq(run([[local fs = {}
            for i = 1, 2 do for j = 1, 2 do local k = i * 10 + j fs[#fs + 1] = function() return k end if j == 1 then goto next end k = -k ::next:: end end
            return fs[1]() + fs[2]() + fs[3]() + fs[4]()]]), 11 - 12 + 21 - 22)
    end)
    it("goto is a name where no name follows", function()
        eq(run("local goto = 4 goto = goto + 1 return goto"), 5)
        eq(run("local t = { goto = 1 } t.goto = t.goto + 1 function t:f() return self.goto end return t:f()"), 2)
    end)
    it("what goto and labels refuse", function()
        refuses("goto x", "c:1: undefined label 'x'")
        refuses("do ::x:: end\ngoto x", "c:2: undefined label 'x'")
        refuses("::x:: return function() goto x end", "undefined label 'x'")
        refuses("::x:: ::x::", "duplicate label 'x'")
        refuses("goto x; local a ::x:: print(a)", "c:1: <goto x> jumps into the scope of local 'a'")
        refuses("repeat goto c; local z; ::c:: until z", "<goto c> jumps into the scope of local 'z'")
        refuses("break", "")
        refuses("::x", "")
    end)
    it("goto in a function that is dumped and loaded again", function()
        local code = "local t = {} for i = 1, 3 do local x = i t[i] = function() return x end if i == 2 then goto continue end x = -x ::continue:: end return t[1]() + t[2]() * 10 + t[3]() * 100"
        eq(run(code), -1 + 20 - 300)
        eq(loadstring(string.dump(loadstring(code)))(), -281)
    end)
    it("escapes in strings", function()
        eq(run([[return "\x41\x6a\xfF"]]), "Aj\255")
        eq(run("return 'a\\z  \n\t  b\\z'"), "ab")
        eq(run([[return "\u{41}\u{e7}\u{20AC}\u{1F600}"]]), "A\195\167\226\130\172\240\159\152\128")
        refuses([[return "\xZZ"]], "invalid escape sequence")
        refuses([[return "\x4"]], "invalid escape sequence")
        refuses([[return "\u{110000}"]], "invalid escape sequence")
        refuses([[return "\u41"]], "invalid escape sequence")
    end)
    it("numbers in binary and hexadecimal", function()
        eq(run("return 0b101 + 0B1"), 6)
        eq(run("return 0x1p4 + 0x.8 + 0xA.8p1"), 37.5)
        eq(run("return 0x10 + 0xFF + 0x1p-1"), 271.5)
        eq(run("return 3e+2 + 3E-1 * 10 + .5"), 303.5)
        eq(run("return 0xe+1"), 15)
        eq(tonumber("0b101"), 5); eq(tonumber("-0b11"), -3); eq(tonumber(" 0b1 "), 1); eq(tonumber("0x1p4"), 16); eq(tonumber("-0x10"), -16)
        eq(tonumber("0b2"), nil); eq(tonumber("0b"), nil); eq(tonumber("0x"), nil); eq(tonumber("1e"), nil); eq(tonumber("1_0"), nil)
        refuses("return 0b12", "malformed number"); refuses("return 3x", "malformed number"); refuses("return 1..2", "malformed number")
    end)
    it("names with letters beyond ASCII, a byte order mark and a #! line", function()
        eq(run("local posição = { maçã = 2 } posição.maçã = posição.maçã + 1 return posição.maçã"), 3)
        eq(run("\239\187\191return 7"), 7)
        eq(run("#!/usr/bin/lua\nreturn debug.getinfo(1, 'l').currentline"), 2)
        eq(run("\239\187\191#!x\nreturn 8"), 8)
        temporary("\239\187\191return ...", function(name) eq(loadfile(name)(9), 9); eq(dofile(name), nil) end)
    end)
    it("load takes a string, a mode and an environment", function()
        eq(load("return 7")(), 7)
        eq(load("return x", "n", "t", { x = 3 })(), 3)
        eq(loadstring("return x", "n", "bt", { x = 4 })(), 4)
        eq(load("return x", "n", nil, { x = 5 })(), 5)
        local parts = { "return ", "x", " + 1" }
        eq(load(function() return table.remove(parts, 1) end, "n", "t", { x = 1 })(), 2)
        eq(load(string.dump(function() return 6 end), "n", "b")(), 6)
        eq(select(2, load("return 1", "n", "b")), "attempt to load chunk with wrong mode")
        eq(select(2, load(string.dump(function() end), "n", "t")), "attempt to load chunk with wrong mode")
        eq(select(2, load(function() return "" end)), nil)
        local f, e = load("x =", "=here"); eq(f, nil); eq(e:match("^here:1: "), "here:1: ")
        eq(select(2, load("x =")):match("^%[string \"x =\"%]:1: "), "[string \"x =\"]:1: ")
        eq(getfenv(load("return 1")), getfenv(0))
        fails("bad argument #1", load, nil); fails("boom", function() assert(load(function() error("boom") end)) end)
        temporary("return x", function(name)
            eq(loadfile(name, "t", { x = 8 })(), 8)
            eq(select(2, loadfile(name, "b")), "attempt to load chunk with wrong mode")
            eq(loadfile(name .. ".none"), nil)
        end)
    end)
    it("xpcall passes arguments", function()
        local function h(e) return "h:" .. tostring(e) end
        local function count(...) return select("#", ...), ... end
        local function list(...) local t = {} for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end return table.concat(t, " ") end
        eq(list(xpcall(count, h)), "true 0")
        eq(list(xpcall(count, h, nil, 2, nil)), "true 3 nil 2 nil")
        eq(list(xpcall(function(a, b) error(a .. b, 0) end, h, "x", "y")), "false h:xy")
        local co = coroutine.wrap(function() return xpcall(function(a) local b = coroutine.yield(a) error(a + b, 0) end, h, 1) end)
        eq(co(), 1); eq(list(co(2)), "false h:3")
    end)
    it("string.format, rep and patterns", function()
        local object = setmetatable({}, { __tostring = function() return "object" end })
        eq(("%s %s %s"):format(nil, true, object), "nil true object")
        eq(("%5s|%-5s|%.2s|%s"):format(nil, true, "abc", 1.5), "  nil|true |ab|1.5")
        eq(("%s"):format(("x"):rep(200)), ("x"):rep(200)); eq(("%s"):format("a\0b"), "a\0b")
        eq(("%q"):format("a\0001\13\n\"\\\127z\1"), '"a\\0001\\13\\\n\\"\\\\\\127z\\1"')
        eq(("%q"):format(5), '"5"')
        eq(("%d %i %5.1f %x %c"):format(3.7, -3, 2.5, 255, 65), "3 -3   2.5 ff A")
        fails("bad argument #2", string.format, "%d", {}); fails("bad argument #2", string.format, "%s")
        eq(("ab"):rep(3, "-"), "ab-ab-ab"); eq(("ab"):rep(1, "-"), "ab"); eq(("ab"):rep(0, "-"), ""); eq((""):rep(3, ","), ",,"); eq(("ab"):rep(2), "abab")
        eq(("  a!\1 "):match("%g+"), "a!"); eq(("ab c"):match("%G"), " ")
    end)
    it("math.log with a base, table.move", function()
        eq(math.log(8, 2), 3); eq(math.log(1), 0)
        eq(math.floor(math.log(1000, 10) + 0.5), 3); eq(math.floor(math.log(81, 3) * 100 + 0.5), 400)
        eq(table.concat(table.move({ 1, 2, 3, 4 }, 2, 4, 1)), "2344")
        eq(table.concat(table.move({ 1, 2, 3, 4 }, 1, 3, 2)), "1123")
        eq(table.concat(table.move({ 1, 2, 3 }, 1, 3, 2, { 9 })), "9123")
        eq(#table.move({ 1, 2 }, 1, 0, 1, {}), 0)
        fails("bad argument #1", table.move, 1, 1, 1, 1)
    end)
    it("nan and infinity as text", function()
        local zero = 0
        eq(tostring(zero / zero), "nan"); eq(tostring(-(zero / zero)), "nan"); eq(tostring(1 / zero), "inf"); eq(-1 / zero .. "", "-inf")
    end)
    it("reading lines and formats of files", function()
        temporary("l1\nl2\n3 4", function(name)
            local out = {}
            for a, b in io.lines(name, 1, "*L") do out[#out + 1] = a .. "|" .. tostring(b) end
            eq(table.concat(out, ";"), "l|1\n;l|2\n;3| 4")
            local f = io.open(name)
            eq(f:read("L"), "l1\n"); eq(f:read("*l"), "l2"); eq(f:read("n"), 3); eq(f:read("a"), " 4"); eq(f:read("l"), nil); f:seek("set")
            local first = {}
            for line in f:lines("L") do first[#first + 1] = line end
            eq(table.concat(first), "l1\nl2\n3 4"); f:close()
            local n = 0
            for line in io.lines(name) do n = n + #line end
            eq(n, 7)
        end)
    end)
    it("debug, coroutine and package", function()
        local i = debug.getinfo(loadstring("return function(a, b, ...) end")(), "u")
        eq(i.nparams, 2); eq(i.isvararg, true); eq(i.nups, 0)
        i = debug.getinfo(print, "u"); eq(i.nparams, 0); eq(i.isvararg, true)
        eq(debug.getlocal(function(a, b) local c end, 2), "b"); eq(debug.getlocal(function(a, b) local c end, 3), nil)
        local x, y = 1, 2
        local function f() return x end
        local function g() return y end
        eq(debug.upvalueid(f, 1) == debug.upvalueid(g, 1), false)
        debug.upvaluejoin(f, 1, g, 1); eq(f(), 2); eq(debug.upvalueid(f, 1) == debug.upvalueid(g, 1), true)
        y = 3; collectgarbage(); eq(f(), 3)
        eq(coroutine.isyieldable(), false); eq(coroutine.wrap(function() return coroutine.isyieldable() end)(), true)
        local none, tried = package.searchpath("no.pe", "./?.lua;./?/x.lua"); eq(none, nil); eq(tried, "\n\tno file './no/pe.lua'\n\tno file './no/pe/x.lua'")
        temporary("", function(name) eq(package.searchpath(name, "?", ""), name) end)
    end)
    it("a traceback of a deep stack has its first and its last levels", function()
        local want
        for _, depth in ipairs({ 30, 31, 32, 37, 1000, 15000 }) do
            local trace
            local function down(n) if n == 0 then trace = debug.traceback("here") return 0 end return 1 + down(n - 1) end
            coroutine.wrap(function() down(depth) end)()
            local lines = {}
            for line in trace:gmatch("[^\n]+") do lines[#lines + 1] = line end
            want = want or #lines
            eq(#lines, want); eq(lines[14], "\t..."); eq(lines[15], lines[13]); eq(lines[#lines]:match("in function <"), "in function <")
        end
    end)
end
