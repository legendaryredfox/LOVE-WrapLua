-- love.sound and the Sources made of it, with the answers of LÖVE 11.5 on a desktop. sound_cases(it, env): env.voices is false where
-- the SDK plays files only (nothing is queued, a position is timed); env.tap(frames) gives what the mixer of the engine plays next, as a
-- function (frame, ear) -> -1 to 1.
return function(it, env)
    env = env or {}
    local S, A = love.sound, love.audio
    local function eq(got, want, what)
        if got ~= want then error(("%swant %s, got %s"):format(what and what .. ": " or "", tostring(want), tostring(got)), 2) end
    end
    local function near(got, want, tolerance, what)
        if type(got) ~= "number" or math.abs(got - want) > (tolerance or 1e-6) then
            error(("%swant %s, got %s"):format(what and what .. ": " or "", tostring(want), tostring(got)), 2)
        end
    end
    local function all(want, ...) for i = 1, #want do near((select(i, ...)), want[i], 1e-5, "value " .. i) end end
    local function refuses(text, f, ...)
        local done, err = pcall(f, ...)
        if done or not tostring(err):find(text, 1, true) then error(("want an error with '%s', got %s"):format(text, tostring(err)), 2) end
    end
    local function le(v, n) local s = "" for _ = 1, n do s = s .. string.char(v % 256); v = math.floor(v / 256) end return s end
    local function wav(format, bits, channels, rate, body)
        return "RIFF" .. le(36 + #body, 4) .. "WAVEfmt " .. le(16, 4) .. le(format, 2) .. le(channels, 2) .. le(rate, 4)
            .. le(rate * channels * bits / 8, 4) .. le(channels * bits / 8, 2) .. le(bits, 2) .. "data" .. le(#body, 4) .. body
    end
    local function data(bytes) return love.filesystem.newFileData(bytes, "a.wav") end
    local function samples(want, sd)
        eq(sd:getSampleCount() * sd:getChannelCount(), #want, "samples")
        for i = 1, #want do near(sd:getSample(i - 1), want[i], 2e-6, "sample " .. i) end
    end

    -- ── SoundData ────────────────────────────────────────────────
    it("SoundData: sizes, defaults and what it is", function()
        local d = S.newSoundData(10)
        eq(d:getSampleRate(), 44100); eq(d:getBitDepth(), 16); eq(d:getChannelCount(), 2); eq(d:getSize(), 40); eq(d:getSampleCount(), 10)
        near(d:getDuration(), 10 / 44100, 1e-9); eq(d:type(), "SoundData")
        eq(d:typeOf("Data") and d:typeOf("Object") and d:typeOf("SoundData") and not d:typeOf("Source"), true)
        eq(#d:getString(), 40); eq(d:getString(), ("\0"):rep(40)); eq(d:getSample(19), 0)
        eq(S.newSoundData(2, 8000, 8, 1):getString(), "\128\128")
        refuses("Invalid sample count: 0", S.newSoundData, 0); refuses("Invalid sample rate: 0", S.newSoundData, 1, 0)
        refuses("Invalid bit depth: 12", S.newSoundData, 1, 1, 12); refuses("Invalid channel count: 0", S.newSoundData, 1, 1, 16, 0)
        refuses("Could not open file no.wav. Does not exist.", S.newSoundData, "no.wav")
    end)
    it("SoundData: samples are cut to their depth, and wrap around past 1", function()
        for _, c in ipairs({ { 1, 1, 1 }, { -1, -1, -1 }, { 0.5, 16383 / 32767, 63 / 127 }, { 1.5, -16386 / 32767, -66 / 127 }, { -1.5, 16386 / 32767, 66 / 127 }, { 0.1, 3276 / 32767, 12 / 127 } }) do
            local a, b = S.newSoundData(1, 8000, 16, 1), S.newSoundData(1, 8000, 8, 1)
            a:setSample(0, c[1]); b:setSample(0, c[1])
            near(a:getSample(0), c[2], 1e-6, "16 bits, " .. c[1]); near(b:getSample(0), c[3], 1e-6, "8 bits, " .. c[1])
        end
    end)
    it("SoundData: an index counts every channel, with a channel it counts samples", function()
        local d = S.newSoundData(3)
        d:setSample(1.7, 1); eq(d:getSample(1), 1); eq(d:getSample(0, 2), 1); d:setSample(2, 1, -1); eq(d:getSample(4), -1); eq(d:getSample(1.2), 1)
        refuses("Attempt to get out-of-range sample!", d.getSample, d, -1); refuses("Attempt to get out-of-range sample!", d.getSample, d, 6)
        refuses("Attempt to set out-of-range sample!", d.setSample, d, 6, 1); refuses("Attempt to get out-of-range sample!", d.getSample, d, 3, 1)
        refuses("Attempt to get sample from out-of-range channel!", d.getSample, d, 0, 3); refuses("Attempt to set sample from out-of-range channel!", d.setSample, d, 0, 0, 1)
        refuses("bad argument #1 to SoundData:getSample (expected number)", d.getSample, d, "x")
        local c = d:clone(); d:setSample(1, 0); eq(c:getSample(1), 1); eq(c:getSample(4), -1); eq(c:getSize(), 12)
    end)

    -- ── WAV data ─────────────────────────────────────────────────
    it("WAV data of every depth", function()
        local function of(...) return S.newSoundData(data(wav(...))) end
        local e = of(1, 8, 1, 8000, "\0\128\255\64"); samples({ -128 / 127, 0, 1, -64 / 127 }, e); eq(e:getBitDepth(), 8); eq(e:getSampleRate(), 8000)
        local w = of(1, 16, 2, 22050, "\0\128\255\127\1\0\255\255"); samples({ -32768 / 32767, 1, 1 / 32767, -1 / 32767 }, w); eq(w:getChannelCount(), 2)
        local t = of(1, 24, 1, 8000, "\0\0\128\255\255\127\0\1\0\128\128\1\200\0\0\0\255\255"); samples({ -32768 / 32767, 1, 1 / 32767, 384 / 32767, 0, -1 / 32767 }, t); eq(t:getBitDepth(), 16)
        samples({ -32768 / 32767, 1, 1 / 32767 }, of(1, 32, 1, 8000, "\0\0\0\128\255\255\255\127\0\128\1\0"))
        -- 1, -1, 0.5, 0.1, 2, -0.1
        samples({ 1, -1, 16383 / 32767, 3276 / 32767, -1 / 32767 }, of(3, 32, 1, 8000, "\0\0\128\63\0\0\128\191\0\0\0\63\205\204\204\61\0\0\0\64"))
        samples({ 1, -1, 16383 / 32767 }, of(3, 64, 1, 8000, "\0\0\0\0\0\0\240\63\0\0\0\0\0\0\240\191\0\0\0\0\0\0\224\63"))
        refuses("Multichannel audio not supported", of, 1, 16, 3, 8000, ("\0"):rep(6)); refuses("Could not open WAVE", S.newDecoder, data("abc"))
    end)
    it("WAV data with other chunks before the samples", function()
        local plain = wav(1, 8, 1, 8000, "\0\128")
        samples({ -128 / 127, 0 }, S.newSoundData(data(plain:sub(1, 36) .. "LIST" .. le(3, 4) .. "abc\0" .. plain:sub(37))))
    end)
    it("Decoder: pieces, seek and clone", function()
        local bytes = {}
        for i = 0, 99 do bytes[i + 1] = le(i * 100, 2) end
        local d = S.newDecoder(data(wav(1, 16, 1, 8000, table.concat(bytes))), 64)
        eq(d:type(), "Decoder"); eq(d:getSampleRate(), 8000); eq(d:getBitDepth(), 16); eq(d:getChannelCount(), 1); near(d:getDuration(), 0.0125)
        local sizes, last = {}, nil
        while true do
            local piece = d:decode()
            if not piece then break end
            sizes[#sizes + 1] = piece:getSampleCount(); last = piece
        end
        all({ 32, 32, 32, 4 }, unpack(sizes)); near(last:getSample(3), 9900 / 32767)
        d:seek(0.005); near(d:decode():getSample(0), 4000 / 32767); eq(S.newSoundData(d):getSampleCount(), 28)
        eq(d:decode(), nil); near(d:clone():decode():getSample(1), 100 / 32767)
        refuses("can't seek to a negative position", d.seek, d, -1)
    end)

    -- ── Sources ──────────────────────────────────────────────────
    local function constant(value, channels)
        local d = S.newSoundData(1000, 44100, 16, channels or 1)
        for i = 0, 1000 * (channels or 1) - 1 do d:setSample(i, value) end
        return d
    end
    it("a Source of a SoundData knows its length and channels", function()
        local s = A.newSource(S.newSoundData(4410, 44100, 8, 2))
        eq(s:getType(), "static"); eq(s:getChannelCount(), 2); near(s:getDuration(), 0.1); near(s:getDuration("samples"), 4410, 1e-3); eq(s:getFreeBufferCount(), 0)
        eq(A.newSource(S.newDecoder(data(wav(1, 16, 1, 8000, ("\0"):rep(200))))):getType(), "stream")
        refuses("Invalid source type 'x', expected one of: 'static', 'stream', 'queue'", A.newSource, "a.wav", "x")
        refuses("Cannot create queueable sources using newSource. Use newQueueableSource instead.", A.newSource, "a.wav", "queue")
        refuses("Invalid time unit 'x', expected one of: 'seconds', 'samples'", s.tell, s, "x"); refuses("Invalid time unit 'x'", s.getDuration, s, "x")
        refuses("can't seek to a negative position", s.seek, s, -1)
        refuses("Pitch has to be non-zero, positive, finite number.", s.setPitch, s, 0); refuses("Pitch cannot be NaN.", s.setPitch, s, 0 / 0)
    end)
    it("a place is for mono Sources only", function()
        local mono, stereo = A.newSource(S.newSoundData(10, 44100, 16, 1)), A.newSource(S.newSoundData(10))
        local text = "This spatial audio functionality is only available for mono Sources. Ensure the Source is not multi-channel before calling this function."
        for _, name in ipairs({ "getPosition", "getVelocity", "getDirection", "getCone", "isRelative", "getAttenuationDistances", "getRolloff", "getAirAbsorption", "setPosition" }) do
            refuses(text, stereo[name], stereo, 1, 2, 3); mono[name](mono, 1, 2, 3)
        end
        refuses("Invalid rolloff: -1. Must be > 0.", mono.setRolloff, mono, -1); refuses("Invalid distances: -1, 1. Must be > 0", mono.setAttenuationDistances, mono, -1, 1)
        refuses("Invalid air absorption factor: -1. Must be > 0.", mono.setAirAbsorption, mono, -1)
        mono:setVolumeLimits(0.25, 0.5); mono:setRolloff(3)
        local c = mono:clone(); all({ 1, 2, 3 }, c:getPosition()); all({ 0.25, 0.5 }, c:getVolumeLimits()); eq(c:getRolloff(), 3)
    end)
    it("a filter reads back as it was given", function()
        local s = A.newSource(S.newSoundData(10, 44100, 16, 1))
        eq(s:getFilter(), nil); s:setFilter({ type = "lowpass", volume = 0.5, highgain = 0.25 })
        local f = s:getFilter(); eq(f.type, "lowpass"); eq(f.volume, 0.5); eq(f.highgain, 0.25); eq(f.lowgain, nil)
        refuses("Filter type not specificed.", s.setFilter, s, {}); refuses("Invalid filter type 'x', expected one of: 'lowpass', 'highpass', 'bandpass'", s.setFilter, s, { type = "x" })
        refuses("Invalid 'lowpass' Effect parameter: x", s.setFilter, s, { type = "lowpass", x = 1 })
        refuses("Invalid 'lowpass' Effect parameter: lowgain", s.setFilter, s, { type = "lowpass", lowgain = 1 })
        refuses("Bad parameter type for lowpass volume: number expected", s.setFilter, s, { type = "lowpass", volume = "a" })
        eq(s:setFilter(), true); eq(s:getFilter(), nil)
    end)
    it("a queueable Source: format, buffers and errors", function()
        refuses("1-channel Sources with 12 bits per sample are not supported.", A.newQueueableSource, 8000, 12, 1)
        local q, b = A.newQueueableSource(8000, 16, 1, 3), S.newSoundData(800, 8000, 16, 1)
        eq(q:getType(), "queue"); eq(q:getChannelCount(), 1); refuses("Queueable Sources can not be looped.", q.setLooping, q, true); eq(q:isPlaying(), false)
        if env.voices == false then eq(q:queue(b), false) eq(q:getFreeBufferCount(), 0) return end
        eq(q:getFreeBufferCount(), 3); eq(q:getDuration(), 0); eq(q:play(), true); eq(q:isPlaying(), false)
        eq(q:queue(b), true); eq(q:queue(b, 400), true); eq(q:queue(b, 400, 200), true); eq(q:queue(b), false); eq(q:getFreeBufferCount(), 0)
        near(q:getDuration(), 0.1375); eq(q:getDuration("samples"), 1100); eq(q:tell(), 0)
        refuses("Data length must be a multiple of sample size (2 bytes).", q.queue, q, b, 3); refuses("Data region out of bounds.", q.queue, q, b, 1000, 1000)
        refuses("Data region out of bounds.", q.queue, q, b, -1, 10); refuses("Queued sound data must have same format as sound Source.", q.queue, q, S.newSoundData(10))
        local s = A.newSource(b); refuses("Only queueable Sources can be queued with sound data.", s.queue, s, b)
        eq(q:queue(b, 0), true); q:play(); eq(q:isPlaying(), true); q:stop(); eq(q:isPlaying(), false); eq(q:getFreeBufferCount(), 3)
        eq(q:clone():getFreeBufferCount(), 3); eq(A.newQueueableSource(8000, 16, 1):getFreeBufferCount(), 8); eq(A.newQueueableSource(8000, 16, 1, 100):getFreeBufferCount(), 64)
    end)
    it("seek and tell of a Source that does not play", function()
        local s = A.newSource(S.newSoundData(44100, 44100, 16, 1))
        s:seek(0.5); near(s:tell(), 0.5); near(s:tell("samples"), 22050, 1e-2); s:seek(11025, "samples"); near(s:tell(), 0.25); s:stop()
        if env.voices ~= false then s:play(); s:seek(0.25); near(s:tell(), 0.25, 0.1); s:seek(7); eq(s:isPlaying(), false); eq(s:tell(), 0) end
    end)

    -- ── what is heard ────────────────────────────────────────────
    local tap = env.tap
    if not tap then return end
    -- the level of both ears while `s` plays, with a constant value in it
    local function heard(s, left, right, what)
        s:setLooping(true); s:play()
        local at = tap(2048)
        s:stop()
        for _, frame in ipairs({ 1024, 2047 }) do near(at(frame, 1), left, 2e-3, (what or "") .. " left"); near(at(frame, 2), right, 2e-3, (what or "") .. " right") end
    end
    local M, ST = constant(0.5), constant(0.5, 2)
    it("a mono Source plays at 0.5956 in both ears, a stereo one as it is", function()
        heard(A.newSource(M), 0.2978, 0.2978); heard(A.newSource(ST), 0.5, 0.5)
        local low = S.newSoundData(100, 44100, 8, 2); for i = 0, 199 do low:setSample(i, 0.5) end; heard(A.newSource(low), 0.4922, 0.4922, "8 bits")
        local loud, limited = A.newSource(ST), A.newSource(ST)
        loud:setVolume(1.5); heard(loud, 0.5, 0.5, "volume past the limit"); limited:setVolumeLimits(0.2, 0.6); heard(limited, 0.3, 0.3, "limit"); limited:setVolume(0.1); heard(limited, 0.1, 0.1, "least")
        A.setVolume(0.5); heard(limited, 0.05, 0.05, "listener"); A.setVolume(1)
    end)
    it("a place is heard where LÖVE plays it", function()
        for _, c in ipairs({ { 1, 0, 0, 0, 0.5 }, { -1, 0, 0, 0.5, 0 }, { 0.5, 0, -0.8660254, 0.1070, 0.4606 }, { 0, 0, 1, 0.2022, 0.2022 }, { 3, 4, 0, 0.0200, 0.0800 }, { 0, 3, 0, 0.0833, 0.0833 } }) do
            local s = A.newSource(M); s:setPosition(c[1], c[2], c[3]); heard(s, c[4], c[5], table.concat(c, " ", 1, 3))
        end
        local s = A.newSource(M)
        A.setPosition(5, 0, 0); s:setPosition(4, 0, 0); heard(s, 0.5, 0, "listener moved"); s:setRelative(true); s:setPosition(1, 0, 0); heard(s, 0, 0.5, "relative"); A.setPosition(0, 0, 0)
        s:setRelative(false); A.setOrientation(1, 0, 0, 0, 1, 0); s:setPosition(0, 0, 1); heard(s, 0, 0.5, "listener turned"); A.setOrientation(0, 0, -1, 0, 1, 0)
        A.setDistanceModel("linear"); s:setAttenuationDistances(2, 10); s:setRolloff(0.7); s:setPosition(0, 0, -4); heard(s, 0.2457, 0.2457, "linear"); A.setDistanceModel("inverseclamped")
    end)
    it("a lowpass filter leaves low tones and takes high ones", function()
        local function level(tone, filter)
            local d = S.newSoundData(1000, 44100, 16, 2)   -- whole waves of every tone below, so it loops
            for i = 0, 1999 do d:setSample(i, 0.5 * math.cos(2 * math.pi * tone * math.floor(i / 2) / 44100)) end
            local s, most = A.newSource(d), 0
            s:setFilter(filter); s:setLooping(true); s:play()
            local at = tap(3072); s:stop()
            for i = 2048, 3071 do most = math.max(most, math.abs(at(i, 1))) end
            return most
        end
        local low, high = { type = "lowpass", highgain = 0.2 }, { type = "highpass", volume = 0.8, lowgain = 0.2 }
        near(level(441, low), 0.498, 0.004, "low tone"); near(level(5512.5, low), 0.085, 0.01, "near 5000"); near(level(11025, low), 0.0245, 0.004, "high tone")
        near(level(11025, high), 0.4, 0.004, "highpass, high tone"); near(level(220.5, high), 0.066, 0.01, "highpass, low tone")
    end)
    it("queued pieces follow each other without a gap", function()
        local q = A.newQueueableSource(44100, 16, 2, 4)
        for part = 0, 3 do
            local d = S.newSoundData(700)
            for i = 0, 699 do local v = (part * 700 + i + 1) / 32767 * 10; d:setSample(i, 1, v); d:setSample(i, 2, -v) end
            eq(q:queue(d), true)
        end
        q:play()
        local at, from = tap(4096), nil
        for i = 0, 1200 do if at(i, 1) ~= 0 then from = i break end end
        assert(from, "nothing was played")
        for i = 0, 2799 do near(at(from + i, 1), (i + 1) * 10 / 32768, 1e-4, "frame " .. i); near(at(from + i, 2), -(i + 1) * 10 / 32768, 1e-4, "frame " .. i .. " right") end
        eq(at(from + 2801, 1), 0); eq(q:isPlaying(), false); eq(q:getFreeBufferCount(), 4)
    end)
end
