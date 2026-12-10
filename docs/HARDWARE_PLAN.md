# Real PSP plan

Implements `HARDWARE_SPEC.md` (IDs H, T and R come from there). **This is the project's next step.** Phase 1 is done
(2026-12-10, branch `fix/psp-fpu-traps`, not merged); phase 2 waits for the console. Phases 3 and 4 are alternatives, chosen by the result of phase 2.

## Phase 1: fix and packages (no console), done 2026-12-10

Result: T0 failed with 28 in both threads before the fix and passes after it (`device.lua`: 151 passed, 1 failed, 12
skipped, the failure being the old `listdir` case). Balatro bench 31.6 fps against 31.7 with the previous EBOOT, on the same
day and core. Suite green on lua5.1, lua5.4 and luajit. All five packages boot in PPSSPP from `ms0:/PSP/GAME/`.

| # | Task | Done when |
|---|---|---|
| 1.1 | Commit the 2026-12-10 docs on their own branch; then branch `fix/psp-fpu-traps` off `master` | both exist |
| 1.2 | `native.fpu_traps()` in the engine and in the mock; contract case T0 in `tests/native_psp/cases.lua` | the case **fails** in `device.lua` (28 expected: overflow, divide by zero, invalid) |
| 1.3 | The fix in `main()` and `mixer_main()`, with the `FPU_TRAPS=1` switch | the case passes; the old result otherwise (149 passed, 1 failed, 12 skipped) |
| 1.4 | Build name and free memory in `step()` (R3) | seen in a PPSSPP `native_log.txt` |
| 1.5 | Probe game `tests/games/fpu` (T1) | runs to the end in PPSSPP |
| 1.6 | Suite on lua5.1, lua5.4 and luajit; Balatro bench (R5) | green, within 2% |
| 1.7 | Five folders ready for `PSP/GAME/`, each booted once in PPSSPP (see below) | the user can copy them |

They are in `balatro_psp/build/hardware/PSP/GAME/` (ignored by git: Balatro assets). The XMB shows the title.

| Folder | XMB title | Game | FPU traps |
|---|---|---|---|
| `CONTROL` | `1CTRL` | `tests/games/mesh` (shapes on the screen until HOME) | off (fix) |
| `PROBEFIX` | `2PROBFX` | `tests/games/fpu` | off (fix) |
| `BALFIX` | `3BALFIX` | Balatro | off (fix) |
| `PROBEOLD` | `4PROBOL` | `tests/games/fpu` | on (as before) |
| `BALOLD` | `5BALOLD` | Balatro | on (as before) |

The probe appends to `probe_log.txt` and remembers the operation it died on: start it again after each power-off until it shows
its list, and it goes on with the next one.

To boot a package in the PPSSPP libretro core from a `PSP/GAME/` path, put it in the core's memory stick folder
(`<savefile_directory>/PPSSPP/PSP/GAME/`). From any other `PSP/GAME/` folder the core looks for it there, fails and hangs.

Traps when building the Balatro folders:

- `tools/build_native.sh` in `balatro_psp` hides build errors (`|| true`) and then accepts an old `EBOOT.PBP`. Check the
  build name in the log.
- It ships the benchmark `autoplay.lua`: delete it, or the game plays by itself on the console. Delete old logs too.
- Keep `noaudio.flag` in both, and add `trace.flag` (logs every load with the free memory).

## Phase 2: console session (user, about 20 minutes)

1. Back up the Memory Stick: a power-off during a write can damage its file system.
2. Copy the five folders to `PSP/GAME/`. Check that the custom firmware is active.
3. Run them in the order of the table, so that those expected to power off come last. In `BALFIX`, go to the menu and play
   one blind.
4. After each power-off, copy that folder's `native_log.txt`, `psp_log.txt` and `probe_log.txt` **before** running it again: each start
   overwrites them.
5. Bring the logs, and for each folder: ran, or powered off, and what was on the screen.

| Result | Meaning | Next |
|---|---|---|
| `BALFIX` runs, `BALOLD` powers off | H1 confirmed | phase 4 |
| `BALFIX` runs, `BALOLD` too | not reproduced: compare with the build that failed | ask which build it was |
| `BALFIX` powers off, `PROBEFIX` runs, `PROBEOLD` powers off | H1 is real but not the only cause: keep the fix | phase 3 |
| `BALFIX` powers off, `CONTROL` runs | Balatro load: H2 first | phase 3 |
| `CONTROL` powers off | the engine itself: H3, H5, H6 | phase 3, from 3.3 |

## Phase 3: if `BALFIX` still powers off

One change per package, always on top of the fix. Start from the last line of the logs (table in `PPSSPP_2.0.md`).

| # | Task | Decides |
|---|---|---|
| 3.1 | `PSP_HEAP_THRESHOLD_SIZE_KB(3072)` (T4) | H2 |
| 3.2 | `nocpu.flag` | H5 (clock) |
| 3.3 | PSPLINK: run the PRX over USB, read the exception and its address (T5; `psp_refs/pspdev_psplinkusb`) | H3, H6, and anything unexpected |
| 3.4 | Compare with the `pspurp-love` engine at the failing spot | a fix that already works on hardware |

Stop after two more console sessions without progress and rethink, instead of guessing. If 3.1 and 3.2 change nothing, 3.3
is worth more than any new guess.

## Phase 4: close

| # | Task | Done when |
|---|---|---|
| 4.1 | Acceptance of the silent build (spec, section 6) | passed on the PSP-3000 |
| 4.2 | Balatro with `AUDIO=1` (T6) | passed, or a new issue of its own |
| 4.3 | Rule in `AGENTS.md`: a new engine thread turns the FPU traps off first; `Implemented.md` and `Changelog.md` | written |
| 4.4 | First fps figures on hardware, in `NATIVE_PSP_AUDIT.md`, apart from the PPSSPP ones | recorded |
| 4.5 | Merge and push both repositories | after the user approves |
