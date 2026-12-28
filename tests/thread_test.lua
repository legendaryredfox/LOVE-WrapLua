local T = dofile("tests/runner.lua")
dofile("tests/mock_platform.lua")
-- thread.lua uses require internally; redirect it to avoid path issues, then
-- put the interpreter's own require back. run_all shares one process, and
-- leaving this shim in place broke later tests: on LuaJIT the vendored sha2
-- asks for the built-in "bit", which the shim turned into dofile("bit.lua").
local systemRequire = require
require = function(p) return dofile(p:gsub("%.", "/")..".lua") end
dofile("LOVE-WrapLua/love-functions/thread.lua")
require = systemRequire

-- ── Channel via getChannel ───────────────────────────────────────
T.describe("love.thread.getChannel", function()
    T.it("returns a channel object", function()
        local ch = love.thread.getChannel("events")
        T.istype(ch, "table")
    end)

    T.it("same name returns the same channel", function()
        local a = love.thread.getChannel("shared")
        local b = love.thread.getChannel("shared")
        T.ok(a == b, "same instance expected")
    end)

    T.it("different names return different channels", function()
        local a = love.thread.getChannel("ch_a")
        local b = love.thread.getChannel("ch_b")
        T.ok(a ~= b, "different instances expected")
    end)
end)

-- ── Channel via newChannel ───────────────────────────────────────
T.describe("love.thread.newChannel", function()
    T.it("named newChannel returns/stores channel by name", function()
        local ch = love.thread.newChannel("named_ch")
        T.ok(ch == love.thread.getChannel("named_ch"))
    end)

    T.it("unnamed newChannel returns anonymous channel", function()
        local ch = love.thread.newChannel()
        T.istype(ch, "table")
        T.ok(ch.push, "should have push method")
    end)
end)

-- ── Channel messages ─────────────────────────────────────────────
T.describe("Channel:push/pop/peek", function()
    local ch

    -- fresh channel before each test
    local function fresh() ch = love.thread.newChannel() end

    T.it("push then pop returns the value", function()
        fresh()
        ch:push("hello")
        T.eq(ch:pop(), "hello")
    end)

    T.it("pop on empty channel returns nil", function()
        fresh()
        T.ok(ch:pop() == nil)
    end)

    T.it("FIFO order is preserved", function()
        fresh()
        ch:push(1); ch:push(2); ch:push(3)
        T.eq(ch:pop(), 1)
        T.eq(ch:pop(), 2)
        T.eq(ch:pop(), 3)
    end)

    T.it("peek does not consume the value", function()
        fresh()
        ch:push("peek_me")
        local p = ch:peek()
        T.eq(p, "peek_me")
        T.eq(ch:pop(), "peek_me")  -- still there
    end)

    T.it("hasRead returns true when messages exist", function()
        fresh()
        T.nok(ch:hasRead(), "empty channel should return false")
        ch:push("x")
        T.ok(ch:hasRead(), "non-empty channel should return true")
    end)

    T.it("clear empties the channel", function()
        fresh()
        ch:push(1); ch:push(2)
        ch:clear()
        T.nok(ch:hasRead())
        T.ok(ch:pop() == nil)
    end)
end)

-- ── Channel isolation ────────────────────────────────────────────
T.describe("Channel isolation", function()
    T.it("pushing to one channel does not affect another", function()
        local a = love.thread.newChannel()
        local b = love.thread.newChannel()
        a:push("for_a")
        T.ok(b:pop() == nil, "b should be empty")
        T.eq(a:pop(), "for_a")
    end)
end)

-- ── Thread object ────────────────────────────────────────────────
T.describe("love.thread.newThread", function()
    T.it("returns an object with isRunning method", function()
        local th = love.thread.newThread("nonexistent_file.lua")
        T.istype(th, "table")
        T.ok(th.isRunning, "should have isRunning")
        T.nok(th:isRunning(), "new thread should not be running")
    end)
end)

-- ── Thread registry + blocking channel API ──────────────────
T.describe("thread registry + channel API", function()
    T.it("getThreads returns a table and never errors", function()
        T.istype(love.thread.getThreads(), "table")
    end)

    T.it("getThread returns nil for an unknown name", function()
        T.ok(love.thread.getThread("no_such_thread") == nil)
    end)

    T.it("newThread registers a retrievable thread", function()
        local th = love.thread.newThread("worker.lua")
        T.ok(love.thread.getThread("worker.lua") == th)
    end)

    T.it("supply/demand/getCount behave", function()
        local ch = love.thread.newChannel()
        ch:supply("a"); ch:supply("b")
        T.eq(ch:getCount(), 2)
        T.eq(ch:demand(), "a")
        T.eq(ch:getCount(), 1)
    end)

    T.it("performAtomic runs a function with the channel", function()
        local ch = love.thread.newChannel()
        local n = ch:performAtomic(function(c) c:push(1); c:push(2); return c:getCount() end)
        T.eq(n, 2)
    end)

    T.it("start forwards args into the thread chunk", function()
        local captured
        love.filesystem.load = function(_) return function(a, b) captured = {a, b} end end
        local th = love.thread.newThread("args.lua")
        th:start(7, 9)
        T.eq(captured[1], 7); T.eq(captured[2], 9)
    end)

    -- A thread that raises reports through getError and love.threaderror in
    -- LOVE; here it used to propagate out of start() and take the game down.
    T.it("an error in the thread body is caught and reported", function()
        love.filesystem.load = function(_) return function() error("boom") end end
        local reported
        love.threaderror = function(t, msg) reported = msg end
        local th = love.thread.newThread("bad.lua")
        local ok = pcall(th.start, th)
        love.threaderror = nil
        T.ok(ok, "start must not raise")
        T.ok(th:getError() and th:getError():find("boom", 1, true), tostring(th:getError()))
        T.ok(reported and reported:find("boom", 1, true), "threaderror called")
        T.nok(th:isRunning())
    end)

    T.it("newThread accepts Lua source as well as a file name", function()
        local th = love.thread.newThread("local a = ... ; love.thread.getChannel('src'):push(a * 2)")
        th:start(21)
        T.eq(love.thread.getChannel("src"):pop(), 42)
    end)
end)

-- ── Cooperative threads ──────────────────────────────────────────
-- A thread is a coroutine resumed once by start and then once per frame by love.thread._step (the main loop calls
-- it). Channel:demand inside a thread yields until a value arrives, as LOVE's blocking demand would.
T.describe("cooperative threads", function()
    local function src(s) return s .. "\n-- thread" end

    T.it("a thread blocked on demand resumes when the main thread pushes", function()
        local th = love.thread.newThread(src("local i = love.thread.getChannel('c_in'):demand()\nlove.thread.getChannel('c_res'):push(i * 2)"))
        th:start()
        T.ok(th:isRunning(), "blocked thread still running")
        T.ok(love.thread.getChannel("c_res"):pop() == nil)
        love.thread.getChannel("c_in"):push(21)
        love.thread._step()
        T.eq(love.thread.getChannel("c_res"):pop(), 42)
        T.nok(th:isRunning())
    end)

    T.it("demand on the main thread waits for the value a thread sends", function()
        local ch = love.thread.newChannel("c_main")
        love.thread.newThread(src("for i = 1, 5 do coroutine.yield() end love.thread.getChannel('c_main'):push('late')")):start()
        T.eq(ch:demand(), "late")
        T.ok(ch:demand() == nil, "nobody is left to send one")
        love.thread.newThread(src("love.thread.getChannel('c_other'):demand()")):start()
        T.ok(ch:demand() == nil, "every thread waits too")
        love.thread.getChannel("c_other"):push(1); love.thread._step()
    end)

    T.it("supply on the main thread waits until a thread has read the value", function()
        local ch = love.thread.newChannel("c_supplied")
        local th = love.thread.newThread(src("coroutine.yield() coroutine.yield() love.thread.getChannel('c_supplied'):demand()"))
        th:start()
        T.eq(ch:supply("v"), true); T.eq(ch:getCount(), 0); T.eq(ch:supply("v"), false)
        ch:clear()
    end)

    T.it("threads start and wait for other threads", function()
        local th = love.thread.newThread(src([[
            local inner = love.thread.newThread("coroutine.yield() love.thread.getChannel('c_nest'):push('inner')\n")
            inner:start(); inner:wait()
            love.thread.getChannel('c_nest'):push('outer')]]))
        th:start(); th:wait()
        T.eq(love.thread.getChannel("c_nest"):pop(), "inner"); T.eq(love.thread.getChannel("c_nest"):pop(), "outer")
    end)

    T.it("supply inside a thread waits until the value is read", function()
        local th = love.thread.newThread(src("love.thread.getChannel('c_sup'):supply('v')\nlove.thread.getChannel('c_done'):push(true)"))
        th:start()
        love.thread._step()
        T.ok(love.thread.getChannel("c_done"):pop() == nil, "supply returned before the read")
        T.eq(love.thread.getChannel("c_sup"):pop(), "v")
        love.thread._step()
        T.eq(love.thread.getChannel("c_done"):pop(), true)
    end)

    T.it("push returns an id that hasRead reports once popped", function()
        local ch = love.thread.newChannel()
        local id = ch:push("a")
        T.nok(ch:hasRead(id))
        ch:pop()
        T.ok(ch:hasRead(id))
    end)

    T.it("push copies a plain table, objects with a metatable pass by reference", function()
        local ch = love.thread.newChannel()
        local t = { 1, nested = { x = 1 } }
        t.self = t
        ch:push(t); t.nested.x = 2
        local r = ch:pop()
        T.eq(r.nested.x, 1); T.ok(r.self == r)
        local obj = setmetatable({}, {})
        ch:push(obj); T.ok(ch:pop() == obj)
    end)

    T.it("globals a thread sets stay in the thread", function()
        love.thread.newThread(src("threadLeak = 1")):start()
        T.ok(rawget(_G, "threadLeak") == nil)
    end)

    T.it("wait runs the thread to its end", function()
        local th = love.thread.newThread(src("for i = 1, 3 do coroutine.yield() end\nlove.thread.getChannel('c_wait'):push('end')"))
        th:start()
        th:wait()
        T.nok(th:isRunning())
        T.eq(love.thread.getChannel("c_wait"):pop(), "end")
    end)

    T.it("_inThread is true only inside a thread", function()
        T.nok(love.thread._inThread())
        love.thread.newThread(src("love.thread.getChannel('c_in_th'):push(love.thread._inThread())")):start()
        T.eq(love.thread.getChannel("c_in_th"):pop(), true)
    end)

    T.it("an error after a yield is reported on the step that raises it", function()
        local reported
        love.threaderror = function(_, msg) reported = msg end
        local th = love.thread.newThread(src("coroutine.yield()\nerror('late')"))
        th:start()
        T.ok(reported == nil)
        love.thread._step()
        love.threaderror = nil
        T.ok(reported and reported:find("late", 1, true), tostring(reported))
        T.nok(th:isRunning())
    end)

    T.it("lv1lua.threadHooks can refuse, observe and log a thread", function()
        local seen, failed = {}, {}
        lv1lua.threadHooks = {
            accept = function(code) return not (code and code:find("refuse", 1, true)) end,
            started = function(co, th) seen[#seen + 1] = type(co) == "thread" and th end,
            failed = function(th, err) failed[#failed + 1] = err end,
        }
        local refused = love.thread.newThread(src("-- refuse"))
        refused:start()
        T.nok(refused:isRunning()); T.eq(#seen, 0)
        local bad = love.thread.newThread(src("error('hooked')"))
        bad:start()
        lv1lua.threadHooks = nil
        T.ok(seen[1] == bad, "started hook got the thread")
        T.ok(failed[1] and failed[1]:find("hooked", 1, true), "failed hook got the error")
    end)
end)

io.write("\n=== love.thread ===\n")
return T.summary()
