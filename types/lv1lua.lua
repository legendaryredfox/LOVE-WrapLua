---@meta

-- Names that exist only in LOVE-WrapLua. The LÖVE 11 API itself comes from the love2d library
-- (`workspace.library` in .luarc.json); a wrapped function keeps that signature.

---@class lv1luaconf
---@field keyconf? "XB"|"XBA"|"PS"|"SE" Face button layout. Unknown values fall back to "XB" with a warning.
---@field imgscale? boolean Downscale images for small screens.
---@field resscale? boolean Downscale the whole resolution for small screens.
---@field updaterate? number|"variable" Fixed update rate in Hz, or "variable" for one update per frame.
---@field maxframeskip? integer Most update slices one frame may run. Default 5.
---@field frameskip? integer Most love.draw calls skipped in a row while love.update is behind. Default 0.
---@field rotatesnap? number Degrees below which a turn is drawn upright.
---@field lowmemory? number Lua heap in KB past which love.lowmemory is called. Off by default.
lv1luaconf = {}

---@class lv1lua.Core
---@field step fun(elapsed: number): integer Called once per frame by a backend's whileloop; returns the update slices run.
---@field shouldDraw fun(): boolean Asked before each love.draw (frameskip).
---@field getFPS fun(): number
---@field getAverageDelta fun(): number
---@field polygonCacheStats fun(): {hit: integer, miss: integer, skipped: integer}
---@field pumpTextInput? fun() 3DS only: shows the keyboard while it is open.
---@field tickVibration? fun(elapsed: number) Stops a timed vibration.
---@field resolvePath fun(file: string): string|nil Real path of a game-relative name: the save folder first, then mounts and the game folder.
---@field dropFilesystemCache fun() Forgets every cached save-folder answer.
---@field saveGraphics fun(): table The love.graphics state push("all") saves (core/savestate.lua).
---@field restoreGraphics fun(saved: table)
---@field closeOpenFiles fun() Closes every newFile handle still open (love.event.quit).

---@class lv1lua.Gfx
---@field transform table The software transform stack (core/transform.lua).
---@field lineWidth number
---@field lineStyle? "smooth"|"rough"
---@field lineJoin? "none"|"miter"|"bevel"
---@field pointSize? number
---@field scale number Display scale of the backend.
---@field applyScissor? fun(force?: boolean) Present when the backend clips on the GPU.
---@field scissorRejects fun(x: number, y: number, w: number, h: number): boolean
---@field beginFrame? fun() 3DS: opens the GPU frame.
---@field endFrame? fun() 3DS: closes the GPU frame and prints the deferred text.
---@field flushText? fun() 3DS: prints the text queued during the frame.
---@field takeScreenshot? fun() lpp-vita only.
---@field pendingShot? {path: string, format: integer} lpp-vita only.

---@class lv1lua.FileIO
---@field open fun(path: string, mode: string): file*|nil, string?
---@field loadfile fun(path: string): function|nil, string?
---@field exists? fun(path: string): boolean
---@field isDir? fun(path: string): boolean
---@field list? fun(dir: string): string[]|nil
---@field mkdir? fun(path: string): boolean
---@field remove? fun(path: string): boolean
---@field stat? fun(path: string): ("file"|"directory")|nil, number?, number? Kind, size and modtime in one call.
---@field saveDirectory? fun(identity: string): string The save folder for an identity.

---@class lv1lua.ThreadHooks
---@field accept? fun(code: string|nil): boolean Return false to skip the thread (code is nil for a file only love.filesystem.load can read).
---@field started? fun(co: thread, thread: table) Sees each thread's coroutine.
---@field failed? fun(thread: table, err: string) Sees each thread error before love.threaderror does.

---@class lv1lua
---@field mode "OneLua"|"lpp-vita"|"PS3"|"3DS"
---@field isPSP boolean True when OneLua runs on a PSP.
---@field dataloc string Prefix of every asset path.
---@field saveloc string Save directory.
---@field screenWidth integer
---@field screenHeight integer
---@field running boolean
---@field dt number The fixed slice the current love.update was called with.
---@field frameDelta number The real frame time.
---@field keyset string[] Face and shoulder button names: circle, cross, triangle, square, L, R.
---@field joystickState {axes: number[], buttons: boolean[], hats: string[]}
---@field current table Active graphics state: font, color, colorRGBA, bgcolor, canvas, blendMode.
---@field gfx lv1lua.Gfx
---@field core lv1lua.Core
---@field util table
---@field fileio? lv1lua.FileIO File seam (3DS rebinds io; the native PSP backend answers through its C calls).
---@field threadHooks? lv1lua.ThreadHooks Backend hooks love.thread reads when a thread starts.
---@field noisePermutation? integer[] The table of love.math.noise, entries 0 to 511, for a backend that computes the noise itself.
---@field draw fun() Defined by a backend's whileloop: one frame of love.draw.
---@field update fun() Defined by a backend's whileloop: the fixed update slices.
---@field updatecontrols fun() Defined by a backend's whileloop: samples the pad.
---@field warn? fun(msg: string) Warning sink; override it to route warnings elsewhere.
---@field rumble? fun(strength: integer) Set by a backend whose SDK has a rumble call (0..255).
---@field exists fun(path: string): boolean
---@field load fun(path: string)
---@field loadOnce fun(path: string)
lv1lua = {}
