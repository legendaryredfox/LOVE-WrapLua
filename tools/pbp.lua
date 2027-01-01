-- The EBOOT.PBP container of the PSP, and the PARAM.SFO in it that holds the title its menu shows.
--   read(bytes) -> { ["PARAM.SFO"] = bytes, ["ICON0.PNG"] = bytes, ... }   "" for a part that is not there
--   write(parts) -> bytes
--   title(sfo) -> string     setTitle(sfo, title) -> sfo

local P = {}
local PARTS = { "PARAM.SFO", "ICON0.PNG", "ICON1.PMF", "PIC0.PNG", "PIC1.PNG", "SND0.AT3", "DATA.PSP", "DATA.PSAR" }
local HEADER = 40
local TITLE_MAX = 128   -- bytes, with the 0 at the end

local function u16(s, at) local a, b = s:byte(at + 1, at + 2); return a + b * 256 end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end
local function p16(n) return string.char(n % 256, math.floor(n / 256) % 256) end
local function p32(n) return p16(n % 65536) .. p16(math.floor(n / 65536)) end

function P.read(s)
    if s:sub(1, 4) ~= "\0PBP" then error("not an EBOOT.PBP", 0) end
    local parts = {}
    for i, name in ipairs(PARTS) do
        local from, to = u32(s, 4 + i * 4), i < #PARTS and u32(s, 8 + i * 4) or #s
        parts[name] = s:sub(from + 1, to)
    end
    return parts
end

function P.write(parts)
    local head, body, at = { "\0PBP", p32(0x10000) }, {}, HEADER
    for i, name in ipairs(PARTS) do
        head[#head + 1] = p32(at)
        body[i] = parts[name] or ""
        at = at + #body[i]
    end
    return table.concat(head) .. table.concat(body)
end

-- key table and data table of the SFO: { key, format, value, room }, in the order of the file, which is that of the keys
local function entries(sfo)
    if sfo:sub(1, 4) ~= "\0PSF" then error("not a PARAM.SFO", 0) end
    local keys, data, list = u32(sfo, 8), u32(sfo, 12), {}
    for i = 1, u32(sfo, 16) do
        local at = 20 + (i - 1) * 16
        local key = sfo:match("^[^%z]*", keys + u16(sfo, at) + 1)
        local from = data + u32(sfo, at + 12)
        list[i] = { key = key, format = u16(sfo, at + 2), value = sfo:sub(from + 1, from + u32(sfo, at + 4)), room = u32(sfo, at + 8) }
    end
    return list
end

function P.title(sfo)
    for _, e in ipairs(entries(sfo)) do if e.key == "TITLE" then return (e.value:gsub("%z+$", "")) end end
end

function P.setTitle(sfo, title)
    title = title:gsub("[%z\1-\31]", " ")
    if #title >= TITLE_MAX then
        title = title:sub(1, TITLE_MAX - 1)
        -- not in the middle of a character of UTF-8
        local last = title:match("()[\192-\247][\128-\191]*$")
        if last then
            local lead = title:byte(last)
            if #title - last + 1 < (lead >= 240 and 4 or lead >= 224 and 3 or 2) then title = title:sub(1, last - 1) end
        end
    end
    local list, index, keys, data = entries(sfo), {}, {}, {}
    local key_at, data_at = 0, 0
    for i, e in ipairs(list) do
        if e.key == "TITLE" then e.value = title .. "\0"; e.room = #e.value + -#e.value % 4 end
        index[i] = p16(key_at) .. p16(e.format) .. p32(#e.value) .. p32(e.room) .. p32(data_at)
        keys[i] = e.key .. "\0"
        data[i] = e.value .. ("\0"):rep(e.room - #e.value)
        key_at, data_at = key_at + #keys[i], data_at + e.room
    end
    local names = table.concat(keys)
    names = names .. ("\0"):rep(-#names % 4)
    local keys_from = 20 + #list * 16
    return "\0PSF" .. sfo:sub(5, 8) .. p32(keys_from) .. p32(keys_from + #names) .. p32(#list) .. table.concat(index) .. names .. table.concat(data)
end

return P
