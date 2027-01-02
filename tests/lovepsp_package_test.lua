-- What a packaged EBOOT.PBP shows in the menu of the PSP (tools/lovepsp.lua package, tools/pbp.lua): the title, the pictures, and a
-- .love file as the game. Runs in a scratch copy of the tree with a stand-in for the engine and for ffmpeg.

local T = dofile("tests/runner.lua")
local P = dofile("tools/pbp.lua")
local interpreter = (arg and arg[-1]) or "lua"
local root = io.popen("pwd"):read("*l")
local scratch = os.tmpname()
os.remove(scratch)
local function sh(cmd) local r = os.execute(cmd); return r == true or r == 0 end
local function put(path, data) local f = assert(io.open(path, "wb")); f:write(data); f:close() end
local function read(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end
local function p32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, 0) end

-- PARAM.SFO as the SDK writes it, with two of its keys
local keys = "REGION\0TITLE\0\0\0\0"
local SFO = "\0PSF\1\1\0\0" .. p32(20 + 32) .. p32(20 + 32 + #keys) .. p32(2)
    .. "\0\0\4\4" .. p32(4) .. p32(4) .. p32(0) .. "\7\0\4\2" .. p32(7) .. p32(8) .. p32(4) .. keys .. p32(0x8000) .. "Engine\0\0"
local PROGRAM = "~PSP program"

sh("mkdir -p '" .. scratch .. "/bin' '" .. scratch .. "/tree/native'")
for _, dir in ipairs({ "tools", "LOVE-WrapLua" }) do sh("ln -s '" .. root .. "/" .. dir .. "' '" .. scratch .. "/tree/" .. dir .. "'") end
put(scratch .. "/tree/native/EBOOT.PBP", P.write({ ["PARAM.SFO"] = SFO, ["DATA.PSP"] = PROGRAM }))
put(scratch .. "/bin/ffmpeg", "#!/bin/sh\necho \"$@\" > '" .. scratch .. "/args.txt'\nfor last; do :; done\nprintf picture > \"$last\"\n")
sh("chmod +x '" .. scratch .. "/bin/ffmpeg'")

local function game(files)
    local dir = scratch .. "/My Game"
    sh("rm -rf '" .. dir .. "' '" .. scratch .. "/args.txt' && mkdir -p '" .. dir .. "'")
    for name, data in pairs(files) do put(dir .. "/" .. name, data) end
    return dir
end
local function package(from, extra)
    local out = scratch .. "/out"
    sh("rm -rf '" .. out .. "'")
    local ok = sh("cd '" .. scratch .. "/tree' && PATH='" .. scratch .. "/bin':\"$PATH\" " .. interpreter .. " tools/lovepsp.lua package '" .. from .. "' '" .. out .. "' "
        .. (extra or "") .. " > '" .. scratch .. "/said.txt' 2>&1")
    local pbp = read(out .. "/EBOOT.PBP")
    local config = read(out .. "/psp_config.lua") and dofile(out .. "/psp_config.lua")
    return ok, pbp and P.read(pbp), config, read(scratch .. "/said.txt"), out
end
local CONF = "function love.conf(t) t.identity = 'saves' t.window.title = 'Caf\195\169' t.window.icon = 'icon.png' t.window.width = 800 t.modules.physics = false end"

T.describe("packaging a game for the menu of the PSP", function()
    T.it("writing what was read gives the same file", function()
        local parts = { ["PARAM.SFO"] = SFO, ["PIC1.PNG"] = "background", ["DATA.PSP"] = PROGRAM }
        local s = P.write(parts)
        T.eq(P.write(P.read(s)), s)
        T.eq(P.read(s)["PIC1.PNG"], "background")
        T.eq(P.title(SFO), "Engine")
        T.eq(P.setTitle(SFO, "Engine"), SFO)
    end)
    T.it("a title is cut between characters", function()
        T.eq(P.title(P.setTitle(SFO, ("a"):rep(126) .. "\195\169")), ("a"):rep(126))
        T.eq(P.title(P.setTitle(SFO, ("a"):rep(125) .. "\195\169")), ("a"):rep(125) .. "\195\169")
    end)
    T.it("title, identity and icon come from conf.lua", function()
        local ok, pbp, config, said = package(game({ ["main.lua"] = "", ["conf.lua"] = CONF, ["icon.png"] = "x" }))
        T.ok(ok, said)
        T.eq(P.title(pbp["PARAM.SFO"]), "Caf\195\169")
        T.eq(pbp["ICON0.PNG"], "picture")
        T.eq(pbp["DATA.PSP"], PROGRAM)
        T.eq(config.identity, "saves")
        T.eq(config.title, "Caf\195\169")
        T.ok(read(scratch .. "/args.txt"):find("144:80", 1, true))
    end)
    T.it("the command line comes first, and the folder's name last", function()
        local _, pbp, config = package(game({ ["main.lua"] = "", ["conf.lua"] = CONF }), "id 'A Title'")
        T.eq(P.title(pbp["PARAM.SFO"]), "A Title")
        T.eq(config.identity, "id")
        T.eq(pbp["ICON0.PNG"], "")
        _, pbp, config = package(game({ ["main.lua"] = "" }))
        T.eq(P.title(pbp["PARAM.SFO"]), "My Game")
        T.eq(config.identity, "My Game")
    end)
    T.it("pictures made for the PSP are used as they are", function()
        local _, pbp = package(game({ ["main.lua"] = "", ["conf.lua"] = CONF, ["icon.png"] = "x", ["ICON0.PNG"] = "own icon", ["PIC1.PNG"] = "own background" }))
        T.eq(pbp["ICON0.PNG"], "own icon")
        T.eq(pbp["PIC1.PNG"], "own background")
    end)
    T.it("a conf.lua that cannot run here does not stop it, and cannot reach the computer", function()
        local ok, pbp, _, said = package(game({ ["main.lua"] = "", ["conf.lua"] = "function love.conf(t) t.window.title = 'Half' io.open('x') end" }))
        T.ok(ok, said)
        T.eq(P.title(pbp["PARAM.SFO"]), "Half")
        T.ok(said:find("conf.lua did not run here", 1, true), said)
    end)
    T.it("without main.lua it says so", function()
        local ok, _, _, said = package(game({ ["readme.txt"] = "" }))
        T.ok(not ok and said:find("no main.lua", 1, true), said)
    end)
    if sh("command -v zip >/dev/null && command -v unzip >/dev/null") then
        T.it("a .love file is a game", function()
            local dir = game({ ["main.lua"] = "-- here", ["conf.lua"] = "function love.conf(t) t.title = 'Zipped' end" })
            sh("cd '" .. dir .. "' && rm -f ../packed.love && zip -q -r ../packed.love .")
            local ok, pbp, config, said, out = package(scratch .. "/packed.love")
            T.ok(ok, said)
            T.eq(P.title(pbp["PARAM.SFO"]), "Zipped")
            T.eq(config.identity, "packed")
            T.eq(read(out .. "/game/main.lua"), "-- here")
        end)
    end
end)

sh("rm -rf '" .. scratch .. "'")
io.write("\n=== lovepsp package ===\n")
return T.summary()
