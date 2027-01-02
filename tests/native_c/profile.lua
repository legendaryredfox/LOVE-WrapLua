-- What native/src/profile.c says about code whose time is known. Run by profile_test.c.
local N = native
local function game(code, name) return assert(loadstring(code, name or "@game/main.lua")) end
local function measure(f)
    assert(N.profile_start())
    f()
    local data = N.profile_read()
    N.profile_stop()
    assert(data.all > 50, "too few looks: " .. data.all)
    local function find(list, key, value) for _, p in ipairs(list) do if p[key] == value then return p end end return { self = 0, total = 0 } end
    data.fn = function(name) return find(data.functions, "name", name) end
    data.at = function(line) return find(data.lines, "line", line) end
    data.share = function(n) return n / data.all end
    return data
end
local function near(got, want, what) if math.abs(got - want) > 0.08 then error(string.format("%s: %.3f, not %.3f", what, got, want), 2) end end

-- an engine function belongs to the line that called it, its time also to the functions above
local d = measure(game([[
local function light() native.spin(0.1) end
local function heavy()
    native.spin(0.2)
    native.spin(0.1)
end
function update() light() heavy() end
update()]]))
near(d.share(d.fn("light").self), 0.25, "light alone")
near(d.share(d.fn("heavy").self), 0.75, "heavy alone")
near(d.share(d.fn("update").self), 0, "update alone")
near(d.share(d.fn("update").total), 1, "update in all")
near(d.share(d.at(1).self), 0.25, "line 1")
near(d.share(d.at(3).self), 0.5, "line 3")
near(d.share(d.at(4).self), 0.25, "line 4")
assert(d.fn("heavy").file == "main.lua" and d.fn("heavy").line == 2)

-- loops without a call are seen too, recursion counts once
d = measure(game([[
local function loop(n) local x = 0 for i = 1, n do x = x + i * 2 end return x end
local function deep(n) if n == 0 then local r = loop(1e5) return r end local r = deep(n - 1) return r end
local stop = native.now() + 0.3
while native.now() < stop do deep(20) end]]))
near(d.share(d.fn("loop").self), 1, "loop")
near(d.share(d.fn("deep").total), 1, "deep in all")
assert(d.fn("deep").total <= d.all)

-- a coroutine has its own stack; the wrapper's functions are the time of the line of the game that calls them
local wrapper = game("function draw() native.spin(0.1) end", "@love_psp.lua")
wrapper()
d = measure(game([[
local co = coroutine.wrap(function()
    native.spin(0.1)
    coroutine.yield()
    draw()
end)
co() co()]]))
near(d.share(d.at(2).self), 0.5, "in the coroutine")
near(d.share(d.at(4).self), 0.5, "the wrapper")
d = measure(function() draw() end)
near(d.share(d.other), 1, "the wrapper alone")
assert(#d.functions == 0)

-- waits and the collector
d = measure(game("native.wait(0.1) native.spin(0.1)"))
near(d.share(d.screen), 0.5, "the wait")
near(d.share(d.at(1).self), 0.5, "beside the wait")
d = measure(game([[
local keep = {} for i = 1, 2e5 do keep[i] = { i } end
for i = 1, 5 do collectgarbage() end]]))
assert(d.share(d.collector) > 0.4, "collector " .. d.share(d.collector))

-- hooks go on, and the line hook sees the same lines
local seen, lines = {}, 0
local f = game("local x = 0\nfor i = 1, 20000 do\nx = x + i\nx = x - 1\nend\nreturn x")
local function count() lines = lines + 1 end
debug.sethook(count, "l"); f(); debug.sethook()
local plain = lines
lines = 0
N.profile_start()
debug.sethook(count, "l"); f(); debug.sethook()
N.profile_stop()
assert(lines == plain, lines .. " lines, not " .. plain)
assert(N.profile_read() == nil)
print("profile: ok")
