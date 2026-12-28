-- Reads the text form of an AngelCode BMFont file (.fnt).
--
--   lv1lua.core.readBMFont(text)  { lineHeight, ascent, pages = { [id] = file name }, chars = { [character] = { x, y, w, h, page,
--                                 xoffset, yoffset, advance } }, kernings = { { first, second, amount }, ... } }, or LOVE's error
lv1lua.core = lv1lua.core or {}

local function attributes(line)
    local found = {}
    line = line:gsub('(%w+)="([^"]*)"', function(key, value) found[key] = value; return "" end)
    for key, value in line:gmatch("(%w+)=(%S+)") do found[key] = value end
    return function(key) return math.floor(tonumber(found[key]) or 0) end, found
end

function lv1lua.core.readBMFont(text)
    local font = { lineHeight = 0, ascent = 0, pages = {}, chars = {}, kernings = {} }
    local unicode, tallest = false, 0
    for line in text:gmatch("[^\r\n]+") do
        local tag = line:match("^%w+")
        local int, found = attributes(line)
        if tag == "info" then unicode = int("unicode") > 0
        elseif tag == "common" then font.lineHeight, font.ascent = int("lineHeight"), int("base")
        elseif tag == "page" then font.pages[int("id")] = found.file or ""
        elseif tag == "char" then
            font.chars[int("id")] = { x = int("x"), y = int("y"), w = int("width"), h = int("height"), page = int("page"),
                xoffset = int("xoffset"), yoffset = int("yoffset"), advance = int("xadvance") }
            tallest = math.max(tallest, int("height"))
        elseif tag == "kerning" then font.kernings[#font.kernings + 1] = { int("first"), int("second"), int("amount") } end
    end
    if next(font.chars) == nil then error("Invalid BMFont file (no character definitions?)", 0) end
    for char in pairs(font.chars) do
        if not unicode and char > 127 then error("Invalid BMFont character id (only unicode and ASCII are supported)", 0) end
    end
    if font.lineHeight == 0 then font.lineHeight = tallest end
    return font
end
