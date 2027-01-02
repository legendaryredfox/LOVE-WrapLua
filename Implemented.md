# LOVE-WrapLua: implemented API (LÖVE 11.5)

Columns: **OL** = OneLua on PS Vita, **PSP** = OneLua on PSP, **LPP** = lpp-vita,
**PS3** = PS3 Lua Player (tiny3D), **3DS** = lpp-3ds.

Support tiers (`love._backend.tier`): OL and PSP are tier 1 (supported), LPP and
PS3 tier 2 (partial; RPCS3 cannot run the PS3 build, so confirm it on hardware),
the 3DS tier 3 (experimental: grounded in the lpp-3ds sources, not yet run on a
console). See the README "Support tiers" table.

Legend: ✓ = LÖVE behaviour, **tracked** = the value is stored and read back but
does not reach the hardware, **stub** = callable, does nothing, **none** = not
defined, so calling it errors.

---

## Callbacks

| Callback | OL | PSP | LPP | PS3 | 3DS |
|---|---|---|---|---|---|
| love.load / update(dt) / draw | ✓ | ✓ | ✓ | ✓ | ✓ |
| love.keypressed(key, scancode, isrepeat), once per press | ✓ | ✓ | ✓ | ✓ | ✓ |
| love.keyreleased(key, scancode), once per release | ✓ | ✓ | ✓ | ✓ | ✓ |
| love.gamepadpressed / gamepadreleased | routed from the key callbacks when the game defines no keypressed / keyreleased; the d-pad arrives as `dpup` / `dpdown` / `dpleft` / `dpright` | same | same | same | same |
| love.textinput; on the native PSP backend the console's on-screen keyboard, one call per letter | ✓ on-screen keyboard | ✓ on-screen keyboard | ✓ IME, fires when it closes | stub | ✓ bottom-screen keyboard, fires when Enter is pressed |
| love.mousepressed / mousereleased / mousemoved | ✓ first finger, `istouch` true | ✓ on the native PSP backend, with the stick; none on OneLua | none | none | none |
| love.touchpressed / touchmoved / touchreleased | ✓ front panel | none | none | none | none |
| love.quit | ✓ returning true cancels the quit | ✓ (not for HOME) | ✓ | ✓ (an XMB exit or L3+R3 cannot be cancelled) | ✓ |
| love.threaderror | ✓ | ✓ | ✓ | ✓ | ✓ |
| love.lowmemory | ✓ when `lv1luaconf.lowmemory` (Lua heap in KB) is set; without a handler the wrapper collects garbage | same | same | same | same |
| love.focus / visible / resize / wheelmoved | stub | stub | stub | stub | stub |

---

## love (top level)

- `love.getVersion()` returns `11, 5, 0, "Mysterious Mysteries"`.
- `love._backend` is the capability record for the running backend
  (`core/capabilities.lua`): tier, limits, feature flags, emulator caveats.

---

## love.graphics

| Function | OL | PSP | LPP | PS3 | 3DS |
|---|---|---|---|---|---|
| newImage(filename) | ✓ warns above 512 | ✓ warns above 512 or not power-of-two | ✓ warns above 1024 | ✓ warns above 512 | ✓ warns above 1024 |
| newQuad(x, y, w, h, sw, sh or image) | ✓ | ✓ | ✓ | ✓ | ✓ |
| draw(drawable, x, y, r, sx, sy, ox, oy); the native PSP backend also takes `kx`, `ky`, or a Transform for all of them, here and in `print`, `printf`, `SpriteBatch:add` and `Text:add` | ✓ through a scaled, mirrored copy per sheet; the source is never resized or flipped | ✓ same as OL | ✓ `drawScaleImage` / `drawImageExtended` | ✓ tiny3D textured quad | ✓ `drawScaleImage` / `drawImageExtended` |
| draw(image, quad, ...) | ✓ sub-rect of that copy; a rotation turns the whole copy | ✓ same as OL | ✓ | ✓ quad UVs, mirroring swaps them | ✓ |
| setColor(r, g, b, a), **0 to 1** | ✓ tints whole images (`image.blittint`); quads take alpha only | ✓ same as OL | ✓ tints every draw | ✓ tints every draw (vertex colour) | ✓ tints every draw |
| getColor / setBackgroundColor / getBackgroundColor | ✓ | ✓ | ✓ | ✓ | ✓ |
| clear(...) | ✓ | ✓ | no-op (the frame loop clears) | no-op | no-op |
| setBlendMode / getBlendMode; every mode on the native PSP backend | tracked | ✓ `add` / `subtract` on whole images | tracked | ✓ all eight modes (`gfx.BlendFunction`) | tracked |
| isBlendModeSupported(mode) *(wrapper extension)* | ✓ | ✓ | ✓ | ✓ | ✓ |
| setLineWidth / getLineWidth | ✓ | ✓ | ✓ | ✓ thick lines | ✓ |
| setLineStyle / setLineJoin / setPointSize; the native PSP backend draws the join and the point size | tracked | tracked | tracked | tracked | tracked |
| newFont / setFont / getFont / setNewFont | ✓ TTF, cached per face and size | ✓ PGF system face, size varies | ✓ TTF | ✓ TTF (`gfx.FontAddTTF`), metrics estimated | ✓ TTF |
| print(text, x, y) | ✓ follows the transform stack; coloured text prints one segment per colour | ✓ | ✓ | ✓ | ✓ printed after the frame, always on top |
| printf(text, x, y, limit, align) | ✓ wrap, left / center / right; coloured text draws in the current colour | ✓ | ✓ | ✓ | ✓ |
| rectangle / circle / ellipse / arc / line / points | ✓ rounded corners (`rx`, `ry`, `segments`) are polygons | ✓ | ✓ | ✓ | ✓ |
| polygon(mode, vertices) | ✓ even-odd scanline fill; the shape's origin snaps to the nearest pixel (cached runs) | ✓ | ✓ | ✓ | ✓ |
| push / pop / origin / reset | ✓ `push("all")` saves the whole state | ✓ | ✓ | ✓ | ✓ |
| translate / scale / rotate | ✓ images, shapes and text; `rotate` does not rotate later positions | ✓ | ✓ | ✓ | ✓ |
| shear | ✓ shapes, lines and points; images and text move to the sheared origin | same | same | same | same |
| applyTransform / replaceTransform | ✓ translation, rotation, scale and shear along x | ✓ | ✓ | ✓ | ✓ |
| transformPoint / inverseTransformPoint | ✓ | ✓ | ✓ | ✓ | ✓ |
| setScissor / getScissor / intersectScissor | ✓ software reject (images and quads wholly outside are skipped) | ✓ GPU scissor | ✓ software reject | ✓ software reject (images and quads) | ✓ GPU scissor |
| stencil / setStencilTest / getStencilTest | stub | stub | stub | stub | stub |
| setDefaultFilter / getDefaultFilter | ✓ applied to new images and scaled copies | tracked | ✓ applied to new images | tracked | tracked |
| setTextureInset / getTextureInset *(wrapper extension)* | ✓ | ✓ | ✓ whole texels | none on the draw | ✓ whole texels |
| newCanvas / setCanvas / getCanvas | stub: draws go to the screen, drawing the Canvas does nothing | stub | stub | stub | stub |
| newShader / setShader / getShader | stub | stub | stub | stub | stub |
| newArrayImage / drawLayer / SpriteBatch:addLayer / setLayer | ✓ a texture per layer | ✓ | ✓ | ✓ | ✓ |
| newSpriteBatch | ✓ every method but `attachAttribute` | ✓ | ✓ | ✓ | ✓ |
| newText / newTextBatch | ✓ | ✓ | ✓ | ✓ | ✓ |
| newParticleSystem | ✓ every method of LÖVE 11 | ✓ | ✓ | ✓ | ✓ |
| newMesh | keeps and reads back everything, draws nothing | same | same | same | same |
| getDimensions / getWidth / getHeight | 960x544 | 480x272 | 960x544 | 720x480 | 400x240 |
| getSystemLimits / getSupported | ✓ from the capability table | ✓ | ✓ | ✓ | ✓ |
| getStats / getRendererInfo / isGammaCorrect / isActive / present | ✓ (stats are all zero) | ✓ | ✓ | ✓ | ✓ |
| captureScreenshot | stub | stub | ✓ file name only (`System.takeScreenshot`, format from the extension, PNG by default); a callback cannot be served | stub | stub |

The table's five columns are the Lua backends. The native PSP backend also draws canvases (`renderTo`, `Canvas:newImageData`, real alpha), stencils, both filters and the four wrap modes, `setColorMask` and culled meshes, and `getStats` counts there. It runs shaders that change colours (see Known limitations).

On the native PSP backend a SpriteBatch keeps its sprites in the engine, already placed, and drawing it does not enter Lua. So does
a Text with its glyphs; there `print`, `printf` and Text keep the colours of coloured text, wrapped too, and `printf` can justify.
The particles of a ParticleSystem live there too. On every backend a ParticleSystem holds at most the buffer size it was made with.

SpriteBatch, Text and ParticleSystem objects replay their draws inside the
transform of the call that draws them, so `draw(batch, x, y, r, sx, sy, ox, oy)`
places, turns and scales the whole object. ParticleSystem follows LÖVE 11's rules and
defaults (it starts active, with speed 0, centred on its image): up to 8 sizes and
colours, quads, emission areas, radial, tangential and linear acceleration, damping,
spin, relative rotation and insert mode. The colour multiplies the current colour, which is
restored after the draw. The Lua backends draw no shear.

### Font object methods

One shared Font implementation (`core/font.lua`); only measuring and loading
are native.

| Method | OL | PSP | LPP | PS3 | 3DS |
|---|---|---|---|---|---|
| getWidth(text) | ✓ `screen.textwidth` | ✓ `screen.textwidth` | ✓ `Font.getTextWidth` | estimate: glyphs × size × 0.6 | ✓ `Font.measureText` |
| getHeight / getBaseline / getAscent | the requested size | same | same | same | same |
| getDescent / getKerning / getDPIScale | 0 / 0 / 1; the native PSP backend answers the kerning | same | same | same | same |
| getLineHeight / setLineHeight | ✓ default 1.2, used by printf | same | same | same | same |
| getWrap(text, width) | ✓ | ✓ | ✓ | ✓ | ✓ |
| hasGlyph / getFilter / setFilter | tracked (`hasGlyph` is false only for code point 0) | same | same | same | same |
| setFallbacks | tracked: the fonts are checked and kept, glyphs are never drawn from them | same | same | same | same |
| type / typeOf / release | ✓ | ✓ | ✓ | ✓ | ✓ |

printf line spacing is `getHeight() * getLineHeight()` and wrapping is measured
with the font itself. Unlike LÖVE, getHeight is the requested size and the
default line height is 1.2, which together give roughly LÖVE's spacing.
The native PSP backend has LÖVE's own metrics: the size is that of the em, and heights, widths and kerning are whole pixels.

### Image object methods

`newImage` returns one shared Image object (`core/image.lua`) with the SDK's
texture inside; draws unwrap it. lpp-vita and lpp-3ds return textures as
integers, so a bare handle would raise on any method call.

| Method | All backends | Native where |
|---|---|---|
| type / typeOf | `"Image"`; also a Texture, Drawable and Object | |
| getWidth / getHeight / getDimensions | ✓ | |
| getPixelWidth / getPixelHeight / getPixelDimensions / getDPIScale | ✓ (`1`) | |
| getFilter / setFilter | ✓ starts at the default filter | OL: `image.setfilter`; LPP: `Graphics.setImageFilters`; elsewhere tracked |
| getWrap / setWrap | tracked | no SDK samples outside a quad |
| getMipmapFilter / setMipmapFilter | no mipmaps (`nil` / no-op); ✓ on the native PSP backend | |
| getTextureType / getFormat / isCompressed / isReadable / getMipmapCount | `"2d"` / `"rgba8"` / false / true / 1; the real format and mipmaps on the native PSP backend | |
| replacePixels | no-op; whole or in part on the native PSP backend | |
| release | ✓ true once | LPP and 3DS free the texture (`Graphics.freeImage`) |

---

## love.timer

| Function | All backends |
|---|---|
| getTime | ✓ (PS3 has no timer: the frame clock, advancing by each frame's dt) |
| getDelta | ✓ the fixed update slice `love.update` was called with |
| getFPS / getAverageDelta | ✓ the measured render rate over the last 30 frames |
| sleep | ✓ (busy-waits where the SDK has no delay call: 3DS, older lpp-vita) |
| step | ✓ the last frame time; the main loop does the measuring |

Updates run on a shared fixed-timestep accumulator (`core/timestep.lua`):
`love.update` is called in `1/lv1luaconf.updaterate` slices (default 60 per
second), the leftover time carries into the next frame, and
`lv1luaconf.maxframeskip` (default 5) caps the catch-up after a stall.
`updaterate = "variable"` restores desktop LÖVE's one update per frame. The PS3
assumes one slice per frame.

---

## love.keyboard

| Function | All backends |
|---|---|
| isDown(key, ...) / isScancodeDown | ✓ true when any of the keys is down |
| hasKeyRepeat / setKeyRepeat | ✓ off by default; repeats after 0.4 s, then every 0.05 s |
| getKeyFromScancode / getScancodeFromKey | identity (no scancodes on a pad) |
| showTextInput / setTextInput | ✓ on OL, PSP, LPP and 3DS (the 3DS keyboard fills the bottom screen and takes `text` as its starting string, no header); stub on PS3 |
| hasTextInput | `false` |

On the native PSP backend the pad is a keyboard for games that do not use a gamepad (the table is in the README, `lv1luaconf.keys` changes it).
There `setTextInput(true)` opens the console's on-screen keyboard after the frame, `hasTextInput` is true until it closes, and only the key pressed last repeats.

---

## love.audio

One shared Source (`core/audio.lua`); each backend supplies only native hooks.

| Function | OL / PSP | LPP | PS3 | 3DS |
|---|---|---|---|---|
| newSource(file, type), also of a SoundData, Decoder, File or FileData | ✓ MP3; other extensions are mapped to `.mp3` | ✓ | ✓ `stream` only; a `static` source loads nothing | ✓ WAV, OGG, AIFF |
| play / stop / pause (one source, several, or a list; none means all) | ✓ | ✓ | ✓ | ✓ |
| getVolume / setVolume (master) | ✓ | ✓ | ✓ | tracked |
| getActiveSourceCount / getSourceCount | ✓ | ✓ | ✓ | ✓ |
| newQueueableSource | silent, takes nothing | same | same | same |
| isEffectsSupported / listener API | `false` / kept | same | same | same |
| Simultaneous voices | 2 (one static, one stream) | 8 | 1 (the last stream played holds it) | 24 |

The **native PSP backend** mixes 24 voices in its engine: `.mp3` files (static or streamed), SoundData, WAV files and queueable Sources, with pitch, seek,
volume limits, the place, cone and speed of mono Sources, every distance model, and filters, at the levels desktop LÖVE plays them. No effects (reverb,
chorus, ...) and no recording.

## love.sound

Shared (`sound.lua`), in Lua; the native PSP backend keeps the samples in C (`native/src/sound.c`).

| Function | Notes |
|---|---|
| newSoundData(samples, rate, bits, channels) | ✓ 8 and 16 bits; every sample that is not silent takes a table slot on the Lua backends |
| newSoundData(file, FileData or Decoder), newDecoder | WAV (8, 16, 24, 32 bits, floats) everywhere; MP3 on the native PSP backend, where a `.ogg` or `.wav` name reads its `.mp3`. No Ogg, FLAC or tracker files |
| SoundData | all methods; `getPointer` gives `nil` |
| Decoder | all methods |

### Source object methods

| Method | Notes |
|---|---|
| play | LÖVE 11: does nothing on a playing source, resumes a paused one |
| stop | rewinds; on LPP the track is closed and reopened, because the SDK has no stop |
| pause / resume | ✓ (`resume` is kept although LÖVE 11 dropped it) |
| isPlaying / isPaused / isStopped | ✓ |
| setVolume / getVolume | ✓ 0 to 1, scaled by the master volume; 3DS tracked only |
| setLooping / isLooping | ✓ |
| tell(unit) / seek(position, unit) | timed from `love.timer.getTime`; no SDK here reports or moves a playback position, so `seek` moves only the reported one |
| setPitch / getPitch | tracked and applied to the timed position |
| getDuration | native where exposed, else read from a WAV header, else 0 |
| clone | ✓ copies volume, pitch and looping |
| release | ✓ frees the native track where the SDK can (LPP) and forgets the source |
| setPosition, setVelocity, setDirection, setCone, setRelative, setAttenuationDistances, setRolloff, setAirAbsorption, setVolumeLimits, setFilter, setEffect and their getters | kept and read back, heard only on the native PSP backend (`setEffect` nowhere) |
| queue / getFreeBufferCount | of a queueable Source: `false` and 0, but for the native PSP backend; `queue` raises for other Sources |
| type / typeOf / getType | ✓ |

---

## love.filesystem

| Function | Notes |
|---|---|
| read / write / append | ✓ save directory first, then the game directory; `write`/`append` make missing parent folders; a leading `/` names the same file |
| lines | ✓ raises for a missing file; strips `\n` and `\r\n`, no empty line after a final newline |
| load | ✓ raises `Syntax error: ...` for a file that is not Lua |
| getInfo(file, filtertype, info) | ✓ real `size`; `type` tells file from directory; `modtime` is the file date on the native PSP backend, 0 elsewhere (no other SDK exposes one) |
| isFile / isDirectory | ✓ |
| remove / createDirectory | ✓ `remove` leaves a folder that is not empty; `createDirectory` makes every missing level |
| getDirectoryItems | ✓ merges the game and save directories, sorted, no duplicates |
| newFile(name, mode) | ✓ opens straight away when a mode is given (`nil`, error when it cannot); File has `open`, `close`, `read`, `write`, `lines`, `seek`, `tell`, `isEOF`, `getSize`, `flush`, `getMode`, `setBuffer`; a closed File opens itself for `read` and `lines`; open handles are closed at `love.event.quit` |
| newFileData | ✓ `(contents, name)` or `(path)`, which reads the file |
| getIdentity / setIdentity | ✓ |
| getSaveDirectory / getUserDirectory / getAppdataDirectory | ✓ |
| getWorkingDirectory / getRealDirectory / getSourceBaseDirectory / getSource | ✓ |
| getRequirePath / setRequirePath / getCRequirePath / setCRequirePath | `require` follows the Lua path through `love.filesystem`; the C path is stored only |
| mount / unmount | ✓ directories and zip archives (looked up in the save folder, then the game folder), or an archive as a Data; no encrypted files. SDK calls cannot open a file inside an archive: images, fonts and sounds load from one on the native PSP backend only |
| exists / getSize / getLastModified / isSymlink | ✓ the older names LÖVE 11 keeps |
| isFused | `true` |

Lookups are cached: the game directory (read-only) for good, the save directory until this module writes,
appends, removes, creates a directory, opens or writes a `File` for writing, or the identity changes. A file
another program puts into the save directory after it was looked up is not seen; `lv1lua.core.dropFilesystemCache()`
forgets every save answer.

Save locations: Vita `ux0:/data/<identity>/savedata/`, 3DS
`/3ds/data/<identity>/`, PSP `ms0:/PSP/GAME/LOVE-WrapLua/savedata/`, PS3
`<game folder>/savedata/`, native PSP `save/` beside the EBOOT. On the Vita and 3DS `setIdentity` moves the save
directory; the PSP and PS3 keep one folder beside the game.

---

## love.math

| Function | Notes |
|---|---|
| random / setRandomSeed / getRandomSeed | ✓ native PSP backend: LÖVE's generator, the same numbers as on a PC. Elsewhere an own L'Ecuyer generator (not Lua's `math.random`), the same stream on every Lua version; both seed words are used |
| randomNormal | ✓ Box-Muller |
| newRandomGenerator | ✓ `getState` returns LÖVE's `"0x..."` on the native PSP backend, both words as `"s1,s2"` elsewhere |
| getRandomState / setRandomState | ✓ |
| noise(x, y, z, w) | ✓ LÖVE's values: simplex noise for one and two numbers, Perlin noise for three and four |
| newTransform | ✓ full 2D affine, `inverse` |
| newBezierCurve | ✓ every method, the same points as LÖVE 11.5 |
| isConvex / triangulate | ✓ (ear clipping) |
| colorFromBytes / colorToBytes / gammaToLinear / linearToGamma | ✓ |

---

## love.window

Every function exists. The window is always fullscreen at the console's
resolution, so `setMode` and `setFullscreen` change nothing and `getMode`
reports the fixed mode.

The native PSP backend gives a game the window size it asks for, in `conf.lua` or with `setMode`, `updateMode` and `setFullscreen`, and draws it to
fit the screen (see "Window size" in `README.md`). A window that is `resizable` or fills the desktop is 480x272, and `love.resize` tells the game.
`getDPIScale` is always 1. An ImageData of the screen or of a canvas has a pixel for each unit, repeated where the screen has fewer.

---

## love.joystick

One virtual gamepad, filled every frame by the backend. The native PSP backend uses the same module: the stick is
axes 1 and 2, the d-pad hat 1, and the gamepad events carry the joystick `getJoysticks` returns.

| Function | Notes |
|---|---|
| getJoysticks / getJoystickCount | one controller |
| Joystick:getAxis / getAxes | ✓ left and right stick (3DS: circle pad only) |
| Joystick:isDown / isGamepadDown | ✓ |
| Joystick:getGamepadAxis | ✓ leftx / lefty / rightx / righty |
| Joystick:getHat | ✓ the d-pad |
| Joystick:getName / getID | ✓ |
| Joystick:isVibrationSupported / setVibration / getVibration | `true`, `Controls.rumble` (one strength: the larger intensity; only a DualShock 4 has a motor) on lpp-vita; `false` and ignored elsewhere |

---

## love.data

| Function | Notes |
|---|---|
| encode / decode | ✓ base64 and hex; the `"data"` container returns a ByteData |
| hash | ✓ md5, sha1, sha224, sha256, sha384, sha512 (vendored sha2.lua; C on the native PSP backend), raw digest |
| compress / decompress | ✓ native PSP backend: `zlib`, `gzip`, `deflate` and `lz4` in C, read by desktop LÖVE and the other way round. Elsewhere `zlib` and `deflate` (vendored LibDeflate); `gzip` and `lz4` fall back to deflate, which only this wrapper reads back. The container `"data"` gives a CompressedData; damaged data raises |
| newByteData / newDataView / getSize | ✓ offset and size, `clone`; there is no memory behind `getPointer` |
| pack / unpack / getPackedSize | ✓ on every runtime: `string.pack` where it exists, `data/pack.lua` on Lua 5.1 and LuaJIT; `getPackedSize` refuses `s` and `z` |

---

## love.physics (native PSP backend)

LÖVE 11.5's own module and Box2D, compiled into the engine, so every function and method is there and answers what LÖVE answers: worlds,
bodies, fixtures, the four shape kinds, the eleven joints, contacts, callbacks, filters, ray casts and box queries. Other backends have no
`love.physics` (it is `nil`, as in a LÖVE built without the module): no other SDK here takes C++ code.

| Function | Notes |
|---|---|
| World:update | 60 boxes in a pile take 1.9 ms a step in PPSSPP, 60 balls 1.0 ms; a real PSP is slower. Sleeping bodies cost almost nothing |
| World:update(dt, velocityiterations, positioniterations) | ✓ the default is 8 and 3; fewer are cheaper |
| World:setContactFilter() | ✓ without an argument it removes the filter |
| getBodyList and the other old names | ✓ without the deprecation notice |

A failed Box2D assertion is a Lua error with its text, where LÖVE says `C++ exception` for some.

---

## love.touch / love.mouse

The front panel of the Vita (OneLua) is the pointer, whatever the button layout. On the native PSP backend it is the stick, for games that use the
mouse and not the gamepad (README, "Input model"). Elsewhere `isDown` is `false` and the position is the one the game set.

| Function | Notes |
|---|---|
| love.touch.getTouches / getPosition(id) / getPressure(id) | ✓ front panel; an id that is not down reads `0, 0` |
| love.mouse.getX / getY / getPosition | ✓ the last position of the first finger |
| love.mouse.isDown(button) | ✓ the first finger is button 1 |
| love.mouse.setVisible / setGrabbed / setRelativeMode / setCursor and their getters, getSystemCursor, newCursor | kept and read back, no cursor is drawn (`isCursorSupported` is `false`) |

On the native PSP backend the cursor is drawn (`isCursorSupported` is `true`), with the picture of `newCursor` or an arrow for every system
cursor; it is not in screenshots. `mousepressed` counts clicks as LÖVE does, `setPosition` sends a `mousemoved` without distance, and
`setRelativeMode(true)` hides the cursor and goes on at the edge of the window. `love.handlers` lists LÖVE's callbacks there.

---

## love.system

| Function | Notes |
|---|---|
| getOS | `"LOVE-WrapLua"` |
| getLanguage | ✓ native on OL (`os.language`), LPP and 3DS; `"en"` elsewhere |
| getUsername | ✓ native on OL (`os.nick`), LPP and 3DS; `""` elsewhere |
| getProcessorCount | from the capability table: Vita 4, PSP 1, PS3 2, 3DS 2 |
| getPowerInfo | ✓ native on LPP and 3DS (3DS in 20% steps); `"nobattery"` on PS3; `"unknown"` on OneLua; the native PSP backend reads the battery |
| setClipboardText / getClipboardText | process-local |
| openURL / vibrate / hasBackgroundMusic | `false` / no-op / `false` |

---

## love.thread

`newThread(file or source)`, `getChannel`, `newChannel`, `getThread`,
`getThreads`; Channel `push`, `pop`, `peek`, `clear`, `hasRead`, `getCount`,
`supply`, `demand`, `performAtomic`.

**Cooperative coroutines.** There is no OS threading here: `start(...)` runs
the thread on a coroutine (its arguments forwarded) until it yields or ends,
and the main loop resumes every running thread once per frame. Inside a
thread, `Channel:demand` yields until a value arrives and `Channel:supply`
until its value is read (both honour a timeout). On the main thread they and
`Thread:wait` run the threads until that happens, and return when no thread is
left that could bring it about, where LÖVE would wait for ever.
`love.timer.sleep` inside a thread yields until the time is over on the native
PSP backend only; elsewhere it sleeps the whole app. There a thread that
computes for long also stops after 8 ms and goes on in the next frame. `push` returns an id for `hasRead(id)` and copies plain tables, as LÖVE
does. A thread's globals stay in the thread. An
error in its body is caught: `getError` returns it and `love.threaderror` is
called. Every backend uses this module, the native PSP one included.

---

## love.event

`quit(restart)` asks `love.quit` first (true cancels), closes every open
`newFile` handle so saves are flushed, then leaves through the SDK's own exit.
`"restart"` relaunches on OneLua and lpp-vita, and starts the game over on the native PSP backend.

---

## Nintendo 3DS notes (lpp-3ds)

Written against the lpp-3ds sources (`source/lua*.cpp`) and sf2dlib, which
`Graphics.*` wraps; `tests/mock_3ds.lua` raises wherever the real binding raises.

| Area | Note |
|---|---|
| Screen | top screen only, 400x240; `Graphics.initBlend(TOP_SCREEN)` each frame |
| Draw | `drawScaleImage` (top-left) unrotated, `drawImageExtended` (centre-placed, texture tenth) otherwise |
| Primitives | `fillRect` / `fillEmptyRect` / `drawLine` take `(x1, x2, y1, y2, color)`; `drawCircle` takes an integer radius |
| Text | `Font.print` writes the CPU framebuffer after the GPU frame, so text is always on top; a line starting off screen (past 400x227) is skipped because the binding raises there |
| Draws outside love.draw | dropped with one warning: the GPU accepts draws only inside the frame |
| Audio | `Sound.openWav` / `openOgg` / `openAiff`; no MP3, no stop (a pause), no volume, pitch or seek |
| Files | lpp-3ds replaces `io.open/read/write/close`, so every file goes through `3DS/fileio.lua` |
| Input | A/B/X/Y take the PlayStation positions (A is the confirm slot under the default layout); the circle pad is the left stick |
| Quit | flushes files, `Sound.term`, `Graphics.term`, then `System.exit` |

---

## Emulator and renderer caveats

Emulators are a development convenience, not a validation target. Each backend
records its usual emulator and the areas it gets wrong in
`love._backend.emulator` and `love._backend.rendersensitive`
(`blendmode`, `framebufferread`, `texturefilter`, `savepersistence`).

| Backend | Emulator | Renderer-sensitive |
|---|---|---|
| OL, LPP | Vita3K | blendmode, framebufferread, savepersistence |
| PSP | PPSSPP | texturefilter, framebufferread |
| PS3 | RPCS3 (homebrew loading unreliable) | all four |
| 3DS | Citra / Azahar | blendmode, framebufferread, savepersistence |

- **Vita3K:** programmable blend and framebuffer reads are inaccurate and vary
  between OpenGL, Vulkan and MoltenVK (Vita3K #4109, #422); writes can be lost
  when the emulator closes (#3918, #3659).
- **PPSSPP:** linear filtering bleeds a row of texels from the far edge of a
  quad (#14977); framebuffer and texture sizing can differ from hardware (#3085).
  Use `love.graphics.setTextureInset(0.5)` or nearest filtering.
- **RPCS3:** homebrew loading is minimal (#18997), so the PS3 backend cannot be
  validated there.

---

## Known limitations

- **Canvas** is unsupported on the Lua backends (`getSupported().canvas` is false): `renderTo`
  draws to the screen and drawing the Canvas does nothing. Native paths exist:
  vita2d has rendertarget textures with no Lua binding in lpp-vita (a small
  upstream patch), tiny3D has scene-to-texture surfaces; OneLua exposes none.
- The **native PSP backend** runs on a real PSP-3000 (Balatro, silent build, 2026-12-23). `love.window.setMode` vsync is always on there: flips
  wait for the vertical sync.
- **Shader** is a stub on the Lua backends. The native PSP backend draws **shaders that change colours**: greyscale, flash, tint, palette swap
  (also from a second image), hue, colour matrices, `discard`. The PSP has no shaders: `core/glsl.lua` reads the GLSL and `native/src/shader.c`
  runs it on the CPU over the 16 or 256 colours of the texture's palette, once for each set of uniforms and vertex colour. Works for images,
  text, shapes, SpriteBatch, particles and Mesh.
  - An image with more than 256 colours is drawn from a copy reduced to 256, made the first time (it takes a moment and a quarter of the image's memory).
  - A canvas is drawn once for its alpha and once for each channel, which takes a shader that is a sum of what red, green and blue give
    (greyscale, inversion, tint, matrices), and the blend modes `alpha`, `add`, `subtract`, `replace`.
  - A pixel read from a displaced place is read in place: a heat haze stands still, an outline is not drawn, a blur does nothing.
  - Nothing changes, and `Shader:getWarnings()` and `psp_log.txt` say why, with a shader whose result depends on the position (gradients, vignettes, noise),
    vertex shaders, loops of unknown length, structures and compressed images. `newShader` does not raise for code it cannot read.
- **Mesh** takes any vertex format, attached attributes, a vertex map, a draw range and the four draw modes on every
  backend, but only the native PSP backend draws it (`native.draw_mesh`: position, texture coordinates and colour; single-tile textures up to
  512x512). No other SDK here gives Lua arbitrary vertices.
- **Start and errors**, native PSP backend: `conf.lua`, `main.lua`, `love.run`, `love.errorhandler` and `love.errhand` work as in LÖVE's own
  `boot.lua`. A game without a handler, or with one that fails, gets a screen with the error and its traceback. HOME sends `quit`, so `love.quit` can
  save, for five seconds at most; it cannot cancel. `t.identity` is what `getIdentity` answers, but there is one save folder, beside the EBOOT. `t.modules` is not read.
- **`print` and `io.write`**, native PSP backend: lines of `psp_log.txt`, beside the EBOOT. On a console they are written when the game ends or fails, the last
  thousand of them, because a write to the Memory Stick stops the game for a moment. After a freeze or a power-off they are lost. `io.stdout:write` goes nowhere.
- **The Lua of the native PSP backend** is 5.1 with what LuaJIT adds and turns on by default: `goto`, `load` with text, a mode and an environment, `xpcall` with
  arguments, `\x` `\z` `\u{}`, `table.move` and the rest of its list (`tests/native_psp/language_cases.lua`). Not there: 64-bit and complex literals (`1LL`, `2i`),
  `string.buffer`, a yield from inside the iterator of a `for` or from a metamethod. An unknown escape such as `"\q"` is taken as the letter, where LuaJIT refuses it.
  Numbers are single precision: whole numbers are exact up to 16777216.
- **Around `love`**, native PSP backend: `io.open` for reading and `io.lines` also look in the game folder, and `debug.getregistry()` has the class of
  every kind of object (`ImageData`, `SpriteBatch`, ...), where libraries add methods.
- **`love.physics`** exists only on the native PSP backend, where LÖVE's Box2D is part of the engine. Elsewhere it is `nil`.
- **Not there on any backend**: `love.video`, cube and volume images.
- **Compressed images** (`love.image.newCompressedData`, `isCompressed`, `newImage`) exist only on the native PSP backend: DDS files, drawn when they hold
  DXT1, DXT3 or DXT5. ImageMagick writes one with `convert a.png -define dds:compression=dxt5 a.dds`. No KTX, PKM, PVR or ASTC files. The GPU does not
  fill the low bits of their colours, so white is 248 and full DXT3 alpha 240.
- **Canvases of the native PSP backend** are RGBA with 4 bytes per pixel. The GPU draws into video memory only, where 960 KB are free next to the
  screen: a canvas must fit there by itself, with its width rounded up to a multiple of 64 and neither side over 1024 (640x360 fits, 640x480
  does not). One that is too large draws nothing, and what a game draws to it goes to the target before it; `psp_log.txt` says so. Any number of canvases
  works: those that do not fit at the moment wait in RAM and move back when they are drawn to. That copies 546 KB for one of 480x272, so
  a game that draws to few canvases per frame is faster.
- **Stencils in a canvas** (`setCanvas({ canvas, stencil = true })`) use the depth buffer. "increment" and "decrement" step from the greatest value in
  the whole stencil, "invert" writes 255: right for shapes inside each other, not for shapes that only overlap. The depth buffer takes 2 bytes per
  pixel of the same 960 KB: without room for it (480x300 has it, 640x360 has not) nothing is cut.
- **Mipmaps** exist only on the native PSP backend, for images and array images. One level is drawn, the closest: `"linear"` between
  levels works as `"nearest"`. Not used by a Mesh, and not made for a Canvas. They cost memory: a third more for an image
  without a palette, up to two thirds more for one of 16 colours. The mipmaps of an image with at most 256 colours have 256 at most too, the closest ones.
- **`drawInstanced`** draws the mesh as often as asked, every instance in the same place: telling them apart takes a vertex shader.
- **BMFont files** (`newFont("font.fnt")`), **`Font:setFallbacks`** and **`love.font`** exist only on the native PSP backend. The pages of a BMFont
  become one image. A font takes up to 8 fallbacks, of its own kind. `GlyphData` comes from stb_truetype, whose edges differ from FreeType's
  by a pixel at times.
- **ImageFont** exists only on the native PSP backend (`love.graphics.newImageFont` from a filename, an Image or an
  ImageData; `native.font_image` finds the glyph columns from the top row, whose first pixel is the spacer colour). It works wherever a
  font file does: `printf`, `"justify"`, coloured text, `Text`, `setLineHeight`. Spacer
  coloured pixels below the top row are drawn as they are, not made transparent, and an unknown character has no glyph.
  `ImageData` works there for files (PNG, JPEG, BMP, TGA; also from a File or a Data), RGBA bytes and blank images: `love.image.newImageData(w, h)`, `getPixel`, `setPixel`, `mapPixel`, and `newImage(imageData)`, which uploads a copy, so later edits do not change the Image. Four bytes per pixel, in the engine (`native/src/pixels.c`). `clone`, `paste` (clipped to both images) and `getFormat` (always `rgba8`), `getString` (RGBA bytes) and `encode("png", filename)` work; `encode` goes through `native.png_encode` (C, zlib) and accepts only `png`. `love.graphics.captureScreenshot(filename | callback)` also exists there: at the next `present` it reads the finished frame from VRAM (`native.screen_rgba`, after `sceDisplayGetFrameBuf` names the displayed buffer), then writes a PNG to the save directory or hands the callback an ImageData; a `Channel` target is not supported. Verified only in PPSSPP with its software renderer on: the hardware renderer does not write frames back to emulated VRAM, so a CPU read there returns stale frames.
- **Rotation** in the transform stack turns what is drawn but not the positions
  that follow it: the stack keeps an offset, a 2x2 matrix (scale and shear) and an angle per level.
  `shear` slants shapes, lines and points; images and text only move.
- **OneLua** (Vita and PSP) draws a scaled or mirrored image from a copy built
  once per sheet and scale; a rotated quad turns that whole copy, and a quad's
  tint is alpha only.
- **Texture limits:** `newImage` / `newQuad` warn (once per problem, through
  `lv1lua.warn` if set) when a sheet is over the backend's `texturesize` or, on
  the PSP, not a power of two. Split or pad the sheet.
- **Quad edge-bleed:** `love.graphics.setTextureInset(px)` (a wrapper extension,
  default 0) shrinks each quad's source rect by `px` texels per side. lpp-vita
  and lpp-3ds read the source origin as an integer, so there it rounds inward to
  whole texels.
- **Audio:** OneLua plays two voices at once, the PS3 one stream; positions and
  pitch are timed in software.
- **love.data:** hashing and compression are pure Lua and slow on device; cache
  the results. The native PSP backend hashes, and compresses zlib strings, in C.
- **Colour** is 0 to 1, as in LÖVE 11: code written for 0 to 255 must change.
