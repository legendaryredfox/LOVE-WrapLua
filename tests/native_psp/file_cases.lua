-- love.filesystem at its edges, as cases that hold in LÖVE 11.5, on the native engine and on its mock.
-- Returns function(it), where it(name, fn) runs a case.
return function(it)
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

    it("what is not there gives nil and LÖVE's message", function()
        local missing = none("Could not open file nope.txt. Does not exist.")
        all(missing, fs.read("nope.txt")); all(missing, fs.newFile("nope.txt", "r")); all(missing, fs.load("nope.txt"))
        all(missing, fs.newFile("nope.txt"):read()); all(missing, fs.newFile("nope.txt"):open("r")); all(missing, fs.newFileData("nope.txt"))
        refuses(missing[2], fs.lines, "nope.txt")
        eq(fs.remove("nope.txt"), false)
    end)
    it("load raises on a file that is not Lua", function()
        fs.write("bad.lua", "x = = 1")
        refuses("Syntax error: ", fs.load, "bad.lua"); refuses("bad.lua:1: unexpected symbol near '='", fs.load, "bad.lua")
        fs.remove("bad.lua")
    end)
    it("remove leaves a directory that is not empty", function()
        fs.createDirectory("box/inner"); fs.write("box/f.txt", "abc")
        eq(fs.remove("box"), false); eq(fs.getInfo("box/f.txt").size, 3)
        eq(fs.remove("box/f.txt"), true); eq(fs.remove("box"), false); eq(fs.remove("box/inner"), true); eq(fs.remove("box"), true)
        eq(fs.getInfo("box"), nil)
    end)
    it("read gives a FileData when asked", function()
        fs.write("x.txt", "one\ntwo")
        local data, size = fs.read("data", "x.txt")
        eq(data:type(), "FileData"); eq(data:getString(), "one\ntwo"); eq(size, 7)
        all({ "one", 3 }, fs.read("string", "x.txt", 3)); all({ "on", 2 }, fs.read("x.txt", 2))
        fs.remove("x.txt")
    end)
    it("getInfo fills the table it is given", function()
        fs.write("x.txt", "one")
        local t = { a = 1 }
        eq(fs.getInfo("x.txt", t), t); eq(t.type, "file"); eq(t.size, 3); eq(t.a, 1)
        eq(fs.getInfo("x.txt", "file", t), t); eq(fs.getInfo("x.txt", "directory", t), nil)
        if math.abs(t.modtime - os.time()) > 2 * 86400 then fail(1, "written now, dated %d", t.modtime) end
        refuses("Invalid file type 'zz', expected one of: 'file', 'directory', 'symlink', 'other'", fs.getInfo, "x.txt", "zz")
        fs.remove("x.txt")
    end)
    it("a closed File reads itself, an open one keeps to its mode", function()
        fs.write("x.txt", "one\ntwo")
        local f = fs.newFile("x.txt")
        eq(f:getMode(), "c"); all({ "one\ntwo", 7 }, f:read()); eq(f:isOpen(), false)
        local n = 0; for line in f:lines() do n = n + 1; eq(line, n == 1 and "one" or "two") end; eq(n, 2)
        all(none("File is not opened for writing."), f:write("a")); all(none("File is not opened for writing."), f:flush())
        all(none("Invalid position."), f:tell()); eq(f:seek(0), false); eq(f:close(), false)
        eq(f:open("c"), true); eq(f:isOpen(), false)
        refuses("Invalid file open mode 'x', expected one of: 'c', 'r', 'w', 'a'", f.open, f, "x")
        eq(f:open("r"), true); eq(f:open("r"), false); all(none("File is not opened for writing."), f:write("a"))
        eq(f:close(), true); eq(f:open("a"), true); all(none("File is not opened for reading."), f:read()); f:close()
        fs.remove("x.txt")
    end)
    it("a File keeps its buffer mode and size", function()
        local f = fs.newFile("x.txt")
        all({ "none", 0 }, f:getBuffer()); eq(f:setBuffer("full", 1000), true); all({ "full", 1000 }, f:getBuffer())
        eq(f:setBuffer("full", -1), false); eq(f:setBuffer("line"), true); all({ "line", 0 }, f:getBuffer())
        refuses("Invalid file buffer mode 'x', expected one of: 'none', 'line', 'full'", f.setBuffer, f, "x")
        f:open("w"); all({ "line", 0 }, f:getBuffer()); f:write("a\nb"); f:close(); eq(fs.read("x.txt"), "a\nb")
        fs.remove("x.txt")
    end)
    it("getDirectoryItems gives the names the game wrote", function()
        fs.createDirectory("list"); fs.createDirectory("list/sub"); fs.write("list/low.txt", ""); fs.write("list/UP.TXT", ""); fs.write("list/A long Name.txt", "")
        local names = fs.getDirectoryItems("list")
        table.sort(names); eq(table.concat(names, ","), "A long Name.txt,UP.TXT,low.txt,sub")
        for _, name in ipairs(names) do fs.remove("list/" .. name) end
        eq(#fs.getDirectoryItems("list"), 0); eq(fs.remove("list"), true)
    end)
end
