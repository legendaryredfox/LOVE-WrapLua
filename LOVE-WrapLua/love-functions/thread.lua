-- love.thread over coroutines, shared by every backend (the native PSP one included).
--
-- There is no OS threading: start(...) runs the thread on a coroutine until it yields or ends, and
-- love.thread._step(), called once per frame by the main loop, resumes every thread still running. Inside a thread,
-- Channel:demand yields until a value arrives and Channel:supply until its value is read, so producer/consumer
-- code written for LOVE's blocking calls keeps working. On the main thread both return at once.
--
-- lv1lua.threadHooks (optional, read at start): accept(code) returns false to skip a thread, started(co, thread)
-- sees each new coroutine, failed(thread, err) sees each error before love.threaderror does.

love.thread = {}
local channels = {}
-- Registry of spawned threads, keyed by the name or source newThread was given.
local threads = {}
local running = {}
local threadOf = setmetatable({}, { __mode = "k" })

local unpack = table.unpack or unpack

local function hooks() return lv1lua and lv1lua.threadHooks or {} end

local function inThread()
    local co = coroutine.running()
    return co ~= nil and threadOf[co] ~= nil
end

-- ── Channel ──────────────────────────────────────────────────────
-- LOVE copies a table sent through a channel (the sender may keep changing it); objects (anything with a
-- metatable), functions and userdata pass by reference.
local function copy(v, seen)
    if type(v) ~= "table" or getmetatable(v) then return v end
    if seen[v] then return seen[v] end
    local c = {}
    seen[v] = c
    for k, x in pairs(v) do c[copy(k, seen)] = copy(x, seen) end
    return c
end

lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")
local Channel = lv1lua.util.class("Channel")

local function createChannel()
    return setmetatable({ q = {}, first = 1, last = 0 }, Channel)
end

function Channel:push(v)
    self.last = self.last + 1
    local h = hooks()
    if h.copy and type(v) == "table" then v = h.copy(v, copy) else v = copy(v, {}) end
    self.q[self.last] = v
    return self.last
end

function Channel:pop()
    if self.first > self.last then return nil end
    local v = self.q[self.first]
    self.q[self.first] = nil
    self.first = self.first + 1
    return v
end

function Channel:peek()
    if self.first > self.last then return nil end
    return self.q[self.first]
end

function Channel:getCount() return self.last - self.first + 1 end

-- Ids stay valid across clear, so a value cleared away counts as read.
function Channel:clear()
    self.q = {}
    self.first = self.last + 1
end

-- hasRead(id) is LOVE's "was the value pushed with this id removed"; with no id it tells whether the channel
-- holds anything.
function Channel:hasRead(id)
    if id == nil then return self.first <= self.last end
    return id < self.first
end

local function now()
    local timer = love.timer
    return timer and timer.getTime and timer.getTime() or os.clock()
end

local function expired(start, timeout)
    return timeout ~= nil and now() - start >= timeout
end

function Channel:supply(v, timeout)
    local id = self:push(v)
    if not inThread() then return true end
    local start = now()
    while not self:hasRead(id) do
        if expired(start, timeout) then return false end
        coroutine.yield()
    end
    return true
end

function Channel:demand(timeout)
    if inThread() then
        local start = now()
        while self.first > self.last do
            if expired(start, timeout) then return nil end
            coroutine.yield()
        end
    end
    return self:pop()
end

function Channel:performAtomic(fn, ...)
    return fn(self, ...)
end

function love.thread.getChannel(name)
    if not channels[name] then channels[name] = createChannel() end
    return channels[name]
end

function love.thread.newChannel(name)
    if name then return love.thread.getChannel(name) end
    return createChannel()
end

-- ── Thread ───────────────────────────────────────────────────────
-- A thread runs in its own globals table that falls back to _G, so the globals it sets stay its own.
local function setEnv(fn, env)
    if setfenv then
        setfenv(fn, env)
    elseif debug and debug.getupvalue and debug.getupvalue(fn, 1) == "_ENV" then
        debug.setupvalue(fn, 1, env)
    end
    return fn
end

local function compileSource(code, name, env)
    if setfenv then
        local fn, err = (loadstring or load)(code, name)
        if fn then setfenv(fn, env) end
        return fn, err
    end
    return load(code, name, "t", env)
end

-- LOVE takes a file name, the thread's Lua source or a FileData. A string with a newline is source; otherwise it is
-- a file when it ends in ".lua" or names one.
local function resolve(src)
    if type(src) ~= "string" then
        return src:getString(), (src.getFilename and src:getFilename()) or "thread"
    end
    local fs = love.filesystem or {}
    local isFile = not src:find("\n", 1, true) and (src:find("%.lua$") or (fs.getInfo and fs.getInfo(src)))
    if not isFile then return src, "thread" end
    local code = fs.read and fs.read(src)
    return type(code) == "string" and code or nil, src
end

local function compile(self, env)
    if self.code then return compileSource(self.code, "=" .. self.name:sub(1, 40), env) end
    local fs = love.filesystem or {}
    if not fs.load then return nil, "no love.filesystem.load" end
    local fn, err = fs.load(self.name)
    if not fn then return nil, err end
    return setEnv(fn, env)
end

local Thread = lv1lua.util.class("Thread")

local function fail(self, err)
    self.running = false
    self._error = tostring(err)
    local h = hooks()
    if h.failed then h.failed(self, self._error) end
    if love.threaderror then love.threaderror(self, self._error) end
end

function Thread:_resume()
    if not self.running then return end
    local ok, err = coroutine.resume(self.co)
    if not ok then
        fail(self, err)
    elseif coroutine.status(self.co) == "dead" then
        self.running = false
    end
end

function Thread:start(...)
    if self.running then return end
    self._error = nil
    local h = hooks()
    if h.accept and h.accept(self.code) == false then return end
    local env = setmetatable({}, { __index = _G })
    local chunk, err = compile(self, env)
    if not chunk then return fail(self, "Failed to load thread: " .. tostring(err)) end
    local args, nargs = { ... }, select("#", ...)
    self.co = coroutine.create(function() return chunk(unpack(args, 1, nargs)) end)
    threadOf[self.co] = self
    if h.started then h.started(self.co, self) end
    self.running = true
    running[#running + 1] = self
    self:_resume()
end

function Thread:isRunning() return self.running end

function Thread:getError() return self._error end

-- LOVE's wait blocks until the thread ends. Here it resumes the thread until it ends, a bounded number of times:
-- a thread that waits for the main thread would never end.
function Thread:wait()
    if inThread() then return end
    love.thread._waiting = true   -- nothing else runs meanwhile, so a hook has no reason to work in the background
    for _ = 1, 10000 do
        if not self.running then break end
        self:_resume()
    end
    love.thread._waiting = nil
end

function love.thread.newThread(src)
    local code, name = resolve(src)
    local thread = setmetatable({ code = code, name = name, running = false }, Thread)
    threads[type(src) == "string" and src or name] = thread
    return thread
end

function love.thread.getThreads()
    return threads
end

function love.thread.getThread(name)
    return threads[name]
end

function love.thread._step()
    local n = #running
    if n == 0 then return end
    local j = 0
    for i = 1, n do
        local t = running[i]
        t:_resume()
        if t.running then
            j = j + 1
            running[j] = t
        end
    end
    for i = #running, j + 1, -1 do running[i] = nil end
end

love.thread._inThread = inThread
