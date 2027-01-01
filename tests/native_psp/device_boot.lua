-- On-device runner for the native backend contract cases (tests/native_psp/cases.lua). It replaces boot.lua in a
-- test package (tests/native_psp/device.lua builds one), so the cases run on the real engine instead of
-- mock_native.lua. The calls recorded.lua lists are logged the way the mock logs them; N.pixels writes are dropped
-- because the package ships real images with those pixels. A case that needs a control only the mock has (pad
-- injection, the audio clock) is counted as skipped, not failed.
package.path = "game/?.lua;game/?/init.lua;./?.lua"
local RESULTS = "device_results.txt"
do local f = io.open(RESULTS, "w"); if f then f:close() end end
local function out(s)
    local f = io.open(RESULTS, "a")
    if f then f:write(s, "\n"); f:close() end
end

local real = native
local MOCK_ONLY = { mask = true, lx = true, ly = true, now = true, audio_advance = true, audio_reset = true }
local SKIP = {}

local N = { calls = {}, pixels = setmetatable({}, { __newindex = function() end }) }
N.PICTURES = true   -- the frame holds what was drawn (the runner turns PPSSPP's software renderer on); the mock draws nothing
function N.reset() N.calls = {} end
function N.count(name)
    local n = 0
    for _, c in ipairs(N.calls) do if c[1] == name then n = n + 1 end end
    return n
end
function N.last(name)
    for i = #N.calls, 1, -1 do if N.calls[i][1] == name then return N.calls[i] end end
end
for _, name in ipairs(dofile("recorded.lua")) do
    local fn = real[name]
    if fn then
        N[name] = function(...)
            N.calls[#N.calls + 1] = { name, ... }
            -- a case that quits must not end the test run
            if name == "exit" then return end
            return fn(...)
        end
    end
end
setmetatable(N, {
    __index = function(_, k)
        if MOCK_ONLY[k] then error({ [SKIP] = k }, 0) end
        return real[k]
    end,
    __newindex = function(t, k, v)
        if MOCK_ONLY[k] then error({ [SKIP] = k }, 0) end
        rawset(t, k, v)
    end,
})
native = N

local pass, fail, skip = 0, 0, 0
local suite = "?"
function describe(n, f) suite = n; f() end
function it(d, f)
    local ok, e = pcall(f)
    if ok then
        pass = pass + 1
    elseif type(e) == "table" and e[SKIP] then
        skip = skip + 1
        out("  SKIP  " .. suite .. ": " .. d .. " (mock-only N." .. e[SKIP] .. ")")
    else
        fail = fail + 1
        out("  FAIL  " .. suite .. ": " .. d .. "\n        " .. tostring(e))
    end
end
function eq(g, w) if g ~= w then error(("want %s, got %s"):format(tostring(w), tostring(g)), 2) end end
function ok(v, m) if not v then error(m or "expected truthy", 2) end end

PSP_CONFIG = { identity = "t", title = "T", os = "TestOS", font = "default.ttf" }
local done, err = xpcall(function()
    dofile("love_psp.lua")
    dofile("shared.lua")
    dofile("extras.lua")
    real.begin_frame()
    particle_cases = dofile("particle_cases.lua")
    object_cases = dofile("object_cases.lua")
    physics_cases = dofile("physics_cases.lua")
    picture_cases = dofile("picture_cases.lua")
    coroutine_cases = dofile("coroutine_cases.lua")
    language_cases = dofile("language_cases.lua")
    sound_cases = dofile("sound_cases.lua")
    kept_cases = dofile("kept_cases.lua")
    file_cases = dofile("file_cases.lua")
    loading_cases = dofile("loading_cases.lua")
    image_cases = dofile("image_cases.lua")
    font_cases = dofile("font_cases.lua")
    texture_cases = dofile("texture_cases.lua")
    shader_cases = dofile("shader_cases.lua")
    canvas_cases = dofile("canvas_cases.lua")
    state_cases = dofile("state_cases.lua")
    math_cases = dofile("math_cases.lua")
    dofile("cases.lua")
end, function(e) return debug.traceback(tostring(e), 2) end)
if not done then out("CRASH " .. tostring(err)) end
out(("device tests: %d passed, %d failed, %d skipped"):format(pass, fail, skip))
real.end_frame()
real.exit()
