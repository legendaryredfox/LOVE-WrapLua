# PPSSPP 2.0: what changes for this project

Noted 2026-12-10. Nothing here was run yet: it comes from the release notes, the PPSSPP docs and pull requests, and
from reading `native/`. Sources: [release notes](https://www.ppsspp.org/news/release-2.0/),
[known differences](https://www.ppsspp.org/docs/development/known-differences/),
[XMB and firmware](https://www.ppsspp.org/docs/getting-started/how-to-run-the-xmb/),
[command line](https://www.ppsspp.org/docs/reference/command-line/).

## The firmware does not make PPSSPP a hardware test

With a firmware installed, only some firmware code runs for real: sceFont, sceMpeg, sceMp4 and a few other libraries, PS1
games (POPS) and the XMB. The PPSSPP docs say it plainly: "The kernel underneath is still simulated." CPU caches are
still not emulated either.

The native EBOOT imports sceGe_user, sceDisplay, sceCtrl, scePower, sceAudiocodec, sceAudio, sceUtility, sceNetInet
(from newlib) and kernel libraries. None is on the list of libraries the docs name as running firmware code, so
**expect little or no change in its behaviour from installing the firmware alone**. The firmware is useful to launch
the game from the XMB's Game menu, and to try the ARK-5 menus, which 2.0 supports.

What 2.0 does improve for us, with or without the firmware:

| Change in 2.0 | Consequence here |
|---|---|
| Thread scheduling, wait timeouts, interrupts and callbacks closer to hardware | New timing: every fps figure so far (old RetroArch core) needs a new baseline before comparing |
| Old JITs removed, IR JIT only; VFPU functions and dot products bit-exact | Same; also rechecks our `vfpu_sinf` / `vfpu_cosf` use |
| sceAudio models hardware buffering; audio codec fixes | Recheck the mixer thread and the `sceAudiocodec` context fields (`ctx[7]`, `ctx[9]`) set for the old core |
| Software renderer almost bit-exact with the GE, and faster | Best reference for `lovepsp.lua` screenshot diffs, and for CPU reads of VRAM |
| Homebrew on an emulated Slim gets 64 MB without `MEMSIZE` (#22387) | More lenient, as on CFW. Our `PARAM.SFO` already sets `MEMSIZE=1` |
| ELF line numbers, documented WebSocket debugger | Keep `native/BALATRO.elf` next to `EBOOT.PBP` to get symbols in crashes |
| Linux AppImage bundles `PPSSPPHeadless` | Candidate to replace RetroArch + xvfb in `tests/native_psp/device.lua` and the Balatro bench |

## Firmware files

- `PSP_firmware.zip` in the repository root (1.5 GB, official updates 2.00 to 6.61) is ignored by git. It is Sony's
  copyrighted code: never commit, package or redistribute it.
- Only `PSP/661.PBP` is needed. Its MD5 is `6be8878f475ac5b1a499b95ab2f7d301`, the one in Sony's own download URL.
- Install: open the PBP in PPSSPP, or Settings / Tools / PSP Firmware. It goes to `PSP/NAND/flash0` in the memory
  stick folder. PPSSPP warns if the firmware was installed for another PSP model.
- Save states do not work while the XMB is running.

## Running 2.0

Today's setup is the RetroArch core from the distribution, which is older than 2.0. Get
`PPSSPP-v2.0-anylinux-x86_64.AppImage` from the GitHub release. `PPSSPPHeadless` as the first argument runs the headless
binary. Useful options: `--memstick=DIR`, `--log=FILE`, `--loglevel=N`, `--cpu=interpreter|ir|jit`, `--cpu-mhz=N`,
`--graphics=software`, `--debugger=PORT`, `--vsh` (boot the XMB). `-j`, `-i` and `-J` are gone and `-r` now means `--root`.
`--graphics` is documented as Windows only, so check `--help` first. A 2.0 libretro core can go in through `PPSSPP_CORE`.

## Balatro did not run on a real PSP

**Update 2026-12-23:** with the FPU traps off it boots and plays on the PSP-3000 (`HARDWARE_PLAN.md`, phase 2). What follows is the
analysis from before that run.

Reported by the user on 2026-12-10: `balatro_psp` runs in PPSSPP but not on the console: a PSP-3000 on the last
firmware (6.61) with the latest custom firmware (name not given). **The console powers off**; at which point is not
recorded yet. A power-off fits an unhandled CPU exception, so it points at native code (suspects 1, 3, 4 and 5). It
does not fit a refused EBOOT (error message) or a Lua error (logged, then a normal exit). These are suspects from
reading the code, most likely first; **none is confirmed**.

1. **FPU exceptions (strong, see the evidence below).** PSP threads start with the invalid, divide-by-zero and overflow
   traps on (FCR31 = `0xe00`), so `x/0`, an overflow, a NaN compare or an out-of-range float-to-int cast stops the
   console, while PPSSPP carries on. Nothing in `native/` or Lua turned them off.
2. **Unsigned EBOOT.** Unlikely on this console, as long as the custom firmware is active at launch: an install that is
   not permanent is gone after a full power-off. The PBP holds a plain ELF, which official firmware refuses.
3. **Memory.** The PSP-3000 has 64 MB, so the PSP-1000 limit (24 MB of user memory) does not apply, if the custom
   firmware honours `MEMSIZE=1`. The C heap takes all but 512 KB (any negative
   `PSP_HEAP_SIZE_KB` does, ours included), so anything the kernel allocates later can fail.
4. **Caches.** Missing writebacks or invalidations of memory shared with the GE or the Media Engine never show in PPSSPP.
5. **Media Engine audio.** The `sceAudiocodec` fields were tuned on an old PPSSPP. Only for a build made with `AUDIO=1`:
   the Balatro build ships `noaudio.flag`, which silences every source.
6. **Memory stick.** File name case and listings can differ (see the open `listdir` case in `NATIVE_PSP_AUDIT.md`).

Looked at and unlikely: `MEMSIZE` is set, the main thread has the VFPU attribute, and the audio thread uses no VFPU.

### Evidence from other projects (searched 2026-12-10)

| Project | What it says |
|---|---|
| [cosh03/pspurp-love](https://github.com/cosh03/pspurp-love) (MIT) | **A fork of this repository with the same native engine, running on a real PSP Street E1000.** Its `main.c` calls `pspSdkDisableFPUExceptions()`, and so does each audio thread: the trap, for example in Lua's `lua_number2int`, "kills the game; PPSSPP never traps" |
| [thatblend/LLMPSP](https://github.com/thatblend/LLMPSP) | The same symptom: a float overflow froze the console, which powered off about ten seconds later. PPSSPP did not show it |
| [segovia-no/MotoRacerRecomp](https://github.com/segovia-no/MotoRacerRecomp) (recomp) | `fpu.h`: a trap "stops a real PSP (it powers off), while PPSSPP never traps". The control register is per thread |
| [stjanovitz/tilefinch](https://github.com/stjanovitz/tilefinch) | A NaN compare hung a **PSP-3000**. Masks only the enable and cause bits, so the rounding mode stays |
| [kan8223-dotcom/th06-psp-native](https://github.com/kan8223-dotcom/th06-psp-native) | Two stops seen on hardware only: an out-of-range `trunc.w.s` and a division by zero |
| ClassiCube, xash3d, z2442/oot-PSP (decomp), RetroArch, DaedalusX64 | Turn the traps off at start-up as well |
| [PPSSPP #22098](https://github.com/hrydgard/ppsspp/issues/22098) | Confirms the traps are on by default and only partly implemented in PPSSPP. Same list: unaligned access, VFPU without the thread flag and calls to unlinked weak imports crash only on hardware |

The fix, on branch `fix/psp-fpu-traps`: `pspSdkDisableFPUExceptions()` (`pspsdk.h`) first in `main()` and first in the mixer thread of
`native/src/audio.c`. It is per thread. This is still unconfirmed for Balatro until it runs on the PSP-3000.

PPSSPP 2.0 can look for part of it without the console: developer tools, "Enable FPU exceptions"
(`EnableFPUExceptionTraps`, [#22169](https://github.com/hrydgard/ppsspp/pull/22169)), **with the interpreter CPU core**. It
only detects `x/0` in `div.s`, so a hit is useful and a clean run proves nothing.

Checked in our ELF: each of the 90 import stubs belongs to exactly one library, and none is a kernel library. Both faults
broke other projects on hardware only, and ours has neither.

Other differences in the `pspurp-love` fork worth reading if the fix is not enough: a 3 MB `PSP_HEAP_THRESHOLD_SIZE_KB`
(the SDK copy in `psp_refs` backs it: see `heap_size` in `libcglue/glue.c`), `memalign` wrapped
against heap fragmentation, memory figures on every log step, and a `boot_trace` flag that logs every load.

A power-off is usually a hang with the watchdog unfed, so it does not single out the FPU
([SandstoneDev/psp-developer](https://github.com/SandstoneDev/psp-developer)). PSPLINK (`pspdev_psplinkusb`) over USB shows the
exception and its address. Local copies are in `psp_refs/`: `cosh03_pspurp-love`, `segovia-no_MotoRacerRecomp`,
`kan8223-dotcom_th06-psp-native`, `pspdev_psplinkusb`.

### What to bring back from the console

Custom firmware name and version, how far it gets before powering off (at once, black screen, menu), and `native_log.txt`
and `psp_log.txt` from the EBOOT folder. Delete the old logs before copying the package over. The last line of
`native_log.txt` tells where it died:

| `native_log.txt` | Died in | Suspects |
|---|---|---|
| missing | before `main()` got to the log | 2, 3 |
| `step gu_init begin` | GE start-up | 4 |
| `step libs open; running boot.lua` | Lua (then read `psp_log.txt`) | 1, 3, 4, 5, 6 |
| `boot.lua error: ...` | a Lua error, with its message | the message |

## Next steps

For PPSSPP 2.0, now that the game runs on the console:

1. Run `lua tests/native_psp/device.lua` on a 2.0 core: expected 149 passed, 1 failed, 12 skipped on the old one. See if
   the upper-case `listdir` failure is still there.
2. Run the Balatro bench on 2.0 and record it as a new baseline, apart from the 31.7 fps of the old core.
3. Only then install 6.61 and repeat 1 and 2, to learn if the firmware changes anything.
