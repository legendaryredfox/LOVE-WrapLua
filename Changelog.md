## Changelog

## Unreleased

### 2027-01-01, tools for the author of a game

Native PSP backend:

- **`lua tools/lovepsp.lua run <game>`** packages a game, plays it in PPSSPP, shows what it prints and closes the emulator when the game ends.
- **`--profile`**, for `run` and `package`: milliseconds a frame by function and by line of the game, the garbage collector, and the waits for the GPU and the
  screen; the loading apart. Written to `profile.txt`.
- **`print` and `io.write` reach `psp_log.txt`**; they were lost.
- **A console writes the log when the game ends or fails**, not during play, where each write stopped the game for a moment.
- Making a package again in the same folder keeps the saves in it; they were deleted.
- Sounds are converted once and kept in `~/.cache/lovepsp`, so the second package of a game is quick.
- The title and the module of an EBOOT that was not packaged are no longer "Balatro".
- **Delete `native/third_party/lua-5.1.5` once** before the next build.

### 2027-01-01, start, end and errors

Native PSP backend:

- **`love.errorhandler` and `love.errhand` are called**, where the error is. Without one the screen shows the error and its traceback until START, also
  when the memory is full; it was a short message for 30 seconds.
- **`love.event.quit("restart")` starts the game over**; it ended the program.
- **HOME asks `love.quit`**, so a game that saves there keeps its progress. Files the game left open are written when it ends.
- An error in `conf.lua` is shown; it was ignored. `t.identity` and `t.title` count.
- `love.quit` runs once when it cancels; it ran twice. A `love.run` that plays the whole game itself is not followed by a second one.
- A traceback of a stack overflow takes no time; it took 5 seconds.
- Sources freed by the dozen are all freed; those after the 64th in one block of sound were not.

Packaging, `lua tools/lovepsp.lua package`:

- **The menu of the PSP shows the game's title and icon**, from its `conf.lua`; every game was called "Balatro". `ICON0.PNG`, `PIC1.PNG` and the other
  parts of an EBOOT are taken from the game's folder.
- **Takes `.love` files.** The save name comes from `t.identity`.
- **Delete `native/third_party/lua-5.1.5` once** before the next build.

### 2027-01-01, the language of LuaJIT

Native PSP backend. LÖVE runs games on LuaJIT, which adds to Lua 5.1; a game that used these additions did not start, or failed on the way:

- **`goto` and labels**, `goto continue` above all.
- `\x41`, `\z` and `\u{20AC}` in strings (`\x41` was read as `x41`), `0b101`, `0x1p4`, names with letters beyond ASCII, files with a byte order mark.
- `load` takes a string, and `load`, `loadstring` and `loadfile` take a mode and an environment. `xpcall` passes arguments on.
- `string.format("%s", nil)` and any other value, `%q` for every byte, `string.rep` with a separator, `%g` in patterns, `math.log` with a base, `table.move`.
- `io.lines` with formats, `"L"` and formats without `*`, `package.searchpath`, `coroutine.isyieldable`, `debug.upvalueid`, `debug.upvaluejoin`, `nparams` and
  `isvararg` in `debug.getinfo`, parameter names from `debug.getlocal`, `os.exit(true)`.
- **`utf8.charpattern` works**: using it raised "malformed pattern". `utf8` refuses what LÖVE's refuses: overlong sequences, positions outside the string.
- Code that already compiled gives the same bytecode, except for strings with `\x`, and runs at the same speed.
- **Delete `native/third_party/lua-5.1.5` once** before the next `lovepsp.lua build`, which asks for it.

### 2026-12-29, shaders that change colours

Native PSP backend:

- **`love.graphics.newShader` works for shaders that change colours**: greyscale, flash, tint, palette swap, hue, colour matrices, `discard`. Such
  effects were not drawn before. A shader runs over the palette of the texture and not over its pixels, so it costs little: 0.03 ms for a new
  palette of 16 colours, 0.2 ms for one of 256, and nothing while its uniforms stay the same (measured in PPSSPP).
- Images, text, shapes, batches and canvases go through it. `send`, `sendColor`, `hasUniform`, matrices, arrays and images as uniforms work as in LÖVE.
- A shader that depends on the position of the pixel is ignored, as before. `Shader:getWarnings()` and `psp_log.txt` say why.
- **`Shader:send` raises LÖVE's error for a uniform that the shader does not have.**

### 2026-12-28, games played with the mouse

Native PSP backend:

- **Games that need a mouse can be played**: the stick moves a pointer, cross and R click with the left button, circle and L with the right one. It turns on by
  itself for a game that uses the mouse and not the gamepad; `lv1luaconf.pointer` turns it on, off, or sets its speed. The mouse did nothing before.
- `love.mouse.newCursor` and `setCursor` change the picture of the cursor, `setVisible(false)` hides it.
- `lv1luaconf.keys` takes mouse buttons and the wheel.
- `pairs(love.handlers)` lists LÖVE's callbacks. States of `hump.gamestate` got no events before, and such games now get keys.

### 2026-12-28, windows larger than the screen

Native PSP backend:

- **A game gets the window size it asks for**, in `conf.lua` or with `love.window.setMode`, drawn to fit the screen. Games laid out for 1280x720 or
  800x600 were cut off at 480x272. Text and shapes are drawn at the size they have on the screen. A smaller window is enlarged by a whole number.
- A window that is `resizable` or fills the desktop stays 480x272, and `love.resize` now tells the game. `lv1luaconf.window` sets the size, or `false` turns this off.
- `love.window.getMode`, `getFullscreen` and `getVSync` answer with what the game set. `setMode` without a size raises an error, as in LÖVE.
- A canvas of the size of a large window has only the pixels the screen needs, so it fits in the video memory.
- Lines and points thinner than a pixel are drawn one pixel wide instead of vanishing between two.

### 2026-12-28, keyboard games

Native PSP backend, found by running games written for the desktop:

- **Games that only use the keyboard can be played**: the pad sends keys to a game that does not use a gamepad. `lv1luaconf.keys` changes them.
  `love.keyboard.isDown` always answered false before.
- **The console's on-screen keyboard** writes text: `love.keyboard.setTextInput(true)`, or triangle in a keyboard game with `love.textinput`.
- `io.open` and `io.lines` find the files of the game by the name they have in its folder.
- `debug.getregistry()` has LÖVE's classes, for libraries that add methods to them.

### 2026-12-28, a faster interpreter

Native PSP backend, measured in PPSSPP:

- Reading fields, `for` over `pairs` and `ipairs`, method calls, comparisons with constants, tail calls, `type` and the `math` functions cost
  less: a turn of `pairs` or `ipairs` 0.5 us instead of 1.4, an inherited method call 1.9 us instead of 2.3, 300 moving objects 0.81 ms instead of 0.98.
  Balatro, update and draw: shop 24.6 to 19.4 ms, blind select 25.0 to 21.5, choosing cards 20.9 to 17.6.
- A field of a table takes 16 bytes instead of 20 (single precision).
- `string.dump` writes the same bytecode as before.
- `tests/lua_vm_test.lua` builds the patched Lua on the desktop with Lua's own assertions and the address sanitizer, and runs `tests/native_c/lua_vm.lua`.
- `lovepsp.lua build` compiles everything again when the patch to Lua changes. **Delete `native/third_party/lua-5.1.5` once** (an earlier build unpacked it).

### 2026-12-28, canvases

Native PSP backend:

- **A canvas of the size of the screen works.** Its memory was rounded up to 512x512, more than there is, so `newCanvas()` gave a canvas that drew
  nothing. The size is exact now, and a canvas may be wider than 512 pixels (640x360).
- **Any number of canvases**: when the video memory is full, those not drawn to for the longest time move to RAM, and back when they are drawn to.
- **`love.graphics.stencil` works in a canvas** set with `stencil = true`, and raises LÖVE's error in one that is not. `push("all")` and `renderTo`
  come back to a canvas with its stencil.
- A smoothed canvas repeats its edge, as an image does, instead of fading to transparent at the right and at the bottom.
- `Canvas:renderTo` passes its arguments on.

### 2026-12-28, smaller mipmaps

- The mipmaps of an image with a palette get a palette too. At 4 bytes per pixel they took more than the image: Balatro, which asks for them, went
  from 14.8 to 26.6 MB of textures and ran out of memory; now 21.4 MB.
- A palette of 16 colours takes 64 bytes instead of 1024.

### 2026-12-28, compressed images and mipmaps

Native PSP backend:

- DDS files with DXT1, DXT3 and DXT5 load through `newImage`, `love.image.newCompressedData` and `isCompressed`. The GPU draws them as they are: a
  large picture with many colours takes an eighth of the memory (DXT1) or a quarter. Its white is 248, not 255: the GPU leaves the low
  bits of these colours empty.
- `newImage(file, { mipmaps = true })`, a table of mipmaps, and `setMipmapFilter`: an image drawn smaller than it is no longer flickers. The level
  closest to the size on the screen is drawn, without blending two of them. They are made only when asked for, and a Mesh does not use them.
- **Images that a game dropped could fill the memory**: Lua's collector counts a texture as a few bytes, so a game that loaded pictures one after
  another stopped with `outofmem`. The engine now collects when textures have doubled, and before it gives up.
- The memory of a dropped image is given back only after the GPU has read it.

### 2026-12-28, text has the size it has in LÖVE

Native PSP backend: the size of a TrueType font is the size of its em, as in LÖVE; it was the height of the whole line. **Text grows**, by 17% with
the default font, and takes the place it takes on the desktop. `getHeight`, `getAscent`, `getDescent`, the width of every character and the
kerning are whole pixels, equal to LÖVE's but for a pixel in a few characters that carry hinting. A fractional size is rounded down.

### 2026-12-28, BMFont files, font fallbacks and love.font

Native PSP backend:

- `love.graphics.newFont` loads BMFont files (`.fnt`, the text form), with their offsets and kerning; the pages are the files they name, or
  images given to `newFont`.
- `Font:setFallbacks` works for TrueType fonts, BMFont files and image fonts; it did nothing. `Font:hasGlyphs` takes several arguments and
  character numbers.
- `love.font`: rasterizers of the three kinds, `GlyphData`, and `newFont(rasterizer)`.

### 2026-12-28, array images and image pixels

- Array images on every backend: `newArrayImage`, `drawLayer`, `SpriteBatch:addLayer` and `setLayer`, layers of a Quad. Each layer is a
  texture of its own. `newVolumeImage` and `newCubeImage` raise LÖVE's error for a system without them.
- `drawInstanced` draws a mesh as often as asked. Without vertex shaders the instances lie on one another.
- Native PSP backend: `Image:replacePixels` works, whole or in part; it did nothing. After the first call it writes into the texture in
  place. JPEG, BMP and TGA files load; only PNG did.

### 2026-12-28, zip archives and data in memory

- `love.filesystem.mount` takes zip archives (stored and deflated files), by name or as a Data, on every backend. Reading, listing,
  `getInfo`, `load`, `lines` and `require` work inside one. Images, fonts and sounds load from one on the native PSP backend only.
- `require` looks where `love.filesystem` does: save folder, mounts, game folder, along `getRequirePath`. Every backend now finds
  `folder/init.lua`, passes a module its name, and reports a syntax error in a module as such. Modules that need each other raise.
- Native PSP backend: `newImage`, `newImageData`, `newFont` and `newImageFont` take a File or a Data, and `newImageData` takes pixels
  as bytes, with LÖVE's error messages.
- Added the names LÖVE 11 keeps from 0.10: `love.filesystem.exists`, `getSize`, `getLastModified`, `isSymlink`, `love.math.compress`
  and `decompress`. `love.filesystem.getExecutablePath` answers with the wrapper's folder.

### 2026-12-28, love.sound and places for sounds

What desktop LÖVE plays was recorded with OpenAL Soft's wave writer, and the mixer of the native PSP backend is checked against it.

- `love.sound` on every backend: `SoundData` (8 and 16 bits, `getSample`, `setSample`, `getString`, `clone`), and `newDecoder` with `decode`, `seek` and
  `clone`. WAV data of 8, 16, 24 and 32 bits and floats is read everywhere, MP3 by the native PSP backend.
- `love.audio.newSource` takes a `SoundData`, a `Decoder`, a `File` and a `FileData` too. The SDKs of the other backends play files only, so there the
  samples go to `lv1lua_sound_<n>` in the save folder.
- Native PSP backend: `love.audio.newQueueableSource`, for sound a game makes while it plays. Elsewhere the Source answers and stays silent.
- Native PSP backend: a mono Source is heard in its place: `setPosition`, `setDirection`, `setCone`, `setAttenuationDistances`, `setRolloff`, `setRelative`,
  `setAirAbsorption`, `setVelocity` (Doppler), all distance models and the listener. `setFilter` works (lowpass, highpass, bandpass).
- **Native PSP backend: sounds are as loud as in LÖVE.** A mono one plays at 0.6 of its level in both ears, and a `setVolume` above 1 plays as 1, the
  highest limit `setVolumeLimits` takes. A volume that changes moves there over 23 ms instead of jumping.
- `lovepsp package` marks the files it made from mono ones and keeps the length of each, and the engine leaves out what the MP3 codec adds at both ends:
  a loop has no gap, and `getDuration` is exact. Package a game again to get this. A mono effect takes half the memory.
- A Source raises LÖVE's errors: a place for a stereo Source, a wrong pitch, type, time unit or filter, a negative position. On lpp-vita and lpp-3ds a
  Source whose file could not be loaded no longer raises in `isPlaying`, `setVolume` and others.

### 2026-12-28, LÖVE's own test suite

LÖVE's test suite (the `testing` folder of LÖVE 12) runs on desktop LÖVE 11.5 and on the native PSP engine, and what passed only on the
desktop was fixed, but for what needs shaders, sound decoding, array images or a real window.

- **The default filter is linear on the native PSP backend, as in LÖVE.** A game that wants hard pixels in scaled pictures calls
  `setDefaultFilter("nearest")`, as on the desktop. A picture drawn texel on pixel stays exact. `min` and `mag` are kept apart, and fonts have a filter.
- Native PSP backend: stencil on the screen (`stencil`, `setStencilTest`, every action and compare mode), `setColorMask`, wrap modes for quads that
  leave their image, `setMeshCullMode`, and `getStats` with real numbers. A canvas has no stencil: its alpha is in the same bits.
- Native PSP backend: canvases keep real alpha, `Canvas:newImageData` reads one, `Canvas:release` gives its memory back, and a new canvas is
  transparent instead of holding old pictures. `love.graphics.reset` restores everything LÖVE restores.
- `printf` and `Font:getWrap` break lines where LÖVE breaks them (blanks at the end of a line, words longer than the line, tabs), on every backend.
- Native PSP backend: `love.math.random`, `randomNormal` and `RandomGenerator` are LÖVE's generator (`native/src/random.c`), so a seed gives the numbers it
  gives on a PC. States have LÖVE's format; one saved by an earlier build is refused.
- `love.math.noise` gives LÖVE's values, on every backend: simplex noise for one and two numbers, Perlin noise for three and four. **A world made
  from noise looks different from before**, and the same as on a PC. `triangulate` and `isConvex` follow LÖVE's rules and raise its errors.
- `love.filesystem`: `load` raises for a file that is not Lua, `lines` for one that is not there, and other functions return `nil` and LÖVE's message;
  `remove` leaves a folder that is not empty; `read("data", name)`; `getInfo` fills a table; a closed `File` reads itself; `File:setBuffer`.
- Native PSP backend: removing a folder works (it answered `true` and left it), file dates are right (they were 1900 years ahead), and
  `getDirectoryItems` gives short names in the case the game wrote them with (the PSP lists them in upper case).
- `love.mouse`, `love.window` and `love.audio` keep what a game sets although a console has nothing for it (`core/kept.lua`), on every backend:
  cursor, visibility, relative mode, icon, listener position, orientation, velocity, distance model, Doppler scale. New: `love.isVersionCompatible`,
  `hasDeprecationOutput`, `setDeprecationOutput`. `audio.pause()` returns the sources it paused.
- Native PSP backend: `love.system.getPowerInfo` reads the battery, the screen stays lit unless `setDisplaySleepEnabled(true)`, `love.run` exists before
  `main.lua` runs, and the title comes from `conf.lua`.
- Native PSP backend: a coroutine can yield inside `pcall` and `xpcall`, as in LuaJIT. A tree with the older Lua patch has to delete
  `native/third_party/lua-5.1.5` once; the build says so.
- `love.thread`: `Channel:demand`, `Channel:supply` and `Thread:wait` wait on the main thread too, while the threads run. A thread started by another
  thread is no longer lost. On the native PSP backend a thread that computes for long gets 8 ms of each frame instead of stopping the game
  (`native/src/slice.c`), and `love.timer.sleep` in a thread lasts as long as asked.
- In the bench a sprite costs 3.8 us instead of 3.6 and a kept `SpriteBatch` of 558 tiles 0.96 ms instead of 0.86, for the choice of the filter.

### 2026-12-23, first runs on a real PSP

Balatro on the native backend boots and plays a hand on a PSP-3000. Results and figures: `docs/HARDWARE_PLAN.md`.

- Native PSP backend: buffer flips wait for the vertical sync, and a frame does not draw into the buffer still on the screen.
  The flip was immediate, so any frame longer than 16.7 ms showed half-drawn pictures on the console.
- Native PSP backend: images and glyph pages are stored swizzled, the layout the GPU's texture cache reads fastest. Balatro's
  main menu went from 26 to 39 fps on the console; PPSSPP does not show the difference.
- Native PSP backend: quitting from HOME ends the frame first, so the GPU is idle and no save is cut in half. `native_log.txt`
  says how long it took.
- Native PSP backend: 3 MB of memory stay with the system instead of 764 KB. Balatro powered the console off in its shop, right
  after a save; with the reserve the shop works. The cause is not proven beyond that.
- Native PSP backend: text is rasterized at the size it is drawn at and placed on whole pixels. Glyphs came from one 40 pixel
  picture, so small text lost most of its rows and columns. Glyph pages take a quarter of the memory.
- Native PSP backend: a failed allocation in the font, texture and zlib code no longer writes through a null pointer.
- Native PSP backend: the pad's mapping string names a PlayStation pad, so games show cross, circle, square and triangle, and
  `Joystick:getGamepadMappingString` exists.
- Native PSP backend: `love.filesystem.write` inside a `love.thread` writes on a real PSP thread (`native/src/filejob.c`) and
  only the calling thread waits. Other file calls wait for a write under way, and quitting waits for it up to 4 seconds. Not yet
  run on the console; open points in `docs/HARDWARE_PLAN.md`.
- Native PSP backend: tables sent through a channel are copied in C, and `love.data.compress` honours the level.
- Balatro build: `native.balatro.str_pack` packs a save in C: 16.7 ms against 116.3 ms for the game's Lua version, in PPSSPP.
- Balatro build: update in play is a third cheaper in PPSSPP (14.0 to 9.3 ms per frame choosing cards). The moveable loops look a
  method up once per class and run a card's move and the update gate without a call frame, `native.balatro.align_pile` lays
  out the deck and the discard pile, and `native.balatro.point_filter` leaves out the nodes the cursor is clearly outside of.
- Native PSP backend: `love.graphics.draw` for images, canvases and quads, and the whole `SpriteBatch`, are C functions
  (`native/src/sprite.c`). In PPSSPP a sprite costs 5 to 10 us instead of 20 to 27, a kept `SpriteBatch` of 558 tiles 0.84 ms
  instead of 13.56, and refilling it 3.39 ms instead of 21.56. The pictures are identical. Figures: `docs/NATIVE_PSP_AUDIT.md`.
- Native PSP backend: polygons, lines, circles, ellipses, arcs, rounded rectangles, the word wrap of `printf` and `Font:getWrap`, and
  the particles of a `ParticleSystem` are C. In PPSSPP a filled circle costs 8 us instead of 168, a wrapped paragraph 0.44 ms
  instead of 6.0, 300 particles with curves 0.69 ms instead of 9.5. Kerning pairs are kept, so `print` of a fixed line costs 40 us
  instead of 69. A circle, ellipse or arc has 256 segments at most.
- Native PSP backend: numbers become text in C with integer arithmetic (`native/src/numstr.c`), for `tostring`, `..` and
  `string.format("%.Nf")`. In PPSSPP one takes 4 to 7 us instead of 31 to 33, with the same digits. A tree with the older Lua patch
  has to delete `native/third_party/lua-5.1.5` once; the build says so.
- **`love.physics` on the native PSP backend**: LÖVE 11.5's module and its Box2D are part of the engine (`native/src/physics`,
  `native/third_party/love-physics-11.5.tar.gz`), so every world, body, fixture, shape, joint and contact works as on the desktop. In PPSSPP a
  step with 60 boxes in a pile takes 1.9 ms. The EBOOT grows by 0.5 MB. The other backends still have no `love.physics`.
- `ParticleSystem` has every method of LÖVE 11, on every backend: emission areas, radial, tangential and linear acceleration, damping, quads,
  offsets, relative rotation, insert mode, `moveTo`, `clone`, `pause` and the getters. **Defaults changed to LÖVE's**: a system starts active, with speed 0
  and centred on its image, and `emit` does nothing on a stopped one. Updating a particle costs 0.2 us instead of 0.4 on the native PSP backend.
- Native PSP backend: `love.data.compress` and `decompress` know `gzip`, `deflate` and `lz4` in C (`native/src/zip.c`), and desktop LÖVE reads the
  result. Data compressed with `deflate` came back empty with single precision numbers, and `gzip` and `lz4` were deflate under another name.
- `love.data.compress("data", ...)` returns a CompressedData and `decompress` takes one. An unknown format and damaged data raise, as in LÖVE.
- `Mesh` takes any vertex format, `setVertexAttribute`, `attachAttribute`, `setAttributeEnabled`, draw ranges and the mode `"points"`. A mesh made
  from a vertex count starts with every number at 0, as in LÖVE. Only the native PSP backend draws it.
- `BezierCurve` has every method of LÖVE 11 and renders the same points; `Transform:inverse`; `SpriteBatch:setDrawRange` and `getDrawRange`.
- The settings of a `Source` no console plays (position, cone, rolloff, volume limits, filter and others) are kept and read back.
- Every object of the wrapper answers `type`, `typeOf` and `release`. New: `File:getExtension`, `clone` of Data objects, `Font:getKerning` on the native
  PSP backend, `Joystick:getGUID`, `getDeviceInfo` and `getConnectedIndex`.
- Native PSP backend: image fonts, the pixels of an `ImageData` and `love.math.noise` are C (`native/src/engine.c`, `pixels.c`, `noise.c`).
  In PPSSPP a line of 19 characters in an image font costs 13 us instead of 358, a wrapped paragraph 0.40 ms instead of 14.1, `mapPixel` over
  32x32 pixels 2.5 ms instead of 34.5, `newImage` of those 0.19 ms instead of 5.8, a value of `noise` 3 us instead of 46. An `ImageData` takes 4
  bytes a pixel instead of about 32. New for image fonts: `"justify"`. `Font:setLineHeight` also counts in `print`.
- Native PSP backend: outlines join as in LÖVE. `setLineJoin` works (`"miter"`, `"bevel"`, `"none"`); outlines had notches at their
  corners. Without a segment count, circles, ellipses, arcs and round corners get LÖVE's number for their size on the screen: 15 for a radius of
  12, 72 for one of 260, instead of always 24. `rectangle` takes its `segments`, a filled `"open"` or `"closed"` arc has no corner at the
  centre, an arc of a whole turn is a circle, and an unknown draw mode or arc type is an error. `reset` restores the line style, join and point size.
- Native PSP backend: the shape functions of `love.graphics` are C from the call on (`native/src/shapes.c`), and the engine keeps the widths of
  the last texts measured. In PPSSPP a filled rectangle costs 2.0 us instead of 3.4, a circle's outline 5 instead of 12, a filled arc 4 instead of
  13, `Font:getWidth` of the same text 2 instead of 9.
- `Joystick:isDown` and `isGamepadDown` are cheaper for one button, on every backend.
- Native PSP backend: `love.graphics.points`, `transformPoint`, `inverseTransformPoint` and the methods of `Transform` and `RandomGenerator` a game
  calls every frame are C (`native/src/mathobj.c`, `engine.c`), and outlines are cheaper. In PPSSPP a point costs 2 us instead of 9, a circle's outline
  12 instead of 22, a `Transform` set, applied and drawn with 11 instead of 20, `RandomGenerator:random` 3 instead of 9, with the same numbers.
- Native PSP backend: `print` and `printf` keep a text they are given in two frames as placed glyphs, and a `Text` keeps its own. In
  PPSSPP a printed line of 19 characters takes 4.8 us instead of 12.6, a wrapped paragraph 43 instead of 204, a `Text` 4.0 instead of
  10.1. A line starts on a whole pixel, so its glyphs keep their distances while it moves.
- Native PSP backend: centred and right-aligned lines start on whole pixels and stretched blanks end on them, as in LÖVE. An image
  font with such lines was blurred.
- Native PSP backend: `push("all")` saves the whole graphics state and its `pop` restores it; it saved the transform alone. The Lua
  backends do the same (`core/savestate.lua`). `push` and `pop` fail as in LÖVE at an unknown kind, at 128 levels and at none, and `reset` keeps
  the stack.
- Native PSP backend: every blend mode of LÖVE 11 is drawn, with both alpha modes; it knew `alpha`, `add` and `multiply`. Wrong names raise,
  and so do `multiply`, `lighten` and `darken` without `"premultiplied"`, as in LÖVE.
- Native PSP backend: the scissor and the blend mode stay from frame to frame, as in LÖVE; each frame started without them. An empty
  scissor lets nothing through. Setting what is already set no longer splits the draws before and after it.
- Native PSP backend: `draw`, `print`, `printf`, `SpriteBatch:add` and `set`, `Text:add` and `addf` take a `Transform` in the place of the
  numbers, and `kx` and `ky` after them. On the Lua backends only drawing a SpriteBatch, a Text or a ParticleSystem takes one.
- Native PSP backend: placing a sprite reads its arguments in place: a sprite takes 3.6 us instead of 4.4 in PPSSPP.
- `Transform:getMatrix` returns the matrix row by row, as LÖVE does, and `setMatrix` reads it so; both went by columns. `setMatrix` also takes a
  layout (`"row"`, `"column"`) and tables. On every backend.
- `tests/native_psp/bench.lua` splits its cases over six emulators at once (`BENCH_JOBS`): 13 seconds instead of 23, with the same figures.
- Native PSP backend: `love.data.compress` passes the level on; the shared module dropped it.
- `lovepsp.lua build` compiles four files at a time.
- Native PSP backend: garbage is collected while `love.graphics.clear` waits for the screen (`native/src/idlegc.c`). In PPSSPP, with 10000
  objects alive and 500 new tables a frame, the slowest frame of 900 takes 1.3 ms of Lua instead of 7.7, and the heap peaks at 4.9 MB instead
  of 6.9. A game with no time to spare collects as before.
- Native PSP backend: a `Text` object keeps its glyphs, already placed, in the engine (`native/src/text.c`). In PPSSPP drawing one of 19
  characters costs 10 us instead of 25, `newText` 30 instead of 49, `Text:set` 19 instead of 44. Balatro, choosing cards: 49.0 to
  52.7 fps. New: `Text:add`, `addf`, `setFont`, an index for `getWidth`, `getHeight` and `getDimensions`, and `newTextBatch`; `setf` wraps
  and aligns. Coloured text keeps its colours in `printf` and breaks lines in `print`; `printf` knows `"justify"`.
- Native PSP backend: the Lua interpreter reads and writes fields, array places and globals, compares, calls and returns without
  leaving its main loop, and small blocks come from free lists (`native/src/luaalloc.c`). In PPSSPP moving 300 objects costs
  0.98 ms instead of 1.59, a method call 2.1 us instead of 3.1, a small table 3.6 us instead of 4.8. Balatro, choosing cards: 40.8 to
  48.9 fps.
- Native PSP backend: `love.graphics.print` is a C function, and upright glyphs are drawn as GPU sprites. In PPSSPP a line of 19
  characters costs 13 us instead of 40, and 20 lines with changing numbers 0.22 ms instead of 1.08. The pictures are identical.
- `ParticleSystem:emit` stops at the buffer size, on every backend; it grew without limit.
- Native PSP backend: `SpriteBatch` has `getTexture`, `setTexture`, `getBufferSize`, `type`, `typeOf` and `release`, which frees its
  sprites.
- `tests/native_psp/bench.lua` and `tests/games/bench`: the cost of common LÖVE drawing on the engine. `tests/games/sprites`,
  `tests/games/shapes` and `tests/games/text`: scenes to compare the pictures of two engines.
- `tests/native_psp/device.lua` stops when the EBOOT exits (2 seconds instead of 30 or more) and fails when it does not exit.
  It uses PPSSPP's software renderer, so a case can read back what it drew.
- Tests: the filesystem suites use temporary folders of their own, so several interpreters can run the suite at the same time.

### 2026-12-10, branch `fix/psp-fpu-traps`

- Native PSP backend: the main and mixer threads turn the FPU traps off first (`native/src/fpu.h`). A PSP thread starts with
  the overflow, divide-by-zero and invalid-operation traps on, and a trap stops the console; PPSSPP never traps. The leading
  suspect for Balatro powering off a real PSP, not yet confirmed there. `native.fpu_traps()` reports the traps;
  `FPU_TRAPS=1` at build time keeps them on, to compare.
- `native_log.txt` names the build and gives the free memory at every step.
- `tests/games/fpu`: probe game that does the trapping operations one by one on the console.

### 2026-12-10

- Docs: `docs/PPSSPP_2.0.md`, what the PPSSPP 2.0 release and its firmware support change for this project, and the
  suspects for Balatro not running on a real PSP. `docs/HARDWARE_SPEC.md` and `docs/HARDWARE_PLAN.md`: how to find and
  fix it, the project's next step. `PSP_firmware*` is ignored by git.

### 2026-12-07, branch `test/native-contract-on-device`

- `lua tests/native_psp/device.lua [EBOOT.PBP]` runs the native PSP contract cases on the real engine in PPSSPP. The
  mock and the on-device runner record the same calls (`tests/native_psp/recorded.lua`); the mock now records raw
  arguments, returns a PNG signature from `png_encode` and shows the last cleared frame in `screen_rgba`, and the cases
  no longer assert mock-only values. Result: 149 passed, 1 failed (save-folder listing case in PPSSPP), 12 skipped.
- Fix, native PSP `ffi` shim: negative `int16_t`/`int32_t` values round-trip on the single precision EBOOT (-100000
  came back as -100096).

### 2026-12-07, branch `feat/native-shared-filesystem`

- The native PSP backend's `love.filesystem` is the shared `filesystem.lua`: `love_psp.lua` installs `lv1lua.fileio`
  hooks (`native.stat`, `listdir` through the build manifest, `mkdir`, `remove`, the `save/` folder) and loads it, so the
  native backend gains the lookup cache, `mount`/`unmount` and `getRealDirectory` per file. Packages and the Balatro
  build ship `filesystem.lua`. Balatro bench unchanged (31.7 fps in PPSSPP), saves written and read back.
- Shared `love.filesystem`, every backend: `createDirectory` makes every missing level and `write`/`append` make the
  missing parent folders; a leading `/` names the same file; `getInfo` reports the file date where a `fileio.stat`
  hook gives one (native PSP); `newFile` returns a File object with `lines`, `isEOF`, `flush`, mode checks and
  `type`, and `nil, error` when it cannot open; `newFileData(path)` reads the file; `getSource` and the require-path
  getters and setters exist. `isFused` is `true` on the native PSP backend too (it said `false`).

### 2026-12-07, branch `feat/native-shared-thread`

- `love.thread` is cooperative on every backend: `start` runs a thread until it yields or ends and the main loop resumes
  running threads once per frame (`love.thread._step`). Inside a thread `Channel:demand` waits for a value and
  `Channel:supply` waits until its value is read, both with an optional timeout; on the main thread they return at once
  as before. `push` returns an id for `hasRead(id)` and copies plain tables. A thread's globals stay in the thread,
  `wait` runs the thread to its end (bounded), and an error raised after a yield reaches `getError` and
  `love.threaderror`. Backends can hook start, refusal and errors through `lv1lua.threadHooks`.
- The native PSP backend uses this shared module instead of its own copy (`love_psp.lua` loads
  `LOVE-WrapLua/love-functions/thread.lua`; packages ship it). Its hooks skip network threads, log errors and attach
  the debug watchers; `love.timer.sleep` inside a thread still yields.

### 2026-11-29, branch `feat/native-shared-joystick`

- `love.joystick` on the native PSP backend is the shared `joystick.lua`. `love_psp.lua` fills `lv1lua.joystickState`
  from the pad (raw buttons, the d-pad as hat 1, the stick as axes 1 and 2), so `isDown`, `getAxis`, `getAxes`,
  `getHat` and the button, axis and hat counts now answer (they returned 0 or nothing before). The gamepad events carry
  the same object `getJoysticks` returns, and the PSP mapping string stays. `lua tools/lovepsp.lua package` ships
  `joystick.lua`. Checked in PPSSPP with autoplay presses: `isGamepadDown("a")`, `isDown(1)` and hat `lu` as expected.

### 2026-11-29, branch `feat/native-hash`

- `love.data.hash` on the native PSP backend is C (`native/src/hash.c`, `native.hash(name, data)`): md5, sha1, sha224,
  sha256, sha384 and sha512, raw digest, a string or a Data object. It raised before on the default EBOOT, whose single
  precision Lua numbers cannot run the shared `sha2.lua`. The digests match coreutils for 0 to 100000 byte inputs on a
  desktop build of the same file, and `tests/games/hash` checks them on the console build in PPSSPP (19 of 19 ok).

### 2026-11-29, branch `feat/capabilities-psp-native`

- `core/capabilities.lua` has a `PSPNative` record; the native PSP backend (`love_psp.lua`) reads `love._backend` from it
  instead of keeping its own copy, so the capability table has one source for every backend. Packages and the Balatro
  build ship `LOVE-WrapLua/core/capabilities.lua` next to the EBOOT. No API change: the values are the ones the backend
  reported before.

### 2026-11-29, branch `fix/psp-native-pack-crash`

- Native PSP: `math.randomseed` with a fractional seed now gives its own sequence, as on LuaJIT (Lua 5.1 cast every seed
  in (-1, 1) to 0). Balatro seeds every random draw that way; opening a Buffoon pack looped forever resampling an
  unavailable joker, ran the heap out and crashed. Balatro harness unchanged: 31.7 fps.
- `native.heap()`: bytes the C heap has handed out and taken so far (`mallinfo`), for memory telemetry.
- `lua tools/lovepsp.lua pngdiff <a.png> <b.png> [threshold] [cell]`: screenshot diff in Lua (`tools/pngdiff.lua`, PNG
  decode through `vendor/LibDeflate.lua`) with a pixel count, bounding box and cell map.
- The Balatro UI cache checked on the options, run info, game over, cash-out and open-pack screens: all pass
  (`docs/NATIVE_PSP_AUDIT.md`).

### 2026-11-24, branch `refactor/native-balatro-module`

- The Balatro-shaped C (`moveable.c`, `uiwalk.c`, `reduce.c`, which read Balatro's tables by field name) moved to
  `native/src/balatro/` and registers as `native.balatro.*` (`mv_setup`, `mv_method`, `mv_loop`, `mv_update_loop`,
  `ui_setup`, `prep_method`, `tc_method`, `ui_walk`, `rr_make`). It is compiled only with `GAME=balatro`
  (`lua tools/lovepsp.lua build --game=balatro`); the default engine has no game code. The engine's own `native.*` API is
  unchanged. Balatro harness: 31.7 fps, update 14.4 ms, draw 17.1 ms, the same as before the move.

### 2026-11-24, branch `docs/native-uicache-blind-select`

- Blind select screen compared with the UI cache on and off in PPSSPP: identical layout once the fade settles, only text edge
  softness differs. Compare at 2600 RA frames or later, not 2000.

### 2026-11-24, branch `test/native-psp-canvas-game`

- `tests/games/canvas`: on-device test game for the native PSP canvas path. Two canvases are rendered and drawn whole, then
  sub-rects of one canvas are blitted through Quads, one of them under a scissor, which is how the Balatro UI cache uses the
  engine. Packages with `lua tools/lovepsp.lua package`; checked in PPSSPP through retroarch (screenshot matches the description at the top of the file).

### 2026-11-23, branch `perf/native-psp-prep-c`

- Native PSP engine: `native.prep_method` and `native.tc_method` (`native/src/moveable.c`) are Balatro's `prep_draw` and
  `Node:translate_container` reading their fields through `luaH_getstr` and calling the engine's matrix directly
  (`eng_prep_draw`, `eng_translate_container` in `engine.c`). `native.ui_setup{prep_draw, translate_container}` registers the Lua
  functions that run when an argument or field has an unexpected type.
- Balatro harness (`SELECTING_HAND`, `shadowoff,uicache,walk2`): draw 19.4 to 17.1 ms, 29.5 to 31.8 fps in PPSSPP (30 fps target
  reached), screenshots at 70000 frames identical with and without. The differential test (random moveables, parents, offsets,
  wrong-typed fields, mutations detected, also with float Lua numbers, valgrind clean) is in the balatro_psp repository
  (`tests/mv/ui_test.lua`).

### 2026-11-23, branch `perf/native-psp-loops-c`

- Native PSP engine: `native.mv_loop(moveables, frame, dt)` and `native.mv_update_loop(moveables, dt, node_update)` in
  `native/src/moveable.c`, the two `MOVEABLES` loops of Balatro's `Game:update`. An object whose `move` is `native.mv_method` is
  moved without a call frame; `move_core` became `move_obj(L, self, dt)` so both paths share it.
- Balatro harness (`SELECTING_HAND`, `shadowoff,uicache,walk2`): update 15.9 to 14.6 ms, 28.3 to 29.4 fps in PPSSPP. The differential
  test (random populations, killers removing entries during the walk, no differences, also with float Lua numbers, valgrind clean)
  is in the balatro_psp repository (`tests/mv/loops_test.lua`).

### 2026-11-23, branch `perf/native-psp-reduction-c`

- Native PSP engine: `native/src/reduce.c`, the round-robin update gate of the Balatro harness in C
  (`native.rr_make(class, rate, minAge)` replaces `class.update` and returns the per-frame cycle function). The object's gate
  fields are read and written through `luaH_getstr` / `luaH_setstr`; the original `update` runs unchanged where the Lua wrapper
  would have raised (wrong field type, `G.TIMERS.REAL` missing).
- Balatro harness (`SELECTING_HAND`, `shadowoff,uicache,walk2`): update 17.6 to 16.1 ms, 27.1 to 28.2 fps in PPSSPP. The differential
  test (six rate / age configurations against the Lua wrapper, no differences, also with float Lua numbers, valgrind clean, three
  mutations detected) is in the balatro_psp repository (`tests/mv/rr_test.lua`).

### 2026-11-23, branch `perf/native-psp-uiwalk-c`

- Native PSP engine: `native/src/uiwalk.c`, the per-frame signature walk of the Balatro UI layer cache in C
  (`native.ui_walk(root, sig, start, sigq, uit_object, now)`), reading the node tables through `luaH_getstr` like `moveable.c`.
  A missing or mistyped field returns nothing and the caller runs its Lua walk, counting the box as changed.
- Balatro harness (`SELECTING_HAND`, `shadowoff,uicache,walk2`): draw 21.5 to 19.4 ms, 25.6 to 26.9 fps in PPSSPP. The differential
  test (random UI trees, no differences, also with float Lua numbers) is in the balatro_psp repository (`tests/mv/uiwalk_test.lua`).

### 2026-11-23, branch `perf/native-psp-moveable-c2`

- `native/src/moveable.c` now also does `Moveable:get_major`, `move_with_major` for Minor roles and the movers `move_xy`,
  `move_r`, `move_scale` and `move_wh` (so a moving Major and Weak bonds stay in C). An object with a `juice`, a missing
  field or a mistyped one still returns false and runs the Lua version; `get_major` returns nothing when it would have to
  create a table, and Lua's version then runs. Writes copy a value before `luaH_setstr` (which may rehash the table the value
  lives in), and clearing a table skips nil slots so the shared read-only dummy node is never written.
- Balatro harness (`SELECTING_HAND`, `shadowoff,uicache,walk2`): update 25.9 to 17.7 ms, 21.1 to 25.6 fps in PPSSPP;
  `update:move` 15.7 to 8.1 ms per frame. Together with the first port: 18.6 to 25.6 fps.

### 2026-11-23, branch `feat/native-psp-screenshot`

- Native PSP backend: `love.graphics.captureScreenshot(filename | callback)`. `native.screen_rgba()` (C) reads the frame
  `end_frame` just finished from VRAM, using `sceDisplayGetFrameBuf` to find the displayed buffer (the engine's own
  `screen_draw_off` toggle names the other one). A filename gets a PNG in the save directory; a callback gets an
  ImageData. `tests/games/screenshot` checks both on an odd and an even frame. PPSSPP's hardware renderer never writes
  frames back to emulated VRAM (a read returns frames 1 and 2 forever), so the game needs
  `ppsspp_software_rendering = enabled`; real hardware has not been tried.

### 2026-11-23, branch `perf/native-psp-moveable-c`

- Native PSP engine: `native/src/moveable.c`, a C fast path for Balatro's `Moveable:move` (`native.mv_method`, or `native.mv_move`
  returning a boolean, set up with `native.mv_setup`). It reads and writes the object's Lua tables through Lua's internal
  `luaH_getstr` on pre-interned keys, so it is tied to the Lua 5.1.5 in `native/third_party`. It covers the frame guard, a paused
  game, Glued roles, Minor roles (the major's `move` and `move_with_major` are called back in Lua) and a Major with nothing to
  simulate; any other state, or a missing or mistyped field, returns false without touching the object and the Lua version runs.
- Why direct table access: on desktop the idle check takes 735 ns in Lua, about 720 ns in C through the public API and 82 ns with
  `luaH_getstr`.
- Measured in the Balatro harness (`SELECTING_HAND`, `shadowoff,uicache,walk2`): update 32.2 to 25.9 ms, 18.6 to 21.1 fps in PPSSPP,
  past the 20 fps gate. The differential test against the Lua version (3000 random node graphs, 83% of the calls handled in C, no
  differences) lives in the balatro_psp repository (`tests/mv`), because it needs the game's `moveable.lua`.

### 2026-11-23, branch `feat/native-psp-imagedata-encode`

- Native PSP backend: `ImageData:getString` and `ImageData:encode("png", filename)`. `native.png_encode(w, h, rgba)` (C,
  zlib `compress2` and `crc32`) writes an 8-bit RGBA PNG; `encode` returns a FileData and saves it to the save directory
  when given a filename. `tests/games/imagedata` writes a PNG, reads it back and draws it, and pastes two regions;
  checked in PPSSPP. Still missing: `captureScreenshot`, `love.font.*`, `newArrayImage`.

### 2026-11-23, branch `feat/native-psp-imagedata-paste`

- Native PSP backend: `ImageData:clone`, `ImageData:paste(source, dx, dy, sx, sy, sw, sh)` (clipped to both images) and
  `ImageData:getFormat`. Still missing: `encode`, `getString`.

### 2026-11-23, branch `feat/native-psp-blank-imagedata`

- Native PSP backend: blank `love.image.newImageData(w, h)`, `ImageData:setPixel` and `mapPixel`, and `newImage(imageData)`
  from edited or generated pixels. `native.image_from_rgba(w, h, bytes)` (C) builds the texture through the same code
  as `native.image_load` (palette picked for 256 colours or fewer). `setPixel` on a file ImageData copies its pixels
  first. `getPixel` and `setPixel` raise on coordinates outside the image. `tests/games/imagedata` draws a generated
  gradient and an edited copy; checked in PPSSPP.

### 2026-11-22, branch `feat/native-psp-imagefont`

- Native PSP backend: `love.graphics.newImageFont(filename | Image | ImageData, glyphs, extraspacing)`. The glyph columns
  come from the top pixel row (spacer colour = the first pixel); `print`, `printf` and `Text` (coloured segments too)
  draw one quad per glyph, with scale, rotation, origin, newlines and alignment. `getWidth`, `getHeight`, `getWrap`
  and `hasGlyphs` work on it.
- `native.tex_pixel(tex, x, y)` (C) reads a pixel of a file-loaded texture, and `ImageData:getPixel` uses it.
  `tests/games/imagefont` draws every case; checked in PPSSPP.
- `docs/NATIVE_PSP_AUDIT.md`: the gap table lists Mesh and ImageFont as done. Still open on the native backend:
  `captureScreenshot`, `love.font.*`, `newArrayImage`/`newCubeImage`/`newVolumeImage`, `love.image.newCompressedData`,
  `love.sound.newDecoder`, blank `newImageData`.

### 2026-11-22, branch `feat/data-packed-size`

- `love.data.getPackedSize(format)` on every backend (`string.packsize` or `data/pack.lua`); `Implemented.md` no longer says
  pack and unpack need Lua 5.3.

### 2026-11-22, branch `feat/native-psp-mesh`

- Native PSP backend: a real `Mesh`. `native.draw_mesh` (C, `native/src/engine.c`) batches the vertices as GPU triangles,
  textured or coloured (vertex colour times the current colour); `love.graphics.newMesh` in `PSPNative/extras.lua`
  supports vertex lists and counts, fan, strip and triangles, `setVertex`/`setVertices`/`getVertices`, vertex map, draw
  range and `setTexture`. Only the default vertex format is accepted, and a texture must be one tile (up to 512x512).
  `tests/games/mesh` draws every case; checked in PPSSPP.
- `AGENTS.md`: the native PSP backend may be written in C; games stay Lua.

### 2026-11-22, branch `docs/native-uicache-strips`

- Docs: the Balatro UI canvas cache (`balatro_psp/psp/opt.lua`, not in this repository) now caches a region taller than
  256 rows in strips and uses a 512x256 plus a 512x128 atlas; `shadowoff,uicache` 17.7 to 18.0 fps against 17.1 for
  `shadowoff` alone in PPSSPP; `walk2` (skip the signature walk on alternate frames) reaches 18.6 fps. See
  `docs/NATIVE_PSP_AUDIT.md`, section 4.

### 2026-11-21, branch `feat/native-psp-mp3`

- Native PSP backend: `.mp3` sources decoded on the Media Engine through `sceAudiocodec` (`native/src/audio.c`), one
  frame per call with a codec context per stream, static (decoded whole at load) or streamed; seek works by block. A
  name ending in `.ogg` or `.wav` plays its `.mp3` sibling when the package has one, so a game does not change.
  `lua tools/lovepsp.lua package` now converts every `.ogg` and `.wav` of the game to stereo 128 kbit/s MP3 with ffmpeg
  (`convert <dir>` runs the step alone).
- Why not `sceMp3`: it allows 2 handles at once and Balatro streams five music tracks together. A first version on
  `sceMp3` was written and replaced.
- Native PSP backend now plays `.mp3` only: the Ogg and WAV decoders and Tremor are removed from `native/src/audio.c` and
  the link. Code section 96 KB smaller, and only streams hold a decode window (8 KB each, about 0.8 MB less heap for
  Balatro's 80 sources). An `.ogg` or `.wav` that was not converted is a silent source with a log line;
  `lovepsp.lua package` always converts, so `--keep-audio` is gone. The `love.audio` API is unchanged; the capabilities row
  `audio.formats` is `"mp3"`. Balatro with converted audio: 15.8 fps in one run after the removal (16.2 before),
  not repeated.
- Native PSP mixer: the stretch of a source that needs no decoding and no end-of-source care is mixed by `mix_run`
  (`native/src/mix.c`, 32-bit positions, straight copy at pitch 1 and 44.1 kHz) instead of one function-heavy pass per
  frame. The cost of audio in Balatro was all in the mixer (decode, file reads and API calls measured at about zero).
  Measured in PPSSPP, Balatro `SELECTING_HAND`: silent 16.3 fps, Ogg 11.8, MP3 with the old mixer 15.4, MP3 with this
  mixer 16.2, which meets the gate of ADR 002. `tests/mix_test.lua` compiles `mix.c` on the host and checks it against a
  reference; `tests/games/audio` checks five MP3 streams at once. Not run on hardware.

### 2026-11-17, branch `fix/native-psp-particle-fallback`

- Native PSP backend: `noaudio.flag` next to the EBOOT makes every source silent (A/B runs). Measured with it: real
  audio costs Balatro about 12.7 ms per frame (11.9 fps with the mixer, 16.4 fps without); see
  `docs/NATIVE_PSP_AUDIT.md` for the levers. `love_psp.lua` keeps an inert `newParticleSystem` as the fallback for a
  host that does not load `extras.lua`.

### 2026-11-17, branch `feat/native-psp-api-gaps`

- Native PSP backend, API gaps closed (104 `love.*` functions were missing against the LÖVE 11 definitions; about 40
  fewer now, all of `love.physics` and Mesh/Shader/Video still open): `love.graphics.points` (was a no-op), `arc`,
  `newSpriteBatch`, a real `newParticleSystem` (it was an inert stub), `intersectScissor`, `getStackDepth` (new C
  `stack_depth`), `getStats`, the line style / join / point size / wireframe / colour mask / depth mode getters,
  `love.filesystem.newFile` with the whole File object, the path getters, `love.event.wait`, `love.math.getRandomState`
  / `setRandomState` (seed based), and harmless answers for the window, mouse, touch, audio-effect and system probes.
  The code is `PSPNative/extras.lua`; `tests/games/extras` draws it on the EBOOT.
- Shared: `core/objects.lua` split into `core/drawobject.lua` and `core/spritebatch.lua`, so the native backend can use
  the SpriteBatch without the stub Canvas and Shader. A SpriteBatch now applies the colour `setColor` had when each
  sprite was added (it stored the colour and never used it), multiplied with the current colour.

### 2026-11-17, branch `feat/native-psp-audio`

- Native PSP backend: real audio. `native/src/audio.c` mixes up to 24 voices on a thread feeding one sceAudio
  channel (44.1 kHz stereo, 1024 frame blocks). Sources are `.wav` (PCM 8 or 16 bit) or `.ogg` through Tremor
  (`libvorbisidec`), decoded whole when under 3 MB and streamed from the file otherwise or on request, with pitch by
  linear resampling, volume, looping, pause, seek and clone. `love.audio` and `Source` in `love_psp.lua` follow the
  LÖVE 11 API (play, pause, stop, resume, seek and tell in seconds or samples, getDuration, clone, master volume);
  a file that cannot be played gives a silent source and a log line, as the stub did. The test mock has the same
  voice state machine, ten new contract cases cover it, and `tests/games/audio` checks 21 behaviours on the EBOOT in
  PPSSPP (all pass). Not covered: MP3, queueable sources, effects and 3D positions, hearing it on hardware.

### 2026-11-17, branch `docs/native-perf-profile`

- `docs/NATIVE_PSP_AUDIT.md`: sampling profile of the native path in `SELECTING_HAND` (the backend layer is about 5% of
  the frame, the rest is Balatro's Lua on the VM) and the `-O3` A/B (no gain). The Balatro harness now builds its
  EBOOT and backend from this repository through `tools/lovepsp.lua`.

### 2026-11-17, branch `feat/native-psp-shared-modules`

- Native PSP backend: `PSPNative/shared.lua` loads the wrapper's shared `love.math` and `love.data` over the backend
  (noise, triangulate, bezier, Transform, RandomGenerator, colour helpers, pack, unpack, ByteData), keeping the C
  engine's fast paths for `random` / `setRandomSeed`, base64, hex and zlib. `love.data.hash` raises a clear error on
  single precision numbers (`sha2.lua` needs 53 bits); a native hash is open work. Heap after boot is 282 KB.
- `tools/lovepsp.lua` stages the shared modules next to the EBOOT (`stage` command, used by `package` and by the
  tests). `tests/games/shared` checks the lot on the EBOOT in PPSSPP.

### 2026-11-17, branch `fix/random-single-precision`

- `love.math` generators on single precision Lua numbers (the native PSP build keeps 24 exact bits, so the
  L'Ecuyer products no longer fit): a Wichmann-Hill generator with every product below 2^24 takes over, chosen by
  testing the precision at load. Same API, `getState` carries a third word there. Doubles keep the old generator and
  the same sequences. `tests/math_test.lua` forces the console path and checks range, determinism, uniformity and
  cycle length.

### 2026-11-17, branch `fix/love-data-pack`

- `love.data.pack` and `unpack` follow LÖVE's signatures (`pack(container, format, ...)`, `unpack(format, data [, pos])`
  returning the next position) and work on Lua 5.1 and LuaJIT, where the shared module returned an empty string and
  nil. `LOVE-WrapLua/data/pack.lua` implements the Lua 5.3 format language (endianness, `b h i[n] l j T f d n s z c x`)
  with no bit operators and is compared byte for byte against `string.pack` on 5.4 in `tests/data_test.lua`.

### 2026-11-17, branch `feat/native-psp-transform`

- Native PSP backend: the matrix stack stays in C. Measured on the packaged EBOOT in PPSSPP, one synthetic frame
  takes 5.80 ms with the stack in C and 10.00 ms with a Lua stack (`tests/games/stackbench`); the Lua stack also
  cannot rotate later positions. `docs/NATIVE_PSP_AUDIT.md` section 4 has the table.
- C engine: `native.shear`, `get_matrix`, `set_matrix` and `mul_matrix`. `LOVE-WrapLua/PSPNative/love_psp.lua`
  gets `love.graphics.shear` (was a stub), `transformPoint`, `inverseTransformPoint`, `applyTransform` and
  `replaceTransform`. The test mock keeps a real matrix, six new cases check the geometry, and
  `tests/games/matrix` checks it on the EBOOT in PPSSPP (4 of 4 ok).

### 2026-11-17, branch `feat/native-psp-import`

- The native PSP engine and its Lua backend came into this repository: `native/` (C engine, Makefile, Lua 5.1.5
  tarball and a 521-line patch for the single-precision VM) and `LOVE-WrapLua/PSPNative/` (`love_psp.lua`,
  `boot.lua`, `psp_ffi.lua`). Project goal recorded in `AGENTS.md`: write PSP games with LÖVE, Balatro running
  smoothly, performance part of the objective.
- `tools/lovepsp.lua`: build the EBOOT (`build [--double] [--opt=...]`), package a game (`package`) and print the
  directory manifest (`manifest`), in Lua over the shell. A clean `build` takes 15 s; the sample `game/` packaged
  with it renders its animated sprite in PPSSPP.
- `tests/native_psp_test.lua` runs the backend's 68 contract cases (mocked `native`, `tests/native_psp/`) in a
  scratch directory; it runs on Lua 5.1 and LuaJIT and is skipped on 5.3 and 5.4, which lack `unpack` and
  `loadstring` the backend uses.

### 2026-11-17, branch `docs/native-psp-audit`

- `docs/NATIVE_PSP_AUDIT.md`: audit of the native PSP engine in `balatro_psp` as a candidate backend. Balatro
  `SELECTING_HAND` runs at 16.4 fps there (update 31.4 ms, draw 29.7 ms) against 1.1 fps through OneLua; gap list
  against the wrapper, the transform-stack and Lua-crossing decisions, and a suggested order.

### 2026-11-17, branch `perf/transform-deep-stack`

- `docs/PERFORMANCE_FINDINGS.md`: second `love.draw` profile of Balatro's `SELECTING_HAND` (544 samples) and the
  transform stack depth it runs at (4 or 5). Two flatten optimisations were measured and dropped.
- `tests/bench/deep_stack.lua`: VM cost of a nested push/translate/scale/rectangle tree at a given depth.

### 2026-11-17, branch `perf/polygon-fill-hits`

- OneLua (Vita and PSP), lpp-vita and the 3DS gained the `fillRuns` hook the PS3 already had: a cached polygon's
  rectangles are drawn by one backend call that loops over the native fill, instead of one wrapper closure call
  per rectangle. A cache hit on a five-point polygon costs 446 VM instructions, down from 520, and the synthetic
  frame about 4% fewer (lua5.1: PSP 104.7k to 100.7k). `tests/bench/vm_profile.lua` gained the `polygon` and
  `translate` ops.
- Tried and dropped: caching each stack level's composed transform so a change to the top level flattens one
  level. At the depth of the synthetic frame it costs more (`push` + `pop` 93 to 102 instructions): the extra
  stores outweigh the saved loop.

### 2026-11-17, branch `chore/luals-types`

- `.luarc.json` and `types/lv1lua.lua`: LuaLS configuration (Lua 5.5, the love2d library as reference) and the
  `---@meta` types for the names only this wrapper has (`lv1lua`, `lv1luaconf`, `lv1lua.core`, `lv1lua.gfx`). The
  SDK globals each player provides are declared as globals and `duplicate-set-field` is off, since a backend
  redefines the shared function by design. The check from `AGENTS.md` went from 865 to 176 findings; the rest
  (injected fields on `love` tables, signature mismatches against the LÖVE library) are not yet worked through.

### 2026-11-17, branch `feat/screenshot-vita`

- lpp-vita: `love.graphics.captureScreenshot("name.png")` writes the frame to the save directory with
  `System.takeScreenshot` right after the frame that follows the request is presented (PNG, JPEG or BMP by
  extension, PNG when there is none). A callback cannot be served (no ImageData) and warns once.

### 2026-11-17, branch `feat/vibration`

- lpp-vita: `Joystick:setVibration(left, right, duration)` drives `Controls.rumble` with the larger intensity
  (0..255), `getVibration` reads it back, a duration stops it after that much frame time, and
  `isVibrationSupported` is true. The player's `lua_rumble` stores its third argument into the small actuator,
  so both arguments carry the strength. Other backends keep answering `false`; `getVibration` answers 0, 0.

### 2026-11-17, branch `feat/3ds-text-input`

- 3DS: `love.keyboard.showTextInput` / `setTextInput` open lpp-3ds's bottom-screen `Keyboard`. It is shown on
  every `updatecontrols` while open; Enter delivers the whole string to `love.textinput` and closes it, cancel
  closes it with no text, `setTextInput(false)` closes it, and `hasTextInput` reports it. `tbl.text` is the
  starting string. `tests/mock_3ds.lua` gained `Keyboard`, grounded in `source/luaKeyboard.cpp`. Not
  verified on hardware or an emulator: the keyboard draws straight into the bottom screen framebuffer.

### 2026-11-17, branch `feat/scissor-software`

- Vita OneLua and PS3: an image or quad draw that lies wholly outside the scissor is skipped, as on lpp-vita
  (`util.drawBox` gives the sprite's box, turned sprites included). A draw straddling the edge is not cut, and
  primitives and text are not rejected. Synthetic frame: about +1% VM instructions on OneLua.

### 2026-11-17, branch `docs/update-profile`

- `docs/PERFORMANCE_FINDINGS.md`: sampling profile of Balatro's `love.update` in `SELECTING_HAND`. The cost is the
  game's own Moveable, Node, Controller and Card updates; no wrapper function is among the top entries.

### 2026-11-17, branch `feat/bench-wall-time`

- `tests/bench/frame_cost.lua` prints the wall time of one synthetic frame (mean of 200) and the Lua runtime
  (`LuaJIT ... -joff` when the JIT is off, so `luajit -joff` gives the interpreter number). Printed only: never
  part of `--check`, since wall time is not stable across machines.

### 2026-11-17, branch `fix/api-coverage-boot`

- `tests/bench/api_coverage.lua` boots the runtime in the order `script.lua` does. It loaded some modules from
  paths that do not exist (`core/thread.lua`, a `PSP/` backend folder), so `love.thread` and the PSP
  `whileloop`, timer, audio and event modules showed as missing. It prints its usage line when no file is given.

### 2026-11-17, branch `feat/lowmemory`

- `lv1luaconf.lowmemory` (Lua heap in KB) turns on a memory guard checked once per frame in `core.step`:
  `love.lowmemory` is called when the heap passes the limit and again after it has dropped below 90% of it.
  The default handler collects garbage. Off unless configured: `collectgarbage("count")` does not measure
  the console's free memory, so no default limit is safe on every device.

### 2026-11-17, branch `feat/particle-curves`

- `ParticleSystem:setSizes`, `getSizes`, `setColors`, `setSizeVariation`, `getSizeVariation`, `setRotation`
  and `setSpin` take effect: a particle is drawn about the centre of its image with its size, colour and angle
  for its point in life. A system with none of them set draws as before (same call, no extra work per particle).

### 2026-11-17, branch `feat/shear`

- `love.graphics.shear` works. Each stack level keeps a 2x2 matrix, `translate`, `scale` and `shear` compose
  in the level's local space as in LÖVE, and `transformPoint`, `inverseTransformPoint` and `applyTransform`
  (a Transform's shear along x) follow it. Lines, points, polygons, circles, ellipses, arcs and rectangles
  slant exactly; images and text cannot, and only move to the sheared position of their origin. The polygon
  cache key carries the shear. Synthetic frame without shear: +4.9% VM instructions on lua5.1 (one more
  comparison per mapped point, one `mapShear` read per polygon fill).

### 2026-11-17, branch `feat/font-fallbacks`

- `Font:setFallbacks` checks that every argument is a Font and keeps the list. No glyph is drawn from a
  fallback: the SDK print calls take one face per string.

### 2026-11-17, branch `feat/filesystem-mount`

- `love.filesystem.mount` and `unmount` work for directories: the folder is mounted at a mount point, and
  `read`, `load`, `isFile`, `isDirectory`, `getInfo`, `getDirectoryItems` and `getRealDirectory` see it.
  Later mounts win over earlier ones, `appendToPath` puts a mount after the game folder, and the mount point
  shows in its parent's listing. A zip archive returns `false`, as before: no SDK here reads one.

### 2026-11-17, branch `feat/tracked-line-style-font-filter`

- `love.graphics.setLineStyle`, `setLineJoin` and `setPointSize` store the value and the getters read it back
  (they answered the defaults whatever was set). An unknown style or join raises, as in LÖVE. Nothing reaches
  the hardware.
- `Font:setFilter` is kept per font and `Font:getFilter` reads it, falling back to the default filter.
  `Font:hasGlyph` takes strings and code points, answers false for code point 0 and raises on other types.

### 2026-11-17, branch `docs/selecting-hand-measure`

- `docs/PERFORMANCE_FINDINGS.md`: first same-scene number for Balatro (`SELECTING_HAND`): about 1.1 fps through
  the wrapper, against 15.6 fps for the native engine.

### 2026-11-17, branch `perf/polygon-cache-snap`

- `polygon("fill")` (and every shape built on it: rounded rectangles, circles, ellipses) places the cached
  runs at the nearest whole pixel of the shape's origin instead of keeping the sub-pixel part in the cache
  key. An animated polygon used to be rasterised again on every frame; in Balatro's blind-select scene all 40
  fills per draw missed, 61 to 67% of the draw's VM time went into `polygonRuns`, and `love.draw` took
  1090 ms. With the change every lookup hits and `love.draw` takes about 270 ms (emulated PSP clock). A shape
  drawn at a fractional position can sit up to half a pixel from where it sat before; the vertices' own
  fractions are untouched. The cache key's scale is now `mapScale(1, 1)`, no longer the difference of two
  mapped points, which carried float noise from the offset.

### 2026-11-17, branch `fix/coloured-text`

- Coloured text (`{color, "string", color, "string"}`) works in `love.graphics.print`, `printf`,
  `Font:getWidth`, `Font:getWrap` and `newText` / `Text:set` / `add` / `addf`. `print` draws one segment per
  colour, each multiplied by the current colour, and moves on by the segment's width; `printf` and the
  measuring calls use the joined strings (a coloured `printf` draws in the current colour). Balatro's main
  menu builds its texts this way and failed in `love.load` with `bad argument #2 to 'textwidth'`.

### 2026-11-17, branch `perf/3ds-draw`

- lpp-3ds quad draw keeps the whole-texel inset rectangle on the quad (as lpp-vita does) instead of calling
  `getViewport` and recomputing it on every draw; `setViewport` and `setTextureInset` invalidate it. Measured
  inside a frame on the mock: 398 to 354 instructions per quad draw. The 3DS frame is still not in
  `frame_cost.lua` (draws need an open GPU frame).

### 2026-11-17, branch `fix/canvas-pixel-size`

- `Canvas` answers `getPixelWidth`, `getPixelHeight` and `getPixelDimensions`, as every LÖVE 11.5 Texture
  does. Balatro through the wrapper died on its first `love.draw` without them; it now runs. First frame-rate
  numbers for the real game are in `docs/PERFORMANCE_FINDINGS.md` (section 7).

### 2026-11-17, branch `perf/event-keyboard`

Input audit (event, keyboard, the four `updatecontrols`):

- Only the Vita front-touch poll allocated per frame (a table for the frame plus one per finger, about 384
  bytes with two fingers down). It now swaps two id-keyed tables and reuses the finger point tables: 0 bytes
  per frame with a held finger. The press, move and release edges are covered by `mainloop_test`.
- `event` and `keyboard` allocate nothing per frame; the key tracker allocates only when a key goes stale.

### 2026-11-17, branch `perf/ps3-draw`

PS3 draw path:

- New optional hook `gfx.prims.fillRuns(runs, dx, dy, color)`: `core/primitives` hands a cached polygon fill
  over in one call when the backend has it. PS3 emits the scanline rectangles as tiny3D QUADS batches of at
  most 64 quads (one `SetPolygon`/`End` per batch, not per rectangle). Synthetic frame polygon fill x54:
  112493 to 77285 instructions. The mock cannot show whether the real player accepts a long QUADS batch;
  the cap is a guess below the usual tiny3D command buffer, to be checked on RPCS3 or hardware.
- PS3 `draw`: no per-call closure for rotated quads, quad viewport read from its fields, no `math.abs`.
  Synthetic frame 196182 to 159968 instructions (PS3 baseline updated).
- PS3 quads cache their UVs (cleared by `setViewport`): 315 to 301 instructions per quad draw, synthetic frame
  159968 to 158232.

### 2026-11-16, branch `perf/main-loop`

Main loop (plan 3.5 / W12):

- The four `whileloop.lua` files (OneLua, lpp-vita, PS3, 3DS) reuse their `held` and `physical` input tables
  every frame instead of building two per frame; every key of the layout is written again each frame, so
  nothing carries over. `updatecontrols` on OneLua allocates under 100 bytes per frame in the mock.
- New option `lv1luaconf.frameskip` (default 0, off): `lv1lua.core.shouldDraw()` lets the main loop in
  `script.lua` skip `love.draw` after a frame whose update ran two or more slices, at most that many times in
  a row, so a console that is behind spends the time on updates. It never skips with
  `updaterate = "variable"`. New `tests/mainloop_test.lua`.
- `core/step` builds no tables per frame (read, not measured). `event.pump` and `keyboard` were not audited
  for per-frame garbage. The stall clamp already existed (`maxframeskip`).

### 2026-11-16, branch `perf/compact-batches`

`SpriteBatch`, `ParticleSystem` and `Text` (plan 3.4 / W11), measured with the new
`tests/bench/batch_cost.lua` (PSP backend, 200 sprites or particles):

| | before | after |
|---|---|---|
| `SpriteBatch:add` x200 | 6,417 instr, 81,152 B | 8,217 instr, 192 B |
| `SpriteBatch` draw (200) | 30,645 instr | 30,254 instr |
| `ParticleSystem:update` (200) | 4,020 instr, 4,248 B | 4,625 instr, 88 B |
| `Text` draw (10 strings) | 212 B | 124 B |

- A `SpriteBatch` keeps its sprites in parallel arrays instead of one table per sprite, builds its replay
  function once, and `clear` resets a count. A field a game leaves out costs no slot. The instruction count of
  `add` rises about 28% (more stores per call) while the garbage per sprite falls from about 400 B to none,
  which matters more on a 32MB device whose collector has to chase it.
- `ParticleSystem` compacts its live list in place (order kept) and reuses the tables of dead particles, so a
  steady system allocates nothing per frame; `update` builds no `alive` table. `Text` builds its replay closure
  once.
- `SpriteBatch:getColor` returned only the red channel (`and` cut the multiple return); it returns all four.
- `SpriteBatch:set` ignores an id outside the batch (it already did for an unknown id; it now also ignores a
  non-number). New `tests/batch_compact_test.lua`; byte budgets are asserted on PUC Lua only, because LuaJIT
  counts trace memory in `collectgarbage("count")`.

### 2026-11-16, branch `perf/capability-detection`

- New `OneLua/native.lua` (plan 2.5 / W14): `lv1lua.core.probeNative()` probes once which of `image.copyscale`,
  `resize`, `rotate`, `center`, `fliph`, `flipv`, `copy`, `blittint`, `blitadd`, `blitsub` and `screen.clip`
  the running OneLua build ships, and fills `lv1lua.native` (also `love._backend.native`) with booleans plus
  `scaling` (copyscale, or resize and clip).
- The per-draw `type(image.blitadd)` test in `blitImage` and the `image.copyscale` lookups in `imagedraw`
  read the probe instead. A build with no `blittint` draws a tinted image with the plain blit instead of
  raising; a build that cannot scale draws scaled images at natural size and warns once.
  Tests that change the SDK after loading call `lv1lua.core.probeNative()`. New `tests/native_probe_test.lua`.

### 2026-11-16, branch `perf/lppvita-draw`

lpp-vita draw path (plan 3.2 / W2). Both draw forms already map to one native call
(`Graphics.drawImageExtended`, rotation and scale on the GPU), so what was left was the Lua around it:

- An Image is recognised by its metatable before the draw-object registry is asked.
- A quad keeps its whole-texel inset rectangle (`_tx.._th`, stamped `_tg`); `setViewport` clears the stamp
  and `setTextureInset` bumps `lv1lua.gfx.insetGen`, as on OneLua. The per-draw `getViewport` call and the
  rounding in `insetQuadTexels` are gone.
- An unrotated draw computes its centre and scissor box without trigonometry and asks `scissorRejects` only
  while a scissor is set; `compose` re-flattens the transform only when it changed.
- `draw(img, x, y)` 208 -> 170 and `draw(img, quad, x, y)` 357 -> 192 instructions (target 200); the
  synthetic frame 115,025 -> 97,142 (-15.5%). Baseline updated. New `tests/lppvita_draw_fast_test.lua`.

### 2026-11-16, branch `perf/scaled-draw`

- `clipBlit` (scaled, mirrored and rotated draws on EBOOTs without `copyscale`) works with local math
  functions, skips the turned-bounds computation for an upright draw, and no longer re-flattens the transform
  it already has. Scaled quad on PSP 389 -> 352 instructions, scaled and rotated 484 -> 462; synthetic frame
  PSP 100,968 -> 99,462. The native call sequence (clip, resize, rotate, blit, resize, clip) is unchanged:
  it is the next target (batching).

### 2026-11-16, branch `perf/draw-specialisation`

OneLua draw path (Vita and PSP share `OneLua/imagedraw.lua`), plan 3.1 / W1:

- An Image is recognised by its metatable before the draw-object registry is asked, so the common draw
  skips two lookups.
- A quad keeps its inset rectangle (`_ix.._ih`, stamped `_ig`); `setViewport` clears the stamp and
  `setTextureInset` bumps `lv1lua.gfx.insetGen`, so neither can leave a stale rectangle. The per-draw
  `getViewport` call and `insetQuad` are gone.
- A quad draw at scale 1 takes a short path to `image.blit` (origin shift, no `abs`, no copy lookup).
- The sheet's last native rotation is remembered per image: an upright draw after an upright draw makes no
  `image.rotate` call (about 11 microseconds each on the SDK, measured in PPSSPP).
- `draw(img, x, y)` 185 -> 153 and `draw(img, quad, x, y)` 216 -> 145 instructions on PSP (244 -> 173 on
  OneLua); the synthetic frame PSP 107,696 -> 100,968 (-6.2%), OneLua 102,129 -> 96,100 (-5.9%).
  Baselines updated. New `tests/draw_fast_test.lua`.

### 2026-11-16, branch `perf/filesystem-manifest`

- `love.filesystem` keeps what it learns about a path (exists, directory, size) and each directory listing
  (plan 2.6 / W13; a native stat or listing costs about 11 ms on OneLua in PPSSPP). `read`, `getInfo`,
  `isFile`, `isDirectory`, `load` and `getRealDirectory` ask the SDK once per path instead of two to four
  times per call. The game directory is read-only and cached for good; the save directory is cached until the
  wrapper writes, appends, removes, creates a directory, opens or writes a `File` for writing, or changes
  identity. `getDirectoryItems` merges cached listings and returns a fresh table each call.
- A file another program adds to the save directory after a lookup stays unseen;
  `lv1lua.core.dropFilesystemCache()` clears the save answers. New `tests/fs_cache_test.lua`.

### 2026-11-16, branch `perf/polygon-cache-bounds`

- `love.graphics.rectangle` honours `rx`, `ry` and `segments` (they were ignored, so rounded boxes drew
  sharp). The corner points are cached per size and radii and filled through the polygon cache, so a rounded
  box costs the same as any cached polygon fill. Radii clamp to half the size, `ry` defaults to `rx`.
- The polygon fill cache keeps no entry above 512 rectangles (the shape is still drawn), so one large shape
  cannot take the memory of a 32MB device.
- `lv1lua.core.polygonCacheStats()` returns `{hit, miss, skipped}`; `tests/bench/frame_cost.lua` prints them
  per frame (synthetic frame: 54 hits, 0 misses). New `tests/polygon_cache_test.lua`. Synthetic frame +0.2%
  from the hit counter.

### 2026-11-16, branch `perf/onelua-rotation-snap`

- New option `lv1luaconf.rotatesnap` (degrees, default off, plan 2b.2 / W25): on OneLua (Vita and PSP) a draw
  turned by less than the angle is drawn upright, so a scaled quad skips `image.center` (twice), the turned
  bounds trigonometry and the native rotation. Off by default because it changes pixels slightly.

### 2026-11-06, branch `perf/wrapper-hot-paths`

Hot paths of the shared graphics layer, measured with the new `tests/bench/` scripts (Lua 5.1, count hook:
VM instructions and bytes allocated per `love.graphics` call on the test mocks; a console runs roughly
3M VM instructions per second, so 100 instructions is ~30 microseconds).

| call (PSP backend) | instructions before -> after | bytes allocated before -> after |
|---|---|---|
| `setColor(r,g,b,a)` | 92 -> 37 | 352 -> 0 |
| `push/translate/pop` | 165 -> 175 | 704 -> 0 |
| `draw(img, quad, ...)` | 229 -> 213 | 0 |
| `draw` quad scaled + rotated (no `copyscale`) | 590 -> 523 | 513 -> ~1 |

- `setColor` updates the RGBA tuple in place, returns early for an unchanged colour and memoises native
  colour handles (bounded to 1024 entries); `util.to255` caches `math.floor`.
- The transform stack recycles popped levels instead of allocating a table per `push`.
- `imagedraw`: `fold` skips the method call while the transform is clean, `rotate` multiplies by a constant,
  `isDrawObject`/`isImage` are upvalues, and the turned-bounds computation allocates nothing.
- New: `tests/bench/vm_cost.lua`, `vm_profile.lua`, `alloc_cost.lua`, `tests/hotpath_test.lua`.
- **`polygon("fill")` was the biggest wrapper cost**: the scanline rasteriser ran in Lua on every call
  (~2,700 VM instructions for a 5-point shape on PSP, ~4,800 on PS3, tens of thousands for a rounded box).
  Fills are now computed once per vertex table as merged rectangles (`core/polyfill.lua polygonRuns`), cached
  in a weak table with a fingerprint of the vertices and of the transform (integer translations reuse the
  cache with a shift), and drawn with one native `fillRect` per rectangle instead of one per scanline.
  Synthetic Balatro-sized frame (`tests/bench/frame_cost.lua`: 213 push/pop, 168 setColor, 124 draws, 54
  polygon fills, 45 prints): PSP 243k -> 122k instructions, OneLua 223k -> 102k, lpp-vita 237k -> 115k,
  PS3 344k -> 195k; garbage per frame 29 KB -> 2 KB (PSP).
- New: `tests/bench/frame_cost.lua` (+ `frame_baseline.lua`, `--check`, `--sections`), `api_coverage.lua`,
  `tests/polyfill_runs_test.lua`. Two `primitives_test` expectations changed: a filled square is now one
  10x10 rectangle instead of ten 1px spans (same pixels).
- CI runs `tests/bench/frame_cost.lua --check` on Lua 5.1 and fails when a backend gets more than 10% worse than
  `frame_baseline.lua`.
- `Font:getWidth` caches the native measure per font and string (bounded to 256 entries). Games that call
  `getWidth` every frame no longer cross into the SDK for a string they already measured. The synthetic frame
  does not call `getWidth`, so its numbers do not change.
- `circle` and `ellipse` build their points once per radii and segment count, relative to the centre (bounded
  to 64 tables), and `polygon` places them with an origin offset, so the polygon fill cache hits at every
  position. PS3 `circle("fill")` 17,300 -> 2,044 instructions; the synthetic frame grows 0.2-0.5% from the
  extra origin mapping in `polygonFill`. Only backends without a native `fillCircle` (PS3) gain on fills; the
  outline path of every backend skips the trigonometry.
- 3DS `print` reuses its queued line tables across frames and skips the line split for text without a newline
  (bench `print` outside a frame 261 -> 242 instructions; the in-frame path allocates no table per call).
  `setColor` on the 3DS already shares the memoised path (37 instructions).
- PSP `pop` no longer flattens the transform and calls `screen.clip()` every time. `applyScissor` runs on `pop`
  only when the popped level held a scissor, and the PSP hook skips the native call when the clip rectangle is
  unchanged (`imagedraw` forces the restore after its own clip). `push/translate/scale/pop` x213 on the
  synthetic frame: 41,759 -> 26,210 instructions; the PSP frame 122,997 -> 107,696 (-12.4%).
  `tests/bench/frame_baseline.lua` PSP updated to the new number. Other backends pay one extra check in `pop`
  (+0.4 to 0.7%).

### 2026-11-06, branch `fix/onelua-no-copyscale`

The `EBOOT.PBP` in the repo root is the stock ONElua v4R1 build and has no
`image.copyscale` (issue #3), so any scaled draw failed on the PSP. Measured on
that EBOOT in PPSSPP: `image.resize` scales a whole-image blit on the GPU,
`image.scale` changes nothing visible, a sub-rect blit ignores both and draws
1:1, `screen.clip(x, y, w, h)` clips every later draw and `screen.clip()` resets
it, and `image.center(img, cx, cy)` (unscaled sheet pixels) moves the rotation
pivot, which is the blit's top-left corner by default.

**Fixed**
- Scaled and mirrored draws on builds without `image.copyscale`: the sheet is
  resized to its final size, blitted whole and clipped to the destination
  rectangle (`OneLua/imagedraw.lua`). No per-scale copy is built, so scale
  animations cost no memory. Mirroring uses one cached flipped copy of the
  sheet per axis pair. The shared sheet's size is restored after each draw.
  Builds that have `copyscale` keep the old path.
- `love.graphics.draw(image, quad, x, y, r, sx, sy, ox, oy)` dropped `oy` on
  the OneLua backends (the quad form has nine arguments, the function took
  eight), so a quad's y origin never applied.
- PSP scissor: `setScissor`/`intersectScissor` now drive `screen.clip`
  (`OneLua/psp/scissor.lua`); before, getScissor answered but nothing clipped.

**Known limits of the clip path**
- A rotated draw of a quad cut from a larger sheet clips to the turned
  bounding box, so neighbouring sheet pixels can show in its corners.
- Each scaled draw changes the GPU clip rectangle; many tiny scaled draws per
  frame cost more than the same draws unscaled.

**Tests**
- `tests/noscale_test.lua` (scale, mirror, rotate, scissor, restore) and a
  quad-origin case in `tests/quad_draw_test.lua`; the OneLua mock gained
  `image.copy`, `image.center` and `screen.clip`.

### 2026-10-29, branch `feat/desanim8-1.0.0`

The bundled `game/libraries/desAnim8.lua` is now the `dist/desAnim8.lua`
single-file build of desAnim8 v1.0.0 (the library is split into modules
upstream and packed with a private `require`, so `require 'libraries.desAnim8'`
and the 0.5.0 API are unchanged). No wrapper code changed: the build draws
through `love.graphics.draw(image, quad, ...)` and the state calls the backends
already provide.

**New in the bundled library** (see the desAnim8 changelog for the full list)
- Playback: `setSpeed`, `setLoopRange`, `setPlayMode`, `setDurations`, markers,
  `onFrame`, queries (`getPhase`, `isFinished`, ...), `getState`/`setState`.
- Atlas and Aseprite import, `newSet`, `newComposite`, `newBatch`,
  `addToBatch`/`setInBatch` for `love.graphics.newSpriteBatch`.
- Render style: `setColor`, `setAlpha`, `setBlendMode`, `flash`, trail, onion
  skin, pixel snap, `drawBounds`.

**Tests**
- `tests/desanim8_test.lua` also runs on the 3DS mock, and checks that a styled
  draw restores colour and blend mode, that trail/onion/bounds/timeline draw,
  that `addToBatch` feeds a SpriteBatch, and that loading leaks no global.

**Known limits** (backend, not library)
- Tint, `flash` and `setBlendMode` follow the backend's own colour and blend
  support (OneLua tints alpha only on quads; see Known limitations).
- `setShader` is accepted and has no visible effect (Shader is a stub).

### 2026-10-09, branch `fix/update-desanim8`

The bundled `game/libraries/desAnim8.lua` was a v0.1.0 fork. It is now the
upstream desAnim8 v0.5.0 (single file, same `love.graphics.draw(image, quad,
...)` path on every backend, so no wrapper changes).

**Fixes inherited from desAnim8**
- A flipped animation drawn with a uniform scale (`anim:flipH():draw(...)` with
  only `sx` given) squashed the sprite; an omitted `sy` now follows `sx`.
- `update` ignores a negative, NaN or infinite `dt` instead of rewinding the
  animation or freezing it for good.
- Grid column and row counts account for `left`, `top` and `border`.
- Errors are raised at the caller's line, with the argument named.

**New**
- Play modes `'loop'`, `'once'`, `'bounce'`, `'bounceOnce'` as the third argument
  of `newAnimation`, and `anim.onLoop` (function or method name) for callbacks.
  `setFlipH`, `setFlipV`, `getFrameCount`, `getDuration`, `getPlayMode`.

**Changed**
- The third argument of `newAnimation` is a play mode string, not an `onLoop`
  value. The old `{ once = true, onComplete = fn }` table is gone: use
  `newAnimation(frames, dur, 'once')` and set `anim.onLoop = fn`.
  `desAnim8.new(image, fw, fh, numFrames, dur, iw, ih)` and `anim:draw(x, y)`
  keep working, and now return a normal animation instead of a proxy object.
- `tests/desanim8_test.lua` covers play-once through the new API, bounce, flip
  scale and the `dt` guard, on all four backend mocks.

## 0.8.0 (2026-10-05)

First release of this continuation of LOVE-WrapLua. It covers every entry
below down to the original project's history.

### 2026-10-05, branch `fix/r2-review` (second whole-repository review)

A full read of the code plus a QA pass against the mocks (see
`CODE_REVIEW.md`). Every defect below was reproduced first and has a test.

**Fixes, every backend**
- Nested `push` levels composed in the wrong order: `scale(2) push()
  translate(-10)`, the usual pixel-art camera, mapped x to 2x - 10 instead of
  2(x - 10). `applyTransform` also dropped a Transform's rotation.
- Drawing a Canvas crashed on OneLua Vita and the 3DS and handed a Lua table to
  the native blit elsewhere; it is now a no-op (its content is already on
  screen).
- `draw(batch, x, y, r, sx, sy, ox, oy)` on a SpriteBatch, Text or
  ParticleSystem used only x and y; the whole call now places the object.
  `SpriteBatch:set` from a quad to a position kept the quad; `Text:addf` left
  the size at zero.
- `arc("line", "open", ...)` drew its closing chord. `imgscale` / `resscale`
  reached rectangles only, and raised on the 3DS, which has no scale factor.
- `love.keyboard.isDown(k1, k2, ...)` checked the first key only. The gamepad
  bridge sent the d-pad as `up` instead of `dpup`, and key repeats as presses.
  An unknown `keyconf` left the button map nil.
- `love.quit` returning true did not cancel the quit.
- `love.filesystem.newFile(name, mode)` never opened the file, so writes were
  lost; `lines()` yielded an empty last line after a final newline and kept
  `\r`; `setIdentity` did not move the save directory.
- A thread that raised took the game down; errors now reach `getError` and
  `love.threaderror`, and `newThread` accepts Lua source.
- `love.audio`: play restarted a playing source (LÖVE 11 does nothing) and did
  not resume a paused one; `release` kept every source alive in the registry;
  `play` / `stop` / `pause` took only one source.
- `love.data.encode`, `decode` and `hash` returned a second value.
- A `conf.lua` without `love.conf` crashed the boot.

**Fixes, per backend**
- OneLua (Vita and PSP) share one image draw (`OneLua/imagedraw.lua`). On the
  Vita each Quad held its own scaled copy of the whole sheet, a mirrored draw
  flipped the shared source so a cached copy came back mirrored, and a mirrored
  quad was offset by the sheet's width.
- `print` ignored the transform stack on the PSP and lpp-vita and dropped the
  translation on OneLua Vita.
- ParticleSystem and Mesh existed on OneLua Vita only.
- Vita touch raised `mousepressed` and nothing else; every touch and mouse
  callback now fires. The OneLua `require` reported an error inside a game
  module as the module being missing.
- PS3: quads were drawn at the whole sheet's size and mirroring was ignored; a
  second stream source stole the voice at load and replay after `stop` was
  silent; `love.timer.getTime` counted whole seconds.
- lpp-vita, grounded in `luaSound.cpp`: a fractional volume raised
  (`luaL_checkinteger`), `play` reset the volume, `resume` started a duplicate
  track, and stop leaked a paused audio thread. Fractional font pixel sizes,
  which also raise there, are rounded.

**Cleanup**
- Removed dead code (`OneLua/font.lua`, the unreachable Live Area WIP, the
  `loadsound` alias) and comments that narrated history or cited task IDs.
- README, Implemented.md, AGENTS.md and the vendor notes rewritten against the
  current code.

### 2026-10-05, branch `feat/t7.7-psp-transforms`

**Features**
- The PSP runs on the real transform stack. `push`, `pop`, `translate`,
  `scale`, `rotate`, `applyTransform` and `transformPoint` were identity stubs
  there, so a game that places its scene through the stack (a camera, UI
  scaling) drew wrong on the highest-priority target only. Images, quads and
  primitives now all follow it.

**Fixes**
- OneLua Vita folded the stack into image draws two different wrong ways: with
  `scale(2)` and `translate(10, 0)` active, `draw(img, 5, 0)` landed at x=45
  and the same draw through a full-sheet quad at x=25, while a rectangle in
  the same frame (and LOVE) land on 30. Both paths now map the anchor as
  `p*S+O`, like primitives and every other backend.
- `intersectScissor` replaced the active scissor instead of shrinking it to
  the overlap, so a clipped panel inside a clipped window could draw outside
  its parent. It now intersects (disjoint rectangles give an empty scissor),
  on every backend through the shared transform surface.

**Refactor**
- The love.graphics transform and scissor surface is one shared file,
  `core/transformapi.lua`, instead of four near-identical backend copies. The
  3DS hardware scissor is the optional `lv1lua.gfx.applyScissor` hook.
- Tests: `tests/draw_transform_test.lua` checks that an image, a quad and a
  rectangle agree under the stack on PSP and OneLua Vita.

### 2026-10-03, branch `feat/t7.6-image-objects`

**Fixes**
- `newImage` returns a real Image object on every backend (`core/image.lua`).
  lpp-vita, the 3DS and the PSP handed the game the bare SDK handle (an integer
  on lpp-vita and lpp-3ds), so any Image method, including the
  `image:getWidth()` that anim8 and desAnim8 call, crashed on device; the PS3
  object had only the three size getters. The object carries the full LOVE
  Image/Texture surface: `type`/`typeOf`, size and pixel-size getters,
  `getFilter`/`setFilter` (native on lpp-vita through
  `Graphics.setImageFilters`), `getWrap`/`setWrap`, the texture queries and
  `release` (frees the texture on lpp-vita and the 3DS). Draws unwrap it with
  `lv1lua.core.texture`, so the SDK still receives its own handle.
- Tests: the lpp-vita mock now returns integer texture handles, as the console
  does, and `tests/image_test.lua` checks the Image surface and the native
  handle on all five backends.

### 2026-10-03, branch `fix/t7.5-native-grounding`

Native contracts re-checked against upstream source (lpp-vita, libvita2d,
lpp-3ds, sf2dlib).

**Fixes**
- lpp-vita: `Graphics.drawImageExtended` places the scaled sub-rect by its
  **centre** and rotates around it (libvita2d
  `draw_texture_part_scale_rotate_generic`), but the backend passed the
  top-left corner. Every quad draw (all spritesheet animation) and every rotated
  draw landed half its size up and to the left, and rotated around the wrong
  point. The centre is now derived from LOVE's pivot and origin
  (`lv1lua.util.spriteCentre`).
- lpp-vita: mirrored draws (`sx = -1` with `ox = w`, the usual flip idiom)
  applied the origin with `abs(scale)`, so the image landed a full width to the
  left; the scissor reject also rejected mirrored draws that were on screen.
  The origin and the scissor box now use the signed scale.
- lpp-vita: `drawImageExtended` reads `st_x` / `st_y` with
  `luaL_checkinteger`, which raises on Lua 5.3 for a fractional value, so
  `setTextureInset(0.5)` crashed the first quad draw. The inset now rounds
  inward to whole texels there (`lv1lua.core.insetQuadTexels`).
- Tests: `__checkInteger` in `mock_common.lua` encodes the Lua 5.3 integer rule;
  the lpp-vita mock applies it to the source origin.
- lpp-vita and 3DS: `Graphics.loadImage` returns the texture as an integer, so
  `newQuad(x, y, w, h, image)` took the handle for the sheet width. The image
  form is now told apart from `(sw, sh)` by the argument count, and the 3DS mock
  hands out integer handles like the console.
- 3DS: the T6.4 backend was written against a mock nobody had checked against
  lpp-3ds, and almost every native call differed. Rewritten against the player's
  own bindings:
  - `Graphics.*` draws only between `initBlend(TOP_SCREEN)` and `termBlend()`
    (`TOP_SCREEN` is `0`, not `1`), so the frame now opens and closes the GPU
    pass; draws outside `love.draw` are dropped with a warning instead of
    raising.
  - Primitives use lpp-vita's `(x1, x2, y1, y2, color)` order with no screen
    argument; `drawRect` / `fillCircle` do not exist (`fillEmptyRect` /
    `drawCircle`, integer radius).
  - `drawImageExtended` takes the texture tenth and the sprite centre, and it
    tints, so `setColor` now reaches every 3DS draw.
  - `Font.print` is `(font, x, y, text, color, screen)` into the CPU framebuffer:
    text is queued during the frame and printed after `termBlend` (otherwise the
    GPU transfer paints over it), positions are rounded to integers, and lines
    starting off screen are skipped instead of raising. Measuring uses
    `Font.measureText` (there is no `getTextWidth`).
  - `Sound` has no `open`, `stop`, volume or seek: sources open with
    `openWav` / `openOgg` / `openAiff` by extension, stop is a pause, and
    `play(handle, loop)` passes the looping flag.
  - Input reads `Controls.readCirclePad` (there is no `getCircleX`) with up as
    negative Y, and the face buttons take the PlayStation positions so
    `love.joystick` sees them (they were named `a`/`b`/`x`/`y`, which the
    gamepad map never matched).
  - `Timer.delay` does not exist; `sleep` spins on the timer.
  - Scissor is real on the GPU through `Graphics.setViewport`.
- 3DS file access: lpp-3ds rebinds `io.open/read/write/close` to handle-based
  `System.openFile` calls, so every `io.open` in the shared modules raised there.
  A small seam, `core/fileio.lua` (`open`, `loadfile`), now carries all file
  access; on every other backend it is the standard library, and
  `3DS/fileio.lua` implements it over `System.openFile` (truncating on `"w"`,
  which `FCREATE` alone does not, and finding directories by listing the
  parent). `require` and `love.filesystem.load` compile through it too.
- 3DS boot: lpp-3ds also boots `index.lua`, which hard-coded lpp-vita. It now
  detects the player by `TOP_SCREEN`, and takes `dataloc` from `romfs:/` (CIA)
  or `System.currentDirectory()` (.3dsx). Saves go to `/3ds/data/<identity>/`.
- `love.system` on the 3DS: battery level (PTMU 0-5) as a percentage, the CFG
  language index as a language code, native username.
- Capability table: the 3DS decodes WAV / OGG / AIFF (not MP3) on 24 NDSP
  channels.
- Tests: `tests/mock_platform.lua` inherited `__MODE` from whichever suite ran
  before it in `run_all`, so the "OneLua" suites could silently run under
  another backend; it is now always OneLua. The 3DS joined the globals,
  timestep, input, audio, system, capabilities, objects, filesystem and
  bootstrap suites.
- Docs: README, `Implemented.md` and `AGENTS.md` describe the 3DS backend, and
  the PS3 rows now match T6.6 (tier 2, real tiny3D draws and primitives).

### 2026-09-16, branch `fix/phase0-1-correctness`

Backend-independent sprite drawing and the desAnim8 rework.

**Fixes / features**
- lpp-vita `draw` now handles the quad form and rotation through the native
  `Graphics.drawImageExtended`, keeping `drawScaleImage` as the unrotated fast
  path (T2.1). SpriteBatch/Text objects that draw themselves are dispatched too.
- lpp-vita joined the shared software transform stack: translate/scale/rotate/
  push/pop/origin, applyTransform/replaceTransform and transformPoint compose
  into every draw; `setScissor` is enforced by rejecting draws whose box falls
  outside the region (T2.2).
- PSP `draw` gained a real quad sub-rect blit (source stays immutable; scale and
  flip reuse the cached copy). PS3 `draw` accepts a quad so quad-based libraries
  run, but ignores it and draws the whole surface (least-supported tier).
- `desAnim8` rewritten (T9.1): a modular, backend-independent library (Grid +
  Animation) that draws only through `love.graphics.draw(image, quad, …)`, with
  no reach into native image data. Adds per-frame durations, flipH/flipV, clone,
  pause/resume/gotoFrame, play-once with a one-shot completion callback, and a
  current-frame query. The old `desAnim8.new` single-strip constructor still
  works via a shim. Upstream `anim8` now runs on all four backends too.
- `polygon('fill', …)` actually fills (T4.2). A shared even-odd scanline
  rasteriser (`core/polyfill.lua`) replaces the convex-only centroid fan, so
  concave shapes fill correctly on OneLua, PSP and lpp-vita; each backend just
  supplies a one-row `fillSpan`. `ellipse`/`arc` fills ride the same path.
- Honest capabilities (T4.5): a central `core/capabilities.lua` records each
  backend's real caps, and `getSupported`/`getSystemLimits` now come from it on
  all four backends (lpp-vita and PS3 previously exposed neither). Reports
  `canvas=false`/`glsl3=false` everywhere, the true texture limit per backend
  (512 on OneLua/PSP/PS3, 1024 on lpp-vita), and a wrapper-internal
  `love._backend.features` table (transform/quaddraw/scissor/…) for the docs.
- Canvas documented honestly per backend (T4.3): `Implemented.md` and `README.md`
  now state that offscreen rendering is unsupported everywhere today
  (`canvas=false`), and record the concrete native path for each backend:
  lpp-vita/vita2d rendertarget bind (small upstream patch), PS3 tiny3D
  scene-to-texture surfaces (T6.6), OneLua none. Also refreshed stale README/
  Implemented notes (polygon fill, transforms, lpp-vita quad/line bugs) that the
  T2.1/T2.2/T4.2 work already resolved.

**Tests**
- `test_primitives` gained lpp-vita cases for the quad/rotation draw and the
  transform-stack + scissor behaviour.
- New `test_desanim8`: the library runs under all four backend mocks:
  integer-dt frame advance, independent `clone():flipH()`, one-shot play-once
  callback, and the source image is never resized.

---

### 2026-09-15, branch `fix/phase0-1-correctness`

Correctness work from `CODE_REVIEW.md` / `FIX_PLAN.md`, plus a modular
restructure. Every behavioural change landed with a test that fails before it
and passes after; the suite runs on lua5.1, lua5.4 and luajit.

**Fixes**
- Default font is a real Font object on all four backends, so `print` before
  any `setFont` no longer dies on nil arithmetic (#9).
- Real text metrics (#10): lpp-vita uses the native `Font.getTextWidth` (the
  "not exposed" comment was wrong), OneLua and PSP measure whole UTF-8 glyphs
  instead of bytes, and `printf` wraps and aligns on measured width. PS3 still
  estimates, but per glyph.
- `RandomGenerator` replaced with L'Ecuyer's combined generator (#11): the old
  LCG lost its low bits past 2^53 from the second draw on and ignored `seed2`.
  Output is now identical on lua5.1, lua5.4 and luajit.
- PSP `draw` no longer mutates the source image (#6, previously fixed only on
  the Vita path), and a negative scale mirrors properly instead of resizing to
  a negative width.
- `keypressed` / `keyreleased` are edge-triggered on every backend, with
  `isrepeat` and a working `setKeyRepeat`; OneLua used to fire every frame a
  button was held. The `dt` global leak in all three frame loops is gone.
- `love.math.noise` handles the 4th dimension, and loading it no longer
  reseeds Lua's global RNG.

**Structure**
- Each `love.*` module is now an entry point that loads one file per area:
  `OneLua/graphics/`, `OneLua/psp/`, `lpp-vita/graphics/`, `PS3/graphics/`,
  `math/`. The 1117-line OneLua graphics file and the 328-line PSP fork are
  gone.
- New `LOVE-WrapLua/core/`: `loader`, `util`, `transform`, `textwrap`, `input`,
  `runtime`, `config`, `modules`, `require`, `callbacks`. Backends share state
  through `lv1lua.gfx`, never through file-locals.
- `printf` on lpp-vita, PSP and PS3 now shares one wrap implementation, which
  also gained newline handling and correct treatment of a word wider than the
  wrap box.

**Tests**
- PSP went from no coverage to a tested backend (`__MODE = "PSP"`).
- New suites: `test_core` (util, transform stack, word wrap), `test_bootstrap`
  (loader, runtime, config), `test_text` (metrics across four backends),
  `test_input` (key edges and repeat, core plus all three loops).
- Mocks gained a drivable pad (lpp-vita, PS3), a touch panel (OneLua), and
  glyph-based text measuring, so a wrapper that measures bytes fails the suite.

**Known gaps after this work**
- PS3 draws whole surfaces only: no quad sub-rect, scale or rotation (Lua Player
  limit). Quad-based libraries run but render the full sheet there.
- PSP quad draw rotates the whole cached copy, so rotating a single frame of a
  packed sheet is imprecise; document per-frame sheets for rotated sprites.
- The GitHub CI runs are red for a billing lock on the account, not for a code
  failure.

---

- By Hipreme/MrcSnm:
### OneLua/PS_Vita Only
- Support most of love.graphics functions 
- touch.lua and mouse.lua added 
- Added command for resetting (Hold LEFT, UP, SQUARE, TRIANGLE, L and press R)
- Support for quads, global scale and offset
- Added printf function for right, left and center alignment
- Backwards WrapLua compatibility
- Now it supports love2d objects (Now you can call imageInstance:getWidth() etc)
- Added some do-nothing functions for not breaking code compatibility with desktop version
- Correctly replaced 'require' function
- Added callbacks onResume and onLiveArea

### Needing
- Rotated text
- Blend modes
- Shader support
- Tint blit for everything
- Better image.blit for quads


#### Known Issues
- Calling screen.textwidth(font, text, size) will make the font passed on the argument to blur, the current workaround is creating a clone e.g loading the same font 2 times and then using the guinea pig to get the text width
- Calling image.blit() for a resized image quad will mantain the texture size, the current workaround is loading a image copy with image.copyscale() for the size needed, it will cache this resized image until it's scale is changed, the problem is that it will lag a bit when caching, don't know to what extent this is possible, and doing scale animations with images from quad is really inusable
- The only supported audio that didn't crash the engine was mp3 at a 44100 sample rate, wav file didn't crash, but sounded strange, need more tests



#### OneLua Wrong Documentations
- screen.textheight -> Actually receiving (string) instead receiving (userdata, number), actually returning 20 no matter what, the Y offset = 18.5
- image.setfilter -> Actually receives a image and the 2 types (image, number, number), image, mag, min

##### EXTRA
- Tool for sending every type of file for Linux, called fastCurl, just call
```sh
./fastCurl.sh "filetype"
```
- Type only the filetype, without the ".", it will send recursively every "filetype" from the folder inside ./homebrew, it will send defaultly to ftp://192.168.15.19:1337/ux0:/ONELUAHP0/, change it to your needings, if you cancel while sending the files, enter in the directory of fastCurl and delete the cache .txt files
- Added a tool to convert your audio files recursively instantly, it just requires 'sox' command from shelll, you can find it here: http://sox.sourceforge.net/
- The usage is the same as fastCurl, it won't delete your original audio files, it will create a copy to the supported filetype to vita, the usage is the same and the filetype can be overridden to the "filetype" you specify, the default type is mp3
- A tool for deleting your audios, it is defaulted to only remove mp3 files, there is no confirm button, so take care 
