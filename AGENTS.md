# AGENTS.md: LOVE-WrapLua

Orientation for anyone, human or AI agent, changing this repository.

---

## What this project is

**LOVE-WrapLua** is a Lua compatibility layer that lets LÖVE 11.5 games run
unmodified on retro console targets:

| Target | SDK | Platform files |
|---|---|---|
| PSP (native) | **C engine on sceGu + Lua 5.1** (`native/`) | `LOVE-WrapLua/PSPNative/` |
| PSP | **OneLua** (PSP sub-mode) | `LOVE-WrapLua/OneLua/` + `OneLua/psp/` |
| PS3 | **PS3 Lua Player** (tiny3D) | `LOVE-WrapLua/PS3/` |
| PS Vita (native) | **OneLua** | `LOVE-WrapLua/OneLua/` + `OneLua/graphics/` |
| PS Vita (alternative) | **lpp-vita** | `LOVE-WrapLua/lpp-vita/` |
| Nintendo 3DS | **lpp-3ds** | `LOVE-WrapLua/3DS/` |

A game author drops their LÖVE project into `game/` and boots the wrapper; the
wrapper re-implements the LÖVE 11.5 API on each platform's native Lua SDK.

**The goal** is to write PSP games with LÖVE, and a game the size of Balatro has to run smoothly on the
console. Performance is part of the objective, not a side effect: the native PSP backend exists because
OneLua's interpreter and per-call overhead cap Balatro near 1 fps against 16 fps on the native engine (see
`docs/NATIVE_PSP_AUDIT.md`). The split: the native PSP backend may be written in C (rendering, input, audio, files,
zlib, and any `love.*` object that is cheaper there, such as Mesh), while **games are Lua** and every development
step (build, package, test, profile) is a Lua script run with `lua`, not bash or Python. Cross-backend modules
stay Lua.

**Platform priority: PSP > PS3 > Vita > 3DS.** When work could go to more than
one target, or a fix cannot be finished everywhere at once, the earlier
platform wins. The 3DS is the newest backend and last on purpose. Both Vita
backends (OneLua and lpp-vita) share the Vita slot.

The wrapper never runs on a desktop PC (the tests do, against mocks). The Lua
backends have no build step and no package manager: everything is plain `.lua`.
The native PSP backend is the one exception: its C engine needs the pspdev toolchain
(`lua tools/lovepsp.lua build`, docker image `pspdev/pspdev`), and nothing else does.

---

## Repository layout

Every `love.*` module is an **entry point that loads one file per area of the
API**. Opening `OneLua/graphics.lua` shows the load order; the code lives in
`OneLua/graphics/`. Backend modules share state through `lv1lua.gfx`
(transform stack, font cache, platform constants), never through file locals,
since each file is a separate `dofile` chunk.

```
script.lua            Boot: ordered core/* steps, then the main loop.
index.lua / app.lua   Entry points (lpp-vita and 3DS / PS3).
game/                 The game (main.lua, conf.lua, assets); libraries/anim8.lua (upstream), desAnim8.lua.
docs/adr/             Architecture decision records.
native/               C engine for the native PSP backend (src/, Makefile, Lua 5.1.5 tarball + PSP patch).
                      src/balatro/: game-specific fast paths (native.balatro), built only with --game=balatro.
                      src/filejob.c: background file write for love.thread code, and the channel table copy.
                      src/sprite.c: love.graphics.draw for images, canvases and quads, and SpriteBatch storage.
                      src/shapes.c: rectangle, circle, ellipse, arc, polygon, line, points; segments and line joins as in LÖVE.
                      src/gstate.c: scissor, blend mode and stencil, kept from frame to frame.
                      src/shader.c: runs the operations of core/glsl.lua over the palette of what is drawn.
                      src/random.c: LÖVE's random numbers. src/slice.c: time slices for threads that compute for long.
                      src/profile.c: where the time of a game goes (report: PSPNative/profile.lua).
                      src/luaalloc.c: Lua's allocator, free lists for blocks up to 256 bytes.
                      src/numstr.c: numbers to text, called by the patched Lua (tostring, .., "%.Nf").
                      src/idlegc.c: garbage collection while a frame waits for the vertical sync.
                      src/text.c: print, printf, Text objects and coloured text, glyphs placed once and drawn many times.
                      src/audio.c: the mixer thread, over mp3.c (decoder), mix.c (loops, filter), place.c (how loud in each ear); src/sound.c: love.sound.
                      src/pixels.c: the pixels of an ImageData. src/dxt.c: the blocks of compressed images. src/quant.c: 256 colours for a mipmap. src/noise.c: love.math.noise. src/mathobj.c: hot methods of Transform. src/luafield.h: table fields without the API.
                      src/particles.c: the particles of a ParticleSystem (settings stay in core/particles.lua).
                      src/osk.c: the on-screen keyboard of the console.
                      src/zip.c: love.data.compress and decompress, all four formats.
                      src/physics/: the LÖVE core that LÖVE 11.5's physics module needs (love.h, love.cpp). The module and Box2D are
                      third_party/love-physics-11.5 (tarball + patch): change them through the patch only.
tools/lovepsp.lua     Dev steps in Lua: build the EBOOT, play a game in PPSSPP (`run`, with `--profile`), package it, print a directory manifest, diff two screenshots. pbp.lua: title and pictures of an EBOOT.
tests/                See "Running the tests".
LOVE-WrapLua/
  core/               Backend-agnostic, no native calls:
                      loader (lv1lua.load/loadOnce), fileio (file seam; lpp-3ds has no io.open),
                      util (rounding, 0-1 to 0-255, UTF-8, warnings, draw-object registry),
                      transform (software stack), transformapi (love.graphics transform + scissor),
                      textwrap, font (face cache over gfx.fontHooks), text (printf), image,
                      savestate (what push("all") saves), state (colour/line/blend/filter/stencil), primitives (over 4 prim hooks),
                      polyfill (even-odd fill), texinset, arrayimage (layers, drawLayer), bmfont (.fnt files), compressed (DDS files), glsl (pixel shaders to colour operations), objects (Canvas/Shader/SpriteBatch/Text),
                      particles, mesh (data only; the native PSP backend draws it), audio (over lv1lua.audio.hooks), sourceplace, capabilities,
                      input (key edges/repeat/joystick), timestep (fixed step, stats, clock),
                      kept (settings nothing on a console uses, for their getters), archive (zip files for love.filesystem.mount),
                      runtime (platform detect, screen size, love namespace), config (conf.lua,
                      lv1luaconf, buttons), modules (loads backend + shared), require (into game/),
                      callbacks (key-to-gamepad bridge).
  math.lua -> math/{random,noise,transform,geometry,bezier,color}.lua   shared, pure Lua
  filesystem.lua, sound.lua (SoundData, WAV), data.lua (+vendor/), window.lua (always fullscreen), joystick.lua,
  system.lua (guarded SDK probes), love-functions/thread.lua (coroutine threads + channels)
  vendor/             sha2.lua, LibDeflate.lua (see vendor/README.md)
  OneLua/             native.lua (probes the SDK: lv1lua.native), graphics.lua + graphics/ (Vita), graphics_psp.lua + psp/ (PSP),
                      imagedraw.lua (draw for both), audio (2 channels), keyboard (+OSK),
                      timer, whileloop (draw/update/controls + touch), event, touch/mouse (Vita)
  PSPNative/          native PSP backend, Lua side: love_psp.lua (the `love.*` layer over the C module
                      `native`), boot.lua, run.lua (conf.lua, main.lua, love.run, errors, restart), images.lua (newImage, mipmaps, compressed images), fonts.lua (BMFont files, love.font), shaders.lua (love.graphics.newShader), window.lua (love.window, a window larger or smaller than the screen), keys.lua (the pad as a keyboard), pointer.lua (the stick as a mouse, and its cursor), classes.lua (io, debug.getregistry), profile.lua (profile.txt), psp_ffi.lua (ffi shim for LuaJIT-style games)
  lpp-vita/, PS3/     graphics.lua + graphics/{state,image,draw,font,text,primitives,info},
                      audio, keyboard, timer, whileloop, event
  3DS/                same, plus graphics/scissor.lua, text (deferred CPU print), fileio.lua
```

---

## Boot sequence

1. The console loads `index.lua` (lpp-vita and lpp-3ds; it tells them apart by
   the `TOP_SCREEN` constant only lpp-3ds defines) or `app.lua` (PS3), which
   set `lv1lua.dataloc` and `lv1lua.mode` and dofile `script.lua`. OneLua boots
   `script.lua` directly and the mode defaults to `"OneLua"`.
2. `script.lua` dofiles `core/loader.lua`, then in order: `core/util`,
   `core/transform`, `core/textwrap`, `core/runtime`, `love-functions/thread`,
   `core/input`, `core/config`, `core/timestep`, `core/modules` (backend, then
   shared modules), `core/require`. It seeds the RNG, loads `game/main.lua`,
   calls `love.load()`, wires `core/callbacks`, and enters
   `while lv1lua.running do … end`.
3. Each iteration calls `lv1lua.draw()`, `lv1lua.update()` and
   `lv1lua.updatecontrols()`, defined in the platform's `whileloop.lua`.

---

## Key global state

| Variable | Type | Meaning |
|---|---|---|
| `lv1lua` | table | Runtime state. Never nil. |
| `lv1lua.mode` | string | `"OneLua"` / `"lpp-vita"` / `"PS3"` / `"3DS"` |
| `lv1lua.isPSP` | bool | `os.cfw`: true when OneLua runs on a PSP |
| `lv1lua.dataloc` | string | Prefix prepended to every asset path |
| `lv1lua.saveloc` | string | The save directory (follows the identity on Vita and 3DS) |
| `lv1lua.screenWidth/Height` | number | PSP 480×272, Vita 960×544, PS3 720×480, 3DS 400×240 |
| `lv1lua.current` | table | Active graphics state: font, color, bgcolor, canvas, blendMode |
| `lv1lua.current.colorRGBA` | `{r,g,b,a}` | Colour in LÖVE's 0-1 range |
| `lv1lua.current.color` | native | The SDK colour built from it |
| `lv1lua.gfx` | table | Backend graphics state and hooks (see below) |
| `lv1lua.native` | table | OneLua only: booleans for the `image.*` / `screen.clip` calls the build ships (`copyscale`, `resize`, `blittint`, `blitadd`, ..., `scaling`); refresh with `lv1lua.core.probeNative()`. Lives outside `lv1lua.gfx`, which each `state.lua` replaces |
| `lv1lua.joystickState` | table | `{axes={…}, buttons={}, hats={"c"}}`, filled every frame |
| `lv1lua.keyset` | `{string×6}` | Face/shoulder button names: circle, cross, triangle, square, L, R |
| `lv1luaconf` | table | Wrapper config: `keyconf`, `imgscale`, `resscale`, `updaterate`, `maxframeskip`, `frameskip`, `rotatesnap` |
| `lv1lua.dt` | number | The fixed slice the current `love.update` was called with |
| `lv1lua.frameDelta` | number | The real frame time (render rate, key repeat) |
| `love` | table | The whole LÖVE API namespace |

---

## Backend hooks

Shared modules do the LÖVE-level work and call a backend only through hook
tables it installs **before** the shared module loads:

| Hook table | Installed by | Used by |
|---|---|---|
| `gfx.nativeColor / clearScreen / filterValue` | `graphics/state.lua` | `core/state.lua` |
| `gfx.prims` (fillRect, rectOutline, line, fillCircle, mapPoint, mapScale) | `graphics/primitives.lua` | `core/primitives.lua` |
| `gfx.fontHooks` (load, loadMeasure, measure, applySize, sizeAdjust) | `graphics/font.lua` | `core/font.lua` |
| `gfx.imageHooks` (setFilter, release) | `graphics/image.lua` | `core/image.lua` |
| `gfx.blendHooks.apply` | `graphics/state.lua` (PSP, PS3) | `core/state.lua` |
| `gfx.applyScissor` | `3DS/graphics/scissor.lua` | `core/transformapi.lua` |
| `gfx.blitImage / prepareCopy / snap` | OneLua `state.lua` (Vita, PSP) | `OneLua/imagedraw.lua` |
| `lv1lua.audio.hooks` | each `audio.lua` | `core/audio.lua` |
| `lv1lua.fileio` | `3DS/fileio.lua` (others default to `io`) | filesystem, audio, require |

---

## Colour

LÖVE 11 uses **0-1 floats**; every SDK here wants 0-255 integers. Convert with
`lv1lua.util.to255` only at the native call. `lv1lua.current.colorRGBA` keeps
the 0-1 values `getColor` returns; `lv1lua.current.color` holds the SDK colour.

**Game code using 0-255 colours is wrong**: a game-side bug, not a wrapper bug.

---

## Drawable protocol

`love.graphics.draw` dispatches on the drawable:

1. `lv1lua.util.isDrawObject(drawable)` (SpriteBatch, Text, ParticleSystem,
   Mesh, Canvas) calls `drawable:_draw(x, y, r, sx, sy, ox, oy)`. Objects that
   replay draws wrap them in `lv1lua.core.withDrawTransform`, so the whole
   object is placed, turned and scaled by the call.
2. Otherwise `lv1lua.core.texture(drawable)` unwraps an Image (`core/image.lua`)
   to its native handle in `_tex`; anything else is taken as a raw handle a
   library passed in.

`newImage` must return `lv1lua.core.wrapImage(handle, w, h)`, never the bare
handle: lpp-vita and lpp-3ds return textures as integers, and a method call on
one raises. A new drawable type implements `_draw` and registers itself with
`lv1lua.util.registerDrawObject`.

---

## Transform stack

`core/transform.lua` holds a stack of levels, each an offset, a scale and an
angle. `translate`, `scale` and `rotate` change the **top** level and compose
in that level's local space: `translate` adds `scale × delta` to the offset,
`scale` multiplies, `rotate` adds. `translate(10,0)` then `translate(5,0)` must
equal `translate(15,0)`. Levels flatten **outermost first**: a level's offset
is scaled by every level outside it, so `scale(2) push() translate(-10)` maps x
to `2(x - 10)`.

Each level also holds shear terms (`_shearB`, `_shearC`), so the flattened form maps a point to
`x*sx + y*b + ox, y*sy + x*c + oy` (`stack:mapPoint`, `stack:mapShear`). Shapes, lines and points shear
exactly; images and text only move to the sheared position of their origin. Rotation turns what is drawn
but does not rotate later positions.

Every backend folds the same stack into images, shapes and text: a point maps
as `p×S + O` (`stack:mapPoint`), a size as `w×S` (`stack:mapScale`). Shapes
built from other shapes (circle outline, ellipse, arc) emit **LÖVE-space**
vertices and let `polygon` map them once; never pre-map a radius.

> **lpp-vita native arg-order gotcha.** `Graphics.drawLine`, `Graphics.fillRect`
> and `Graphics.fillEmptyRect` take **`(x1, x2, y1, y2, color)`**: both X
> coordinates first, then both Y, not `(x1, y1, x2, y2)`. Verified against
> `lpp-vita/source/luaGraphics.cpp`; the mock encodes it so a mistake fails in
> tests. lpp-3ds uses the same order.

---

## Platform APIs

Native SDK APIs and gotchas per backend (OneLua, lpp-vita, lpp-3ds, PS3) are in `docs/sdk-apis.md`. Read it before touching a backend or its mock. Key lpp-3ds traps: `TOP_SCREEN` is `0`, `Color.new` returns an integer, integer-only args raise on fractions, and shared code must open files through `lv1lua.fileio`.

---

## Running the tests

Tests run on desktop Lua 5.1, 5.3, 5.4 and LuaJIT; no console SDK is needed.

```bash
lua tests/run_all.lua          # everything, from the project root
lua tests/math_test.lua        # one suite
```

GitHub Actions (`.github/workflows/ci.yml`) runs the suite on lua 5.1 / 5.3 /
5.4 / luajit. Run it locally on at least lua5.1, lua5.4 and luajit before every
commit.

`tests/native_psp_test.lua` runs the native PSP backend's contract cases (`tests/native_psp/cases.lua`) against
`mock_native.lua`. `lua tests/native_psp/device.lua [EBOOT.PBP]` runs the same cases on the real engine in PPSSPP
(RetroArch core under xvfb, needs ffmpeg): a test package boots `tests/native_psp/device_boot.lua`, which records the
calls `tests/native_psp/recorded.lua` lists and skips cases that need a mock-only control (pad injection, the audio
clock). Run it after changing `love_psp.lua`, `psp_ffi.lua` or the engine; write cases that hold on
both (no mock-only values such as its font metric or exact doubles: the default EBOOT runs single precision numbers).

`tests/native_psp/particle_cases.lua` and `object_cases.lua` hold cases that also pass on desktop LÖVE 11.5; `particles_test.lua` and
`object_methods_test.lua` run them on every Lua backend, `cases.lua` on the native one. `physics_cases.lua` does it for `love.physics` and runs in
`device.lua` only, since the mock has no Box2D. `state_cases.lua`, `file_cases.lua`, `math_cases.lua` and `picture_cases.lua` (pixels, engine only) also hold
on the desktop, as do `kept_cases.lua`, `sound_cases.lua` and `loading_cases.lua`, which `kept_test.lua`, `sound_test.lua` and `loading_test.lua` run on every Lua backend, `image_cases.lua`, which `object_methods_test.lua` runs there, and `font_cases.lua`, `texture_cases.lua` and `coroutine_cases.lua`, `canvas_cases.lua` (engine only) and `shader_cases.lua` (the mock runs the operations, the engine draws).
`native.audio_tap` keeps what the mixer plays; on the desktop, `ALSOFT_CONF` naming a file with `drivers = wave` records LÖVE. Check a new case with desktop LÖVE first.

`lua tests/native_psp/lifecycle.lua` runs `tests/games/lifecycle` on the engine: one Lua state after another (`love.event.quit("restart")`, errors), and what
the next one finds. `native_lifecycle_test.lua` does it on the mock. C code that keeps something of the game in a static variable sets it back in its
`*_register` function, which runs at the start of every life.

`lua tests/native_psp/bench.lua [EBOOT.PBP] [game_dir]` runs `tests/games/bench` in PPSSPP and prints what each kind of drawing
costs in plain LÖVE code (sprites, tile maps, particles, text, shapes), in 13 seconds: the cases are split over `BENCH_JOBS` emulators. Judge engine work with it. `tests/games/sprites` draws one
scene with every way of placing a sprite and saves `sprites.png`; `tests/games/shapes` does it for shapes, wrapped text and particles, `tests/games/text` for text, `tests/games/imagefont` and `tests/games/imagedata` for those: compare the pictures of two engines with `lovepsp.lua pngdiff`,
with PPSSPP's software renderer on.

The patch to Lua (`native/third_party/lua-5.1.5-psp.patch`) keeps some instructions half decoded: `luaP_specialize` (`lopcodes.c`) rewrites a finished
function, and only `lvm.c` knows these instructions; code that reads bytecode goes through `luaP_plain`. `tests/lua_vm_test.lua` checks the patch on the
desktop. The patch also gives this Lua what LuaJIT adds to 5.1 (`goto` in `lparser.c`, a `CLOSE` with a jump for one that leaves kept locals, `load`, `xpcall`, ...):
`tests/native_psp/language_cases.lua` has the cases, which also hold on `luajit tests/native_c/language.lua`. To change it, edit the unpacked
sources and write the patch again with `diff -ru` against the tarball.

PPSSPP 2.0 (2026-12-09) can install the official PSP firmware, but its kernel stays simulated and CPU caches are not
emulated, so a pass there is not a hardware pass. `balatro_psp` plays on a real PSP-3000 since 2026-12-23, two to three times
slower in play than in PPSSPP. **Next step of the project: the open items of `docs/HARDWARE_PLAN.md`, phase 2** (console
frame rate). Read it and `docs/PPSSPP_2.0.md` before emulator or hardware work.

Engine rules the console taught, none of which PPSSPP enforces: a new engine thread calls `fpu_traps_off()` first
(`native/src/fpu.h`); nothing draws to the screen before `wait_flip()`; textures in RAM are swizzled (`SWZ_ROW`, `SWZ_X`), canvases
are not; do not write to the Memory Stick periodically during play, it stalls the game
(`PSP_LOG` keeps its lines in memory on a console until the game ends or fails; PPSSPP gets them at once).

fps figures up to 2026-12-07 come from an older core: do not compare them with 2.0. Never commit or package the
firmware files.

### Performance tools

`lua tools/lovepsp.lua run <game> --profile` measures a real game in PPSSPP: milliseconds a frame by function and line of the game, the collector and the
waits. `luaV_sample` (`lvm.c`, in the patch) makes the next instruction of any coroutine call the sampler, and costs nothing otherwise.
An engine function that waits wraps the wait in `WAITING` (`native/src/profile.h`). `tests/lua_vm_test.lua` checks the counting on the desktop.

`tests/bench/` counts VM instructions and bytes on the mocks (Lua 5.1 count hook; a console runs about 3M
instructions per second): `vm_cost.lua` (per call), `vm_profile.lua <mode> <op>` (per source line),
`alloc_cost.lua`, `batch_cost.lua` (SpriteBatch, ParticleSystem, Text) and `frame_cost.lua --check` (a synthetic
frame, fails CI above +10% against `frame_baseline.lua`; update the baseline deliberately, with the reason in
the commit). `docs/PERFORMANCE_REPORT.md` has the results and `PERFORMANCE_PLAN.md` the open work. Byte-budget
assertions run on PUC Lua only: LuaJIT counts trace memory in `collectgarbage("count")`.

### Test architecture

- `tests/runner.lua`: a fresh runner per `dofile`. `describe`, `it`,
  `eq / near / ok / nok / istype / inrange`, `summary()` returns the failure count.
- `tests/mock_common.lua`: backend-agnostic mock: `lv1lua`, `lv1luaconf`, a
  fresh `love`, the VFS `files`, input stubs, and the native-call recorder
  `__rec` (`reset`, `log`, `last`, `all`, `count`). Re-dofiling it resets all
  state, so one process can exercise every backend.
- `tests/mock_onelua.lua`, `mock_lppvita.lua`, `mock_ps3.lua`, `mock_3ds.lua`:
  per-backend native APIs, **grounded in the SDK sources**: native argument
  orders, `luaL_checkinteger` arguments (`__checkInteger`), which calls exist
  at all, and what they do to state (lpp-vita `Sound.play` resets the volume).
  A mock that is kinder than the SDK hides device crashes; extend it from the
  SDK source, not from what the wrapper happens to call.
- `tests/setup.lua`: loads `mock_common` then the backend mock for `__MODE`
  (`"OneLua"`, `"PSP"`, `"lpp-vita"`, `"PS3"`, `"3DS"`; default `"OneLua"`).
- `tests/mock_platform.lua`: shim, `setup.lua` pinned to OneLua.
- Suites are named `<area>_test.lua`. Each one dofiles the runner, then a mock,
  then the module under test, then its cases, and returns `T.summary()`.
  Register a new suite in `tests/run_all.lua`.
- Multi-backend suites loop over the modes (`primitives_test`,
  `transform_api_test`, `objects_test`, `audio_test`, `image_test`,
  `scissor_test`, `event_test`, `system_test`, `font_test`, `text_test`, …).
- `tests/globals_test.lua` fails on any global outside the six the wrapper owns.

---

## Known limitations

| Feature | Status |
|---|---|
| Window | On the native PSP backend a game gets the window size it asks for, drawn to fit the screen (`native.window`; the matrix stack stays in the game's units, `eng_matrix()` gives pixels). Elsewhere it is the screen |
| Canvas | Real on the native PSP backend, up to 960 KB each (about 640x360; in a window larger than the screen a canvas has fewer pixels than units), as many as RAM holds. Elsewhere a stub: `renderTo(fn)` draws to the screen, drawing the Canvas does nothing (`canvas=false`) |
| love.physics | Native PSP backend only, as LÖVE 11.5 has it; `nil` elsewhere |
| Shader / Mesh | The native PSP backend runs pixel shaders that change colours and ignores the others (`core/glsl.lua`); a stub elsewhere. Mesh keeps its data everywhere and is drawn only on the native PSP backend, through `native.draw_mesh` (position, texture coordinates, colour; single-tile textures) |
| Rotation in the stack | Turns what is drawn, not later positions |
| Shear | Exact for shapes, lines and points; images and text only move |
| OneLua draws | Scaled / mirrored copy per sheet; a rotated quad turns the whole copy; quads tint alpha only |
| Scissor | GPU on the PSP and 3DS; software reject of whole images on the Vita backends and PS3 (a draw that straddles the edge is not cut, primitives are not rejected) |
| PS3 | Draws through tiny3D; unverifiable in RPCS3; no timer (frame clock), one stream voice |
| 3DS text | Printed after the GPU pass, always on top; lines starting off screen are skipped |
| love.audio | Positions and pitch timed in software; `seek` moves the reported position only. Places, filters and queueable Sources only on the native PSP backend; effects nowhere |
| Blend modes | All of LÖVE 11 on the native PSP backend; real on OneLua's PSP (`add` / `subtract`, whole images) and PS3 (all eight); tracked on both Vita backends and the 3DS |
| love.thread | Coroutines resumed once per frame; `demand`, `supply` and `wait` on the main thread run the threads meanwhile. Only the native PSP backend stops a thread that computes for long |

Per-function detail lives in `Implemented.md`.

---

## Coding conventions

- **No comments by default.** Comment only a non-obvious WHY (a hidden
  constraint, an SDK quirk, a workaround). State the current reason: no history
  narration ("used to", "the old copies") and no references to task or review
  IDs, which outlive the documents they point into.
- **No global leaks.** Every temporary is `local`. The wrapper owns exactly six
  names in `_G`: `love`, `lv1lua`, `lv1luaconf`, `require` (redirected into
  `game/`), `__mathRound` (legacy alias) and `loadstring` (PS3 runs Lua 5.2+).
  `tests/globals_test.lua` fails on a seventh; if one is genuinely needed, add
  it there with the reason.
- **Colour 0-1 everywhere** in the public API; convert only at the native call.
- **Shared first.** Logic that needs no native call belongs in `core/` (or a
  shared module) behind a hook table, not copied into each backend.
- **Shared modules** (`core/`, `math/`, `data.lua`, `window.lua`,
  `joystick.lua`, `filesystem.lua`, `system.lua`, `thread.lua`) never touch a
  platform global except through a guarded probe or `lv1lua.fileio`.
- **Platform modules** may use their SDK's globals freely and never import from
  another platform's directory. The OneLua Vita and PSP builds share
  `OneLua/` because they share the SDK.
- **Button maps instead of if-elseif chains** (see the whileloops).
- **LuaLS types.** `.luarc.json` sets `runtime.version` to `Lua 5.5` and uses `${3rd}/love2d/library` as the reference: a wrapped function must keep the signature and return values of the LÖVE 11 function it replaces. Types for API that exists only in this wrapper (`lv1lua` and other extras) go in `types/` as `---@meta` files with `---@class`, `---@param`, `---@return`, updated with every public change; create `.luarc.json` and `types/` if missing. Check with `lua-language-server --check . --configpath .luarc.json --checklevel Warning` (the binary ships inside the `sumneko.lua` VS Code extension, under `server/bin/`).

---

## Rules for AI agents

Read before committing anything.

- **Commit authorship is fixed.** Every commit and push is authored solely by
  `Legendary Redfox <legendaryredfox.dev@gmail.com>`:
  `git commit --author="Legendary Redfox <legendaryredfox.dev@gmail.com>"`.
- **No AI trailer.** Never add `Co-Authored-By: Claude`, "Generated with", or
  any AI attribution line to commit messages, PR bodies, or code.
- **No em-dashes.** Do not use the em-dash character in prose, docs, code
  comments, or commit messages. Use a comma, parentheses, a colon, or reword.
- **Never commit on `master` directly.** Branch first (`fix/...`, `feat/...`).
- **Test-first for behaviour changes.** Add a test that fails before the fix and
  passes after. Run the full suite before every commit; it must be green on
  lua 5.1 and 5.4 at minimum (and LuaJIT).
- **LuaJIT / Lua 5.1 compatible.** No 5.3+ integer operators (`//`, `&`, `|`,
  `<<`, `>>`), no `<const>` / `<close>`, no `math.type`. Use
  `table.unpack or unpack` and `math.atan2 or math.atan`.
- **Ground native calls in the SDK source.** Before relying on a native call's
  argument order, integer-ness or side effects, read it in the SDK's C binding
  and make the mock match.
- **Keep backends independent** (see Coding conventions).
- **Update `Implemented.md`** whenever API coverage or a documented limitation
  changes, and add a `Changelog.md` entry.
- One logical change per commit, Conventional Commits subject
  (`fix(scope): …`, `feat(scope): …`, `test: …`).

---

## Common tasks

### Adding a love.graphics function
1. If it needs no native call, put it in `core/` and have every backend load
   it; if it does, add a hook to the right hook table and implement the hook
   in each backend: `OneLua/graphics/`, `OneLua/psp/`, `lpp-vita/graphics/`,
   `PS3/graphics/`, `3DS/graphics/`.
2. A stub returns the right type, so call sites do not crash.
3. Cover it in a multi-backend suite and update `Implemented.md`.

### Adding a submodule to a backend
1. Create `LOVE-WrapLua/<backend>/graphics/<area>.lua`.
2. Add an `lv1lua.load` line to that backend's `graphics.lua` in dependency
   order (`state` first, hooks before the shared module that reads them, `font`
   before `text`).
3. Share state through `lv1lua.gfx`, never file locals.

### Adding a shared module
1. Create `LOVE-WrapLua/<module>.lua` (an entry point if it needs more than one
   file, the parts in `LOVE-WrapLua/<module>/`).
2. Initialise its namespace in `core/runtime.lua` (`love.<module> = {}`).
3. Add an `lv1lua.load` line in `core/modules.lua`.
4. Add `tests/<module>_test.lua` and register it in `tests/run_all.lua`.

### Changing the key layout
Edit `lv1lua.keyset` in `core/config.lua`. The six entries map to circle,
cross, triangle, square, L, R; `lv1lua.keyset[1]` is always the confirm button.
An unknown `keyconf` falls back to `"XB"` with a warning.

### Adding a platform (do this last)
A new backend comes after every improvement to the existing ones. The 3DS was
the last planned target; none is planned after it. Switch / Horizon is out of
scope: do not start one, and do not list it as a target. Ground the new
backend's mock in the SDK's own source **before** writing the backend.

1. Create `LOVE-WrapLua/<platform>/` with `graphics.lua` and its `graphics/`
   submodules (state, image, draw, font, text, primitives, info), plus
   `audio.lua`, `keyboard.lua`, `timer.lua`, `whileloop.lua`, `event.lua`.
2. Extend the mode detection and screen size in `core/runtime.lua`, and add a
   record to `core/capabilities.lua`.
3. Add `tests/mock_<platform>.lua`, register it in `tests/setup.lua`, and add
   the backend to the multi-backend suites.

---

## Files not to touch

| File | Reason |
|---|---|
| `game/libraries/anim8.lua` | Unmodified upstream library |
| `LOVE-WrapLua/Vera.ttf` | Default font binary |
| `LOVE-WrapLua/vendor/*.lua` | Vendored upstream code; see `vendor/README.md` for the one local patch |
