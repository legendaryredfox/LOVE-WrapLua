-- Development steps for the native PSP backend, all in Lua. Run from the project root:
--   lua tools/lovepsp.lua build [--double] [--opt="-O2"] [--game=balatro]  compile native/EBOOT.PBP (docker pspdev)
--       FPU_TRAPS=1 in the environment keeps the FPU traps on, to compare with the normal build on a console
--   lua tools/lovepsp.lua run <game> [out_dir] [--profile] [--seconds=60]  package the game, play it in PPSSPP and show what it prints
--       out_dir is a folder in the cache unless given; the saves in it stay. --profile tells where the time goes when the game ends.
--       PPSSPP in the environment is the command of the emulator. Otherwise it is an installed PPSSPP, or its core in RetroArch
--   lua tools/lovepsp.lua package <game> <out_dir> [identity] [title] [--profile]
--       <game> is a folder or a .love file. Identity, title and icon come from its conf.lua. Pictures for the PSP's menu can be in the
--       game's folder by the names of an EBOOT: ICON0.PNG (144x80), PIC1.PNG (480x272, the background), PIC0.PNG, ICON1.PMF, SND0.AT3
--   lua tools/lovepsp.lua stage <game_dir> <out_dir>           package without the EBOOT (tests)
--   lua tools/lovepsp.lua convert <dir>                       turn every .ogg and .wav under dir into a stereo .mp3
--   lua tools/lovepsp.lua manifest <dir>                      print the directory manifest the EBOOT reads
--   lua tools/lovepsp.lua pngdiff <a.png> <b.png> [threshold] [cell]  count differing pixels of two screenshots
-- The C engine is the only part that needs a toolchain; everything else here is Lua over the shell.

local IMAGE = os.getenv("PSPDEV_IMAGE") or "pspdev/pspdev:latest"
local FONT  = "LOVE-WrapLua/Vera.ttf"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

local function run(cmd)
    local ok, how, code = os.execute(cmd)
    if type(ok) == "number" then return ok == 0 end   -- Lua 5.1
    return ok == true and how == "exit" and code == 0
end

local function must(cmd, what)
    if not run(cmd) then error((what or cmd) .. " failed", 0) end
end

local function capture(cmd)
    local p = assert(io.popen(cmd))
    local s = p:read("*a")
    p:close()
    return s
end

local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

local function read(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local function write(path, s)
    local f = assert(io.open(path, "wb"))
    f:write(s)
    f:close()
end

-- ── manifest ─────────────────────────────────────────────────────
-- The emulator's host file system reports 8.3 names in capitals, so the backend reads the real names from here.
local function manifest(root)
    local entries = {}
    local out = capture("find " .. q(root) .. " -mindepth 1 -printf '%P\\t%y\\n'")
    local list, isdir = { [""] = {} }, { [""] = true }
    for line in out:gmatch("[^\n]+") do
        local path, kind = line:match("^(.*)\t(.)$")
        if path then
            local parent, name = path:match("^(.*)/([^/]+)$")
            if not parent then parent, name = "", path end
            list[parent] = list[parent] or {}
            local l = list[parent]
            l[#l + 1] = name
            if kind == "d" then isdir[path] = true; list[path] = list[path] or {} end
        end
    end
    local keys = {}
    for k in pairs(list) do keys[#keys + 1] = k end
    table.sort(keys)
    entries[#entries + 1] = "return {"
    for _, k in ipairs(keys) do
        table.sort(list[k])
        local names = {}
        for i, n in ipairs(list[k]) do names[i] = string.format("%q", n) end
        entries[#entries + 1] = string.format("  [%q] = {%s},", k, table.concat(names, ","))
    end
    entries[#entries + 1] = "}"
    return table.concat(entries, "\n") .. "\n"
end

-- ── audio ────────────────────────────────────────────────────────
-- The Media Engine decodes MP3 only (docs/adr/002-psp-native-audio-format.md). The names a game passes to
-- love.audio.newSource stay as they are: the backend plays the .mp3 sibling of a .ogg or .wav name. The decoder
-- always returns stereo, so mono files are widened here and marked with a tag the engine reads: LÖVE plays a mono source
-- quieter than a stereo one, and gives a place only to a mono one. FFmpeg returns some short Ogg files longer or shorter than they
-- say they are, so each is padded and cut to its own length.
--
-- A converted file is kept in the cache under the checksum of its original: only what changed is converted again.
local CACHE = (os.getenv("XDG_CACHE_HOME") or (os.getenv("HOME") or "/tmp") .. "/.cache") .. "/lovepsp"
local RECIPE = "1"   -- another one when the conversion changes
local function convertAudio(dir)
    local out = capture("find " .. q(dir) .. " -type f \\( -iname '*.ogg' -o -iname '*.wav' \\)")
    local n = 0
    local caches = out ~= "" and run("mkdir -p " .. q(CACHE .. "/audio"))
    for path in out:gmatch("[^\n]+") do
        local mp3 = path:gsub("%.%w+$", ".mp3")
        local sum = caches and capture("md5sum < " .. q(path) .. " 2>/dev/null"):match("^%x+")
        local known = sum and CACHE .. "/audio/" .. sum .. "-" .. RECIPE .. ".mp3"
        if not (known and exists(known) and run("cp " .. q(known) .. " " .. q(mp3))) then
            local about = capture("ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate,channels,time_base,duration_ts -of default=nw=1 " .. q(path))
            local filters, mark = {}, " -ac 2"
            local samples = about:match("duration_ts=(%d+)")
            if samples and about:match("time_base=1/(%d+)") == about:match("sample_rate=(%d+)") then filters[1] = "apad,atrim=end_sample=" .. samples end
            if about:match("channels=(%d+)") == "1" then
                filters[#filters + 1], mark = "pan=stereo|c0=c0|c1=c0", " -metadata channels=1"
            end
            if filters[1] then mark = mark .. " -af " .. q(table.concat(filters, ",")) end
            must("ffmpeg -y -v error -i " .. q(path) .. " -vn" .. mark .. " -codec:a libmp3lame -b:a 128k " .. q(mp3), "converting " .. path)
            if known then run("cp " .. q(mp3) .. " " .. q(known .. ".part") .. " && mv " .. q(known .. ".part") .. " " .. q(known)) end
        end
        os.remove(path)
        n = n + 1
    end
    return n
end

-- ── build ────────────────────────────────────────────────────────
-- Unpacks the sources of `name` in native/third_party and applies our patch, unless an earlier build did.
local function unpackSource(name, file)
    local dir, patch = "native/third_party/" .. name, read("native/third_party/" .. name .. "-psp.patch")
    if not exists(dir .. "/" .. file) then
        must("tar xzf " .. dir .. ".tar.gz -C native/third_party", "unpacking " .. name)
        must("cd native/third_party && patch -s -p0 -d " .. name .. " --strip=1 < " .. name .. "-psp.patch", "patching " .. name)
        write(dir .. "/applied.patch", patch)
    elseif not exists(dir .. "/applied.patch") or read(dir .. "/applied.patch") ~= patch then
        error("the patch to " .. name .. " changed: delete " .. dir .. " (unpacked by an earlier build) and build again", 0)
    end
end

local function build(opts)
    unpackSource("lua-5.1.5", "src/lua.h")
    unpackSource("love-physics-11.5", "license.txt")
    local float = opts.double and "" or "-DPSP_LUA_FLOAT"
    local opt = opts.opt or "-O2"
    local game = opts.game or ""
    local traps = os.getenv("FPU_TRAPS") == "1" and "1" or ""
    local key = float .. "|" .. opt .. "|" .. game .. "|" .. traps
    -- the engine reads Lua's own structures, so another patch means another build of everything
    local sum = 0
    for c in read("native/third_party/lua-5.1.5-psp.patch"):gmatch(".") do sum = (sum * 31 + c:byte()) % 16777213 end
    local keyfile = "native/.luaflags"
    local uid, gid = capture("id -u"):gsub("%s", ""), capture("id -g"):gsub("%s", "")
    local cwd = capture("pwd"):gsub("\n", "")
    local docker = "docker run --rm --user " .. uid .. ":" .. gid .. " -v " .. q(cwd .. "/native") .. ":/work -w /work " .. IMAGE
    local id = capture("git describe --always --dirty 2>/dev/null"):gsub("%s", "")
    local header = string.format("#define BUILD_ID %q\n", (id ~= "" and id or "unnamed") .. " " .. key)
    local headerfile = "native/src/build_id.h"
    if (exists(headerfile) and read(headerfile) or "") ~= header then write(headerfile, header) end
    local built = key .. "|" .. sum
    if (exists(keyfile) and read(keyfile) or "") ~= built then
        run(docker .. " make GAME=balatro clean >/dev/null 2>&1")
        write(keyfile, built)
    end
    must(docker .. " make -j4 LUAFLOAT=" .. q(float) .. " OPT=" .. q(opt) .. " GAME=" .. q(game) .. " FPU_TRAPS=" .. q(traps), "make")
    if not exists("native/EBOOT.PBP") then error("native/EBOOT.PBP was not produced", 0) end
    print("built native/EBOOT.PBP (" .. (float == "" and "double" or "float") .. " numbers, " .. opt .. (game ~= "" and ", game " .. game or "") .. (traps ~= "" and ", FPU traps kept on" or "") .. ")")
end

-- ── package ──────────────────────────────────────────────────────
-- Shared wrapper modules the backend loads at boot (love_psp.lua, PSPNative/shared.lua). LibDeflate in vendor/ is read only when
-- a game asks for gzip, raw deflate or a Data container; hashes are the engine's C.
local SHARED = {
    "core/loader.lua", "core/util.lua", "core/capabilities.lua", "core/drawobject.lua", "core/savestate.lua", "core/arrayimage.lua", "core/spritebatch.lua", "core/particles.lua", "core/mesh.lua", "core/sourceplace.lua", "core/kept.lua", "core/archive.lua", "core/bmfont.lua", "core/compressed.lua", "core/glsl.lua", "sound.lua", "math.lua", "math", "data.lua", "data", "joystick.lua", "filesystem.lua", "love-functions/thread.lua", "vendor",
}

-- What the game's conf.lua says, or an empty table. It runs here with the parts of Lua that touch nothing outside it.
local function gameConf(game)
    if not exists(game .. "/conf.lua") then return { window = {} } end
    local love = setmetatable({ _version = "11.5", getVersion = function() return 11, 5, 0 end, system = { getOS = function() return "PSP" end } },
        { __index = function() return nil end })
    local env = { love = love, os = { getenv = function() end, time = os.time, date = os.date, clock = os.clock }, string = string, table = table, math = math, print = function() end,
        pairs = pairs, ipairs = ipairs, next = next, type = type, tostring = tostring, tonumber = tonumber, select = select, unpack = table.unpack or unpack,
        setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset, pcall = pcall, error = error, assert = assert,
        collectgarbage = function() return 0 end }
    env._G = env
    local conf = { window = {}, modules = {}, audio = {}, version = "11.5" }
    local source = read(game .. "/conf.lua"):gsub("^\239\187\191", "")
    local chunk, err
    if setfenv then chunk, err = loadstring(source, "@conf.lua"); if chunk then setfenv(chunk, env) end
    else chunk, err = load(source, "@conf.lua", "t", env) end
    local ok = chunk ~= nil
    if ok then ok, err = pcall(function() chunk(); if love.conf then love.conf(conf) end end) end
    if not ok then print("conf.lua did not run here, so some of its settings may be missing in the package: " .. tostring(err)) end
    if type(conf.window) ~= "table" then conf.window = {} end
    return conf
end
local function text(v) return type(v) == "string" and v ~= "" and v or nil end

-- Everything except the EBOOT: the game, the backend, the shared modules, the config and the manifest.
local function stage(game, out, identity, title, mp3)
    local conf = gameConf(game)
    identity = identity or text(conf.identity) or game:gsub("/+$", ""):match("([^/]+)$")
    title = title or text(conf.window.title) or text(conf.title) or identity
    -- what the player saved in a package stays when it is made again
    must("mkdir -p " .. q(out) .. " && find " .. q(out) .. " -mindepth 1 -maxdepth 1 ! -name save -exec rm -rf {} + && mkdir -p " .. q(out .. "/game") .. " " .. q(out .. "/save")
        .. " " .. q(out .. "/LOVE-WrapLua/core") .. " " .. q(out .. "/LOVE-WrapLua/love-functions"))
    must("cp -R " .. q(game .. "/.") .. " " .. q(out .. "/game/"), "copying the game")
    if not exists(out .. "/game/default.ttf") then must("cp " .. q(FONT) .. " " .. q(out .. "/game/default.ttf")) end
    for _, f in ipairs({ "boot.lua", "love_psp.lua", "psp_ffi.lua", "shared.lua", "extras.lua", "run.lua", "window.lua", "images.lua", "fonts.lua", "shaders.lua", "keys.lua", "pointer.lua", "classes.lua", "profile.lua" }) do
        must("cp " .. q("LOVE-WrapLua/PSPNative/" .. f) .. " " .. q(out .. "/" .. f))
    end
    for _, f in ipairs(SHARED) do
        must("cp -R " .. q("LOVE-WrapLua/" .. f) .. " " .. q(out .. "/LOVE-WrapLua/" .. f:gsub("[^/]*$", "")), "copying " .. f)
    end
    if mp3 then
        local n = convertAudio(out .. "/game")
        if n > 0 then print("converted " .. n .. " audio files to mp3") end
    end
    write(out .. "/psp_config.lua", string.format("return { identity = %q, title = %q, font = \"default.ttf\" }\n", identity, title))
    write(out .. "/manifest.lua", manifest(out .. "/game"))
    return title, text(conf.window.icon)
end

local function package(game, out, identity, title, profile)
    if not exists("native/EBOOT.PBP") then error("build the EBOOT first: lua tools/lovepsp.lua build", 0) end
    local P = dofile("tools/pbp.lua")
    local unpacked
    if run("test -f " .. q(game)) then
        identity = identity or game:match("([^/]+)$"):gsub("%.%w+$", "")
        unpacked = os.tmpname()
        os.remove(unpacked)
        -- unzip answers 1 for a file with a program in front of the archive, which it reads all the same
        run("mkdir " .. q(unpacked) .. " && unzip -q -o " .. q(game) .. " -d " .. q(unpacked))
        game = unpacked
    end
    local ok, err = pcall(function()
        if not exists(game .. "/main.lua") then error("no main.lua at the top of " .. (unpacked and "the archive" or game), 0) end
        local name, icon = stage(game, out, identity, title, true)
        local pbp = P.read(read("native/EBOOT.PBP"))
        pbp["PARAM.SFO"] = P.setTitle(pbp["PARAM.SFO"], name)
        for _, part in ipairs({ "ICON0.PNG", "ICON1.PMF", "PIC0.PNG", "PIC1.PNG", "SND0.AT3" }) do
            if exists(game .. "/" .. part) then pbp[part] = read(game .. "/" .. part) end
        end
        if pbp["ICON0.PNG"] == "" and icon and exists(game .. "/" .. icon) then
            local png = out .. "/icon0.png"
            if run("ffmpeg -y -v error -i " .. q(game .. "/" .. icon) .. " -frames:v 1 -vf " .. q("scale=144:80:force_original_aspect_ratio=decrease,format=rgba,pad=144:80:(ow-iw)/2:(oh-ih)/2:color=black@0") .. " " .. q(png)) then
                pbp["ICON0.PNG"] = read(png)
                os.remove(png)
            else print("no icon: ffmpeg did not read " .. icon) end
        end
        write(out .. "/EBOOT.PBP", P.write(pbp))
        if profile then write(out .. "/profile.flag", "") end
        print("packaged " .. out .. " (" .. name .. ")")
    end)
    if unpacked then run("rm -rf " .. q(unpacked)) end
    if not ok then error(err, 0) end
end

-- ── run ──────────────────────────────────────────────────────────
-- The command that opens an EBOOT in an emulator, without the name of the EBOOT.
local function emulator()
    local own = os.getenv("PPSSPP")
    if own and own ~= "" then return own end
    for _, name in ipairs({ "PPSSPPSDL", "PPSSPPQt", "ppsspp", "ppsspp-sdl", "ppsspp-qt" }) do
        if run("command -v " .. name .. " >/dev/null 2>&1") then return name end
    end
    if run("flatpak info org.ppsspp.PPSSPP >/dev/null 2>&1") then return "flatpak run --filesystem=host org.ppsspp.PPSSPP" end
    local core = os.getenv("PPSSPP_CORE") or "/usr/lib/x86_64-linux-gnu/libretro/ppsspp_libretro.so"
    if exists(core) and run("command -v retroarch >/dev/null 2>&1") then return "retroarch -L " .. q(core) end
    error("no PPSSPP found: install it, or put its command in PPSSPP", 0)
end

local function play(game, out, profile, seconds)
    local command = emulator()
    if not out then   -- a folder for each game, whose name tells two of the same name apart
        local path = capture("readlink -f " .. q(game)):gsub("\n", "")
        out = CACHE .. "/run/" .. path:match("([^/]*)$") .. "-" .. capture("printf %s " .. q(path) .. " | cksum"):match("%d+")
    end
    package(game, out, nil, nil, profile)
    out = capture("cd " .. q(out) .. " && pwd"):gsub("\n", "")
    local log, said = out .. "/psp_log.txt", out .. "/emulator.txt"
    write(log, "")
    -- The game's last line closes the emulator, which would stay open. timeout passes the signal on to everything the command started.
    run("timeout " .. (seconds or 0) .. " " .. command .. " " .. q(out .. "/EBOOT.PBP") .. " > " .. q(said) .. " 2>&1 & p=$!\ntrap 'kill $p' INT TERM\n"
        .. "tail -n +1 -F " .. q(log) .. " 2>/dev/null & t=$!\n"
        .. "while kill -0 $p 2>/dev/null; do if tail -n 1 " .. q(log) .. " | grep -qx 'The game has ended.'; then sleep 1; kill $p; break; fi; sleep 0.2; done\n"
        .. "wait $p 2>/dev/null; sleep 0.3; kill $t; wait $t 2>/dev/null")
    if read(log) == "" then
        error("the game did not start. What the emulator said is in " .. said .. ":\n" .. read(said):sub(-1500), 0)
    end
    if profile then
        print("\n" .. (exists(out .. "/profile.txt") and read(out .. "/profile.txt") or "no profile: the game ended before the first one was written"))
    end
    print("The package, its saves and psp_log.txt are in " .. out)
end

-- ── command line ─────────────────────────────────────────────────
local cmd = arg[1]
local rest = {}
local flags = {}
for i = 2, #arg do
    local name, value = arg[i]:match("^%-%-(%w+)=?(.*)$")
    if name == "profile" or name == "seconds" then flags[name] = value
    else rest[#rest + 1] = arg[i] end
end
local ok, err = pcall(function()
    if cmd == "build" then
        local opts = {}
        for _, a in ipairs(rest) do
            if a == "--double" then opts.double = true
            elseif a:match("^%-%-opt=") then opts.opt = a:match("^%-%-opt=(.*)$")
            elseif a:match("^%-%-game=") then opts.game = a:match("^%-%-game=(.*)$") end
        end
        build(opts)
    elseif cmd == "package" then
        if #rest < 2 then error("usage: package <game folder or .love file> <out_dir> [identity] [title] [--profile]", 0) end
        package(rest[1], rest[2], rest[3], rest[4], flags.profile)
    elseif cmd == "run" then
        if not rest[1] then error("usage: run <game folder or .love file> [out_dir] [--profile] [--seconds=60]", 0) end
        if flags.seconds and not tonumber(flags.seconds) then error("--seconds needs a number", 0) end
        play((rest[1]:gsub("(.)/+$", "%1")), rest[2], flags.profile, flags.seconds)
    elseif cmd == "convert" then
        if not rest[1] then error("usage: convert <dir>", 0) end
        print("converted " .. convertAudio(rest[1]) .. " audio files to mp3")
    elseif cmd == "stage" then
        if #rest < 2 then error("usage: stage <game_dir> <out_dir> [identity] [title]", 0) end
        stage(rest[1], rest[2], rest[3], rest[4])
    elseif cmd == "manifest" then
        if not rest[1] then error("usage: manifest <dir>", 0) end
        io.write(manifest(rest[1]))
    elseif cmd == "pngdiff" then
        if #rest < 2 then error("usage: pngdiff <a.png> <b.png> [threshold] [cell]", 0) end
        local P = dofile("tools/pngdiff.lua")
        print(P.report(P.compare(P.read(rest[1]), P.read(rest[2]), tonumber(rest[3]), tonumber(rest[4]))))
    else
        error("usage: lua tools/lovepsp.lua build | run | package | stage | convert | manifest | pngdiff", 0)
    end
end)
if not ok then io.stderr:write(tostring(err), "\n"); os.exit(1) end
