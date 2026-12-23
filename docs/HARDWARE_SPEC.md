# Real PSP spec: find and fix the power-off

Status: written 2026-12-10; the fix (section 5) ran on the console on 2026-12-23 and Balatro plays there. H1 still lacks its
comparison (section 6). The order of work is in `HARDWARE_PLAN.md`; the evidence and its sources
are in `PPSSPP_2.0.md`.

## 1. Problem and goal

Balatro on the native backend runs in PPSSPP. On a PSP-3000 (firmware 6.61, current custom firmware) **the console
powers off**. At which point is not known, and no console log has been read yet.

Goal: Balatro starts and plays on that PSP-3000, with the cause shown by a comparison on the console and not assumed.

## 2. Hypotheses

Each has a prediction that can prove it wrong. H1 is the only one with evidence from other projects.

| ID | Hypothesis | Predicts | Test |
|---|---|---|---|
| H1 | FPU traps are on and the engine never turns them off | The probe dies on the first trapping operation; the same build with traps off survives | T1, T2 |
| H2 | Too little memory outside the C heap. Any negative `PSP_HEAP_SIZE_KB` leaves just 512 KB (`libcglue/glue.c`), not the 1 MB the code asks for | The control game runs, Balatro dies, and the free memory in the log is near zero | T2, T4 |
| H3 | CPU cache and GE or Media Engine see different data | Dies or draws garbage at `gu_init` or on the first frames, the control game included | T2, T5 |
| H4 | `sceAudiocodec` on the real Media Engine | Only a build made with `AUDIO=1` dies | T6 |
| H5 | Custom firmware inactive, or the clock switch to 333 MHz | No `native_log.txt`, or the last line of `psp_log.txt` is `boot: love_psp loaded; cpu clock` | T2, `nocpu.flag` |
| H6 | Unaligned access in native code | An address error exception in PSPLINK | T5 |

Ruled out by reading our ELF: kernel library imports, badly grouped import stubs, a main thread without the VFPU attribute.

## 3. Tests

| ID | Test | Where |
|---|---|---|
| T0 | Contract case: no FPU trap is enabled in the main and mixer threads | mock and `device.lua` (PPSSPP starts threads with the traps on, like the console, so the case fails before the fix) |
| T1 | **Probe** (`tests/games/fpu`): does `x/0`, `0/0`, an overflow, a NaN compare and an out-of-range index one by one, and logs each before doing it | console, with and without the fix |
| T2 | **Control** (`tests/games/mesh`) and **Balatro**, with and without the fix | console |
| T3 | PPSSPP 2.0, interpreter, "Enable FPU exceptions": only sees `x/0`, so a clean run proves nothing | emulator, optional |
| T4 | `PSP_HEAP_THRESHOLD_SIZE_KB(3072)`, nothing else changed | console, only if T2 fails |
| T5 | PSPLINK over USB: exception type and address, then `psp-addr2line` on `BALATRO.elf` | console, only if T2 fails |
| T6 | Balatro built with `AUDIO=1` | console, after silent Balatro works |

## 4. Requirements

| ID | Requirement |
|---|---|
| R1 | Every engine thread that runs float code turns the FPU traps off before anything else (the control register is per thread). Today: the main thread and the mixer thread. |
| R2 | `native.fpu_traps()` returns the trap-enable field (bits 7 to 11 of FCR31) of the main thread, and of the mixer thread once it started. The raw register would not fit a single precision number. |
| R3 | `native_log.txt` names the build and gives the free memory on every step. The file is closed after each line, as today, so it survives the power-off. |
| R4 | With and without the fix are the same source and flags, apart from one compile switch (`FPU_TRAPS=1` keeps the traps on). |
| R5 | Nothing gets slower: the Balatro bench stays within 2% of 31.7 fps on the same PPSSPP core as before. |
| R6 | No kernel library is linked: `-lpspkernel` shadowed newlib and caused a power-off in another project (LLMPSP). |
| R7 | Balatro assets and the firmware stay out of git. |

## 5. Design of the fix (H1)

- `pspSdkDisableFPUExceptions()` from `pspsdk.h`, as the first statement of `main()` (`native/src/main.c`) and of
  `mixer_main()` (`native/src/audio.c`). Same call as the `pspurp-love` fork, which runs on a real PSP.
- It also clears the rounding mode and flush-to-zero bits. Threads start at `0xe00`, where those are already zero, so
  nothing else changes.
- Games then get infinities and NaNs, as on desktop and in PPSSPP, so what was tested so far still holds.
- Limit: the "unimplemented operation" cause cannot be masked. Another project saw denormals tolerated on hardware.

## 6. Acceptance

On the PSP-3000, three cold starts in a row, each with: menu reached, one blind played to the end, back to the XMB through
HOME. One of them lasts at least 10 minutes. No power-off, no error in the logs. Silent build first; audio is a second
acceptance of its own (T6).

H1 counts as **confirmed** only if the build with traps on powers off and the build with traps off does not, in the same session.

## 7. Out of scope

Frame rate on the console, the PSP-1000, the generic UI cache and shadows-off decisions, moving the test tools to
PPSSPP 2.0, and the OneLua backend.
