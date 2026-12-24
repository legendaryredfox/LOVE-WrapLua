-- Runs tests/games/bench on the native engine in PPSSPP and prints what each kind of drawing costs.
--
--   lua tests/native_psp/bench.lua [EBOOT.PBP] [game_dir]     default native/EBOOT.PBP, tests/games/bench
--
-- Compare two runs on the same PPSSPP version only: its timing is a model, and a real PSP is slower. Needs xvfb-run, retroarch
-- and the PPSSPP libretro core (PPSSPP_CORE overrides its path). BENCH_KEEP=1 keeps the package, BENCH_TIMEOUT is in seconds.
local eboot, game = arg[1] or "native/EBOOT.PBP", arg[2] or "tests/games/bench"
local core = os.getenv("PPSSPP_CORE") or "/usr/lib/x86_64-linux-gnu/libretro/ppsspp_libretro.so"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
local function run(cmd) local r = os.execute(cmd); return r == true or r == 0 end
local function must(cmd, what) if not run(cmd) then error(what .. " failed", 0) end end
local function read(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end

if not read(eboot) then error("no " .. eboot .. ": build it with lua tools/lovepsp.lua build", 0) end
if not run("test -f " .. q(core)) then error("no PPSSPP libretro core at " .. core .. " (set PPSSPP_CORE)", 0) end

local pkg = os.tmpname()
os.remove(pkg)
must((arg[-1] or "lua") .. " tools/lovepsp.lua stage " .. q(game) .. " " .. q(pkg) .. " bench Bench", "staging")
must("cp " .. q(eboot) .. " " .. q(pkg .. "/EBOOT.PBP"), "copying the EBOOT")

local cfg, ralog = pkg .. "/ra.cfg", pkg .. "/ra.log"
local f = assert(io.open(cfg, "wb"))
f:write('audio_driver = "null"\naudio_sync = "false"\nvideo_vsync = "false"\nfastforward_ratio = "0.0"\nmenu_enable_widgets = "false"\nvideo_font_enable = "false"\n')
f:close()
-- RetroArch keeps running after the EBOOT exits: stop it once the core logs the exit.
run("timeout " .. (os.getenv("BENCH_TIMEOUT") or "90") .. " xvfb-run -a -s '-screen 0 960x544x24' retroarch -v -L " .. q(core) .. " " .. q(pkg .. "/EBOOT.PBP")
    .. " --max-frames=60000 --appendconfig=" .. q(cfg) .. " > " .. q(ralog) .. " 2>&1 & p=$!; while kill -0 $p 2>/dev/null; do if grep -q sceKernelExitGame "
    .. q(ralog) .. "; then kill $p; break; fi; sleep 0.2; done; wait $p 2>/dev/null")

local out = read(pkg .. "/psp_log.txt") or ""
for line in out:gmatch("[^\n]+") do
    local row = line:match("BENCH (.*)$") or line:match("FATAL.*$")
    if row and row ~= "end" then print(row) end
end
local ok = out:find("BENCH end", 1, true) ~= nil
if not ok then print("the benchmark did not finish: see " .. pkg .. "/psp_log.txt")
elseif os.getenv("BENCH_KEEP") then print("package: " .. pkg)
else run("rm -rf " .. q(pkg)) end
os.exit(ok and 0 or 1)
