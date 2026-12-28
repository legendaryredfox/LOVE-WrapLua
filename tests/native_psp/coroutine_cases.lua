-- Coroutines that yield inside pcall and xpcall, which LÖVE's LuaJIT and the engine's Lua allow and Lua 5.1 does not.
-- Returns function(it), where it(name, fn) runs a case.
local WANT = [[
plain 1 suspended true a 1 2
plain 2 dead true true 11 end
direct 1 suspended true 1 2 3
direct 2 dead true true 1 10
fixed results 1 suspended true 5
fixed results 2 suspended true 6
fixed results 3 dead true true 1 true 2 20
error after yield 1 suspended true 1
error after yield 2 suspended true false boom
error after yield 3 dead false all
error value 1 suspended true 1
error value 2 dead true false true
xpcall 1 suspended true 1
xpcall 2 suspended true 2
xpcall 3 dead true true 1 2 20
xpcall error 1 suspended true 1
xpcall error 2 dead true false h:attempt to index loc
handler sees the stack 1 suspended true 1
handler sees the stack 2 dead true false true
nested 1 suspended true 1
nested 2 suspended true 2
nested 3 suspended true 3
nested 4 suspended true 4 false in true false in2
nested 5 dead true false out
outer handler after inner pcall 1 suspended true 1
outer handler after inner pcall 2 suspended true 2
outer handler after inner pcall 3 dead true false Hlate
pcall of pcall 1 suspended true 1
pcall of pcall 2 dead true true true false e
bad arguments inside 1 suspended true 1
bad arguments inside 2 dead true false bad argument #1 to 'pcall' (value expected)
not callable inside 1 suspended true 1
not callable inside 2 dead true true false attempt to call a nil value
handler fails 1 suspended true 1
handler fails 2 dead true false error in error handling
upvalues 1 suspended true 1
upvalues 2 dead true false 3 4
loop 1 suspended true 1
loop 2 suspended true 2
loop 3 suspended true 3
loop 4 suspended true 4
loop 5 suspended true 5
loop 6 suspended true 6
loop 7 suspended true 7
loop 8 suspended true 8
loop 9 suspended true 9
loop 10 suspended true 10
loop 11 suspended true 11
loop 12 suspended true 12
loop 13 suspended true 13
loop 14 suspended true 14
loop 15 suspended true 15
loop 16 suspended true 16
loop 17 suspended true 17
loop 18 suspended true 18
loop 19 suspended true 19
loop 20 suspended true 20
loop 21 dead true 14
many values 1 suspended true 1
many values 2 dead true 201
deep 1 suspended true bottom
deep 2 dead true false d24681012141618202224262830323436384042444648505254565860
body is pcall 1 suspended true 1
body is pcall 2 dead true true done
body is pcall that fails 1 suspended true 1
body is pcall that fails 2 dead true false f
body is yield 1 suspended true 1 2
body is yield 2 dead true 1 10
coroutine in coroutine 1 suspended true i1
coroutine in coroutine 2 suspended true false ie
coroutine in coroutine 3 dead true false last
yield in a metamethod's pcall 1 suspended true 1
yield in a metamethod's pcall 2 dead true true true]]

return function(it)
    it("coroutines yield across pcall and xpcall as in LuaJIT", function()
        local out = {}
        local function log(...) local t = { ... } for i = 1, select("#", ...) do t[i] = tostring(t[i]) end out[#out + 1] = table.concat(t, " ") end
        local function run(name, f, ...)
            local co = coroutine.create(f); local args = { ... }
            for step = 1, 50 do
                local r = { coroutine.resume(co, unpack(args)) }
                for i = 1, #r do r[i] = tostring(r[i]):gsub("^.-:%d+: ", "") end
                log(name, step, coroutine.status(co), unpack(r))
                if coroutine.status(co) == "dead" then return end
                args = { step, step * 10 }
            end
        end
        local Y = coroutine.yield
        run("plain", function(a) return pcall(function(...) local x, y = Y("a", ...); return x + y, "end" end, a, 2) end, 1)
        run("direct", function() return pcall(Y, 1, 2, 3) end)
        run("fixed results", function() local ok, a = pcall(Y, 5); local b, c, d = pcall(function() return Y(6) end); return ok, a, b, c, d end)
        run("error after yield", function() local ok, e = pcall(function() Y(1); error("boom") end); Y(ok, e); error("all", 0) end)
        run("error value", function() local t = {}; local ok, e = pcall(function() Y(1); error(t) end); return ok, e == t end)
        run("xpcall", function() return xpcall(function() local n = Y(1); return n, Y(2) end, function(e) return "h:" .. e end) end)
        run("xpcall error", function() return xpcall(function() Y(1); local x = nil; return x.y end, function(e) return "h:" .. tostring(e):gsub("^.-:%d+: ", ""):sub(1, 20) end) end)
        run("handler sees the stack", function()
            local function deep() Y(1); error("x") end
            return xpcall(function() local r = deep(); return r end, function() return select(2, debug.traceback("", 1):gsub("\n", "\n")) > 3 end)
        end)
        run("nested", function()
            return pcall(function()
                local a = { pcall(function() Y(1); error("in", 0) end) }
                local b = { xpcall(function() Y(2); return pcall(function() Y(3); error("in2", 0) end) end, print) }
                Y(4, a[1], a[2], b[1], b[2], b[3])
                error("out", 0)
            end)
        end)
        run("outer handler after inner pcall", function()
            return xpcall(function() pcall(function() Y(1) end); pcall(error); Y(2); error("late", 0) end, function(e) return "H" .. e end)
        end)
        run("pcall of pcall", function() return pcall(pcall, pcall, function() Y(1); error("e", 0) end) end)
        run("bad arguments inside", function() return pcall(function() Y(1); pcall() end) end)
        run("not callable inside", function() return pcall(function() Y(1); return pcall(nil) end) end)
        run("handler fails", function() return xpcall(function() Y(1); error("a", 0) end, function(e) error("b", 0) end) end)
        run("upvalues", function() local f; local ok = pcall(function() local u = 1; f = function() u = u + 1; return u end; Y(1); f(); error("x") end); return ok, f(), f() end)
        run("loop", function() local n = 0; for i = 1, 20 do local ok = pcall(function() Y(i); if i % 3 == 0 then error("e") end end); n = n + (ok and 1 or 0) end; return n end)
        run("many values", function() local t = {}; for i = 1, 200 do t[i] = i end; return select("#", pcall(function() Y(1); return unpack(t) end)) end)
        run("deep", function()
            local function f(n) if n == 0 then Y("bottom"); error("d", 0) end; local ok, e = pcall(f, n - 1); if n % 2 == 0 then error(e .. n, 0) end; return e end
            return pcall(f, 60)
        end)
        run("body is pcall", pcall, function() Y(1); return "done" end)
        run("body is pcall that fails", pcall, function() Y(1); error("f", 0) end)
        run("body is yield", Y, 1, 2)
        run("coroutine in coroutine", function()
            return pcall(function()
                local inner = coroutine.wrap(function() local ok, e = pcall(function() Y("i1"); error("ie", 0) end); Y(ok, e); error("last", 0) end)
                Y(inner()); Y(inner()); inner()
            end)
        end)
        run("yield in a metamethod's pcall", function() local ok = pcall(function() Y(1) end); return ok, (pcall(function() return setmetatable({}, { __index = function() return 7 end }).x end)) end)
        local stay = {}
        for i = 1, 300 do
            stay[i] = coroutine.wrap(function() local keep = { i }; local ok, v = pcall(function() local s = ("x"):rep(i); Y(); collectgarbage("step", 50); if i % 2 == 0 then error({ s = s }) end; return #s end)
                Y(ok, ok and v or #v.s, keep[1]) end)
            stay[i]()
        end
        collectgarbage(); collectgarbage()
        local good = 0
        for i = 1, 300 do local ok, v, k = stay[i](); if ok == (i % 2 == 1) and v == i and k == i then good = good + 1 end end
        if good ~= 300 then error(good .. " of 300 coroutines gave their values") end
        if pcall(Y, 1) then error("a yield outside a coroutine passed") end
        local n = 0
        for line in (WANT .. "\n"):gmatch("(.-)\n") do
            n = n + 1
            if out[n] ~= line then error(("line %d: want '%s', got '%s'"):format(n, line, tostring(out[n]))) end
        end
    end)
end
