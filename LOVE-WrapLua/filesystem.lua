lv1lua.loadOnce("LOVE-WrapLua/core/util.lua")
lv1lua.core = lv1lua.core or {}
-- Files go through the core/fileio.lua seam (lpp-3ds has no io.open).
local function fileio() return lv1lua.fileio or {} end

-- Mounted zip archives by their root. What is inside one has the path root .. "/" .. name, and the root is the archive's own path with a
-- ":" after it, which no file here can have, so the archive itself is still a file.
local archives = {}
local function archived(path)
    for root, archive in pairs(archives) do
        if path == root then return archive, "" end
        if path:sub(1, #root + 1) == root .. "/" then return archive, path:sub(#root + 2) end
    end
end
local function open(path, mode)
    local archive, name = archived(path)
    if archive then
        local bytes = mode == "rb" and archive:read(name)
        if not bytes then return nil, "Could not read " .. path end
        return lv1lua.core.stringFile(bytes)
    end
    return (fileio().open or io.open)(path, mode)
end

-- Registry of newFile handles that are currently open. Weak-keyed so a forgotten
-- handle cannot leak (its io finalizer still flushes it), while any handle the
-- game is still holding at quit gets an explicit close. write /
-- append already close immediately, so only long-lived newFile handles matter.
local _openFiles = setmetatable({}, { __mode = "k" })

-- Closes every still-open newFile handle. Called from love.event.quit before
-- lv1lua.running goes false, so a save is flushed instead of lost when the app
-- or emulator exits (Vita3K #3918 / #3659).
function lv1lua.core.closeOpenFiles()
    local pending = {}
    for f in pairs(_openFiles) do pending[#pending + 1] = f end
    for _, f in ipairs(pending) do f:close() end
end

-- The save directory follows the identity where the console keeps per-title
-- data (Vita, 3DS), as LOVE's does; the PSP and PS3 builds keep one folder
-- beside the game, which a single-game install does not need to split.
local function saveDirectory(identity)
    if fileio().saveDirectory then return fileio().saveDirectory(identity) end
    if lv1lua.isPSP then return "ms0:/PSP/GAME/LOVE-WrapLua/savedata/" end
    if lv1lua.mode == "PS3" then return lv1lua.dataloc .. "savedata/" end
    -- Not under dataloc: a 3DS CIA runs from romfs:/, which is read-only.
    if lv1lua.mode == "3DS" then return "/3ds/data/" .. identity .. "/" end
    return "ux0:/data/" .. identity .. "/savedata/"
end

local function makeSaveDirectory()
    if lv1lua.mode == "OneLua" then
        if not files.exists(lv1lua.saveloc) then files.mkdir(lv1lua.saveloc) end
    elseif lv1lua.mode == "lpp-vita" then
        if not System.doesDirExist(lv1lua.saveloc) then
            System.createDirectory("ux0:/data/" .. lv1lua.loveconf.identity)
            System.createDirectory(lv1lua.saveloc)
        end
    elseif fileio().mkdir then
        if lv1lua.mode == "3DS" then fileio().mkdir("/3ds/data/") end
        fileio().mkdir(lv1lua.saveloc)
    end
end

lv1lua.saveloc = saveDirectory(lv1lua.loveconf.identity)
makeSaveDirectory()

-- ── Paths, stat and listing ──────────────────────────────────────
-- A game-relative name lives in one of two places: the writable save directory
-- (checked first, so a saved file shadows the shipped one, as LOVE does) or the
-- read-only game directory.
local function savePath(file) return lv1lua.saveloc .. file end
-- LOVE names are relative to the roots; a leading "/" names the same file.
local function clean(file) return (file:gsub("^/+", "")) end
local function gamePath(file) return lv1lua.dataloc .. "game/" .. file end

-- Each native stat or listing costs about 11 ms on OneLua in PPSSPP, so answers are kept. The game
-- directory is read-only and its answers last for good; the save directory changes only through this
-- module, which drops every save answer whenever it writes, removes or creates something.
local gameMeta, saveMeta, gameLists, saveLists = {}, {}, {}, {}

local function dropSaveCache()
    if next(saveMeta) or next(saveLists) then saveMeta, saveLists = {}, {} end
end
lv1lua.core.dropFilesystemCache = dropSaveCache

local function meta(path, inSave)
    local archive, name = archived(path)
    if archive then return archive:info(name) end
    local m = inSave and saveMeta or gameMeta
    local e = m[path]
    if not e then
        local stat = fileio().stat
        if stat then
            -- One native call answers existence, kind, size and date.
            local kind, size, modtime = stat(path)
            e = { exists = kind ~= nil, dir = kind == "directory", size = kind == "file" and size or nil,
                  modtime = modtime }
        else
            e = { exists = lv1lua.exists(path) and true or false }
        end
        m[path] = e
    end
    return e
end

local mountsFront, mountsBack = {}, {}

-- Path of `file` inside a mounted directory, or nil when the file is outside the mount point.
local function mountedPath(m, file)
    local point = m.point
    if point == "" then
        if file == "" then return m.root end
        return m.root .. "/" .. file
    end
    if file == point then return m.root end
    if file:sub(1, #point + 1) == point .. "/" then
        return m.root .. "/" .. file:sub(#point + 2)
    end
    return nil
end

local function resolveMounted(list, file)
    for i = 1, #list do
        local m = list[i]
        local path = mountedPath(m, file)
        if path and meta(path, m.inSave).exists then return path, m.inSave, m end
    end
end

local function resolve(file)
    file = clean(file)
    local sp = savePath(file)
    if meta(sp, true).exists then return sp, true end
    local path, inSave, m = resolveMounted(mountsFront, file)
    if path then return path, inSave, m end
    local gp = gamePath(file)
    if meta(gp, false).exists then return gp, false end
    path, inSave, m = resolveMounted(mountsBack, file)
    if path then return path, inSave, m end
    return nil
end

lv1lua.core.resolvePath = function(file) return (resolve(file)) end
-- The path of a game file for an SDK call, or nil when there is none. A file in a mounted archive has no path an SDK can open: its
-- bytes come second.
function lv1lua.core.locateFile(file)
    local path = resolve(file)
    if not path then return nil end
    local archive, name = archived(path)
    return path, archive and archive:read(name) or nil
end

-- Directory test. Each SDK exposes a different subset, so the native call is
-- probed; the fallback is "it exists but cannot be opened as a byte stream",
-- which is what a directory looks like through the console io layers.
local function probeDir(path)
    if fileio().isDir then return fileio().isDir(path) end
    if lv1lua.mode == "lpp-vita" and type(System) == "table"
       and type(System.doesDirExist) == "function" then
        return System.doesDirExist(path) and true or false
    end
    if lv1lua.mode == "OneLua" and type(files) == "table"
       and type(files.isdir) == "function" then
        return files.isdir(path) and true or false
    end
    local f = open(path, "rb")
    -- A path that exists (the caller checked) but will not open is a directory
    -- on the console io layers.
    if not f then return true end
    -- Where it does open, a directory still refuses to be read: the read fails
    -- with an error, while an empty file just reports end of data.
    local byte, err = f:read(1)
    f:close()
    return byte == nil and err ~= nil
end

-- `inSave` selects the cache the answer lives in; callers got it from resolve.
local function isDirPath(path, inSave)
    local e = meta(path, inSave)
    if e.dir == nil then e.dir = probeDir(path) and true or false end
    return e.dir
end

-- Byte size of a real file, or nil when it cannot be measured.
local function probeSize(path)
    local f = open(path, "rb")
    if not f then return nil end
    local ok, size = pcall(f.seek, f, "end")
    f:close()
    if ok and type(size) == "number" then return size end
    return nil
end

local function fileSize(path, inSave)
    local e = meta(path, inSave)
    if e.size == nil then e.size = probeSize(path) or false end
    return e.size or nil
end

local function listNative(dir)
    local archive, name = archived(dir)
    if archive then return archive:list(name) end
    if fileio().list then return fileio().list(dir) end
    if lv1lua.mode == "OneLua" and type(files) == "table" and files.list then
        -- The SDK returns one table per entry ({ name, path, ext, size, ... }),
        -- not a list of names.
        local out = {}
        for _, entry in ipairs(files.list(dir) or {}) do
            out[#out + 1] = (type(entry) == "table" and entry.name) or entry
        end
        return out
    end
    if lv1lua.mode == "lpp-vita" and type(System) == "table" and System.listDirectory then
        local out = {}
        for _, entry in ipairs(System.listDirectory(dir) or {}) do
            out[#out + 1] = (type(entry) == "table" and entry.name) or entry
        end
        return out
    end
    return nil
end

local function missing(file) return "Could not open file " .. file .. ". Does not exist." end

local function oneOf(what, value, names)
    for i = 1, #names do if names[i] == value then return end end
    error(("Invalid %s '%s', expected one of: '%s'"):format(what, tostring(value), table.concat(names, "', '")), 3)
end

-- read(name, size) or read(container, name, size), where the container "data" asks for a FileData.
function love.filesystem.read(file, size, containerSize)
    local container
    if type(size) == "string" then container, file, size = file, size, containerSize end
    local path = resolve(file)
    if not path then return nil, missing(file) end
    local f = open(path, "rb")
    if not f then return nil, "Could not open file " .. file end
    local contents = size and f:read(size) or f:read("*a")
    f:close()
    if container == "data" and contents then return love.filesystem.newFileData(contents, file), #contents end
    return contents, contents and #contents or 0
end

local ensureParents

function love.filesystem.write(file, data, size)
    local mode = lv1lua.mode == "PS3" and "w+" or "wb"
    file = clean(file)
    ensureParents(file)
    dropSaveCache()
    local content = size and string.sub(data, 1, size) or data
    if fileio().write then
        local ok = fileio().write(lv1lua.saveloc..file, content)
        if ok ~= nil then return ok, not ok and "Write error" or nil end
    end
    local f = open(lv1lua.saveloc..file, mode)
    if not f then return false, "Cannot open for writing" end
    local ok = f:write(content)
    f:close()
    return ok ~= nil, ok == nil and "Write error" or nil
end

function love.filesystem.append(file, data, size)
    file = clean(file)
    ensureParents(file)
    dropSaveCache()
    local f = open(lv1lua.saveloc..file, "ab")
    if not f then return false, "Cannot open for appending" end
    local content = size and string.sub(data, 1, size) or data
    local ok = f:write(content)
    f:close()
    return ok ~= nil
end

function love.filesystem.isFile(file)
    local path, inSave = resolve(file)
    return path ~= nil and not isDirPath(path, inSave)
end

function love.filesystem.isDirectory(path)
    local full, inSave = resolve(path)
    return full ~= nil and isDirPath(full, inSave)
end

-- LOVE's getInfo. `size` is the real byte count for a file; `modtime` is the
-- date a fileio.stat hook reports, else 0: most SDKs here expose no file date,
-- and inventing one would break the "newer than" comparisons games use it for.
-- A table given last, after the filter or without one, is filled and returned.
function love.filesystem.getInfo(file, filtertype, info)
    if type(filtertype) == "table" then filtertype, info = nil, filtertype end
    if filtertype then oneOf("file type", filtertype, { "file", "directory", "symlink", "other" }) end
    local path, inSave = resolve(file)
    if not path then return nil end

    local ftype = isDirPath(path, inSave) and "directory" or "file"
    if filtertype and filtertype ~= ftype then return nil end

    info = info or {}
    info.type    = ftype
    info.size    = ftype == "file" and (fileSize(path, inSave) or 0) or 0
    info.modtime = meta(path, inSave).modtime or 0
    return info
end

-- Names from LOVE 0.10 that LOVE 11 still answers to.
function love.filesystem.exists(file) return (resolve(file)) ~= nil end
function love.filesystem.isSymlink() return false end
function love.filesystem.getSize(file)
    local info = love.filesystem.getInfo(file)
    return info and info.size or 0
end
function love.filesystem.getLastModified(file)
    local info = love.filesystem.getInfo(file)
    if not info then return nil, "File does not exist" end
    return info.modtime
end

function love.filesystem.load(file)
    local path = resolve(file)
    if not path then return nil, missing(file) end
    local chunk, err
    if archived(path) then
        local bytes = love.filesystem.read(file)
        -- in pieces, the form every Lua version takes
        chunk, err = load(function() local piece = bytes; bytes = nil; return piece end, "@" .. clean(file))
    else
        chunk, err = (fileio().loadfile or loadfile)(path)
    end
    if not chunk then error("Syntax error: " .. tostring(err), 2) end
    return chunk
end

function love.filesystem.remove(file)
    file = clean(file)
    local path = savePath(file)
    if not meta(path, true).exists then return false end
    if isDirPath(path, true) then
        for _, name in ipairs(listNative(path) or {}) do
            if name ~= "." and name ~= ".." then return false end
        end
    end
    dropSaveCache()
    if lv1lua.mode == "OneLua" then
        return files.delete(lv1lua.saveloc..file)
    elseif lv1lua.mode == "lpp-vita" then
        return System.deleteFile(lv1lua.saveloc..file)
    elseif fileio().remove then
        return fileio().remove(lv1lua.saveloc..file)
    end
    return false
end

local function makeDirectory(full)
    if lv1lua.mode == "OneLua" then
        if not files.exists(full) then files.mkdir(full) end
        return true
    elseif lv1lua.mode == "lpp-vita" then
        if not System.doesDirExist(full) then System.createDirectory(full) end
        return true
    elseif fileio().mkdir then
        return fileio().mkdir(full)
    end
    return false
end

-- Recursive, as LOVE's: every missing level is made.
function love.filesystem.createDirectory(path)
    path = clean(path):gsub("/+$", "")
    dropSaveCache()
    local ok, dir = true, ""
    for part in path:gmatch("[^/]+") do
        dir = dir .. part
        local full = lv1lua.saveloc .. dir
        if lv1lua.exists(full) then ok = true else ok = makeDirectory(full) end
        dir = dir .. "/"
    end
    dropSaveCache()
    return ok
end

-- A write into a folder that is not there yet makes the folder first.
function ensureParents(file)
    local dir = file:match("^(.*)/[^/]*$")
    if dir and not meta(savePath(dir), true).exists then love.filesystem.createDirectory(dir) end
end

-- Both roots are listed and merged: a game writes into the save directory and
-- then expects to find those files next to the ones it shipped. Duplicates
-- collapse (the save copy shadows the shipped one, as in read), and the result
-- is sorted so a game that renders a file list gets a stable order.
local function listCached(path, inSave)
    local lists = inSave and saveLists or gameLists
    local key = "\0" .. path
    local list = lists[key]
    if not list then
        list = listNative(path) or {}
        lists[key] = list
    end
    return list
end

local function mountContribution(m, path, out)
    local point = m.point
    if point == "" or path == point or path:sub(1, #point + 1) == point .. "/" then
        local sub = point == "" and path or path:sub(#point + 2)
        local native = sub == "" and m.root or (m.root .. "/" .. sub)
        if meta(native, m.inSave).exists then
            out[#out + 1] = archives[m.root] and listNative(native) or listCached(native, m.inSave)
        end
    elseif point ~= "" and (path == "" or point:sub(1, #path + 1) == path .. "/") then
        local rest = path == "" and point or point:sub(#path + 2)
        out[#out + 1] = { (rest:match("^[^/]+")) }
    end
end

function love.filesystem.getDirectoryItems(path)
    path = clean(path):gsub("/+$", "")
    local game, save = gameLists[path], saveLists[path]
    if not game then
        game = listNative(gamePath(path)) or {}
        gameLists[path] = game
    end
    if not save then
        save = listNative(savePath(path)) or {}
        saveLists[path] = save
    end
    local sources = { game, save }
    for i = 1, #mountsFront do mountContribution(mountsFront[i], path, sources) end
    for i = 1, #mountsBack do mountContribution(mountsBack[i], path, sources) end
    local seen, items = {}, {}
    for _, dir in ipairs(sources) do
        for _, name in ipairs(dir) do
            if name ~= "" and name ~= "." and name ~= ".." and not seen[name] then
                seen[name] = true
                items[#items + 1] = name
            end
        end
    end
    table.sort(items)
    return items
end

-- LOVE yields each line without its terminator ("\n" or "\r\n") and no empty
-- line after a final newline.
function love.filesystem.lines(file)
    local content, err = love.filesystem.read(file)
    if not content then error(err, 2) end
    if content:sub(-1) ~= "\n" then content = content .. "\n" end
    local lines = {}
    for line in content:gmatch("([^\n]*)\n") do
        lines[#lines+1] = (line:gsub("\r$", ""))
    end
    local i = 0
    return function()
        i = i + 1
        return lines[i]
    end
end

-- ── File ─────────────────────────────────────────────────────────
local File = lv1lua.util.class("File")

local function openFor(name, mode)
    if mode == "r" then
        local path = resolve(name)
        if not path then return nil end
        return open(path, "rb")
    end
    ensureParents(name)
    dropSaveCache()
    return open(savePath(name), mode == "a" and "ab" or "wb")
end

function File:open(mode)
    oneOf("file open mode", mode, { "c", "r", "w", "a" })
    if mode == "c" then return true end
    if self._handle then return false end
    local handle = openFor(self._name, mode)
    if not handle then return nil, mode == "r" and missing(self._name) or "Could not open file " .. self._name end
    if self._buffer and handle.setvbuf then handle:setvbuf(self._buffer == "none" and "no" or self._buffer, self._bufferSize) end
    self._handle, self._mode, self._writes = handle, mode, mode ~= "r"
    _openFiles[self] = true
    return true
end

function File:close()
    if not self._handle then return false end
    self._handle:close(); self._handle = nil
    if self._writes then dropSaveCache() end
    self._mode, self._writes = "c", false
    _openFiles[self] = nil
    return true
end

function File:isOpen() return self._handle ~= nil end
function File:getMode() return self._mode end
function File:getFilename() return self._name end
function File:getExtension() return self._name:match("%.([^%./]+)$") or "" end

function File:getSize()
    if not self._handle then
        local info = love.filesystem.getInfo(self._name)
        return info and info.size or 0
    end
    local cur = self._handle:seek()
    local size = self._handle:seek("end")
    self._handle:seek("set", cur)
    return size
end

-- read(bytes) or LOVE 11's read(container, bytes); returns the data and its size. A closed file is opened for the call.
function File:read(a, b)
    if not self._handle then
        local ok, err = self:open("r")
        if not ok then return nil, err end
        local data, size = self:read(a, b)
        self:close()
        return data, size
    end
    if self._mode ~= "r" then return nil, "File is not opened for reading." end
    if type(a) == "string" and a ~= "all" then a = b end
    local data
    if a == nil or a == "all" then data = self._handle:read("*a") else data = self._handle:read(a) end
    data = data or ""
    return data, #data
end

function File:write(data, size)
    if not self._handle or self._mode == "r" then return nil, "File is not opened for writing." end
    if type(data) ~= "string" then data = data:getString() end
    if size then data = data:sub(1, size) end
    dropSaveCache()
    self._handle:write(data)
    return true
end

-- Reads the rest of the file once and splits it: the 3DS file adapter has no line reads.
function File:lines()
    local rest
    if self._handle then rest = self._handle:read("*a") or "" else
        local err
        rest, err = self:read()
        if not rest then error(err, 2) end
    end
    local pos = 1
    return function()
        if pos > #rest then return nil end
        local nl = rest:find("\n", pos, true)
        local line = rest:sub(pos, (nl or #rest + 1) - 1)
        pos = (nl or #rest) + 1
        return (line:gsub("\r$", ""))
    end
end

function File:seek(pos)
    if not self._handle then return false end
    return self._handle:seek("set", pos) ~= nil
end

function File:tell()
    if not self._handle then return nil, "Invalid position." end
    return self._handle:seek()
end

function File:isEOF()
    if not self._handle then return true end
    local here = self._handle:seek()
    local size = self._handle:seek("end")
    self._handle:seek("set", here)
    return here >= size
end

function File:flush()
    if not self._handle or self._mode == "r" then return nil, "File is not opened for writing." end
    if self._handle.flush then self._handle:flush() end
    return true
end

-- The mode counts from the next open on.
function File:setBuffer(mode, size)
    oneOf("file buffer mode", mode, { "none", "line", "full" })
    size = size or 0
    if size < 0 then return false end
    self._buffer, self._bufferSize = mode, size
    return true
end
function File:getBuffer() return self._buffer or "none", self._bufferSize or 0 end
function File:release() self:close(); return true end

-- LOVE opens the file straight away when a mode is given and returns nil and the error when it cannot.
function love.filesystem.newFile(filename, mode)
    local file = setmetatable({ _name = clean(filename), _mode = "c" }, File)
    if mode and mode ~= "c" then
        local ok, err = file:open(mode)
        if not ok then return nil, err end
    end
    return file
end

-- ── FileData ─────────────────────────────────────────────────────
local FileData = lv1lua.util.class("FileData", "Data")

function FileData:getString() return self._contents end
function FileData:getSize() return #self._contents end
function FileData:getFilename() return self._name end
function FileData:getExtension() return self._name and self._name:match("%.([^%./]+)$") or "" end
function FileData:clone() return setmetatable({ _contents = self._contents, _name = self._name }, FileData) end
function FileData:getPointer() return nil end   -- no FFI on consoles
FileData.getFFIPointer = FileData.getPointer

-- newFileData(contents, name) or newFileData(path), which reads the file.
function love.filesystem.newFileData(contents, name)
    if name == nil and type(contents) == "string" then
        local data, err = love.filesystem.read(contents)
        if not data then return nil, err end
        contents, name = data, contents
    elseif type(contents) ~= "string" and contents and contents.getString then
        contents = contents:getString()
    end
    return setmetatable({ _contents = contents, _name = name }, FileData)
end

local function normalisePoint(point)
    point = (point or "/"):gsub("\\", "/")
    point = point:gsub("^/+", ""):gsub("/+$", "")
    return point
end

local function mountEntry(archive)
    for _, list in ipairs({ mountsFront, mountsBack }) do
        for i = 1, #list do if list[i].archive == archive or list[i].data == archive then return list, i end end
    end
end

-- openArchive's reader over the file at `path`: opened for each read, so the game may replace or remove it, and the PSP has few handles.
local function fileReader(path)
    return function(high, low, count)
        local f = open(path, "rb")
        if not f then return nil end
        if high then
            f:seek("set", high * 65536)
            f:seek("cur", low)
        else
            local size = f:seek("end")
            f:seek("set", size > count and size - count or 0)
        end
        local bytes = f:read(count)
        f:close()
        return bytes or ""
    end
end
local function stringReader(bytes)
    return function(high, low, count)
        if not high then return bytes:sub(-count) end
        local at = high * 65536 + low
        return bytes:sub(at + 1, at + count)
    end
end

-- mount(name, point [, append]) for a directory or a zip archive, looked up in the save folder, then in the game folder, or
-- mount(data [, name], point [, append]) for an archive in memory; the name can be left out for a FileData.
function love.filesystem.mount(archive, mountpoint, appendToPath, dataAppend)
    local data, root, inSave, reader
    if type(archive) == "table" and archive.getString then
        data = archive
        if data.getFilename and type(appendToPath) ~= "string" then archive = data:getFilename()
        else archive, mountpoint, appendToPath = mountpoint, appendToPath, dataAppend end
    end
    if type(archive) ~= "string" then
        error("Bad argument #1 to 'mount' (string expected)", 2)
    end
    if mountEntry(archive) then return true end
    if data then
        root, reader = archive, stringReader(data:getString())
    else
        local name = clean(archive):gsub("/+$", "")
        if name == "" or name:find("..", 1, true) then return false end
        if meta(savePath(name), true).exists then root, inSave = savePath(name), true
        elseif meta(gamePath(name), false).exists then root, inSave = gamePath(name), false
        else return false end
        if not isDirPath(root, inSave) then reader = fileReader(root) end
    end
    local entry = { archive = archive, data = data, real = root, root = root, inSave = inSave, point = normalisePoint(mountpoint) }
    if reader then
        lv1lua.loadOnce("LOVE-WrapLua/core/archive.lua")   -- most games mount none
        entry.root, entry.inSave = root .. ":", false
        archives[entry.root] = lv1lua.core.openArchive(reader)
        if not archives[entry.root] then return false end
    end
    if appendToPath then
        mountsBack[#mountsBack + 1] = entry
    else
        table.insert(mountsFront, 1, entry)
    end
    return true
end

-- unmount(name or data)
function love.filesystem.unmount(archive)
    local list, i = mountEntry(archive)
    if not list then return false end
    archives[list[i].root] = nil
    table.remove(list, i)
    return true
end

function love.filesystem.getIdentity()
    return lv1lua.loveconf.identity or "LOVE-WrapLua"
end

function love.filesystem.setIdentity(name)
    lv1lua.loveconf.identity = name
    lv1lua.saveloc = saveDirectory(name)
    dropSaveCache()
    makeSaveDirectory()
end

function love.filesystem.getWorkingDirectory()
    return lv1lua.dataloc.."game/"
end

function love.filesystem.getRealDirectory(file)
    local _, inSave, m = resolve(file)
    if m then return m.real end
    if inSave then return lv1lua.saveloc end
    return lv1lua.dataloc.."game/"
end

function love.filesystem.getSource() return lv1lua.dataloc .. "game/" end
function love.filesystem.setSource() end
function love.filesystem.getExecutablePath() return lv1lua.dataloc end

-- Where require looks for a module (core/require.lua, PSPNative/love_psp.lua). No console loads C libraries: that path is only kept.
local requirePath, cRequirePath = "?.lua;?/init.lua", "??"
-- The chunk of a module, or nil and the places it was looked for in, as require reports them.
function lv1lua.core.findModule(name)
    local slashed = name:gsub("%.", "/"):gsub("%%", "%%%%")
    local places = {}
    for pattern in requirePath:gmatch("[^;]+") do
        local file = pattern:gsub("%?", slashed)
        if resolve(file) then return love.filesystem.load(file) end
        places[#places + 1] = "\n\tno '" .. file .. "' in LOVE game directories."
    end
    return nil, table.concat(places)
end
function love.filesystem.getRequirePath() return requirePath end
function love.filesystem.setRequirePath(p) requirePath = p end
function love.filesystem.getCRequirePath() return cRequirePath end
function love.filesystem.setCRequirePath(p) cRequirePath = p end

function love.filesystem.getSourceBaseDirectory()
    return lv1lua.dataloc
end

function love.filesystem.getUserDirectory()    return lv1lua.saveloc end
function love.filesystem.getSaveDirectory()    return lv1lua.saveloc end
function love.filesystem.getAppdataDirectory() return lv1lua.saveloc end

function love.filesystem.isFused()   return true  end
function love.filesystem.areSymlinksEnabled() return false end
function love.filesystem.setSymlinksEnabled() end
