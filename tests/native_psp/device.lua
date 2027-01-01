-- Runs the native backend contract cases (tests/native_psp/cases.lua) on the real engine in PPSSPP, instead of on
-- mock_native.lua: stages a test package with tests/native_psp/device_boot.lua as its boot.lua, boots it in the
-- RetroArch PPSSPP core under xvfb and prints the results the runner logged.
--
--   lua tests/native_psp/device.lua [EBOOT.PBP]        default native/EBOOT.PBP (build it with lua tools/lovepsp.lua build)
--
-- Needs ffmpeg (test images and audio), xvfb-run, retroarch and the PPSSPP libretro core (PPSSPP_CORE overrides its path).

local eboot = arg[1] or "native/EBOOT.PBP"
local core = os.getenv("PPSSPP_CORE") or "/usr/lib/x86_64-linux-gnu/libretro/ppsspp_libretro.so"
local interpreter = arg[-1] or "lua"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd) local r = os.execute(cmd); return r == true or r == 0 end
local function must(cmd, what) if not run(cmd) then error((what or cmd) .. " failed", 0) end end
local function write(path, data)
    local f = assert(io.open(path, "wb"))
    f:write(data)
    f:close()
end
local function exists(path) local f = io.open(path, "rb"); if f then f:close() return true end return false end

if not exists(eboot) then error("no " .. eboot .. ": build it with lua tools/lovepsp.lua build", 0) end
if not exists(core) then error("no PPSSPP libretro core at " .. core .. " (set PPSSPP_CORE)", 0) end

local scratch = os.tmpname()
os.remove(scratch)
local src, pkg = scratch .. ".game", scratch .. ".pkg"
must("mkdir -p " .. q(src .. "/sub"))

-- The files the cases read. Images carry the pixels the cases give mock_native.lua through N.pixels.
write(src .. "/hello.txt", "hi\n")
write(src .. "/chunk.lua", "return 42\n")
write(src .. "/both.ogg", "x")
write(src .. "/only.ogg", "x")

local function png(name, w, h, pixel)
    local raw = {}
    for y = 0, h - 1 do
        for x = 0, w - 1 do raw[#raw + 1] = string.char(pixel(x, y)) end
    end
    local rgba = scratch .. ".rgba"
    write(rgba, table.concat(raw))
    must("ffmpeg -loglevel error -y -f rawvideo -pix_fmt rgba -s " .. w .. "x" .. h .. " -i " .. q(rgba)
        .. " -pix_fmt rgba " .. q(src .. "/" .. name), "ffmpeg " .. name)
    os.remove(rgba)
end
local CLEAR = function() return 0, 0, 0, 0 end
png("pic.png", 32, 16, CLEAR)
png("imgfont.png", 8, 4, function(x, y)
    if y > 0 then return 0, 0, 0, 0 end
    if x == 0 or x == 4 or x == 7 then return 255, 0, 255, 255 end
    return 255, 255, 255, 255
end)
png("two.png", 2, 1, function(x) if x == 0 then return 10, 20, 30, 255 end return 0, 0, 0, 0 end)
-- tone.mp3 as the package makes it from a mono file, the others from stereo ones
for _, name in ipairs({ "tone.wav", "song.mp3", "both.mp3" }) do
    must("ffmpeg -loglevel error -y -f lavfi -i sine=frequency=440:duration=2:sample_rate=44100 " .. (name == "tone.wav" and "" or "-ac 2 -b:a 128k ")
        .. q(src .. "/" .. name), "ffmpeg " .. name)
end
must("mkdir " .. q(src .. "/convert") .. " && mv " .. q(src .. "/tone.wav") .. " " .. q(src .. "/convert/") .. " && " .. interpreter .. " tools/lovepsp.lua convert "
    .. q(src .. "/convert") .. " >/dev/null && mv " .. q(src .. "/convert/tone.mp3") .. " " .. q(src .. "/") .. " && rmdir " .. q(src .. "/convert"), "converting tone.wav")

must(interpreter .. " tools/lovepsp.lua stage " .. q(src) .. " " .. q(pkg) .. " t T", "staging")
must("cp tests/native_psp/device_boot.lua " .. q(pkg .. "/boot.lua"))
must("cp tests/native_psp/cases.lua tests/native_psp/particle_cases.lua tests/native_psp/object_cases.lua tests/native_psp/physics_cases.lua tests/native_psp/picture_cases.lua tests/native_psp/state_cases.lua tests/native_psp/file_cases.lua tests/native_psp/loading_cases.lua tests/native_psp/image_cases.lua tests/native_psp/font_cases.lua tests/native_psp/texture_cases.lua tests/native_psp/canvas_cases.lua tests/native_psp/shader_cases.lua tests/native_psp/kept_cases.lua tests/native_psp/sound_cases.lua tests/native_psp/coroutine_cases.lua tests/native_psp/language_cases.lua tests/native_psp/math_cases.lua tests/native_psp/recorded.lua " .. q(pkg .. "/"))
must("cp " .. q(eboot) .. " " .. q(pkg .. "/EBOOT.PBP"))

-- Cases read back what they drew: PPSSPP only leaves drawn pixels in memory with its software renderer.
local cfg, core_cfg = scratch .. ".cfg", pkg .. "/core.cfg"
write(core_cfg, 'ppsspp_software_rendering = "enabled"\n')
write(cfg, 'audio_driver = "null"\naudio_sync = "false"\nvideo_vsync = "false"\nfastforward_ratio = "0.0"\n'
    .. 'menu_enable_widgets = "false"\nvideo_font_enable = "false"\n'
    .. 'core_options_path = "' .. core_cfg .. '"\nglobal_core_options = "true"\ngame_specific_options = "false"\n')
-- RetroArch keeps running after the EBOOT exits, so the run is stopped once the core logs the exit. The frame cap and the
-- timeout only end a run that hangs. A signal to `timeout` reaches the whole group: xvfb-run, Xvfb and RetroArch.
local frames = os.getenv("DEVICE_FRAMES") or "6000"
local ralog = scratch .. ".ra.log"
local EXITED = "grep -q sceKernelExitGame " .. q(ralog)
run("timeout " .. (os.getenv("DEVICE_TIMEOUT") or "300") .. " xvfb-run -a -s '-screen 0 960x544x24' retroarch -v -L "
    .. q(core) .. " " .. q(pkg .. "/EBOOT.PBP") .. " --max-frames=" .. frames .. " --appendconfig=" .. q(cfg)
    .. " > " .. q(ralog) .. " 2>&1 & p=$!; while kill -0 $p 2>/dev/null; do if " .. EXITED
    .. "; then kill $p; break; fi; sleep 0.2; done; wait $p 2>/dev/null")
local exited = run(EXITED)

local f = io.open(pkg .. "/device_results.txt", "rb")
local results = f and f:read("*a") or ""
if f then f:close() end
io.write(results)
local passed, failed = results:match("device tests: (%d+) passed, (%d+) failed")
if not passed then
    io.write("no summary: the runner did not finish (package kept in " .. pkg .. ", log " .. pkg .. "/psp_log.txt)\n")
    os.exit(1)
end
if os.getenv("DEVICE_KEEP") then
    io.write("package: " .. pkg .. "\n")
else
    run("rm -rf " .. q(src) .. " " .. q(pkg) .. " " .. q(cfg) .. " " .. q(ralog))
end
if not exited then io.write("the EBOOT did not exit after the tests\n") end
os.exit(tonumber(failed) == 0 and exited and 0 or 1)
