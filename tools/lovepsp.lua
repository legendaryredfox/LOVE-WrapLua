-- Development steps for the native PSP backend, all in Lua. Run from the project root:
--   lua tools/lovepsp.lua build [--double] [--opt="-O2"] [--game=balatro]  compile native/EBOOT.PBP (docker pspdev)
--       FPU_TRAPS=1 in the environment keeps the FPU traps on, to compare with the normal build on a console
--   lua tools/lovepsp.lua package <game_dir> <out_dir> [identity] [title]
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
local function convertAudio(dir)
    local out = capture("find " .. q(dir) .. " -type f \\( -iname '*.ogg' -o -iname '*.wav' \\)")
    local n = 0
    for path in out:gmatch("[^\n]+") do
        local mp3 = path:gsub("%.%w+$", ".mp3")
        local about = capture("ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate,channels,time_base,duration_ts -of default=nw=1 " .. q(path))
        local filters, mark = {}, " -ac 2"
        local samples = about:match("duration_ts=(%d+)")
        if samples and about:match("time_base=1/(%d+)") == about:match("sample_rate=(%d+)") then filters[1] = "apad,atrim=end_sample=" .. samples end
        if about:match("channels=(%d+)") == "1" then
            filters[#filters + 1], mark = "pan=stereo|c0=c0|c1=c0", " -metadata channels=1"
        end
        if filters[1] then mark = mark .. " -af " .. q(table.concat(filters, ",")) end
        must("ffmpeg -y -v error -i " .. q(path) .. " -vn" .. mark .. " -codec:a libmp3lame -b:a 128k " .. q(mp3), "converting " .. path)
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

-- Everything except the EBOOT: the game, the backend, the shared modules, the config and the manifest.
local function stage(game, out, identity, title, mp3)
    identity = identity or game:gsub("/+$", ""):match("([^/]+)$")
    title = title or identity
    must("rm -rf " .. q(out) .. " && mkdir -p " .. q(out .. "/game") .. " " .. q(out .. "/save")
        .. " " .. q(out .. "/LOVE-WrapLua/core") .. " " .. q(out .. "/LOVE-WrapLua/love-functions"))
    must("cp -R " .. q(game .. "/.") .. " " .. q(out .. "/game/"), "copying the game")
    if not exists(out .. "/game/default.ttf") then must("cp " .. q(FONT) .. " " .. q(out .. "/game/default.ttf")) end
    for _, f in ipairs({ "boot.lua", "love_psp.lua", "psp_ffi.lua", "shared.lua", "extras.lua", "window.lua", "images.lua", "fonts.lua", "shaders.lua", "keys.lua", "pointer.lua", "classes.lua" }) do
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
end

local function package(game, out, identity, title)
    if not exists("native/EBOOT.PBP") then error("build the EBOOT first: lua tools/lovepsp.lua build", 0) end
    stage(game, out, identity, title, true)
    must("cp native/EBOOT.PBP " .. q(out .. "/EBOOT.PBP"))
    print("packaged " .. out)
end

-- ── command line ─────────────────────────────────────────────────
local cmd = arg[1]
local rest = {}
for i = 2, #arg do rest[#rest + 1] = arg[i] end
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
        if #rest < 2 then error("usage: package <game_dir> <out_dir> [identity] [title]", 0) end
        package(rest[1], rest[2], rest[3], rest[4])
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
        error("usage: lua tools/lovepsp.lua build | package | stage | convert | manifest | pngdiff", 0)
    end
end)
if not ok then io.stderr:write(tostring(err), "\n"); os.exit(1) end
