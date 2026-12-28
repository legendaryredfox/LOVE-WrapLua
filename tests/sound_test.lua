-- love.sound (LOVE-WrapLua/sound.lua) and the Sources made of its objects on every Lua backend, with the cases that also hold in
-- LÖVE 11.5, and the files the SDKs get for them.
local T = dofile("tests/runner.lua")

-- Named after a file only this process has, so suites of several interpreters can run at the same time.
local name = os.tmpname()
os.remove(name)
local SAVE = "/tmp/lwl_sound_" .. name:match("[^/]+$") .. "/"
os.execute("mkdir -p " .. SAVE)

for _, mode in ipairs({ "OneLua", "PSP", "lpp-vita", "PS3", "3DS" }) do
    __MODE = mode
    dofile("tests/setup.lua")
    if mode == "3DS" then dofile("LOVE-WrapLua/3DS/fileio.lua") end
    lv1lua.load("LOVE-WrapLua/core/fileio.lua")
    function lv1lua.exists(file)
        local f = lv1lua.fileio.open(file, "rb")
        if f then f:close() return true end
        return false
    end
    lv1lua.load("LOVE-WrapLua/" .. (mode == "PSP" and "OneLua" or mode) .. "/audio.lua")
    lv1lua.load("LOVE-WrapLua/filesystem.lua")
    lv1lua.saveloc = SAVE
    lv1lua.load("LOVE-WrapLua/sound.lua")
    T.describe("love.sound [" .. mode .. "]", function()
        dofile("tests/native_psp/sound_cases.lua")(T.it, { voices = false })
        T.it("a Source of a SoundData plays a WAV file in the save folder", function()
            local d = love.sound.newSoundData(2, 8000, 16, 1)
            d:setSample(1, 1)
            local s = love.audio.newSource(d, "stream")
            local bytes = love.filesystem.read(s._name)
            T.eq(bytes:sub(1, 4) .. bytes:sub(9, 16), "RIFFWAVEfmt "); T.eq(bytes:sub(-4), "\0\0\255\127"); T.eq(#bytes, 48)
            T.eq(s._path, lv1lua.core.resolvePath(s._name))
            T.eq(love.sound.newSoundData(s._name):getSample(1), 1)
        end)
        T.it("a Source of a FileData plays a file with its extension", function()
            local s = love.audio.newSource(love.filesystem.newFileData("abc", "x.ogg"), "static")
            T.eq(s._name:match("%.%w+$"), ".ogg"); T.eq(love.filesystem.read(s._name), "abc")
        end)
        T.it("a source with nothing to play answers, and reaches no SDK call", function()
            local s = love.audio.newQueueableSource(8000, 16, 1)
            s:setVolume(0.5); s:setPitch(2); s:seek(1); s:stop()
            T.eq(s:play(), false); T.eq(s:isPlaying(), false); T.eq(s:getVolume(), 0.5)
        end)
        T.it("a File plays under its name", function()
            local s = love.audio.newSource(love.filesystem.newFile("music.mp3"), "stream")
            T.eq(s._name, "music.mp3")
        end)
        T.it("other data than WAV is refused with a reason", function()
            local done, err = pcall(love.sound.newDecoder, love.filesystem.newFileData("OggS", "x.ogg"))
            T.nok(done); T.ok(err:find("Failed to determine file type:", 1, true), err)
        end)
    end)
end
__MODE = nil
os.execute("rm -rf " .. SAVE)

return T.summary()
