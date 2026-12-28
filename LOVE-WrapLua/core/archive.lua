-- Zip archives for love.filesystem.mount: the table of contents is read once, a file's bytes when they are asked for.
--
--   lv1lua.core.openArchive(read)  an archive, or nil when it is not a zip file. read(high, low, count) returns `count` bytes from
--                                  high * 65536 + low on; with high nil, the last bytes of the file, `count` at most
--   archive:info(name)             { exists, dir, size, modtime }, "" being the archive itself
--   archive:list(name)             the names in a directory
--   archive:read(name)             the bytes of a file, or nil
--   lv1lua.core.stringFile(bytes)  the bytes as an open file (core/fileio.lua lists its methods)
--
-- Places are kept as two halves: single precision numbers, which the native PSP backend runs on, count to 16 MB only.
lv1lua.core = lv1lua.core or {}

local END_SIZE, COMMENT_MAX = 22, 65535
local STORED, DEFLATED = 0, 8
local NOTHING = { exists = false }

local function u16(s, at)
    local a, b = s:byte(at, at + 1)
    return a + b * 256
end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

-- a date as MS-DOS keeps it: seconds in steps of two, years from 1980
local function dosTime(time, date)
    local day, month = date % 32, math.floor(date / 32) % 16
    if day == 0 or month == 0 then return 0 end
    return os.time({ year = 1980 + math.floor(date / 512), month = month, day = day,
        hour = math.floor(time / 2048), min = math.floor(time / 32) % 64, sec = time % 32 * 2 }) or 0
end

local Archive = {}
Archive.__index = Archive

function Archive:_directory(name)
    local dir = self.lists[name]
    if not dir then
        dir = {}
        self.lists[name], self.entries[name] = dir, { exists = true, dir = true, size = nil, modtime = 0 }
        if name ~= "" then self:_add(name) end
    end
    return dir
end
function Archive:_add(name)
    local parent, own = name:match("^(.*)/([^/]+)$")
    local dir = self:_directory(parent or "")
    dir[#dir + 1] = own or name
end

function Archive:info(name) return self.entries[name] or NOTHING end
function Archive:list(name) return self.lists[name] or {} end
function Archive:read(name)
    local e = self.entries[name]
    if not e or e.dir or e.encrypted then return nil end
    -- the name and the extra field may have other lengths here than in the table of contents
    local head = self.bytes(e.high, e.low, 30)
    if not head or #head < 30 or head:sub(1, 4) ~= "PK\3\4" then return nil end
    local data = e.packed > 0 and self.bytes(e.high, e.low + 30 + u16(head, 27) + u16(head, 29), e.packed) or ""
    if not data or #data < e.packed then return nil end
    if e.method == STORED then return data end
    if e.method ~= DEFLATED then return nil end
    if e.size == 0 then return "" end
    local ok, result = pcall(love.data.decompress, "string", "deflate", data)
    return ok and result or nil
end

function lv1lua.core.openArchive(read)
    local tail = read(nil, nil, END_SIZE)
    if not tail or #tail < END_SIZE then return nil end
    local at = tail:sub(1, 4) == "PK\5\6" and 1
    if not at then
        tail = read(nil, nil, END_SIZE + COMMENT_MAX) or ""
        for i = #tail - END_SIZE + 1, 1, -1 do
            if tail:byte(i) == 80 and tail:sub(i, i + 3) == "PK\5\6" then at = i; break end
        end
        if not at then return nil end
    end
    local count = u16(tail, at + 10)
    local dir = read(u16(tail, at + 18), u16(tail, at + 16), u32(tail, at + 12))
    if not dir or (count > 0 and dir:sub(1, 4) ~= "PK\1\2") then return nil end
    local archive = setmetatable({ bytes = read, entries = {}, lists = {} }, Archive)
    archive:_directory("")
    local pos = 1
    for _ = 1, count do
        if pos + 45 > #dir or dir:sub(pos, pos + 3) ~= "PK\1\2" then return nil end
        local length = u16(dir, pos + 28)
        local name = dir:sub(pos + 46, pos + 45 + length):gsub("\\", "/"):gsub("^/+", "")
        local modtime = dosTime(u16(dir, pos + 12), u16(dir, pos + 14))
        if name:sub(-1) == "/" then
            name = name:gsub("/+$", "")
            if name ~= "" then
                archive:_directory(name)
                archive.entries[name].modtime = modtime
            end
        elseif name ~= "" then
            if not archive.entries[name] then archive:_add(name) end
            archive.entries[name] = { exists = true, dir = false, size = u32(dir, pos + 24), modtime = modtime, packed = u32(dir, pos + 20),
                method = u16(dir, pos + 10), encrypted = u16(dir, pos + 8) % 2 == 1, low = u16(dir, pos + 42), high = u16(dir, pos + 44) }
        end
        pos = pos + 46 + length + u16(dir, pos + 30) + u16(dir, pos + 32)
    end
    return archive
end

local StringFile = {}
StringFile.__index = StringFile
function lv1lua.core.stringFile(bytes) return setmetatable({ _bytes = bytes, _at = 0 }, StringFile) end
function StringFile:read(what)
    if what == nil or what == "*a" then what = #self._bytes elseif self._at >= #self._bytes and what > 0 then return nil end
    local part = self._bytes:sub(self._at + 1, self._at + what)
    self._at = self._at + #part
    return part
end
function StringFile:seek(whence, offset)
    local base = whence == "set" and 0 or whence == "end" and #self._bytes or self._at
    local at = base + (offset or 0)
    if at < 0 then return nil, "Invalid argument" end
    self._at = at
    return at
end
function StringFile:write() return nil, "Bad file descriptor" end
function StringFile:close() return true end
