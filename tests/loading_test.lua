-- Mounted archives, require and the older love.filesystem names on every backend, with the cases that also hold in LÖVE 11.5.
local T = dofile("tests/runner.lua")
local systemRequire = require
local openFile = io.__lv1RealOpen or io.open   -- the 3DS mock rebinds io.open, as its player does

local function temporary()
    local name = os.tmpname()
    os.remove(name)
    return "/tmp/lwl_loading_" .. name:match("[^/]+$") .. "/"
end
local function succeeds(command) local ok = os.execute(command); return ok == true or ok == 0 end
local function quoted(path) return "'" .. path .. "'" end

for _, mode in ipairs({ "OneLua", "PSP", "lpp-vita", "PS3", "3DS" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    lv1lua.load("LOVE-WrapLua/math.lua")
    lv1lua.load("LOVE-WrapLua/data.lua")
    lv1lua.fileio = {
        open = openFile,
        loadfile = loadfile,
        stat = function(path)
            if succeeds("test -d " .. quoted(path)) then return "directory", 0, 0 end
            local f = openFile(path, "rb")
            if not f then return nil end
            local size = f:seek("end")
            f:close()
            return "file", size, 0
        end,
        list = function(dir)
            local names, pipe = {}, io.popen("ls -1 " .. quoted(dir) .. " 2>/dev/null")
            for name in pipe:lines() do names[#names + 1] = name end
            pipe:close()
            return names
        end,
        remove = function(path) return succeeds("rm -d " .. quoted(path)) end,
    }
    lv1lua.load("LOVE-WrapLua/core/fileio.lua")
    lv1lua.load("LOVE-WrapLua/filesystem.lua")
    lv1lua.load("LOVE-WrapLua/core/require.lua")
    -- every backend over the same files: the SDK calls have suites of their own
    lv1lua.mode, lv1lua.saveloc = "PS3", temporary()
    lv1lua.fileio.mkdir = function(path) return succeeds("mkdir -p " .. quoted(path)) end   -- not while loading: that makes a save folder here
    lv1lua.exists = function(path) return lv1lua.fileio.stat(path) ~= nil end
    succeeds("mkdir -p " .. quoted(lv1lua.saveloc))
    T.describe("loading [" .. mode .. "]", function() dofile("tests/native_psp/loading_cases.lua")(T.it) end)
    require = systemRequire
    succeeds("rm -r " .. quoted(lv1lua.saveloc))
end
__MODE = nil

return T.summary()
