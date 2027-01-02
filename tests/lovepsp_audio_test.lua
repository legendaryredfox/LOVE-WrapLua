-- The packaging step that turns a game's .ogg and .wav files into stereo .mp3 (tools/lovepsp.lua convert), run
-- against a stand-in ffmpeg that records its arguments and writes the output file.

local T = dofile("tests/runner.lua")
local interpreter = (arg and arg[-1]) or "lua"

local scratch = os.tmpname()
os.remove(scratch)
local function sh(cmd) return os.execute(cmd) end
local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

sh("mkdir -p '" .. scratch .. "/bin' '" .. scratch .. "/game/sfx'")
local shim = io.open(scratch .. "/bin/ffmpeg", "w")
shim:write("#!/bin/sh\necho \"$@\" >> '" .. scratch .. "/args.txt'\nfor last; do :; done\necho mp3 > \"$last\"\n")
shim:close()
local probe = io.open(scratch .. "/bin/ffprobe", "w")
probe:write("#!/bin/sh\ncase \"$*\" in *hit.WAV*) echo channels=1;; *) printf 'sample_rate=44100\\nchannels=2\\ntime_base=1/44100\\nduration_ts=2927\\n';; esac\n")
probe:close()
sh("chmod +x '" .. scratch .. "/bin/ffmpeg' '" .. scratch .. "/bin/ffprobe'")
for _, name in ipairs({ "music.ogg", "sfx/hit.WAV", "pic.png" }) do
    local f = io.open(scratch .. "/game/" .. name, "wb"); f:write(name); f:close()
end

local function convert()
    return sh("XDG_CACHE_HOME='" .. scratch .. "/cache' PATH='" .. scratch .. "/bin':\"$PATH\" " .. interpreter .. " tools/lovepsp.lua convert '" .. scratch .. "/game' >/dev/null 2>&1")
end
local ran = convert()
local args = read(scratch .. "/args.txt") or ""

T.describe("audio conversion for the native PSP backend", function()
    T.it("the command succeeds", function() T.ok(ran == 0 or ran == true, "convert failed") end)
    T.it("every .ogg and .wav becomes an .mp3 beside it", function()
        T.ok(read(scratch .. "/game/music.mp3") ~= nil, "music.mp3 missing")
        T.ok(read(scratch .. "/game/sfx/hit.mp3") ~= nil, "sfx/hit.mp3 missing")
    end)
    T.it("the originals are removed from the package, other files stay", function()
        T.ok(read(scratch .. "/game/music.ogg") == nil, "music.ogg kept")
        T.ok(read(scratch .. "/game/sfx/hit.WAV") == nil, "hit.WAV kept")
        T.ok(read(scratch .. "/game/pic.png") ~= nil, "pic.png removed")
    end)
    T.it("ffmpeg gets stereo, libmp3lame and 128k", function()
        T.ok(args:find("-ac 2", 1, true), args)
        T.ok(args:find("libmp3lame", 1, true), args)
        T.ok(args:find("-b:a 128k", 1, true), args)
    end)
    T.it("a file keeps the length it says it has", function()
        T.ok(args:match("music.ogg[^\n]*apad,atrim=end_sample=2927"), args)
        T.ok(not args:match("hit.WAV[^\n]*atrim"), args)
    end)
    T.it("a mono file is widened and marked as mono, a stereo one is not", function()
        for line in args:gmatch("[^\n]+") do
            T.eq(line:find("-metadata channels=1", 1, true) ~= nil, line:find("hit.WAV", 1, true) ~= nil, line)
        end
    end)
    T.it("a file is converted once, until it changes", function()
        local function again(name, data)
            sh("rm -f '" .. scratch .. "/args.txt'")
            local f = io.open(scratch .. "/game/" .. name, "wb"); f:write(data); f:close()
            convert()
            return read(scratch .. "/args.txt")
        end
        T.eq(again("again.ogg", "music.ogg"), nil)
        T.eq(read(scratch .. "/game/again.mp3"), "mp3\n")
        T.eq(read(scratch .. "/game/again.ogg"), nil)
        T.ok(again("again.ogg", "y"), "not converted")
    end)
end)

sh("rm -rf '" .. scratch .. "'")
io.write("\n=== lovepsp audio conversion ===\n")
return T.summary()
