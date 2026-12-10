-- Does, one at a time, the float operations a PSP thread traps on by default. A trap switches the console off, so each
-- probe is written to probe_log.txt before it runs. A probe the last run did not come back from is logged as KILLED and
-- skipped: start the game again until it shows the list. Delete probe_log.txt to start over.
local LOG = "probe_log.txt"
local function log(line)
    local f = io.open(LOG, "a")
    if f then f:write(line, "\n"); f:close() end
end

-- Through tonumber, so that building the operands raises nothing on the FPU.
local zero, one, big, nan, tiny = tonumber("0"), tonumber("1"), tonumber("1e30"), tonumber("nan"), tonumber("1e-30")
local probes = {
    { "divide by zero (1/0)", function() return one / zero end },
    { "invalid (0/0)", function() return zero / zero end },
    { "overflow (1e30 * 1e30)", function() return big * big end },
    { "NaN compare", function() return nan < one end },
    { "float to int out of range (t[1e30])", function() return ({})[big] end },
    { "underflow (1e-30 * 1e-30)", function() return tiny * tiny end },
}

local results = {}
do
    local f = io.open(LOG, "r")
    if f then
        for line in f:lines() do
            local state, i = line:match("^(%u+) (%d+)")
            if state then results[tonumber(i)] = state end
        end
        f:close()
    end
end

local lines = {}
function love.load()
    log(("FPU traps %d, %s"):format((native.fpu_traps()), tostring(_VERSION)))
    for i, probe in ipairs(probes) do
        if results[i] == "START" or results[i] == "KILLED" then
            results[i] = "KILLED"
            log("KILLED " .. i .. " " .. probe[1])
        else
            log("START " .. i .. " " .. probe[1])
            local value = tostring(probe[2]())
            results[i] = "OK"
            log("OK " .. i .. " " .. probe[1] .. " = " .. value)
        end
    end
    log("all probes done")
    lines[1] = "FPU traps on: " .. (native.fpu_traps()) .. "   (0 = none)"
    for i, probe in ipairs(probes) do lines[#lines + 1] = results[i] .. "   " .. probe[1] end
    lines[#lines + 1] = "Quit with HOME"
end

function love.draw()
    for i, line in ipairs(lines) do love.graphics.print(line, 20, 10 + i * 24) end
end
