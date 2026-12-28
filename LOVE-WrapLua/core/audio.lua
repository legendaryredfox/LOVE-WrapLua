-- Shared love.audio: one Source object over per-backend native hooks.
--
-- The native part is a hook table the backend installs on
-- `lv1lua.audio.hooks` before loading this file:
--
--   resolve(name) -> path        game-relative name to the path the SDK wants
--   load(path, sourcetype)       native handle (nil = the backend cannot load it)
--   play(src) / stop(src) / pause(src) / resume(src)
--   release(src)                 optional: free the native handle
--   setVolume(src, v)            v is LOVE's 0-1; the backend scales it
--   getVolume(src) -> v          0-1, or nil to use the tracked value
--   isPlaying(src) -> bool       or nil to use the tracked value
--   setLooping(src, bool)        optional
--   seek(src, seconds)           optional; without it seeking only moves the
--                                reported position, see Source:seek
--   tell(src) -> seconds         optional; without it the position is timed
--   duration(src) -> seconds     optional; without it a WAV header is read
--   setPitch(src, p)             optional; tracked either way
--
-- Position: no SDK here reports a playback position, so it is timed from
-- love.timer.getTime() across play/pause/resume/seek. That is accurate for a
-- stream playing straight through, which is what a music-sync game needs.

lv1lua.audio = lv1lua.audio or {}
local hooks  = lv1lua.audio.hooks or {}
lv1lua.audio.hooks = hooks

local sources       = {}
local masterVolume  = 1.0

local function now()
    if love.timer and love.timer.getTime then return love.timer.getTime() end
    return os.time()
end

-- A source that could not be loaded has no handle, and the SDKs raise without one.
local function call(name, src, ...)
    local fn = hooks[name]
    if fn and (type(src) ~= "table" or src._handle ~= nil) then return fn(src, ...) end
    return nil
end

-- ── Duration from a WAV header ───────────────────────────────────
-- RIFF is the one container we can measure without a decoder: the fmt chunk
-- carries the byte rate and the data chunk its length. Anything else (MP3, OGG)
-- needs the SDK to tell us, and none of them does.
local function readWavDuration(path)
    local open = (lv1lua.fileio and lv1lua.fileio.open) or io.open
    local ok, f = pcall(open, path, "rb")
    if not ok or not f then return nil end
    local header = f:read(44)
    f:close()
    if type(header) ~= "string" or #header < 44 then return nil end
    if header:sub(1, 4) ~= "RIFF" or header:sub(9, 12) ~= "WAVE" then return nil end

    -- Little-endian unsigned integer, without 5.3+ bitwise operators.
    local function u32(at)
        local b1, b2, b3, b4 = header:byte(at, at + 3)
        if not b4 then return nil end
        return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
    end

    local byteRate = u32(29)
    local dataSize = u32(41)
    if not byteRate or not dataSize or byteRate == 0 then return nil end
    return dataSize / byteRate
end

-- ── Source ───────────────────────────────────────────────────────
local Source = {}
Source.__index = Source

function Source:type()        return "Source" end
function Source:typeOf(t)     return t == "Source" or t == "Object" end
function Source:getType()     return self._type end
-- Releasing drops the source from the registry (which otherwise holds every
-- source a game ever made, a real cost on a 32MB PSP) and frees the native
-- handle where the SDK can.
function Source:release()
    if self._released then return false end
    self:stop()
    if self._handle then call("release", self) end
    self._handle = nil
    self._released = true
    for i = #sources, 1, -1 do
        if sources[i] == self then table.remove(sources, i) end
    end
    return true
end

-- LOVE 11: play on a playing source does nothing, and on a paused one it
-- resumes; only stop rewinds.
function Source:play()
    if not self._handle then return false end
    if self._paused then self:resume(); return true end
    if self._playing and self:isPlaying() then return true end
    self._offset    = 0
    self._startedAt = now()
    self._playing   = true
    self._paused    = false
    call("play", self)
    return true
end

function Source:stop()
    self._offset    = 0
    self._playing   = false
    self._paused    = false
    if self._handle then call("stop", self) end
end

function Source:pause()
    if not self._playing then return end
    self._offset  = self:tell()
    self._playing = false
    self._paused  = true
    call("pause", self)
end

function Source:resume()
    if not self._paused then return end
    self._startedAt = now()
    self._playing   = true
    self._paused    = false
    call("resume", self)
end

function Source:isPlaying()
    local native = call("isPlaying", self)
    if native ~= nil then return native end
    return self._playing
end

function Source:isPaused()  return self._paused end
function Source:isStopped() return not self:isPlaying() and not self._paused end

function Source:setVolume(v)
    self._volume = v or 1
    call("setVolume", self, self._volume * masterVolume)
end

function Source:getVolume()
    local native = call("getVolume", self)
    if native ~= nil then return native end
    return self._volume
end

function Source:setLooping(loop)
    self._looping = loop and true or false
    call("setLooping", self, self._looping)
end

function Source:isLooping() return self._looping end

-- No SDK here resamples, so unless
-- the backend has a native call this only scales the timed position.
function Source:setPitch(p)
    lv1lua.core.checkPitch(p)
    -- Keep the position continuous across the rate change.
    self._offset    = self:tell()
    self._startedAt = now()
    self._pitch     = p
    call("setPitch", self, p)
end

function Source:getPitch() return self._pitch end

function Source:getDuration(unit)
    if lv1lua.core.timeUnit(unit) then return self:getDuration() * (self._sampleRate or 44100) end
    if self._duration then return self._duration end
    local native = call("duration", self)
    if native and native > 0 then
        self._duration = native
        return native
    end
    self._duration = readWavDuration(self._path) or 0
    return self._duration
end

function Source:tell(unit)
    local pos
    local native = call("tell", self)
    if native ~= nil then
        pos = native
    elseif self._playing then
        pos = self._offset + (now() - self._startedAt) * self._pitch
    else
        pos = self._offset
    end

    local duration = self._duration or 0
    if duration > 0 and pos > duration then
        pos = self._looping and (pos % duration) or duration
    end
    if lv1lua.core.timeUnit(unit) then return pos * (self._sampleRate or 44100) end
    return pos
end

-- Without a native seek the audio keeps playing where it was: only the position
-- this object reports moves. Documented in Implemented.md; `seekable` in the
-- capability table says which backends really seek.
function Source:seek(position, unit)
    position = tonumber(position) or 0
    if position < 0 then error("bad argument #1 to 'seek' (can't seek to a negative position)", 2) end
    if lv1lua.core.timeUnit(unit) then position = position / (self._sampleRate or 44100) end
    self._offset    = position
    self._startedAt = now()
    call("seek", self, position)
end

function Source:clone()
    local copy = lv1lua.audio.newSource(self._name, self._path, self._type, self)
    lv1lua.core.copyPlace(self, copy)
    copy:setVolume(self._volume)
    copy:setPitch(self._pitch)
    copy:setLooping(self._looping)
    return copy
end

-- only a source made of samples knows; the SDKs do not tell what a file has
function Source:getChannelCount()  return self._channels or 1 end
lv1lua.loadOnce("LOVE-WrapLua/core/sourceplace.lua")
lv1lua.core.placeSources(Source)

lv1lua.audio.Source = Source

-- ── love.audio ───────────────────────────────────────────────────
-- play / stop / pause take one source, several, or one list of them, as in
-- LOVE; with none, they act on every source.
local function each(fn, first, ...)
    local list = (type(first) == "table" and getmetatable(first) ~= Source) and first
                 or { first, ... }
    local all = true
    for _, s in ipairs(list) do if fn(s) == false then all = false end end
    return all
end
-- of: a source of the same samples, or their SoundData
function lv1lua.audio.newSource(name, path, sourcetype, of)
    local src = setmetatable({
        _name      = name,
        _path      = path,
        _type      = sourcetype,
        _handle    = nil,
        _volume    = 1.0,
        _pitch     = 1.0,
        _looping   = false,
        _playing   = false,
        _paused    = false,
        _offset    = 0,
        _startedAt = 0,
        _sampleRate = of and (of._sampleRate or of._rate),
        _channels  = of and of._channels,
        _duration  = of and (of._duration or of._samples and of._samples / of._rate),
    }, Source)

    src._handle = path and call("load", path, sourcetype) or nil

    sources[#sources + 1] = src
    return src
end

-- The SDKs play files only, so data goes to one in the save folder. The names start over with every run.
local written = 0
local function dataFile(bytes, extension)
    written = written + 1
    local name = "lv1lua_sound_" .. written .. "." .. extension
    if not love.filesystem.write(name, bytes) then lv1lua.util.warn("love.audio: " .. name .. " could not be written") end
    return name, lv1lua.core.resolvePath(name) or name
end

local function is(v, name) return type(v) == "table" and type(v.typeOf) == "function" and v:typeOf(name) end

-- newSource(file name, File, FileData, Decoder or SoundData [, "static" or "stream"])
function love.audio.newSource(from, sourcetype)
    if sourcetype ~= nil and sourcetype ~= "static" and sourcetype ~= "stream" then
        if sourcetype == "queue" then error("Cannot create queueable sources using newSource. Use newQueueableSource instead.", 2) end
        error(("Invalid source type '%s', expected one of: 'static', 'stream', 'queue'"):format(tostring(sourcetype)), 2)
    end
    if is(from, "Decoder") then sourcetype, from = "stream", love.sound.newSoundData(from:clone()) end
    if is(from, "SoundData") then
        lv1lua.core.checkFormat(from:getBitDepth(), from:getChannelCount())
        local name, path = dataFile(lv1lua.wavFile(from), "wav")
        return lv1lua.audio.newSource(name, path, sourcetype or "static", from)
    elseif is(from, "FileData") then
        local name, path = dataFile(from:getString(), from:getExtension())
        return lv1lua.audio.newSource(name, path, sourcetype or "static")
    end
    if is(from, "File") then from = from:getFilename() end
    return lv1lua.audio.newSource(from, call("resolve", from) or from, sourcetype or "static")
end

-- No SDK here plays samples as they come: the Source answers, takes nothing and stays silent.
function love.audio.newQueueableSource(rate, bits, channels)
    lv1lua.core.checkFormat(bits, channels)
    local src = lv1lua.audio.newSource(nil, nil, "queue", { _rate = rate, _channels = channels })
    function src:setLooping() error("Queueable Sources can not be looped.", 2) end
    function src:queue() return false end
    return src
end

function love.audio.play(source, ...)
    if getmetatable(source) == Source and select("#", ...) == 0 then
        return source:play()
    end
    if source then return each(function(s) return s:play() end, source, ...) end
    for _, s in ipairs(sources) do s:play() end
end

function love.audio.stop(source, ...)
    if source then return each(function(s) s:stop() end, source, ...) end
    for _, s in ipairs(sources) do s:stop() end
end

function love.audio.pause(source, ...)
    if source then return each(function(s) s:pause() end, source, ...) and nil end
    local paused = {}
    for _, s in ipairs(sources) do
        if s:isPlaying() then
            s:pause()
            paused[#paused + 1] = s
        end
    end
    return paused
end

function love.audio.resume(source)
    if source then return source:resume() end
    for _, s in ipairs(sources) do s:resume() end
end

function love.audio.setVolume(v)
    masterVolume = v or 1
    for _, s in ipairs(sources) do
        call("setVolume", s, s._volume * masterVolume)
    end
end

function love.audio.getVolume() return masterVolume end

function love.audio.getActiveSourceCount()
    local n = 0
    for _, s in ipairs(sources) do
        if s:isPlaying() then n = n + 1 end
    end
    return n
end

function love.audio.getSourceCount()     return love.audio.getActiveSourceCount() end

-- Test/reset hook: drops the registry so a fresh backend starts empty.
function lv1lua.audio.reset()
    sources      = {}
    masterVolume = 1.0
end
