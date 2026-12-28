-- love.sound: SoundData, and a Decoder for WAV data (8, 16, 24 and 32 bits, and floats). MP3 comes from the engine of the native
-- PSP backend.
--
-- A backend with C storage sets lv1lua.soundEngine before this file loads:
--   block(samples, rate, bits, channels [, bytes]) -> the samples, kept in _b
--   get(sd, i [, channel]), set(sd, i [, channel], v), string(sd)     methods of SoundData over them
--   open(name or nil, bytes or nil) -> decoder, rate, channels, samples; or nil and the reason when it is no data for it
--   read(decoder [, samples]) -> a block, or nil at the end; seek(decoder, sample)
lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")

love.sound = love.sound or {}

local floor, char, concat = math.floor, string.char, table.concat
local engine = lv1lua.soundEngine or {}

local function trunc(v) return v < 0 and -floor(-v) or floor(v) end
-- what a C cast to a 16-bit number leaves: LÖVE lets values past 1 wrap around
local function int16(v) return (trunc(v) + 32768) % 65536 - 32768 end

local function isObject(v, name) return type(v) == "table" and type(v.typeOf) == "function" and v:typeOf(name) end

-- ── SoundData ────────────────────────────────────────────────────
-- _b holds the samples as integers, a missing one is silence.
local SoundData = lv1lua.util.class("SoundData", "Data")

local function block(samples, _, bits, channels, bytes)
    local b, count = {}, samples * channels
    if not bytes then return b end
    if bits == 8 then
        for i = 1, count do b[i - 1] = (bytes:byte(i) or 128) - 128 end
    else
        for i = 0, count - 1 do
            local low, high = bytes:byte(i * 2 + 1, i * 2 + 2)
            local v = (low or 0) + (high or 0) * 256
            b[i] = v < 32768 and v or v - 65536
        end
    end
    return b
end

local function place(self, i, channel, verb)
    if type(i) ~= "number" then error("bad argument #1 to SoundData:" .. verb .. "Sample (expected number)", 3) end
    i = floor(i)
    if channel then
        if channel < 1 or channel > self._channels then error("Attempt to " .. verb .. " sample from out-of-range channel!", 3) end
        i = i * self._channels + channel - 1
    end
    if not (i >= 0 and i < self._samples * self._channels) then error("Attempt to " .. verb .. " out-of-range sample!", 3) end
    return i
end

function SoundData:getSample(i, channel)
    return (self._b[place(self, i, channel, "get")] or 0) / (self._bits == 16 and 32767 or 127)
end

-- setSample(i, sample) or setSample(i, channel, sample)
function SoundData:setSample(i, channel, sample)
    if sample == nil then channel, sample = nil, channel end
    i = place(self, i, channel, "set")
    if type(sample) ~= "number" then error("bad argument #2 to SoundData:setSample (expected number)", 2) end
    self._b[i] = self._bits == 16 and int16(sample * 32767) or trunc(sample * 127 + 128) % 256 - 128
end

function SoundData:getString()
    local b, out, part = self._b, {}, {}
    for i = 0, self._samples * self._channels - 1 do
        local v = b[i] or 0
        if self._bits == 8 then part[#part + 1] = char(v + 128)
        else
            v = v % 65536
            part[#part + 1] = char(v % 256, floor(v / 256))
        end
        if #part == 4096 then out[#out + 1] = concat(part); part = {} end
    end
    out[#out + 1] = concat(part)
    return concat(out)
end

if engine.block then
    block = engine.block
    SoundData.getSample, SoundData.setSample, SoundData.getString = engine.get, engine.set, engine.string
end

local function soundData(samples, rate, bits, channels, b)
    return setmetatable({ _b = b, _samples = samples, _rate = rate, _bits = bits, _channels = channels }, SoundData)
end

function SoundData:getSampleCount() return self._samples end
function SoundData:getSampleRate() return self._rate end
function SoundData:getBitDepth() return self._bits end
function SoundData:getChannelCount() return self._channels end
SoundData.getChannels = SoundData.getChannelCount
function SoundData:getDuration() return self._samples / self._rate end
function SoundData:getSize() return self._samples * self._channels * self._bits / 8 end
function SoundData:getPointer() return nil end   -- no FFI on consoles
SoundData.getFFIPointer = SoundData.getPointer
function SoundData:clone()
    return soundData(self._samples, self._rate, self._bits, self._channels,
        block(self._samples, self._rate, self._bits, self._channels, self:getString()))
end

-- ── WAV data ─────────────────────────────────────────────────────
local function le(s, at, bytes)
    local v, scale = 0, 1
    for i = at, at + bytes - 1 do v = v + (s:byte(i) or 0) * scale; scale = scale * 256 end
    return v
end

-- An IEEE float of 4 or 8 bytes, least significant first.
local function float(s, at, bytes)
    local top, second = s:byte(at + bytes - 1), s:byte(at + bytes - 2)
    if not top then return 0 end
    local sign, exponent, mantissa, bits = top < 128 and 1 or -1, nil, nil, nil
    if bytes == 4 then
        exponent, mantissa, bits = top % 128 * 2 + floor(second / 128), second % 128 * 65536 + le(s, at, 2), 23
        if exponent == 255 then return 0 end
        exponent = exponent - 127
    else
        exponent, mantissa, bits = top % 128 * 16 + floor(second / 16), second % 16 * 65536 + le(s, at + 4, 2), 20
        if exponent == 2047 then return 0 end
        exponent = exponent - 1023
    end
    if exponent < -40 then return 0 end
    return sign * (1 + mantissa / 2 ^ bits) * 2 ^ exponent
end

-- from: the first byte of the samples; step: bytes of one value in the data
local function readWav(s)
    if s:sub(1, 4) ~= "RIFF" or s:sub(9, 12) ~= "WAVE" then error("Could not open WAVE", 0) end
    local at, wav = 13, {}
    while at + 8 <= #s + 1 do
        local id, size = s:sub(at, at + 3), le(s, at + 4, 4)
        if id == "fmt " then
            wav.format, wav.channels, wav.rate, wav.step = le(s, at + 8, 2), le(s, at + 10, 2), le(s, at + 12, 4), le(s, at + 22, 2) / 8
            if wav.format == 0xFFFE then wav.format = le(s, at + 32, 2) end
        elseif id == "data" then
            wav.from, wav.size = at + 8, math.min(size, #s - at - 7)
            break
        end
        at = at + 8 + size + size % 2
    end
    local step = wav.step
    local known = wav.format == 1 and (step == 1 or step == 2 or step == 3 or step == 4) or wav.format == 3 and (step == 4 or step == 8)
    if not known or not wav.from or wav.rate == 0 or wav.channels == 0 then error("Could not open WAVE", 0) end
    if wav.channels > 2 then error("Multichannel audio not supported", 0) end
    wav.bits, wav.samples = step == 1 and 8 or 16, floor(wav.size / (step * wav.channels))
    return wav
end

-- the bytes of `count` samples from `first` on, as 8 or 16-bit ones
local function wavBytes(s, wav, first, count)
    local step, from, values = wav.step, wav.from + first * wav.step * wav.channels, count * wav.channels
    if step <= 2 then return s:sub(from, from + values * step - 1) end
    local out = {}
    for i = 0, values - 1 do
        local at = from + i * step
        if wav.format == 1 then out[i + 1] = s:sub(at + step - 2, at + step - 1)
        else
            local v = int16(float(s, at, step) * 32767.5) % 65536
            out[i + 1] = char(v % 256, floor(v / 256))
        end
    end
    return concat(out)
end

-- ── Decoder ──────────────────────────────────────────────────────
-- _wav and _data for WAV data; _d, a decoder of the engine, for the rest. _at is the next sample.
local Decoder = lv1lua.util.class("Decoder")

function Decoder:getChannelCount() return self._channels end
Decoder.getChannels = Decoder.getChannelCount
function Decoder:getBitDepth() return self._bits end
function Decoder:getSampleRate() return self._rate end
function Decoder:getDuration() return self._samples / self._rate end

-- the next `count` samples, or all that are left
local function read(self, count)
    local left = self._samples - self._at
    count = math.min(count or left, left)
    if count <= 0 then return nil end
    local b
    if self._wav then
        b = block(count, self._rate, self._bits, self._channels, wavBytes(self._data, self._wav, self._at, count))
    else
        b = engine.read(self._d, count)
        if not b then self._at = self._samples return nil end
    end
    self._at = self._at + count
    return soundData(count, self._rate, self._bits, self._channels, b)
end

function Decoder:decode() return read(self, floor(self._buffer / (self._channels * self._bits / 8))) end
function Decoder:seek(offset)
    if type(offset) ~= "number" then error("bad argument #1 to 'seek' (number expected, got " .. type(offset) .. ")", 2) end
    if offset < 0 then error("bad argument #1 to 'seek' (can't seek to a negative position)", 2) end
    self._at = math.min(floor(offset * self._rate), self._samples)
    if self._d then engine.seek(self._d, self._at) end
end

local function wavDecoder(data, buffer)
    local wav = readWav(data)
    return setmetatable({ _wav = wav, _data = data, _rate = wav.rate, _bits = wav.bits, _channels = wav.channels, _samples = wav.samples,
        _at = 0, _buffer = buffer }, Decoder)
end

local function engineDecoder(name, data, buffer)
    local d, rate, channels, samples = engine.open(name, data)
    if not d then return nil, rate end
    return setmetatable({ _d = d, _name = name, _data = data, _rate = rate, _bits = 16, _channels = channels, _samples = samples,
        _at = 0, _buffer = buffer }, Decoder)
end

function Decoder:clone()
    if self._wav then return wavDecoder(self._data, self._buffer) end
    return assert(engineDecoder(self._name, self._data, self._buffer))
end

-- newDecoder(file name, File or FileData [, bytes a decode gives at most])
function love.sound.newDecoder(file, buffer)
    buffer = buffer or 16384
    local name, data = file, nil
    if isObject(file, "FileData") then name, data = file:getFilename(), file:getString()
    elseif isObject(file, "File") then name = file:getFilename()
    elseif type(file) ~= "string" then error("bad argument #1 to 'newDecoder' (filename, File, or FileData expected)", 2) end
    local decoder, reason
    if engine.open then
        decoder, reason = engineDecoder(not data and name or nil, data, buffer)
        if decoder then return decoder end
    end
    if not data then
        local failed
        data, failed = love.filesystem.read(name)
        if not data then error(failed, 2) end
    end
    if data:sub(1, 4) == "RIFF" or name:lower():match("%.wav$") then
        local ok, result = pcall(wavDecoder, data, buffer)
        if not ok then error(result, 2) end
        return result
    end
    error("Failed to determine file type:\n" .. (reason or "only WAV data can be decoded here") .. " (" .. name .. ")", 2)
end

-- newSoundData(samples [, rate, bits, channels]), or of a file name, File, FileData or Decoder
function love.sound.newSoundData(from, rate, bits, channels)
    if type(from) ~= "number" then
        local decoder = isObject(from, "Decoder") and from or love.sound.newDecoder(from)
        return read(decoder) or soundData(0, decoder._rate, decoder._bits, decoder._channels, block(0, decoder._rate, decoder._bits, decoder._channels))
    end
    from, rate, bits, channels = trunc(from), rate or 44100, bits or 16, channels or 2
    if from <= 0 then error(("Invalid sample count: %d"):format(from), 2) end
    if rate <= 0 then error(("Invalid sample rate: %d"):format(rate), 2) end
    if bits ~= 8 and bits ~= 16 then error(("Invalid bit depth: %d"):format(bits), 2) end
    if channels <= 0 then error(("Invalid channel count: %d"):format(channels), 2) end
    return soundData(from, rate, bits, channels, block(from, rate, bits, channels))
end

-- The bytes of a WAV file with the samples of a SoundData, for the SDKs that play files only.
function lv1lua.wavFile(sd)
    local function bytes(v, n)
        local s = ""
        for _ = 1, n do s = s .. char(v % 256); v = floor(v / 256) end
        return s
    end
    local data, frame = sd:getString(), sd._channels * sd._bits / 8
    return "RIFF" .. bytes(36 + #data, 4) .. "WAVEfmt " .. bytes(16, 4) .. bytes(1, 2) .. bytes(sd._channels, 2) .. bytes(sd._rate, 4)
        .. bytes(sd._rate * frame, 4) .. bytes(frame, 2) .. bytes(sd._bits, 2) .. "data" .. bytes(#data, 4) .. data
end
