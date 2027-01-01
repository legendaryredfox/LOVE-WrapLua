-- Runs tests/games/lifecycle on the real engine in PPSSPP: restarts, errors, and what a game finds after them.
--
--   lua tests/native_psp/lifecycle.lua [EBOOT.PBP]     default native/EBOOT.PBP
--
-- Needs ffmpeg, xvfb-run, retroarch and the PPSSPP libretro core (PPSSPP_CORE overrides its path). LIFE_KEEP=1 keeps the package.
local eboot = arg[1] or "native/EBOOT.PBP"
local core = os.getenv("PPSSPP_CORE") or "/usr/lib/x86_64-linux-gnu/libretro/ppsspp_libretro.so"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd) local r = os.execute(cmd); return r == true or r == 0 end
local function read(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end

if not read(eboot) then error("no " .. eboot .. ": build it with lua tools/lovepsp.lua build", 0) end
if not run("test -f " .. q(core)) then error("no PPSSPP libretro core at " .. core .. " (set PPSSPP_CORE)", 0) end

local base = os.tmpname()
os.remove(base)
local pkg, cfg, ralog = base .. ".pkg", base .. ".cfg", base .. ".log"
if not run((arg[-1] or "lua") .. " tools/lovepsp.lua stage tests/games/lifecycle " .. q(pkg) .. " && cp " .. q(eboot) .. " " .. q(pkg .. "/EBOOT.PBP")) then error("staging failed", 0) end
-- START on the error screen ends the run
local f = assert(io.open(pkg .. "/autoplay.lua", "wb"))
f:write('return function(api) if PSP_ERROR then api.wait(30); api.log("SCREEN " .. PSP_ERROR); api.tap("start") end end\n')
f:close()
f = assert(io.open(cfg, "wb"))
f:write('audio_driver = "null"\naudio_sync = "false"\nvideo_vsync = "false"\nfastforward_ratio = "0.0"\nmenu_enable_widgets = "false"\nvideo_font_enable = "false"\nconfig_save_on_exit = "false"\n')
f:close()
-- RetroArch keeps running after the EBOOT exits: stop it once the core logs the exit.
run("timeout " .. (os.getenv("LIFE_TIMEOUT") or "60") .. " xvfb-run -a -s '-screen 0 960x544x24' retroarch -v -L " .. q(core) .. " " .. q(pkg .. "/EBOOT.PBP")
    .. " --max-frames=20000 --appendconfig=" .. q(cfg) .. " > " .. q(ralog) .. " 2>&1 & p=$!; while kill -0 $p 2>/dev/null; do if grep -q sceKernelExitGame "
    .. q(ralog) .. "; then kill $p; break; fi; sleep 0.2; done; wait $p 2>/dev/null")

local judge = dofile("tests/native_psp/lifecycle_judge.lua")
local log = read(pkg .. "/psp_log.txt") or ""
local problems = judge(log, true)
if not log:find("SCREEN [^\n]*the first error.-in function 'load'.-Then, in the error handler:\n[^\n]*the handler is broken too") then problems[#problems + 1] = "the error screen has not both errors" end
if not run("grep -q sceKernelExitGame " .. q(ralog)) then problems[#problems + 1] = "START did not end the program" end
for _, line in ipairs(problems) do print("  FAIL  " .. line) end
print("lifecycle: " .. (#problems == 0 and "ok" or #problems .. " problems, package kept in " .. pkg))
run("rm -f " .. q(cfg) .. " " .. q(ralog))
if #problems == 0 and not os.getenv("LIFE_KEEP") then run("rm -rf " .. q(pkg)) end
os.exit(#problems == 0 and 0 or 1)
