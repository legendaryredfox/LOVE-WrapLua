-- Reads what tests/games/lifecycle logged and returns a list of what is wrong with it. `memory`: also look for lost memory.
return function(log, memory)
    local problems, seen, used = {}, {}, {}
    for line in log:gmatch("[^\n]+") do
        local life, what = line:match("^LIFE (%d+) (.*)$")
        if life then
            seen[#seen + 1] = life .. " " .. what:gsub("memory %d+", "memory")
            if what:match("^FAIL") then problems[#problems + 1] = "life " .. life .. ": " .. what:sub(6) end
            used[#used + 1] = tonumber(what:match("^memory (%d+)"))
        end
    end
    local want = {}
    for life = 1, 6 do want[#want + 1] = life .. " memory"; want[#want + 1] = life .. " quit" end
    want[#want + 1] = "7 errorhandler main.lua: broken on purpose true"
    local i = 0
    for _, line in ipairs(seen) do
        if not line:match("^%d+ FAIL") then
            i = i + 1
            line = line:gsub("errorhandler .*main%.lua:%d+:", "errorhandler main.lua:")
            if line ~= want[i] then problems[#problems + 1] = "want \"" .. tostring(want[i]) .. "\", got \"" .. line .. "\"" break end
        end
    end
    if #problems == 0 and i < #want then problems[1] = "it stopped before \"" .. want[i + 1] .. "\"" end
    if #problems == 0 and not log:find("FATAL: [^\n]*the first error") then problems[1] = "no first error" end
    -- the first life makes what the engine keeps for good (buffers, the thread of the mixer)
    if memory and used[6] and used[6] - used[2] > 64 then problems[#problems + 1] = "lost memory" end
    if memory then print("memory in use after each start: " .. table.concat(used, ", ") .. " KB") end
    return problems
end
