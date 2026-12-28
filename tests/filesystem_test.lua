local T = dofile("tests/runner.lua")
dofile("tests/mock_platform.lua")
dofile("LOVE-WrapLua/filesystem.lua")

-- After loading, redirect saveloc to a real temp dir and fix exists().
-- Named after a file only this process has, so suites of several interpreters can run at the same time.
local function unique(prefix)
    local name = os.tmpname()
    os.remove(name)
    return "/tmp/" .. prefix .. name:match("[^/]+$") .. "/"
end
local TMPDIR = unique("lwl_test_")
os.execute("mkdir -p " .. TMPDIR)

lv1lua.saveloc = TMPDIR
function lv1lua.exists(file)
    local f = io.open(file, "r")
    if f then f:close(); return true end
    return false
end

-- ── write / read ─────────────────────────────────────────────────
T.describe("love.filesystem.write / read", function()
    T.it("write creates a file that read returns", function()
        love.filesystem.write("unit_test.txt", "hello world")
        local content = love.filesystem.read("unit_test.txt")
        T.eq(content, "hello world")
    end)

    T.it("write with size argument truncates content", function()
        love.filesystem.write("trunc.txt", "abcdefgh", 4)
        local content = love.filesystem.read("trunc.txt")
        T.eq(content, "abcd")
    end)

    T.it("read with size argument returns only that many bytes", function()
        love.filesystem.write("sized.txt", "0123456789")
        local part = love.filesystem.read("sized.txt", 3)
        T.eq(part, "012")
    end)

    T.it("read returns nil for missing file", function()
        local content, err = love.filesystem.read("no_such_file_xyz.txt")
        T.ok(content == nil)
        T.istype(err, "string")
    end)
end)

-- ── append ───────────────────────────────────────────────────────
T.describe("love.filesystem.append", function()
    T.it("appends data to existing file", function()
        love.filesystem.write("append_test.txt", "line1")
        love.filesystem.append("append_test.txt", "line2")
        local content = love.filesystem.read("append_test.txt")
        T.ok(content:find("line1"), "original content preserved")
        T.ok(content:find("line2"), "appended content present")
    end)

    T.it("appends verbatim without injecting a newline", function()
        love.filesystem.write("verbatim.txt", "a")
        love.filesystem.append("verbatim.txt", "b")
        love.filesystem.append("verbatim.txt", "c")
        T.eq(love.filesystem.read("verbatim.txt"), "abc")
    end)
end)

-- ── isFile ───────────────────────────────────────────────────────
T.describe("love.filesystem.isFile", function()
    T.it("returns true for a file we wrote", function()
        love.filesystem.write("check_exists.txt", "x")
        T.ok(love.filesystem.isFile("check_exists.txt"))
    end)

    T.it("returns false for a file that does not exist", function()
        T.nok(love.filesystem.isFile("__nonexistent_file__.txt"))
    end)
end)

-- ── lines ────────────────────────────────────────────────────────
T.describe("love.filesystem.lines", function()
    T.it("iterates lines of a written file", function()
        love.filesystem.write("lines_test.txt", "alpha\nbeta\ngamma")
        local lines = {}
        for line in love.filesystem.lines("lines_test.txt") do
            lines[#lines+1] = line
        end
        T.eq(lines[1], "alpha")
        T.eq(lines[2], "beta")
        T.eq(lines[3], "gamma")
    end)

    T.it("a trailing newline does not add an empty last line", function()
        love.filesystem.write("lines_nl.txt", "a\nb\n")
        local n = 0
        for _ in love.filesystem.lines("lines_nl.txt") do n = n + 1 end
        T.eq(n, 2)
    end)

    T.it("strips the carriage return of CRLF lines", function()
        love.filesystem.write("lines_crlf.txt", "a\r\nb")
        local it = love.filesystem.lines("lines_crlf.txt")
        T.eq(it(), "a")
        T.eq(it(), "b")
    end)

    T.it("raises for a missing file", function()
        local ok, err = pcall(love.filesystem.lines, "missing_lines.txt")
        T.nok(ok); T.ok(tostring(err):find("Could not open file missing_lines.txt. Does not exist.", 1, true))
    end)
end)

-- ── newFileData ──────────────────────────────────────────────────
T.describe("love.filesystem.newFileData", function()
    T.it("getString returns the contents", function()
        local fd = love.filesystem.newFileData("payload", "data.bin")
        T.eq(fd:getString(), "payload")
    end)

    T.it("getSize returns byte length", function()
        local fd = love.filesystem.newFileData("12345", "n.bin")
        T.eq(fd:getSize(), 5)
    end)

    T.it("getFilename returns the name", function()
        local fd = love.filesystem.newFileData("", "myfile.dat")
        T.eq(fd:getFilename(), "myfile.dat")
    end)
end)

-- ── getIdentity / setIdentity ────────────────────────────────────
T.describe("love.filesystem.getIdentity / setIdentity", function()
    T.it("getIdentity returns current identity", function()
        lv1lua.loveconf.identity = "my_game"
        T.eq(love.filesystem.getIdentity(), "my_game")
    end)

    T.it("setIdentity updates loveconf.identity", function()
        love.filesystem.setIdentity("new_id")
        T.eq(lv1lua.loveconf.identity, "new_id")
        lv1lua.saveloc = TMPDIR
    end)

    T.it("setIdentity moves the save directory, as in LOVE", function()
        love.filesystem.setIdentity("other_game")
        local dir = love.filesystem.getSaveDirectory()
        lv1lua.saveloc = TMPDIR
        T.ok(dir:find("other_game", 1, true) ~= nil, dir)
    end)
end)

-- ── path helpers ─────────────────────────────────────────────────
T.describe("love.filesystem path helpers", function()
    T.it("getWorkingDirectory returns dataloc+game/", function()
        lv1lua.dataloc = ""
        T.eq(love.filesystem.getWorkingDirectory(), "game/")
    end)

    T.it("getUserDirectory returns saveloc", function()
        T.eq(love.filesystem.getUserDirectory(), lv1lua.saveloc)
    end)

    T.it("getSaveDirectory returns saveloc", function()
        T.eq(love.filesystem.getSaveDirectory(), lv1lua.saveloc)
    end)

    T.it("isFused returns true", function()
        T.ok(love.filesystem.isFused())
    end)

    T.it("mount of a missing archive returns false", function()
        T.nok(love.filesystem.mount("no_such_pack", "/"))
    end)

    T.it("unmount of something never mounted returns false", function()
        T.nok(love.filesystem.unmount("no_such_pack"))
    end)
end)

-- ── mount ────────────────────────────────────────────────────────
T.describe("love.filesystem.mount", function()
    os.execute("mkdir -p " .. TMPDIR .. "pack/sub " .. TMPDIR .. "pack2")
    love.filesystem.write("pack/data.txt", "from pack")
    love.filesystem.write("pack/sub/deep.txt", "deep")
    love.filesystem.write("pack2/data.txt", "from pack2")
    love.filesystem.write("pack2/only2.txt", "only2")

    T.it("a directory in the save folder mounts at a mount point", function()
        T.ok(love.filesystem.mount("pack", "mods"))
        T.eq(love.filesystem.read("mods/data.txt"), "from pack")
        T.eq(love.filesystem.read("mods/sub/deep.txt"), "deep")
        T.ok(love.filesystem.isFile("mods/data.txt"))
        T.ok(love.filesystem.isDirectory("mods/sub"))
        T.eq(love.filesystem.getInfo("mods/data.txt").type, "file")
        T.eq(love.filesystem.getInfo("mods/data.txt").size, 9)
    end)

    T.it("leading and trailing slashes on the mount point do not matter", function()
        T.ok(love.filesystem.unmount("pack"))
        T.ok(love.filesystem.mount("pack", "/mods/"))
        T.eq(love.filesystem.read("mods/data.txt"), "from pack")
    end)

    T.it("files outside the mount point stay hidden", function()
        T.ok(love.filesystem.read("data.txt") == nil)
    end)

    T.it("getDirectoryItems lists the mount point and its contents", function()
        local saved = lv1lua.fileio
        lv1lua.fileio = { list = function(dir)
            local out = {}
            local h = io.popen('ls -1 "' .. dir .. '" 2>/dev/null')
            for line in h:lines() do out[#out + 1] = line end
            h:close()
            return out
        end }
        local items = love.filesystem.getDirectoryItems("mods")
        T.eq(table.concat(items, ","), "data.txt,sub")
        local root = love.filesystem.getDirectoryItems("")
        local found = false
        for _, n in ipairs(root) do if n == "mods" then found = true end end
        T.ok(found, "the mount point shows in its parent")
        lv1lua.fileio = saved
    end)

    T.it("getRealDirectory names the mounted folder", function()
        local dir = love.filesystem.getRealDirectory("mods/data.txt")
        T.eq(dir, TMPDIR .. "pack")
    end)

    T.it("unmount hides the files again", function()
        T.ok(love.filesystem.unmount("pack"))
        T.ok(love.filesystem.read("mods/data.txt") == nil)
        T.nok(love.filesystem.unmount("pack"))
    end)

    T.it("mounting at / overlays the root; later mounts win unless appended", function()
        T.ok(love.filesystem.mount("pack", "/"))
        T.ok(love.filesystem.mount("pack2", "/"))
        T.eq(love.filesystem.read("data.txt"), "from pack2")
        T.eq(love.filesystem.read("only2.txt"), "only2")
        T.ok(love.filesystem.unmount("pack2"))
        T.ok(love.filesystem.mount("pack2", "/", true))
        T.eq(love.filesystem.read("data.txt"), "from pack")
        T.eq(love.filesystem.read("only2.txt"), "only2")
        T.ok(love.filesystem.unmount("pack"))
        T.ok(love.filesystem.unmount("pack2"))
    end)

    T.it("mounting the same archive twice keeps one entry", function()
        T.ok(love.filesystem.mount("pack", "mods"))
        T.ok(love.filesystem.mount("pack", "mods"))
        T.ok(love.filesystem.unmount("pack"))
        T.ok(love.filesystem.read("mods/data.txt") == nil)
    end)

    T.it("load runs a mounted chunk", function()
        love.filesystem.write("pack/chunk.lua", "return 42")
        T.ok(love.filesystem.mount("pack", "code"))
        local chunk = love.filesystem.load("code/chunk.lua")
        T.eq(chunk(), 42)
        T.ok(love.filesystem.unmount("pack"))
    end)
end)

-- ── getInfo ──────────────────────────────────────────────────────
T.describe("love.filesystem.getInfo", function()
    T.it("returns nil for missing entry", function()
        T.ok(love.filesystem.getInfo("__ghost__.txt") == nil)
    end)

    T.it("returns a table with type/size/modtime for existing file", function()
        love.filesystem.write("info_test.txt", "data")
        local info = love.filesystem.getInfo("info_test.txt")
        T.istype(info, "table")
        T.istype(info.type, "string")
        T.istype(info.size, "number")
        T.istype(info.modtime, "number")
    end)

    -- A game tells an empty save from a full one by its size.
    T.it("size is the real byte count", function()
        love.filesystem.write("size_12.txt", "123456789012")
        T.eq(love.filesystem.getInfo("size_12.txt").size, 12)
    end)

    T.it("an empty file has size 0 and is still a file", function()
        love.filesystem.write("size_0.txt", "")
        local info = love.filesystem.getInfo("size_0.txt")
        T.eq(info.size, 0)
        T.eq(info.type, "file")
    end)

    T.it("a directory is reported as a directory, not a file", function()
        os.execute("mkdir -p " .. TMPDIR .. "adir")
        local info = love.filesystem.getInfo("adir")
        T.istype(info, "table")
        T.eq(info.type, "directory")
    end)

    T.it("the filtertype argument rejects the wrong kind", function()
        love.filesystem.write("filt.txt", "x")
        T.ok(love.filesystem.getInfo("filt.txt", "file") ~= nil)
        T.ok(love.filesystem.getInfo("filt.txt", "directory") == nil)
        T.ok(love.filesystem.getInfo("adir", "directory") ~= nil)
        T.ok(love.filesystem.getInfo("adir", "file") == nil)
    end)
end)

-- ── isFile / isDirectory ──────────────────────────────────
T.describe("love.filesystem.isFile / isDirectory", function()
    T.it("a file is a file and not a directory", function()
        love.filesystem.write("plain.txt", "x")
        T.ok(love.filesystem.isFile("plain.txt"))
        T.nok(love.filesystem.isDirectory("plain.txt"))
    end)

    T.it("a directory is a directory and not a file", function()
        os.execute("mkdir -p " .. TMPDIR .. "bdir")
        T.ok(love.filesystem.isDirectory("bdir"))
        T.nok(love.filesystem.isFile("bdir"))
    end)

    T.it("a missing path is neither", function()
        T.nok(love.filesystem.isFile("__ghost_dir__"))
        T.nok(love.filesystem.isDirectory("__ghost_dir__"))
    end)
end)

-- ── getDirectoryItems merges both roots ───────────────────
T.describe("love.filesystem.getDirectoryItems", function()
    -- The mock `files` VFS stands in for the console's native listing; the game
    -- root and the save root are separate directories there.
    local function seed(dir, names)
        files.mkdir(dir)
        for _, n in ipairs(names) do files.mkdir(dir .. "/" .. n) end
    end

    T.it("lists the shipped files and the saved ones together", function()
        lv1lua.dataloc = ""
        lv1lua.saveloc = "SAVE/"
        seed("game/assets", { "ship.png", "level.map" })
        seed("SAVE/assets", { "slot1.sav" })

        local items = love.filesystem.getDirectoryItems("assets")
        local found = {}
        for _, n in ipairs(items) do found[n] = true end
        T.ok(found["ship.png"],  "shipped file missing")
        T.ok(found["level.map"], "shipped file missing")
        T.ok(found["slot1.sav"], "saved file missing from the listing")
    end)

    T.it("OneLua entry tables from files.list come back as plain names", function()
        lv1lua.dataloc = ""
        lv1lua.saveloc = "SAVE/"
        seed("game/entries", { "b.ogg", "a.ogg" })

        local items = love.filesystem.getDirectoryItems("entries")
        T.eq(#items, 2)
        T.eq(items[1], "a.ogg")
        T.eq(items[2], "b.ogg")
    end)

    T.it("a name present in both roots appears once", function()
        lv1lua.dataloc = ""
        lv1lua.saveloc = "SAVE/"
        seed("game/both", { "config.lua" })
        seed("SAVE/both", { "config.lua" })

        local items = love.filesystem.getDirectoryItems("both")
        local count = 0
        for _, n in ipairs(items) do
            if n == "config.lua" then count = count + 1 end
        end
        T.eq(count, 1)
    end)

    T.it("the listing is sorted", function()
        lv1lua.dataloc = ""
        lv1lua.saveloc = "SAVE/"
        seed("game/sorted", { "c.txt", "a.txt" })
        seed("SAVE/sorted", { "b.txt" })

        local items = love.filesystem.getDirectoryItems("sorted")
        T.eq(items[1], "a.txt")
        T.eq(items[2], "b.txt")
        T.eq(items[3], "c.txt")
        lv1lua.saveloc = TMPDIR
    end)
end)

-- ── newFile (constructor only) ───────────────────────────────────
T.describe("love.filesystem.newFile", function()
    T.it("creates a file object with expected methods", function()
        local f = love.filesystem.newFile("dummy.txt")
        T.ok(f.open,        "should have open")
        T.ok(f.read,        "should have read")
        T.ok(f.write,       "should have write")
        T.ok(f.close,       "should have close")
        T.ok(f.getFilename, "should have getFilename")
        T.eq(f:getFilename(), "dummy.txt")
    end)

    T.it("newFile(name, mode) opens the file in that mode", function()
        local f = love.filesystem.newFile("nf_mode.txt", "w")
        T.ok(f:isOpen())
        f:write("saved")
        f:close()
        T.eq(love.filesystem.read("nf_mode.txt"), "saved")
    end)

    T.it("isOpen returns false before open() is called", function()
        local f = love.filesystem.newFile("dummy2.txt")
        T.nok(f:isOpen())
    end)

    T.it("open+read+close roundtrip", function()
        love.filesystem.write("newfile_rw.txt", "content here")
        local f = love.filesystem.newFile("newfile_rw.txt")
        T.ok(f:open("r"), "open should return true")
        local data = f:read()
        T.eq(data, "content here")
        f:close()
        T.nok(f:isOpen())
    end)
end)

-- ── close-on-quit sweep ───────────────────────────────────
T.describe("love.filesystem close-on-quit", function()
    T.it("closeOpenFiles closes a handle left open by the game", function()
        local f = love.filesystem.newFile("quit_open.txt")
        T.ok(f:open("w"), "open should succeed")
        f:write("unsaved")
        T.ok(f:isOpen(), "handle is open before quit")
        lv1lua.core.closeOpenFiles()
        T.nok(f:isOpen(), "handle should be closed by the sweep")
    end)

    T.it("the flushed data is on disk after the sweep", function()
        local f = love.filesystem.newFile("quit_flush.txt")
        f:open("w")
        f:write("persisted")
        lv1lua.core.closeOpenFiles()
        T.eq(love.filesystem.read("quit_flush.txt"), "persisted")
    end)

    T.it("an already-closed handle is not tracked", function()
        local f = love.filesystem.newFile("quit_closed.txt")
        f:open("w"); f:write("x"); f:close()
        -- Sweeping again must not error on the already-closed handle.
        lv1lua.core.closeOpenFiles()
        T.nok(f:isOpen())
    end)
end)

-- Cleanup
os.execute("rm -rf " .. TMPDIR)

-- ── 3DS: every file goes through the System.openFile adapter ─────
-- lpp-3ds rebinds io.open to a handle-based call (the mock does the same), so
-- this block fails on any io.open left in the shared modules.
__MODE = "3DS"
dofile("tests/setup.lua")
local ROOT = unique("lwl_3ds_")
os.execute("mkdir -p " .. ROOT .. "game " .. ROOT .. "save")
lv1lua.dataloc = ROOT
lv1lua.loveconf = { identity = "fs3ds" }
dofile("LOVE-WrapLua/core/runtime.lua")
lv1lua.dataloc = ROOT
dofile("LOVE-WrapLua/3DS/fileio.lua")
dofile("LOVE-WrapLua/filesystem.lua")
lv1lua.saveloc = ROOT .. "save/"

T.describe("love.filesystem [3DS adapter]", function()
    T.it("write then read round-trips", function()
        T.ok(love.filesystem.write("a.txt", "hello 3ds"))
        T.eq(love.filesystem.read("a.txt"), "hello 3ds")
    end)

    T.it("a shorter rewrite truncates (FCREATE alone would not)", function()
        love.filesystem.write("t.txt", "a long first version")
        love.filesystem.write("t.txt", "short")
        T.eq(love.filesystem.read("t.txt"), "short")
    end)

    T.it("append adds to the end", function()
        love.filesystem.write("ap.txt", "one")
        love.filesystem.append("ap.txt", "two")
        T.eq(love.filesystem.read("ap.txt"), "onetwo")
    end)

    T.it("read with a size returns only that many bytes", function()
        love.filesystem.write("sz.txt", "abcdef")
        T.eq(love.filesystem.read("sz.txt", 3), "abc")
    end)

    T.it("getInfo reports a file with its real size", function()
        love.filesystem.write("info.txt", "12345")
        local info = love.filesystem.getInfo("info.txt")
        T.eq(info.type, "file")
        T.eq(info.size, 5)
    end)

    T.it("createDirectory makes a directory isDirectory sees", function()
        T.ok(love.filesystem.createDirectory("levels"))
        T.ok(love.filesystem.isDirectory("levels"))
        T.nok(love.filesystem.isFile("levels"))
        T.eq(love.filesystem.getInfo("levels").type, "directory")
    end)

    T.it("getDirectoryItems merges the game and save roots", function()
        local f = io.__lv1RealOpen(ROOT .. "game/shipped.txt", "wb")
        f:write("x"); f:close()
        love.filesystem.write("saved.txt", "y")
        local seen = {}
        for _, n in ipairs(love.filesystem.getDirectoryItems("")) do seen[n] = true end
        T.ok(seen["shipped.txt"], "game file listed")
        T.ok(seen["saved.txt"], "save file listed")
    end)

    T.it("newFile writes, seeks and reads back", function()
        local f = love.filesystem.newFile("nf.txt")
        T.ok(f:open("w"))
        f:write("abcdef")
        f:close()
        T.ok(f:open("r"))
        f:seek(2)
        T.eq(f:read(2), "cd")
        T.eq(f:getSize(), 6)
        f:close()
    end)

    T.it("remove deletes a saved file", function()
        love.filesystem.write("gone.txt", "x")
        love.filesystem.remove("gone.txt")
        T.eq(love.filesystem.getInfo("gone.txt"), nil)
    end)

    T.it("load compiles a chunk without the standard loadfile", function()
        local f = io.__lv1RealOpen(ROOT .. "game/mod.lua", "wb")
        f:write("return 40 + 2"); f:close()
        local chunk = love.filesystem.load("mod.lua")
        T.eq(chunk(), 42)
    end)
end)

os.execute("rm -rf " .. ROOT)

-- ── A backend that answers through lv1lua.fileio hooks (the native PSP one) ──
-- stat gives kind, size and modtime in one call, saveDirectory picks the save folder, list and mkdir are native.
dofile("tests/mock_common.lua")
local NROOT = unique("lwl_hooks_")
os.execute("mkdir -p " .. NROOT .. "game/sub " .. NROOT .. "save")
local function put(path, data) local f = io.open(NROOT .. path, "wb"); f:write(data); f:close() end
put("game/hello.txt", "hi\n")
put("game/sub/x.lua", "return 7")
local statCalls = 0
lv1lua.mode = "PSPNative"
lv1lua.dataloc = NROOT
lv1lua.loveconf = { identity = "hooks" }
lv1lua.fileio = {
    open = io.open,
    loadfile = loadfile,
    stat = function(path)
        statCalls = statCalls + 1
        local p = io.popen("stat -c '%F %s %Y' '" .. path .. "' 2>/dev/null")
        local out = p:read("*a"); p:close()
        local size, mt = out:match("(%d+) (%d+)%s*$")
        if not size then return nil end
        return out:find("^directory") and "directory" or "file", tonumber(size), tonumber(mt)
    end,
    list = function(dir)
        local t = {}
        local p = io.popen("ls -A '" .. dir .. "' 2>/dev/null")
        for n in p:read("*a"):gmatch("[^\n]+") do t[#t + 1] = n end
        p:close()
        return t
    end,
    mkdir = function(path) return os.execute("mkdir '" .. path .. "' 2>/dev/null") end,
    remove = function(path) return os.remove(path) ~= nil end,
    saveDirectory = function(identity) return NROOT .. "save/" end,
}
lv1lua.exists = function(path) return lv1lua.fileio.stat(path) ~= nil end
dofile("LOVE-WrapLua/filesystem.lua")
local fs = love.filesystem

T.describe("love.filesystem over fileio hooks", function()
    T.it("saveDirectory hook sets the save folder", function()
        T.eq(fs.getSaveDirectory(), NROOT .. "save/")
    end)

    T.it("getInfo takes size and modtime from one stat", function()
        statCalls = 0
        local info = fs.getInfo("hello.txt")
        T.eq(info.type, "file"); T.eq(info.size, 3)
        T.ok(info.modtime > 0, "real modtime")
        local calls = statCalls
        fs.getInfo("hello.txt")
        T.eq(statCalls, calls, "second getInfo is cached")
    end)

    T.it("a leading slash names the same file", function()
        T.eq(fs.read("/hello.txt"), "hi\n")
        T.eq(#fs.getDirectoryItems("/sub/"), 1)
    end)

    T.it("createDirectory makes every missing level", function()
        T.ok(fs.createDirectory("a/b/c"))
        T.eq(fs.getInfo("a/b/c").type, "directory")
    end)

    T.it("write and append make the parent directories", function()
        T.ok(fs.write("p/q/r.txt", "1"))
        T.ok(fs.append("p/q/r.txt", "2"))
        T.eq(fs.read("p/q/r.txt"), "12")
        T.ok(fs.append("n/new.log", "x"))
        T.eq(fs.read("n/new.log"), "x")
    end)

    T.it("lv1lua.core.resolvePath gives the real path, save first", function()
        T.eq(lv1lua.core.resolvePath("hello.txt"), NROOT .. "game/hello.txt")
        fs.write("hello.txt", "mine")
        T.eq(lv1lua.core.resolvePath("hello.txt"), NROOT .. "save/hello.txt")
        fs.remove("hello.txt")
        T.ok(lv1lua.core.resolvePath("nope.txt") == nil)
    end)

    T.it("newFileData(path) reads the file", function()
        local fd = fs.newFileData("sub/x.lua")
        T.eq(fd:getString(), "return 7"); T.eq(fd:getFilename(), "sub/x.lua")
        T.eq(fd:type(), "FileData"); T.ok(fd:typeOf("Data"))
        T.nok(fs.newFileData("missing.bin"))
    end)

    dofile("tests/native_psp/file_cases.lua")(T.it)

    T.it("File: modes, lines, EOF, errors", function()
        local f = fs.newFile("note.txt", "w")
        T.ok(f:isOpen()); T.eq(f:getMode(), "w")
        T.ok(f:write("hello\nworld")); f:close()
        T.eq(f:getMode(), "c")
        local r = fs.newFile("note.txt")
        T.nok(r:isOpen()); T.ok(r:open("r"))
        local lines = {}
        for l in r:lines() do lines[#lines + 1] = l end
        T.eq(#lines, 2); T.eq(lines[2], "world")
        T.ok(r:isEOF())
        T.nok(r:open("r"), "already open")
        r:close()
        local a = fs.newFile("note.txt", "a"); a:write("!"); a:close()
        T.eq(fs.read("note.txt"), "hello\nworld!")
        T.ok(fs.newFile("missing.txt", "r") == nil)
        local x = fs.newFile("x.txt")
        T.nok(pcall(x.open, x, "q"))
        T.eq(x:type(), "File"); T.ok(x:typeOf("Object"))
        local rd = fs.newFile("note.txt", "r")
        local data, n = rd:read()
        T.eq(data, "hello\nworld!"); T.eq(n, 12)
        T.nok(rd:write("z"), "read-only handle refuses writes")
        rd:close()
    end)

    T.it("source and require-path getters exist", function()
        T.eq(fs.getSource(), NROOT .. "game/")
        T.istype(fs.getRequirePath(), "string")
        T.istype(fs.getCRequirePath(), "string")
    end)
end)

os.execute("rm -rf " .. NROOT)

io.write("\n=== love.filesystem ===\n")
return T.summary()
