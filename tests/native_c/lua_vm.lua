-- What the patch to Lua 5.1.5 (native/third_party/lua-5.1.5-psp.patch) must not change, run by tests/lua_vm_test.lua on that Lua.
local function eq(a, b) if a ~= b then error("got " .. tostring(a) .. ", want " .. tostring(b), 2) end end
local function ok(v, why) if not v then error(why or "false", 2) end end
local function msg(f, ...) local _, e = pcall(f, ...); return (e:gsub("^[^:]*:%d+: ", "")) end
local function test(name, f) local good, why = xpcall(f, debug.traceback); if not good then print("FAIL " .. name .. ": " .. why); os.exit(1) end end

local big = {}; for i = 1, 300 do big["k" .. i] = i; big[i] = i end

test("pairs goes through every key once, in the order of next, while the loop removes them", function()
    local t = { 1, 2, nil, 4, x = 1, y = 2, [10] = 3, [true] = 5 }
    local n, sum = 0, 0
    for k, v in pairs(t) do n = n + 1; sum = sum + v; t[k] = nil; collectgarbage() end
    eq(n, 7); eq(sum, 18); eq(next(t), nil)
    local k = next(big)
    for key in pairs(big) do eq(key, k); k = next(big, k) end
    eq(k, nil)
end)
test("loops from a given key, with one, two and more variables, and nested", function()
    local rest = {}; for k, v in next, big, 5 do rest[k] = v end; eq(rest[5], nil); eq(rest[6], 6); eq(rest.k1, 1)
    for a, b, c, d in pairs({ 7 }) do eq(a, 1); eq(b, 7); eq(c, nil); eq(d, nil) end
    for a in pairs({ q = 1 }) do eq(a, "q") end
    for i, v, z in ipairs({ 5, 6, nil, 8 }) do eq(v, i + 4); eq(z, nil); ok(i < 3) end
    for k in pairs({ 1, 2, 3 }) do k = "changed" end
    local n = 0; for _ in pairs(big) do for _ in ipairs({ 1, 2 }) do n = n + 1 end end; eq(n, 1200)
    eq(msg(function() for _ in pairs(nil) do end end), "bad argument #1 to 'pairs' (table expected, got nil)")
    eq(msg(function() for _ in ipairs(1) do end end), "bad argument #1 to 'ipairs' (table expected, got number)")
end)
test("a loop over pairs with yields, hooks, debug.getlocal and keys added on the way", function()
    local k, co = next(big), coroutine.wrap(function() for key in pairs(big) do coroutine.yield(key) end end)
    for _ = 1, 600 do eq(co(), k); k = next(big, k) end
    local n = 0; debug.sethook(function() n = n + 1 end, "crl", 3); local c = 0; for _ in pairs(big) do c = c + 1 end; debug.sethook(); eq(c, 600); ok(n > 600)
    local seen; for _ in pairs({ a = 1 }) do for i = 1, 20 do local name, v = debug.getlocal(1, i); if name == "(for control)" then seen = tostring(v) end end end; eq(seen, "nil")
    local g, turns = { a = 1 }, 0
    pcall(function() for key in pairs(g) do turns = turns + 1; if turns > 1000 then break end; for i = 1, 50 do g[key .. i .. turns] = 1 end end end)
end)
test("error messages name the variable", function()
    eq(msg(function() local a; a.b = 1 end), "attempt to index local 'a' (a nil value)"); eq(msg(function() local a = {}; a.b.c = 1 end), "attempt to index field 'b' (a nil value)")
    eq(msg(function() local a = {}; a:foo() end), "attempt to call method 'foo' (a nil value)"); eq(msg(function() local a = {}; a.foo() end), "attempt to call field 'foo' (a nil value)")
    eq(msg(function() local a = {}; return a.x + 1 end), "attempt to perform arithmetic on field 'x' (a nil value)"); eq(msg(function() local a = {}; return 1 - a end), "attempt to perform arithmetic on local 'a' (a table value)")
    eq(msg(function() local a, b = {}, 2; return b * a end), "attempt to perform arithmetic on local 'a' (a table value)"); eq(msg(function() return zork.x end), "attempt to index global 'zork' (a nil value)")
    eq(msg(function() local a = {}; return a.n < 1 end), "attempt to compare nil with number"); eq(msg(function() local a = {}; return a.n .. "x" end), "attempt to concatenate field 'n' (a nil value)")
    eq(msg(function() local a = {}; return #a.n end), "attempt to get length of field 'n' (a nil value)")
end)
test("string.dump gives the compiler's instructions, which load again", function()
    local function f(o, p) local r = o.a + o.b * 2 - p / 4; o.c = r; if o.name == "x" then r = r + 1 end; if o.nope == nil then r = r + p end; return o:m(r) end
    local o = { a = 1, b = 2, name = "x", m = function(self, r) return r, self.c end }
    local g = loadstring(string.dump(f)); local a, b = g(o, 8); eq(a, 12); eq(b, 3); eq(string.dump(g), string.dump(f))
    local many = loadstring("return {" .. ("1,"):rep(30000) .. "}"); eq(#many(), 30000); eq(#loadstring(string.dump(many))(), 30000)
end)
test("arithmetic with strings and metamethods on both sides", function()
    local V = {}; for _, op in ipairs({ "add", "sub", "mul", "div" }) do V["__" .. op] = function() return op end end
    local v = setmetatable({}, V); eq(v + 1, "add"); eq(1 + v, "add"); eq(v - v, "sub"); eq(v * 2, "mul"); eq(2 / v, "div")
    eq("10" + 1, 11); eq(2 * "3", 6); eq("4" / "2", 2); eq("4" - 1, 3)
end)
test("equality", function()
    local nan, one, zero, s, yes, no, none = 0 / 0, 1, -0.0, "s", true, false, nil
    ok(one == 1 and zero == 0 and nan ~= nan and one ~= "1" and s == "s" and s ~= "t"); ok(yes == true and no ~= true and no == false and none == nil and no ~= nil and none ~= false)
    ok(1 == one and "s" == s and nan ~= 1 and print == print and print ~= type and {} ~= {})
    local E = { __eq = function(a, b) return a.v == b.v end }; local a, b = setmetatable({ v = 1 }, E), setmetatable({ v = 1 }, E); ok(a == b); b.v = 2; ok(a ~= b and not (a == b))
end)
test("and, or, not", function()
    local yes, no, none = true, false, nil
    eq((no and 1) or 2, 2); eq((yes and 1) or 2, 1); eq(none or false, false); eq(no or nil, nil); eq(not none, true); eq(not 0, false); eq(0 and 3, 3); eq(no or none or 0, 0)
end)
test("tail calls", function()
    local function count(...) return select("#", ...), ... end; local function pass(...) return count(...) end; eq(select("#", pass(1, nil, nil)), 4)
    local function three(a, b, c) return a, b, c end; local function to3(...) return three(...) end; eq(select("#", to3()), 3); local _, _, c = to3(1, 2, 3, 4); eq(c, 3)
    local function down(n, acc) if n == 0 then return acc end return down(n - 1, acc + 1) end; eq(down(100000, 0), 100000)
    local function top(x) return math.max(x, 3) end; eq(top(1), 3)
    local function wait(...) return coroutine.yield(...) end; local co = coroutine.wrap(function(a) local b = wait(a, 2); return b end); local x, y = co(1); eq(x, 1); eq(y, 2); eq(co(9), 9)
    local function close(x) local function get() return x end; return (function(g, a, b, d) return g() end)(get, 7, 8, 9) end; eq(close(5), 5)
    local call = setmetatable({}, { __call = function(_, a) return a end }); local function through(a) return call(a) end; eq(through(4), 4)
    eq(msg(function() return error("tail", 0) end), "tail"); ok(debug.traceback():find("lua_vm.lua")); ok(msg(function() local function r() return r() + 1 end; return r() end):find("stack overflow"))
end)
test("type, math and loop functions check their arguments", function()
    eq(type(nil), "nil"); eq(type(1) .. type("") .. type({}) .. type(print) .. type(true) .. type(io.stdout) .. type(coroutine.create(print)), "numberstringtablefunctionbooleanuserdatathread")
    eq(msg(function() type() end), "bad argument #1 to 'type' (value expected)"); eq(msg(function() math.floor() end), "bad argument #1 to 'floor' (number expected, got no value)")
    eq(msg(function() math.max(1, {}) end), "bad argument #2 to 'max' (number expected, got table)")
    eq(math.max(1, "5", 3), 5); eq(math.min(4, 2, 3), 2); eq(math.floor(-1.5), -2); eq(math.floor("2.5"), 2); eq(math.sqrt(16), 4); eq(select("#", math.modf(1.5)), 2)
    local _, s, c = pairs(big); eq(s, big); eq(c, nil); _, s, c = ipairs(big); eq(s, big); eq(c, 0)
end)
test("__index of a class changes after it was used", function()
    local C = {}; C.__index = C; C.a = 1; local o = setmetatable({}, C); eq(o.a, 1); eq(o.a, 1); C.__index = { a = 2 }; eq(o.a, 2); C.__index = C; eq(o.a, 1)
    C.__index = function() return 3 end; eq(o.a, 3); C.__index = nil; eq(o.a, nil); rawset(C, "__index", C); eq(o.a, 1); rawset(C, "__index", { a = 9 }); eq(o.a, 9)
end)
test("tables with keys of every type, against a plain list", function()
    local seed = 7; local function rnd(n) seed = (seed * 1103 + 12345) % 65536; return seed % n end
    local keys, h, want = {}, {}, {}
    for i = 1, 400 do keys[i] = ({ "s" .. i, i * 1.5 + 1000, "t" .. i, function() return i end, { i }, -i, i })[i % 7 + 1] end
    for step = 1, 40000 do
        local i = rnd(400) + 1; local v = rnd(3) > 0 and step or nil; h[keys[i]] = v; want[i] = v
        if step % 5000 == 0 then
            collectgarbage(); local n = 0
            for j = 1, 400 do eq(h[keys[j]], want[j]); if want[j] then n = n + 1 end end
            for k, val in pairs(h) do n = n - 1; eq(h[k], val) end; eq(n, 0)
        end
    end
end)
test("weak tables", function()
    local w, keep = setmetatable({}, { __mode = "k" }), {}; for i = 1, 100 do w[{}] = i end; w[keep] = 1; collectgarbage(); collectgarbage()
    local n = 0; for _ in pairs(w) do n = n + 1 end; eq(n, 1); local v = setmetatable({}, { __mode = "v" }); for i = 1, 100 do v["k" .. i] = {} end; collectgarbage(); eq(next(v), nil)
end)
print("lua: ok")
