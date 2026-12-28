-- Zip archives in love.filesystem, and images, pixels and fonts made from data in memory, as cases that hold in LÖVE 11.5, on the
-- native engine and on its mock. The archive cases hold on every backend.
-- Returns function(it [, graphics [, font]]): with graphics the cases that need images run too; font is a font file of the game.
local function u16(n) return string.char(n % 256, math.floor(n / 256) % 256) end
local function u32(n) return u16(n % 65536) .. u16(math.floor(n / 65536)) end

-- The bytes of a zip file with { name, contents [, packed] } for each file, dated 2020-03-04 05:06:08.
local function zip(files, comment)
    local body, directory, at = {}, {}, 0
    for _, f in ipairs(files) do
        local data = f[3] and love.data.compress("string", "deflate", f[2]) or f[2]
        local head = "\20\0\0\0" .. u16(f[3] and 8 or 0) .. u16(5 * 2048 + 6 * 32 + 4) .. u16(40 * 512 + 3 * 32 + 4) .. u32(0)
            .. u32(#data) .. u32(#f[2]) .. u16(#f[1])
        -- an extra field here, none in the directory: the two have lengths of their own
        body[#body + 1] = "PK\3\4" .. head .. u16(4) .. f[1] .. "\1\0\0\0" .. data
        directory[#directory + 1] = "PK\1\2\20\0" .. head .. "\0\0" .. ("\0"):rep(10) .. u32(at) .. f[1]
        at = at + 34 + #f[1] + #data
    end
    local d = table.concat(directory)
    comment = comment or ""
    return table.concat(body) .. d .. "PK\5\6\0\0\0\0" .. u16(#files) .. u16(#files) .. u32(#d) .. u32(at) .. u16(#comment) .. comment
end

return function(it, graphics, font)
    local fs = love.filesystem
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got = { ... }
        for i = 1, want.n or #want do if want[i] ~= got[i] then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function none(message) return { n = 2, nil, message } end
    local long = ("abc"):rep(400)
    local pack = zip({ { "x.txt", "hello" }, { "d/y.txt", long, true }, { "d/e/z.txt", "zz", true }, { "empty.txt", "" },
        { "code.lua", "return 'zip ' .. (...)", true } }, "a comment")

    it("a zip archive mounts at a point and reads like a folder", function()
        fs.write("pack.zip", pack)
        eq(fs.mount("pack.zip", "zipped"), true)
        eq(fs.mount("pack.zip", "elsewhere"), true)   -- mounted already: it stays where it is
        all({ "hello", 5 }, fs.read("zipped/x.txt")); all({ "hel", 3 }, fs.read("zipped/x.txt", 3)); all({ "", 0 }, fs.read("zipped/empty.txt"))
        all({ long, 1200 }, fs.read("zipped/d/y.txt"))
        all(none("Could not open file elsewhere/x.txt. Does not exist."), fs.read("elsewhere/x.txt"))
        eq(table.concat(fs.getDirectoryItems("zipped"), ","), "code.lua,d,empty.txt,x.txt"); eq(table.concat(fs.getDirectoryItems("zipped/d"), ","), "e,y.txt")
        local seen = false
        for _, name in ipairs(fs.getDirectoryItems("")) do seen = seen or name == "zipped" end
        eq(seen, true)
        eq(fs.getRealDirectory("zipped/x.txt"):match("[^/]+$"), "pack.zip")
        eq(fs.unmount("pack.zip"), true); eq(fs.unmount("pack.zip"), false)
        all(none("Could not open file zipped/x.txt. Does not exist."), fs.read("zipped/x.txt"))
        fs.remove("pack.zip")
    end)
    it("getInfo knows what is in an archive", function()
        fs.mount(fs.newFileData(pack, "memory.zip"), "zipped")
        local file, dir = fs.getInfo("zipped/d/y.txt"), fs.getInfo("zipped/d")
        eq(file.type, "file"); eq(file.size, 1200)
        local date = os.date("*t", file.modtime + 60)   -- a single precision number is a minute off at most
        eq(date.year, 2020); eq(date.month, 3); eq(date.day, 4)
        eq(dir.type, "directory"); eq(fs.getInfo("zipped").type, "directory"); eq(fs.getInfo("zipped/nope"), nil)
        eq(fs.getInfo("zipped/d", "file"), nil)
        eq(fs.unmount("memory.zip"), true)
    end)
    it("a File, lines, load and require read from an archive", function()
        local data = fs.newFileData(pack, "memory.zip")
        eq(fs.mount(data, "zipped"), true)
        local f = fs.newFile("zipped/d/y.txt")
        eq(f:open("r"), true); eq(f:getSize(), 1200); eq(f:seek(3), true); all({ "abca", 4 }, f:read(4)); eq(f:tell(), 7); eq(f:isEOF(), false)
        f:seek(1199); all({ "c", 1 }, f:read(9)); eq(f:isEOF(), true); f:close()
        for line in fs.lines("zipped/x.txt") do eq(line, "hello") end
        eq(fs.load("zipped/code.lua")("a"), "zip a")
        eq(fs.unmount(data), true); eq(fs.getInfo("zipped"), nil)
    end)
    it("archives in memory go by a name", function()
        eq(fs.mount(love.data.newByteData(pack), "named.zip", "zipped"), true)
        eq(fs.read("zipped/x.txt"), "hello"); eq(fs.getRealDirectory("zipped/x.txt"), "named.zip")
        eq(fs.unmount("named.zip"), true); eq(fs.read("zipped/x.txt"), nil)
    end)
    it("saved files go before an archive at the root", function()
        fs.write("pack.zip", pack)
        eq(fs.mount("pack.zip", "/", true), true); eq(fs.read("x.txt"), "hello")
        fs.write("x.txt", "own"); eq(fs.read("x.txt"), "own")
        fs.remove("x.txt"); eq(fs.read("x.txt"), "hello")
        fs.unmount("pack.zip"); fs.remove("pack.zip")
    end)
    it("mount refuses what it cannot read", function()
        fs.write("bad.zip", ("junk"):rep(20)); fs.write("short.zip", "PK")
        eq(fs.mount("bad.zip", "m"), false); eq(fs.mount("short.zip", "m"), false); eq(fs.mount("nope.zip", "m"), false)
        eq(fs.mount("", "m"), false); eq(fs.mount("../bad.zip", "m"), false); eq(fs.getInfo("m"), nil); eq(fs.unmount("bad.zip"), false)
        fs.remove("bad.zip"); fs.remove("short.zip")
    end)
    it("require looks where love.filesystem does", function()
        fs.createDirectory("mods/box")
        fs.write("mods/one.lua", "return { name = ..., args = select('#', ...) }"); fs.write("mods/box/init.lua", "return { name = ... }")
        local one = require("mods.one")
        eq(one.name, "mods.one"); eq(one.args, 1); eq(require("mods.one"), one); eq(package.loaded["mods.one"], one)
        eq(require("mods.box").name, "mods.box")
        local path = fs.getRequirePath()
        fs.setRequirePath("?.lua;mods/?.lua"); eq(require("one").name, "one"); fs.setRequirePath(path)
        fs.mount(fs.newFileData(pack, "memory.zip"), "zipped"); eq(require("zipped.code"), "zip zipped.code"); fs.unmount("memory.zip")
        refuses("module 'mods.nope' not found:", require, "mods.nope")
        for _, name in ipairs({ "mods.one", "mods.box", "one", "zipped.code" }) do package.loaded[name] = nil end
        fs.remove("mods/one.lua"); fs.remove("mods/box/init.lua"); fs.remove("mods/box"); fs.remove("mods")
    end)
    it("the names of LÖVE 0.10 still answer", function()
        fs.write("x.txt", "one")
        eq(fs.exists("x.txt"), true); eq(fs.exists("nope"), false); eq(fs.isSymlink("x.txt"), false)
        eq(fs.getSize("x.txt"), 3); eq(fs.getSize("nope"), 0); eq(type(fs.getLastModified("x.txt")), "number")
        all(none("File does not exist"), fs.getLastModified("nope"))
        fs.remove("x.txt")
        local packed = love.math.compress(long, "zlib")
        eq(packed:type(), "CompressedData"); eq(love.math.decompress(packed), long); eq(love.math.decompress(packed:getString(), "zlib"), long)
    end)
    if not graphics then return end

    local g = love.graphics
    local function picture()
        local d = love.image.newImageData(4, 2)
        d:setPixel(1, 1, 1, 0, 1, 1)
        return d:encode("png")
    end
    local function same(object, kind, w, h) eq(object:type(), kind); all({ w, h }, object:getDimensions()) end
    it("an image comes from a FileData, a ByteData, a File or an archive", function()
        local png = picture()
        eq(png:getFilename(), "Image.png")
        fs.write("made.png", png:getString())
        same(g.newImage(png), "Image", 4, 2); same(g.newImage(love.data.newByteData(png:getString())), "Image", 4, 2)
        same(g.newImage(fs.newFile("made.png")), "Image", 4, 2); same(g.newImage("made.png", { mipmaps = true, linear = true }), "Image", 4, 2)
        fs.mount(fs.newFileData(zip({ { "p.png", png:getString(), true } }), "memory.zip"), "zipped")
        same(g.newImage("zipped/p.png"), "Image", 4, 2); all({ 1, 0, 1, 1 }, love.image.newImageData("zipped/p.png"):getPixel(1, 1))
        fs.unmount("memory.zip"); fs.remove("made.png")
        refuses("Could not decode file 'junk.png' to ImageData: ", g.newImage, fs.newFileData("junk", "junk.png"))
        refuses("Could not open file nope.png. Does not exist.", g.newImage, "nope.png")
    end)
    it("ImageData comes from a FileData, a File, a string or a ByteData", function()
        local png = picture()
        fs.write("made.png", png:getString())
        for _, from in ipairs({ png, fs.newFile("made.png"), "made.png" }) do
            local d = love.image.newImageData(from)
            same(d, "ImageData", 4, 2); all({ 1, 0, 1, 1 }, d:getPixel(1, 1)); all({ 0, 0, 0, 0 }, d:getPixel(0, 0))
        end
        fs.remove("made.png")
        local bytes = "\255\0\0\255\0\255\0\255"
        all({ 0, 1, 0, 1 }, love.image.newImageData(1, 2, "rgba8", bytes):getPixel(0, 1))
        all({ 1, 0, 0, 1 }, love.image.newImageData(1, 2, "rgba8", love.data.newByteData(bytes)):getPixel(0, 0))
        refuses("The size of the raw byte string must match the ImageData's actual size in bytes.", love.image.newImageData, 2, 2, "rgba8", "abc")
        refuses("Invalid pixel format: zz", love.image.newImageData, 2, 2, "zz"); refuses("Invalid image size.", love.image.newImageData, 0, 1)
        refuses("Could not open file nope.png. Does not exist.", love.image.newImageData, "nope.png")
    end)
    it("a font comes from a FileData, a ByteData or a File", function()
        local data, height = fs.newFileData(font), g.newFont(font, 14):getHeight()
        for _, from in ipairs({ data, love.data.newByteData(data:getString()), fs.newFile(font) }) do
            local f = g.newFont(from, 14)
            eq(f:type(), "Font"); eq(f:getHeight(), height); eq(f:getWidth("wide"), g.newFont(font, 14):getWidth("wide"))
        end
        refuses("TrueType Font loading error: ", g.newFont, fs.newFileData("junk", "j.ttf"), 14)
        refuses("Could not open file nope.ttf. Does not exist.", g.newFont, "nope.ttf", 14); refuses("Invalid TrueType font size: 0", g.newFont, 0)
        eq(g.newImageFont(picture(), "a"):type(), "Font")
    end)
end
