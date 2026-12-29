# Native PSP backend: audit of what exists (2026-11-17)

Goal (user, 2026-11-17): write games for the PSP with LÖVE, and a game like Balatro must run smoothly, so
performance is part of the objective. The engine may be C; the `love.*` layer, the game and every development
step stay in Lua.

Scope: the native PSP engine that lives in `~/development/games/balatro_psp` (not a git repository), judged as a
candidate first-class PSP backend for LOVE-WrapLua. Nothing here was changed in either repository.

## 1. What exists

| Part | Where | Size | Notes |
|---|---|---|---|
| C engine | `native/src/engine.c`, `main.c`, `lbit.c` | 798 + 73 + 41 lines | sceGu rendering, textures, canvases, TTF, pad, fs, zlib, base64, memory probes |
| Lua 5.1.5 | `native/third_party/lua-5.1.5` | upstream | built into the EBOOT; `-DPSP_LUA_FLOAT` makes numbers single precision (default) |
| LÖVE backend | `backend/love_psp.lua`, `boot.lua`, `psp_ffi.lua` | 938 + 138 + 292 lines | one self-contained `love.*` implementation over the C module `native` |
| Tests | `tests/backend/` | 68 cases | run on desktop Lua 5.1 with `native` mocked |
| Build | `tools/build_native.sh` | docker `pspdev/pspdev` | `make` with `BUILD_PRX=1`, `PSP_LARGE_MEMORY=1`; the image is present locally |
| Docs | `docs/HANDOFF.md`, `BACKEND_PSP_NATIVO.md`, `PLAN_PERFORMANCE.md` | | Portuguese; HANDOFF is the entry point |

`native` exports 46 functions: `image_load tex_filter draw fill_poly fill_rect line set_color get_color push pop
prep_draw origin reset_stack translate scale rotate begin_frame clear end_frame scissor blend font_load font_width
font_has font_draw canvas_new canvas_set canvas_pixel palette pad time sleep mem tex_mem suppress cpu exit listdir
stat mkdir remove deflate inflate b64encode b64decode`, plus `draw_mesh` and `tex_pixel` added since.

## 2. Measured today

Balatro `SELECTING_HAND`, PPSSPP through RetroArch, same seed and scene as the wrapper numbers:

| Path | update | draw | fps |
|---|---|---|---|
| native engine (`tools/bench.sh 16000`, 2026-11-17) | 31.4 ms | 29.7 ms | 16.4 |
| LOVE-WrapLua on OneLua (PSP) | 105 ms | 372 ms | 1.1 |

About 15x. The native update is 3.4x cheaper for the same game Lua, which is the Lua VM running with a trimmed
set of Lua-to-C crossings and float numbers, plus the game's own optimisations in `psp/opt.lua`. Gate 1 of the
native plan is 20 fps; it is at 16.4.

Tests: `tests/backend/run.sh` gives 68 passed, 0 failed.

## 3. Gaps against LOVE-WrapLua

`love_psp.lua` is a parallel implementation of `love.*`, written without `core/`, `math/` or `data.lua`. It
documents itself as `tier 2`.

| Area | Native backend | LOVE-WrapLua |
|---|---|---|
| Audio | **done 2026-11-17, MP3 only since 2026-11-21**: C mixer thread, 24 voices, `.mp3` on the Media Engine, static or streamed, pitch, volume, loop, seek, clone; since 2026-12-28 also SoundData, queueable Sources, places in space and filters, compared with desktop LÖVE | OneLua 2 channels, lpp-vita, 3DS, PS3 stream |
| Canvas | real render-to-texture with alpha, in a 960 KB pool of VRAM, 512 max | stub on every backend |
| Shader / Mesh | Shaders that change colours since 2026-12-29 (`native/src/shader.c`), others ignored; **Mesh done 2026-11-22** (`native.draw_mesh`), any vertex format since 2026-12-28 (`core/mesh.lua`), single-tile textures | Shader stub; Mesh keeps its data, draws nothing |
| Rotation and scale | on the GPU | OneLua copies the image per scale or turn |
| Text | TTF through stb_truetype, atlas pages; **ImageFont done 2026-11-22** (`native.tex_pixel` finds the glyph columns, Lua draws one quad per glyph) | SDK font calls |
| `love.math` | shared module over the C generator (`PSPNative/shared.lua`) | noise, triangulate, bezier, Transform, RandomGenerator, colour helpers |
| `love.data` | shared module; hash (`native/src/hash.c`), base64 and zlib strings in C (`PSPNative/shared.lua`) | hash, encode, pack, compress |
| SpriteBatch, Transform | **done 2026-11-17** (shared Lua over the C draw; `love.math` Transform from the shared module) | present |
| ParticleSystem, Text | **ParticleSystem done**, every method of LÖVE 11 since 2026-12-28 (`native/src/particles.c`); Text present | the same ParticleSystem in Lua; Text with replay |
| Stencil | on the screen, not on canvases | stub |
| Blend modes | all of LÖVE 11, both alpha modes (2026-12-28) | add and subtract on PSP |
| Threads | cooperative coroutines, 8 ms a frame for one that computes for long | cooperative coroutines |
| Joystick, keyboard, window, system | joystick: shared `joystick.lua` (2026-11-29); the rest basic | full surface, capability table |
| Scissor | GPU | GPU |
| Transform stack | in C (`native.push/pop/translate/scale/rotate`) | software stack in `core/transform.lua` with shear |

## 4. Integration shape

The wrapper already lets a backend plug in through hook tables (`gfx.prims`, `gfx.fontHooks`, `gfx.imageHooks`,
`gfx.blendHooks`, `lv1lua.audio.hooks`, `lv1lua.fileio`). A native backend is a sixth backend of that kind,
with two decisions that change the design:

1. **Who owns the transform stack.** The C engine applies the matrix on the GPU, so the software stack in
   `core/transform.lua` would be bypassed for images and used only for shapes the engine cannot take.
   `core/primitives.lua` maps every vertex through the Lua stack (`mapPoint`), which the native path does not need.
   Either the backend keeps the C stack and installs identity `mapPoint` / `mapScale` / `mapShear` hooks, or the
   Lua stack stays authoritative and the engine receives matrices. The first is cheaper per call; the second
   keeps shear and `inverseTransformPoint` exact.
2. **Lua crossings are the cost.** The engine got to 16 fps by moving work into C (`set_color`, batching,
   `draw_pixellated_rect`) and by trimming Lua per call. Routing every call through the shared `core/` layers
   adds Lua instructions per draw, the thing the OneLua wrapper is slow at. The shared layer would need a
   native fast path for `draw`, `setColor`, `push`, `pop`, `translate`, `rectangle` and `print`, like the 213 and
   168 call mix in `tests/bench/frame_cost.lua`.

### Decision: the matrix stack stays in C (2026-11-17)

Measured with `tests/games/stackbench` on the packaged EBOOT in PPSSPP (virtual clock, mean of 40 frames after
warm-up), one synthetic frame of the `frame_cost.lua` mix (213 push/translate/scale/pop, 124 quad draws,
168 setColor, 54 polygon fills, 45 prints):

| Stack | ms per frame |
|---|---|
| in C (`love.graphics.push` and friends call the engine, which applies the matrix) | 5.80 |
| in Lua (software levels as in `core/transform.lua`, draws placed with the flattened result) | 10.00 |

The Lua stack costs 4.2 ms more, about 13% of a 33 ms budget, and it cannot compose a rotation into the positions
that follow it (the flattened form has no off-diagonal terms), so `rotate(a) translate(10, 0)` lands in the wrong
place. The C matrix is a full 2x3 affine, exact for rotation and, with the additions below, for shear.

C gained `shear`, `get_matrix`, `set_matrix` and `mul_matrix`; Lua wraps them as `love.graphics.shear`,
`transformPoint`, `inverseTransformPoint`, `applyTransform` and `replaceTransform`. The shared `core/transform.lua`
is therefore not used by this backend. `tests/games/matrix` checks the C answers on the console build.

### Profile of the native path, `SELECTING_HAND` (2026-11-17)

Sampling profile (hook every 5000 VM instructions, 1840 samples, the Balatro harness with `PROFILE=1`), built from
this repository's engine and backend. The harness now builds through `lua tools/lovepsp.lua build`, and the
unprofiled baseline from that build is the same 16.4 fps (update 31.4 ms, draw 29.8 ms).

| Share of samples | Where |
|---|---|
| 30% inclusive, 16% self | `Moveable:move` (the harness's reduced version in `psp/opt.lua`) |
| 20% inclusive, 8% self | `UIElement:draw_self` (`ui.lua`) |
| 16% inclusive | `CardArea:draw` and `Card:draw` |
| 4% inclusive | `love_psp.lua` `love.graphics.draw` (the backend itself) |
| about 2% each | `Sprite:draw_self`, `DynaText`, `Node:update`, `love_psp.lua` text path |

- The backend layer is about 5% of the frame. What is left is Balatro's own Lua on the Lua VM, spread over many
  functions; no single C or backend change moves it by more than a few percent.
- Compiler flags are not a lever: `-O3 -fno-strict-aliasing` gives 31.7 + 29.8 ms (16.3 fps) against 31.4 + 29.8
  with `-O2`.
- Levers that remain, by size of the expected gain (estimates from `PLAN_PERFORMANCE.md`, not yet measured here):
  caching static UI in a canvas (`-8` to `-14 ms`, canvases are real in this engine), moving `Moveable:move` and
  the other per-node updates to C behind the same field API (`~-8 ms` for `move` alone), skipping invisible nodes,
  and `Game:update` work done at 1 Hz. Reaching 30 fps needs several of them; the first two are the large ones.
  **Update 2026-11-23:** the `Moveable:move` fast path is in C (`native/src/balatro/moveable.c`): update 32.2 to 25.9 ms, 18.6 to 21.1 fps with the
  UI cache on. Reading fields through the public Lua API is no faster than the VM; only direct table access (`luaH_getstr`) pays, about
  9x on the idle check. `get_major`, `move_with_major` and the per-field `move_*` functions followed the same day:
  update 25.9 to 17.7 ms and 25.6 fps in all, `update:move` 15.7 to 8.1 ms per frame. Objects with a `juice` stay in Lua.
  The UI cache signature walk (`native/src/balatro/uiwalk.c`) took draw from 21.5 to 19.4 ms (27.1 fps), and the round-robin update gate
  (`native/src/balatro/reduce.c`) update from 17.6 to 16.1 ms (28.2 fps). The two `MOVEABLES` loops of `Game:update` in C (`mv_loop`, `mv_update_loop`)
  took update to 14.6 ms (29.4 fps).
  `prep_draw` and `Node:translate_container` in C (`prep_method`, `tc_method`) took draw from 19.4 to 17.1 ms: 31.8 fps in PPSSPP,
  past the 30 fps target of this phase (emulator figure, not hardware).

### Cost of audio in Balatro (2026-11-17)

With the audio mixer on, Balatro's `SELECTING_HAND` runs at 11.9 fps (update 43.7 ms, draw 40.5 ms); with every
source silent (`noaudio.flag` next to the EBOOT) it is the 16.4 fps of before (31.3 + 29.7 ms). Mixing and software
Ogg decoding on the one 333 MHz core cost about 12.7 ms per frame, three times the whole backend layer. A game that
plays music on the PSP cannot afford that. Levers, cheapest first: stream music at a lower rate or in mono, mix at
22.05 kHz, skip interpolation when pitch is 1 and the rate is 44.1 kHz, and decode on the Media Engine (the
`sceMp3` library, with the assets converted to MP3 by the packaging tool using ffmpeg) so the main core only mixes.
The Balatro harness builds with audio off by default so its numbers stay comparable; `AUDIO=1` turns it on.

Measured, no gain: a mixer fast path (tight per-chunk loops, no interpolation at pitch 1 and 44.1 kHz, bit-exact
against the old loop on desktop) gave 12.0 fps (43.0 + 40.0 ms) against 11.9 (43.7 + 40.5), within noise, and was
dropped. The mixing arithmetic is not the cost; software Ogg decoding (Tremor) is the likely one (not yet profiled alone). The levers that remain are the
ones that remove decode work from the main core: MP3 on the Media Engine, or music pre-decoded at a lower rate.
Decision (2026-11-17): MP3 on the Media Engine as the only format, see `docs/adr/002-psp-native-audio-format.md`.
Implemented 2026-11-21 on `sceAudiocodec` (`sceMp3` has 2 handles, Balatro streams 5 or more tracks), plus a tighter mixer
loop: Balatro SELECTING_HAND 16.2 fps with audio against 16.3 silent and 11.8 with Ogg; the gate of the ADR is met. Ogg, WAV
and Tremor were then removed (ADR 002).

### UI layer cache in a canvas (2026-11-17, in progress, not merged anywhere)

Code: section 7 of `~/development/games/balatro_psp/psp/opt.lua` (that repository is a local git repository since
2026-11-22, with no remote). On by default since 2026-12-23 (`OPT_OFF=uicache,shadowoff` switches it off, see "On by default" below); add
`uidiag2` for per-box timing and the reason a box is not cached (`UICACHE box ...` lines in `psp_log.txt`).
Section 6 (`uidiag`) is the measurement that justified it, section 8 (`shadowoff`) forces Balatro's shadows option off.

Measured first (SELECTING_HAND, 400 updates): top-level UIBoxes cost 19.9 ms per frame of draw, of which 5.1 ms are
`UIT.O` objects (DynaText, sprites) and about 14.8 ms are the static elements. Boxes are 99% unchanged between
frames, so the estimate of `-8` to `-14 ms` is plausible.

How it works: a top-level UIBox whose per-element signature (position, size, colour, text, hover and press state,
parallax) is unchanged for two frames is drawn once into a 512x256 atlas canvas, skipping its objects, and from then
on as one quad. Objects, `add_to_drawhash` calls and elements with translucent colour that have no opaque ancestor
are replayed live around the quad. Decisions that came from the engine and the game:

- The cache is built in the box's local space and drawn under the live matrix. Balatro's room has a tiny rotation
  that changes every frame (`translate_container`), so a cache keyed on the matrix never hit.
- Shadows must be off. The engine writes alpha 255 for anything drawn into a canvas (stencil replace, see
  `engine.c`), so a translucent pixel over nothing turns opaque. Translucent elements over an opaque ancestor are
  exact; uncovered ones are drawn live under the quad (siblings do not overlap, so the order holds).
- Signature positions are quantised to 1/4 px; without that, springs that converge forever never become stable.
- The cached region is clipped to the screen plus 24 px, using the inverse of the current matrix. The VRAM pool
  holds one 512x256 canvas, and the engine's own `G.CANVAS` request is a null canvas.

Results (PPSSPP, deterministic): `shadowoff` alone 17.1 fps (update 31.4, draw 27.1). `shadowoff,uicache` 16.4 to
17.0 fps (draw 26.5 to 28.3): about 8 boxes per frame are cached and hit, and the output matches the uncached
screenshot except slightly softer text edges. No net gain yet, because the box that matters is not cached.

Strips (2026-11-22, PPSSPP, same bench): a region taller than 256 rows is cut into strips of at most 256 rows, one
atlas rect, scissor and quad each. A canvas takes `512 * pow2(height) * 4` bytes of the 0xF0000-byte VRAM pool, so
one 512x448 atlas does not fit (it rounds to 512x512). The cache uses a 512x256 atlas plus a 512x128 overflow atlas,
and the 797-node box (123x322, 2 strips) is now cached with no atlas failures. `shadowoff,uicache` runs at 17.7 to
18.0 fps (draw 23.3 to 23.9 ms) against 17.1 for `shadowoff` alone (draw 27.1 ms). Two traps found on the way:
`UIBox:draw` returns early when the box already drew this frame, so the second strip pass must bypass that guard
and must not start a nested cache build of a child box; and the objects inside a child UIBox (a controller button pip)
were neither collected nor drawn into the atlas, so `info` now walks the child's `UIRoot` too. Pips only appear
after the controller flag turns on, so compare screenshots at 70000 frames, not 20000.

Signature walk (2026-11-22): the per-node walk costs about 8.7 us, close to what drawing a node costs, so a hit saved
little. `OPT_ON=walk2` skips the walk on every other frame for a box that has been stable for 8 frames and blits the
cache: `shadowoff,uicache,walk2` 18.6 fps (draw 21.6 ms) against 17.8 for `shadowoff,uicache` (draw 23.9 ms) at 70000
frames. A change shows up one frame late. The remaining changing boxes are real motion (position of the hand and
joker areas) or a wobbling rotation (`VT.r` about -0.1 on the 25-node box), so quantising the signature field gains
nothing. A full-blind autoplay (`AUTOPLAY=hand`) reaches the shop with the same layout cached and uncached.

Open, in order:
1. (done, see above) The 797-node box, cached in strips.
2. (done) The 25-node box changes because it rotates, not because of scale: nothing to quantise.
3. (done) The walk costs as much as a draw; `walk2` skips it on alternate frames.
4. Shop and blind select checked (blind select 2026-11-24: `shadowoff` against `shadowoff,uicache,walk2` at 2600 RA frames,
   same layout and the same dimmed upcoming panels; at 2000 frames the cached run showed the panels undimmed, which was the
   fade animation at another phase, not the cache). Overlays checked 2026-11-29 (see the table below), and a test
   game in `tests/games/` that exercises canvas plus quad blits so the engine side stays covered (done 2026-11-24:
   `tests/games/canvas`, screenshot checked in PPSSPP).
   Overlay screens, 2026-11-29: `balatro_psp` `AUTOPLAY=screen:<name>` (`psp/autoplay_screens.lua`) stops on each screen
   through `G.FUNCS` calls; A is `shadowoff,uicache,walk2`, B is `{cprep=true,on={shadowoff=true}}` on the same EBOOT;
   two shots 600 RA frames apart per side; `lua tools/lovepsp.lua pngdiff A.png B.png` (threshold 16) counts the pixels and
   prints a 32 px cell map, and the pairs were looked at side by side. All five pass: same layout, colours and dimming.

   | Screen | RA frames | Pixels over 16 | What differs |
   |---|---|---|---|
   | Options | 12000, 12600 | 0.7%, 0.4% | rounded-rect edges, text; the uncached side shows notches on some buttons |
   | Run info | 12000, 12600 | 1.5%, 2.3% | same as options |
   | Game over | 20000, 20600 | 3.1%, 1.6% | particles, the Jimbo speech text and the blind chip are animated |
   | Cash-out (round end) | 30000, 30600 | 1.3%, 1.2% | animated background, text |
   | Shop with a Buffoon pack open | 30000, 30600 | 6.1%, 5.9% | animated background, card sway |

   The run info hand list draws no chip or mult numbers in its blue and red bars, on both sides: not the cache, still open.
   Opening the pack first crashed PPSSPP on both sides; that was `math.randomseed` (see section 5), not the cache.
5. If it pays, move the code from `opt.lua` into a reusable place and decide whether the PSP default is shadows off
   (also worth about `-2.7 ms` by itself).

### On by default, and cheaper drawing, 2026-12-23

Measured in PPSSPP, not yet on the console. Builds as they go to the console (`quiet.flag`), a whole blind, before and after:

| Screen | Before | After |
|---|---|---|
| Blind select | 18.5 fps, draw 33.2 ms | 22.8 fps, draw 23.4 ms |
| Choosing cards | 22.9 to 23.4 fps, draw 26.6 to 27.1 ms | 27.8 to 31.7 fps, draw 16.2 to 19.7 ms |
| Hand being scored | 25.3 to 26.2 fps, draw 22.8 to 23.3 ms | 30.0 to 31.3 fps, draw 17.0 to 17.9 ms |

- The game's shadow option starts as "Off", once, and is remembered in the settings file, so the game's menu can turn it on again.
- `Sprite:draw_shader` no longer sends ten values to a shader that does nothing, `DynaText:draw` adds up the pen position instead of a
  translate per letter, and elements that only hold an object skip the general path (`OPT_OFF=sprite,dynatext,uiobject`).
- The atlas is filled in shelves, takes back the space of boxes no longer drawn, and has a third canvas (512x64).
- `boot.lua` counts draw calls only without `quiet.flag`.
- `walk2` stays off: 0.6 ms, for changes that show one frame late.

Checks: `OPT_ON=drawcheck` runs the game's own functions next to the new ones and compares every draw (place, size, colour): no
difference in about 160,000 calls. `OPT_ON=abshot AUTOPLAY=screen:<name>` draws one frozen frame both ways and saves two pictures. What is
left are edges one pixel off, because the room sways by fractions of a pixel. **The pictures need the software renderer**
(`ppsspp_software_rendering`): with the GPU one, `captureScreenshot` returns old memory, and any two pictures come out equal.

That comparison found three faults in the cache, all fixed, which the screenshots of November had not shown: rows repeated or lost where
two strips meet, blinds not yet reached drawn without their veil (`draw_after`), and a dark edge around text with no opaque box behind it.

### Cheaper update, 2026-12-23

PPSSPP 2.0, one full blind with the stats log on, same script before and after. Not confirmed on the console.

| Screen | Update before | Update after | Frame rate |
|---|---|---|---|
| Blind select | 19.5 ms | 11.1 ms | 21.3 to 25.4 fps |
| Choosing cards | 14.0 ms | 9.3 ms | 30.9 to 35.3 fps |
| Hand scoring | 14.0 ms | 9.9 ms | 29.8 to 31.0 fps |

`OPT_ON=mvdiag` in `balatro_psp` times the two moveable loops by class. What it found, and what changed in `native/src/balatro/`:

- The deck: 44 face-down cards laid out in Lua every frame, 1.1 ms, now 0.13 ms (`align_pile`).
- Method lookup: `lua_getfield` hashed the name and walked the class chain for each of about 520 objects, twice a frame. The loops
  now look it up once per class, and run `Card.move` and the update gate of `reduce.c` without a call frame.
- Field lookup: `luaH_getstr` is inlined in `moveable.c`.
- The cursor test asked about 200 drawn nodes in Lua every 0.3 s (an estimated 9 ms in that frame). `point_filter` first drops the nodes that are
  clearly out of reach, and the game's own test decides the rest: 0.94 to 0.16 ms per frame on average.

Each piece has a differential test against the game's Lua in `balatro_psp/tests/mv`, in double and in single precision.

### Sprites and SpriteBatch in C, 2026-12-24

Plain LÖVE code, measured with `lua tests/native_psp/bench.lua` in PPSSPP (its times repeat between runs). Not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| 300 sprites, whole image | 6.02 ms | 1.55 ms |
| 300 sprites, quad | 6.61 ms | 1.78 ms |
| 300 sprites, quad turned and scaled | 6.96 ms | 2.17 ms |
| 300 sprites, own colour | 7.26 ms | 2.43 ms |
| 300 sprites, push and pop each | 7.94 ms | 3.11 ms |
| 558 tiles, one draw each | 12.43 ms | 3.25 ms |
| 558 tiles, `SpriteBatch` kept | 13.56 ms | 0.84 ms |
| 558 tiles, `SpriteBatch` refilled every frame | 21.56 ms | 3.39 ms |
| 300 particles, plain | 5.95 ms | 1.48 ms |
| 300 particles, sizes, colours and spin | 14.44 ms | 9.48 ms |

Most of a draw was the Lua wrapper: table reads and argument passing. `native/src/sprite.c` reads the fields of the objects itself.
Balatro, choosing cards: draw 17.1 to 16.1 ms, 38.8 to 40.3 fps.

### Shapes, wrapped text and particles in C, 2026-12-24

Same bench and the same limits: PPSSPP only, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| 300 particles, plain, draw | 1.48 ms | 0.51 ms |
| 300 particles, sizes, colours and spin, draw | 9.48 ms | 0.69 ms |
| 300 particles, update | 1.98 ms | 0.12 ms |
| `printf`, one wrapped paragraph of 270 characters | 5.99 ms | 0.44 ms |
| `print`, 20 fixed lines | 1.37 ms | 0.80 ms |
| `print`, 20 changing numbers | 1.37 ms | 1.08 ms |
| 40 rectangles with round corners, filled | 9.01 ms | 0.43 ms |
| 100 rectangle outlines | 2.54 ms | 0.78 ms |
| 50 circles, filled | 8.40 ms | 0.40 ms |
| 50 circles, outline | 13.17 ms | 1.12 ms |
| 50 arcs, filled | 20.35 ms | 0.75 ms |
| 200 lines | 2.70 ms | 0.98 ms |

The time went to building a table of points per shape, to measuring every line of a paragraph again for each word, and to looking up
kerning pairs in the font. The scene in `tests/games/shapes` differs from the older engine in 31 of 130560 pixels, on the edges of the
arcs. Balatro, choosing cards: 40.2 to 40.7 fps.

Dearest cases left: `print` (40 to 54 us a line) and circle outlines (22 us). Plain Lua is now the larger part of a frame: moving 300
objects takes 1.6 ms, as much as drawing them.

### Numbers to text and `print`, 2026-12-24

Measured the same way, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| `tostring` of a whole number | 31.3 us | 4.9 us |
| `"Score " .. n`, n whole | 32.4 us | 6.0 us |
| `"Score " .. n`, n with a fraction | 34.6 us | 7.8 us |
| `("%.2f"):format(n)` | 33.4 us | 6.4 us |
| `print` of 19 characters | 40.0 us | 12.7 us |
| `print` of an empty string | 14.6 us | 3.8 us |
| `print` of 19 characters, turned | 40.3 us | 24.9 us |
| `print`, 20 changing numbers | 1.08 ms | 0.22 ms |
| `printf`, one wrapped paragraph of 270 characters | 0.44 ms | 0.20 ms |

newlib's `printf` works in double and big integer arithmetic, which the Allegrex does in software. `native/src/numstr.c` does the usual
cases in 64-bit integers, exactly, and leaves the rest to `printf`. Compared with glibc over 330 million floats, a thirteenth of
all bit patterns: no difference.

Upright glyphs sit on whole pixels, one texel to a pixel, so they go out as `GU_SPRITES` with 16-bit vertices: 32 bytes a glyph
instead of 144. Glyphs outside the target are left out. Kerning pairs were kept in a table where common pairs shared a place ("Th"
and "ui") and evicted each other; the hash is better and a pair has two places. The scenes in `tests/games/text`, `shapes` and
`sprites` are byte for byte those of the older engine. Balatro, choosing cards: 40.7 to 40.8 fps; it draws few strings of its own.

### The interpreter, 2026-12-24

Measured the same way, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| moving 300 objects | 1.59 ms | 0.98 ms |
| 1000 calls of a Lua function | 1.22 ms | 0.86 ms |
| 300 method calls | 0.93 ms | 0.62 ms |
| 300 inherited method calls | 1.01 ms | 0.69 ms |
| 1000 array reads and writes | 1.06 ms | 0.68 ms |
| 1000 `math.floor` | 1.75 ms | 1.18 ms |
| 200 small tables | 0.95 ms | 0.71 ms |
| 300 sprites, whole image | 1.56 ms | 1.31 ms |
| 300 sprites, push and pop each | 3.12 ms | 2.36 ms |

Balatro, choosing cards: update 8.7 to 7.5 ms, draw 15.8 to 12.9 ms, 40.8 to 48.9 fps. The C heap took 25.1 MB instead of 26.5.

The patch to Lua (`native/third_party/lua-5.1.5-psp.patch`) does the common cases inside `luaV_execute` and leaves the rest to the
stock functions: a string key by the address of the string, through `__index` while it is a table; whole numbers in the array part;
comparisons of numbers; calls and returns of Lua functions without varargs, and of C functions. Hooks no longer cost a test per
instruction: while one is set, a second dispatch table leads every instruction to the code that runs it.

To check a change to the patch, build the patched Lua on the desktop and run the official 5.1 test suite
(https://www.lua.org/tests/) and `tests/run_all.lua` with it, once with `-fsanitize=address -Dlua_assert=assert -include assert.h`
in `MYCFLAGS`. Use `make all MYCFLAGS=...`: `make linux` replaces the flags. Both passed, and so did the suite with
`-fsanitize=undefined`, but for reports that stock Lua gives too.

### Text objects, 2026-12-24

Measured the same way, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| drawing a `Text` of 1 character | 15.8 us | 4.1 us |
| drawing a `Text` of 20 characters | 25.8 us | 11.3 us |
| drawing a `Text` of 40 characters | 36.4 us | 18.9 us |
| `newText`, 1 character | 39.8 us | 23.7 us |
| `newText`, 20 characters | 49.2 us | 30.2 us |
| `Text:set`, 20 characters | 43.6 us | 19.1 us |

`native/src/text.c` lays the text out once: a list of glyphs with their pen positions, in runs of one colour and one placement.
Drawing walks the list, with no characters to decode, no kerning to look up and no Lua. The glyph pictures are looked up again only
when the raster size changes. Coloured text and `"justify"` go through the same layout, so `print`, `printf` and `Text` agree; the
wrapped line has fewer blanks than the text it came from, but the other characters come in the same order, which is how a glyph
finds its colour.

Balatro, choosing cards: draw 12.9 to 11.5 ms, 49.0 to 52.7 fps. The scenes in `tests/games/text`, `shapes` and `sprites` are byte for
byte the same. The layout ran 60000 random texts on the desktop under the address and undefined behaviour sanitizers.

### Garbage collection, 2026-12-24

Measured the same way, not confirmed on the console. Each row is 900 frames at 60 fps; the times are those of the code that makes the
garbage, collector steps included. Each object is three tables and a string.

| Case | Mean | Slowest frame | Peak heap |
|---|---|---|---|
| small heap, 500 tables a frame | 1.83 to 1.22 ms | 4.1 to 1.3 ms | 669 to 492 KB |
| 10000 objects, 500 tables a frame | 1.86 to 1.22 ms | 7.7 to 1.3 ms | 6896 to 4902 KB |
| 10000 objects, 200 strings a frame | 0.90 to 0.65 ms | 6.8 to 2.3 ms | 7402 to 4949 KB |
| 20000 objects, 500 tables a frame | 1.84 to 1.22 ms | 7.7 to 1.3 ms | 13147 to 9400 KB |

Lua 5.1 collects in steps paid by allocation: little on average, but all of it in the frames a collection lasts. A frame that ends early
waits for the vertical sync in `love.graphics.clear`, so `native/src/idlegc.c` takes the steps there until the vblank comes, and starts a
collection at half of the pause. The steps count as paid, so allocation triggers none until the heap has grown by as much. Frame times and
`dt` stay as they were. It does nothing in a frame that does not wait, after `collectgarbage("stop")` when the configuration allows that
(Balatro does), or in a game that never clears the screen.

Tried and dropped: a dearer sweep (`GCSWEEPCOST`), which made the slowest frames slower and the heap peak up to twice as high, and other values of
`setpause` and `setstepmul`, which only trade the one for the other. A single large table is marked in one step: 10000 entries take
about 5 ms.

### Image fonts, ImageData and noise, 2026-12-27

Measured the same way, not confirmed on the console. `tests/native_psp/bench.lua` had no case for these, so it gained 21.

| Case | Before | Now |
|---|---|---|
| image font, `print` of 19 characters | 358 us | 13.4 us |
| image font, `printf`, one wrapped paragraph of 270 characters | 14.06 ms | 0.40 ms |
| image font, `getWidth` of 19 characters | 87.2 us | 7.7 us |
| `ImageData:getPixel` | 10.5 us | 2.4 us |
| `ImageData:setPixel` | 19.9 us | 2.8 us |
| `ImageData:mapPixel`, 32x32 pixels | 34.5 ms | 2.5 ms |
| `newImage` of an `ImageData`, 32x32 pixels | 5.84 ms | 0.19 ms |
| `love.math.noise`, two dimensions | 45.7 us | 2.8 us |

An image font is now a font of the engine whose glyphs are places in the image, so measuring, wrapping, colours and `Text` are the code that
font files use. At its own size and on whole pixels a glyph is a `GU_SPRITES` sprite; otherwise a part of the image like any quad. An `ImageData`
keeps its pixels in a userdata, 4 bytes each, which Lua's collector counts. `noise` works over the permutation of `math/noise.lua` and gives
the same values.

The scenes `text`, `shapes`, `sprites` and `imagedata` are the same picture as with the older engine. `imagefont` differs in two things: a font with the
`"linear"` filter, at its own size and on whole pixels, is sharp instead of slightly blurred, and a visible blank between two colours takes the colour of the
part it belongs to. `pixels.c` ran 36000 random operations on the desktop against the mock, and `noise.c` 200000 points against the
Lua version, under the address and undefined behaviour sanitizers.

### Points, outlines, Transform and RandomGenerator, 2026-12-28

Measured the same way, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| `points`, one call each | 9.0 us | 2.2 us |
| `points`, each of a table of 200 | 3.1 us | 1.4 us |
| `points`, each of a coloured table of 200 | 4.7 us | 3.2 us |
| circle, outline | 21.6 us | 12.2 us |
| rectangle, outline | 7.0 us | 5.5 us |
| `push`, `Transform` set and applied, a sprite, `pop` | 20.1 us | 10.6 us |
| `RandomGenerator:random(a, b)` | 8.8 us | 3.0 us |
| `love.graphics.transformPoint` | 2.7 us | 1.1 us |

`native/src/mathobj.c` works on the tables of the shared `math/transform.lua` and `math/random.lua`, so the rest of their methods stay Lua and a
generator gives the same numbers as before. An outline maps each point to the screen once instead of four times per segment. The scenes `shapes`,
`text` and `sprites`, and one with points and transforms, are the same picture as with the older engine.

### Shapes whole in C, LÖVE's joins and segments, Font:getWidth, 2026-12-28

Measured the same way, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| rectangle, filled | 3.4 us | 2.0 us |
| rectangle, outline | 5.5 us | 2.7 us |
| rectangle with round corners, filled | 9.4 us | 5.3 us |
| circle, filled | 6.7 us | 3.6 us |
| circle, outline | 12.2 us | 5.2 us |
| arc, filled | 13.1 us | 4.2 us |
| line, one segment | 4.1 us | 2.8 us |
| polygon of 5 points, filled | 6.2 us | 2.7 us |
| `Font:getWidth`, the same 19 characters | 8.6 us | 2.0 us |
| `Font:getWidth`, another number each time | 11.3 us | 4.1 us |
| `Joystick:isGamepadDown` | 5.0 us | 3.2 us |

`native/src/shapes.c` holds the functions of `love.graphics` themselves, without a Lua function in front. Part of the gain on circles and arcs is
fewer segments: the count is LÖVE's, from the radius on the screen, so the benchmark's radius of 12 takes 15 instead of 24 (an arc 10 instead of
20). A large circle takes more and costs more. Outlines join in a miter, a bevel or not at all, by the rules of LÖVE's `Polyline.cpp`; the
corners of a circle or a rectangle need no square root. A picture with every join, arcs and circles of all sizes, drawn by desktop LÖVE 11.5 with the
`"rough"` line style and by the engine, differs in 403 of 130560 pixels, all of them on edges. The engine still has no `"smooth"` style.

`Font:getWidth` keeps the last 128 widths of texts up to 40 bytes, found by the hash Lua has for the string and compared.

Balatro, choosing cards: draw 11.5 to 11.1 ms, update the same.

### Printed text kept, scissor and blend mode in C, 2026-12-28

Measured the same way, not confirmed on the console.

| Case | Before | Now |
|---|---|---|
| `print`, the same line of 19 characters | 12.6 us | 4.8 us |
| `print`, another number each time | 10.5 us | 11.1 us |
| `printf`, a wrapped paragraph of 270 characters | 204 us | 43 us |
| `Text`, 19 characters | 10.1 us | 4.0 us |
| image font, `print` of 19 characters | 13.4 us | 5.5 us |
| image font, `printf` of the paragraph | 397 us | 56 us |
| `setScissor` | 4.3 us | 2.0 us |
| `setBlendMode` | 2.0 us | 1.1 us |
| sprite, whole image | 4.4 us | 3.6 us |
| sprite, quad | 5.0 us | 4.2 us |
| `push`, `Transform` set and applied, a sprite, `pop` | 10.6 us | 8.5 us |

An upright text at one scale is a list of stamps: place in the glyph page, size, and whole pixels from the origin of the text. Drawing it is an
addition for each glyph. `print` and `printf` keep up to 128 texts (96 KB, 1024 characters each) from the second time they see one, found by the
hash Lua has for the string and compared. A text of the last two frames is never pushed out, so more texts than places cost what they did before. A text that is
new every time pays 0.6 us for the look. Turned text, and text drawn at a scale that changes, takes the old way.

For this the origin of an upright text goes to a whole pixel before its glyphs are placed. Glyphs were rounded one by one, so the letters of a
moving line shifted against each other. Texts at a fraction of a pixel can stand one pixel away from where they did.

`native/src/gstate.c` holds the scissor and the blend mode. Rules and messages were checked against desktop LÖVE 11.5: what `setScissor` and
`setBlendMode` refuse, what `push("all")` and `reset` touch, that the state outlives the frame, and where aligned lines of an image font start. The colours of
every mode are a contract case on the real engine, against LÖVE's formulas.

Balatro, choosing cards: draw 11.1 to 11.0 ms, update the same.

`love.physics` (2026-12-28) is LÖVE 11.5's module and its Box2D from `native/third_party/love-physics-11.5.tar.gz`, with a patch of two
hunks, on a small LÖVE core of ours (`native/src/physics/love.{h,cpp}`: types, reference counts, userdata, errors). It adds 0.5 MB to the
EBOOT and about 330 KB of memory in use; a world takes 103 KB, 100 KB of it Box2D's scratch stack. The Lua table with its 300 functions
takes 32 KB and is made when a game first reads `love.physics`. C++ exceptions work in the PRX: LÖVE's code needs them, and so do Box2D's assertions.
1885 lines of results of every method, compared with desktop LÖVE 11.5, differ only where upstream reads out of range, where C++ leaves the
order of argument checks open and in the text of failed assertions. In PPSSPP:

| Case | Time |
|---|---|
| 60 boxes in a pile that never sleeps, one step | 1.85 ms |
| 60 balls, the same | 1.01 ms |
| 60 boxes with a `preSolve` callback in Lua | 2.14 ms |
| `getPosition` and `getAngle` of a body | 3.5 us |

`-O3` for Box2D gains 2% for 22 KB, so it stays at `-O2`; the glue between Lua and Box2D is `-Os`.

Dearest cases left: `push`, a `Transform` set and applied, a sprite and `pop` (8.5 us), `print` of a new text (11 us), `ImageData:getPixel` and `setPixel` (2.4 and 2.8 us).

## 5. Risks and open items

- Lua 5.1's `math.randomseed` casts its seed to int; LuaJIT seeds from the whole double. Balatro seeds every draw with
  a fraction in [0, 1) from `pseudoseed()`, so on the native PSP every draw used the same sequence, and the "resample
  until available" loop in `create_card` never ended when a Buffoon pack opened: each pass stored a new
  `pseudoseed` key until the heap ran out, newlib's `fopen` then got NULL from `malloc` for its lock and PPSSPP crashed
  in `sceKernelCreateLwMutex(workarea=0)`. `love_psp.lua` now spreads fractional seeds over the int range. Found with
  `native.heap()` (bytes in use and taken from the C heap, which `native.mem()` cannot see: the heap holds every byte
  but 1 MB) and a count hook that logs a traceback once Lua passes 18 MB.
- Heap in use in Balatro is 25 to 30 MB with 14.6 MB of it textures. PPSSPP gives the heap about 51 MB; a PSP-1000 has
  24 MB of user memory, so the PSP-1000 is out of reach without smaller textures.

- `balatro_psp` is a local git repository (2026-11-22) with no remote; `build/` and `native/` are ignored because
  they hold Steam assets and stale engine copies.
- Lua 5.1.5 sources sit in `native/third_party` and would be fetched or vendored, not committed as-is. The docker
  build needs a pinned image tag; `pspdev/pspdev:latest` is what runs today.
- The repository rule "no build step, plain `.lua`" (AGENTS.md) would have to change: the native backend needs a
  C toolchain to produce the EBOOT, while the Lua side can stay testable on desktop with `native` mocked, as
  `tests/backend/` already does.
- Heap: the PSP gives Lua about 40 to 45 MB, shared with textures and C allocations. "not enough memory" with no
  traceback is the symptom.
- Runs on a real PSP-3000 since 2026-12-23 (silent build). Console figures, apart from every PPSSPP number in this file: main menu
  39.5 fps, blind select 8.1 fps, start of a hand 10.2 fps. In play the CPU is the limit; table and lessons in `HARDWARE_PLAN.md`.
  Not tried on the console: audio, other games, `captureScreenshot`.
- Contract cases on the real engine (2026-12-07, `lua tests/native_psp/device.lua`): 149 pass, 12 skipped (pad, audio
  clock and canvas pool are mock-only controls), 1 fails. The first run found a real bug: `psp_ffi.lua` built
  negative int16/int32 values through `v + 2^32`, which single precision numbers cannot hold (-100000 came back as
  -100096); fixed by working on the complement. Open: in PPSSPP `native.listdir` on the save folder returns upper
  case 8.3 names (`HELLO.TXT`, `NEW.LOG`, `A`) for files the game wrote in lower case, so `getDirectoryItems` on the
  save folder does not match what was written. The game folder is listed from the manifest and is not affected. Not
  yet known whether a real memory stick does the same.
- `PSP_LARGE_MEMORY` and `BUILD_PRX` are set; EBOOT size is about 1.4 MB, 0.5 MB of it `love.physics`.
- Balatro and Gravity Circuit are the only validators. Neither is committed anywhere; the bench harness
  depends on a local Steam copy.

## 6. Performance target

"Smoothly" is taken as a steady 30 fps in Balatro's heaviest scene, `SELECTING_HAND` (33 ms for update and
draw together). Today: 16.4 fps (31.4 + 29.7 ms). The native plan's Gate 1 is 20 fps. Every step below is
measured with `tools/bench.sh` in the Balatro harness and with the synthetic `frame_cost` bench, and a change
that costs frame time needs a reason. Levers already identified in `PLAN_PERFORMANCE.md`: fewer Lua-to-C
crossings, batching, a game-side update diet (`Game:update` at 1 Hz, invisible nodes skipped), and a C hybrid for
`Node` / `Moveable` behind the same Lua field API.

## 7. Suggested order

1. Put the engine and its Lua backend under version control in this repository as `native/` and
   `LOVE-WrapLua/PSPNative/`, with the build and packaging as Lua (`tools/lovepsp.lua`) and the contract suite
   registered in `tests/run_all.lua`. **Done 2026-11-17** (see the Changelog); a clean build takes 15 s and a
   packaged sample game renders in PPSSPP.
2. (matrix ownership decided: C, see section 4) Add a `"PSP-native"` mode to `core/runtime.lua` and a `native` row to `core/capabilities.lua`, so the shared
   test suites can run it against the existing mock style (`tests/mock_native.lua`).
3. Replace the duplicated `love.math`, `love.data`, `love.thread`, `love.filesystem` and `love.joystick` parts of
   `love_psp.lua` with the shared modules (these need no native call).
4. Decide the transform-stack question in section 4, then move graphics onto the hook tables one area at a time,
   measuring `frame_cost` and the Balatro bench after each.
5. Audio (`sceAudio`), then ParticleSystem curves and SpriteBatch on the native path, then the remaining
   `love.graphics` stubs.
