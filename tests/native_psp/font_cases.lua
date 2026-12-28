-- BMFont files, font fallbacks and love.font, as cases that hold in LÖVE 11.5. Returns function(it, pixels, file): pixels: draw and look at the
-- result (LÖVE and the engine); file: the name of a TrueType font, Bitstream Vera Sans.
return function(it, pixels, file)
    local g = love.graphics
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got = { ... }
        for i = 1, #want do if want[i] ~= got[i] then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function page(r, gg, b)
        local d = love.image.newImageData(8, 8)
        d:mapPixel(function() return r, gg, b, 1 end)
        return d
    end
    local function definition(text) return love.filesystem.newFileData(text, "test.fnt") end
    local TEXT = [[
info face="Test = Font" size=6 bold=0 italic=0 charset="" unicode=1 stretchH=100
common lineHeight=7 base=5 scaleW=8 scaleH=8 pages=2 packed=0
page id=0 file="p0.png"
page id=1 file="p1.png"
chars count=4
char id=32   x=0     y=0     width=0     height=0     xoffset=0     yoffset=0     xadvance=3     page=0  chnl=15
char id=65   x=0     y=0     width=3     height=2     xoffset=1     yoffset=2     xadvance=4     page=0  chnl=15
char id=66   x=4     y=4     width=2     height=3     xoffset=0     yoffset=0     xadvance=3     page=1  chnl=15
char id=233  x=0     y=0     width=1     height=1     xoffset=-1    yoffset=6     xadvance=2     page=0  chnl=15
kernings count=1
kerning first=65  second=66  amount=-2
]]
    local pages = { page(1, 0, 0), page(0, 1, 0) }
    local function bitmap() return g.newFont(definition(TEXT), pages) end

    it("a BMFont file is a font", function()
        local f = bitmap()
        eq(f:type(), "Font"); all({ 7, 5, 5, 1 }, f:getHeight(), f:getAscent(), f:getBaseline(), f:getLineHeight())
        eq(f:hasGlyphs("AB"), true); eq(f:hasGlyphs("z"), false); eq(f:hasGlyphs("\195\169"), true); eq(f:hasGlyphs("A", 66), true); eq(f:hasGlyphs("A", "z"), false)
        eq(f:getWidth("BA"), 7); eq(f:getWidth("A B"), 10); eq(f:getWidth("Az"), 4)
    end)
    it("the kerning of a BMFont file counts", function()
        local f = bitmap()
        eq(f:getWidth("AB"), 5); eq(f:getKerning("A", "B"), -2); eq(f:getKerning("B", "A"), 0); eq(f:getWidth("AB\nBA"), 7)
        local width, lines = f:getWrap("AB AB AB", 9)
        eq(width, 5); eq(#lines, 3)
        all({ 5, 7 }, g.newText(f, "AB"):getDimensions())
    end)
    it("BMFont files with mistakes are refused", function()
        refuses("Invalid BMFont file (no character definitions?)", g.newFont, definition("info size=3\n"))
        refuses("Invalid BMFont character id (only unicode and ASCII are supported)", g.newFont, definition("info size=3\npage id=0 file=\"a\"\nchar id=200 x=0 y=0 page=0\n"), pages)
        refuses("Invalid BMFont character page id: 3", g.newFont, definition("info size=3\nchar id=65 x=0 y=0 width=1 height=1 page=3\n"), pages)
        refuses("Invalid coordinates for BMFont character 65.", g.newFont, definition("info size=3\nchar id=65 x=8 y=0 width=1 height=1 page=0\n"), pages)
        refuses("Invalid width 9 for BMFont character 65.", g.newFont, definition("info size=3\nchar id=65 x=0 y=0 width=9 height=1 page=0\n"), pages)
        refuses("Invalid height 9 for BMFont character 65.", g.newFont, definition("info size=3\nchar id=65 x=0 y=0 width=1 height=9 page=0\n"), pages)
        eq(g.newFont(definition("info size=3\nchar id=65 x=0 y=0 width=1 height=4 xadvance=2 page=0\n"), pages):getHeight(), 4)
    end)
    it("fallbacks are fonts of the same kind", function()
        refuses("Font fallbacks must be of the same font type.", function() g.newFont(12):setFallbacks(bitmap()) end)
        refuses("Font fallbacks must be of the same font type.", function() bitmap():setFallbacks(g.newFont(12)) end)
        local f = g.newFont(12); local w = f:getWidth("abc")
        f:setFallbacks(g.newFont(20), g.newFont(8)); eq(f:getWidth("abc"), w); f:setFallbacks(); eq(f:getWidth("abc"), w)
    end)
    it("the characters of a BMFont come from its fallbacks", function()
        local small, whole = g.newFont(definition("info size=3\nchar id=67 x=0 y=0 width=2 height=2 xadvance=3 page=0\n"), pages), bitmap()
        eq(small:hasGlyphs("A"), false)
        small:setFallbacks(whole); eq(small:getWidth("CA"), 7); eq(small:hasGlyphs("CA"), true); eq(small:hasGlyphs("z"), false); eq(small:getWidth("CAB"), 8)
        small:setFallbacks(); eq(small:hasGlyphs("A"), false)
    end)
    it("a rasterizer of a BMFont file", function()
        local r = love.font.newBMFontRasterizer(definition(TEXT), pages)
        eq(r:type(), "Rasterizer"); all({ 7, 5, 7, 4 }, r:getHeight(), r:getAscent(), r:getLineHeight(), r:getGlyphCount())
        eq(r:hasGlyphs("AB"), true); eq(r:hasGlyphs("z"), false)
        local d = r:getGlyphData("A")
        eq(d:type(), "GlyphData"); eq(d:typeOf("Data"), true); all({ 3, 2, 4 }, d:getWidth(), d:getHeight(), d:getAdvance()); all({ 1, -2 }, d:getBearing())
        all({ 65, "A", "rgba8", 24 }, d:getGlyph(), d:getGlyphString(), d:getFormat(), d:getSize())
        eq(d:getString(), ("\255\0\0\255"):rep(6)); eq(r:getGlyphData(66):getString(), ("\0\255\0\255"):rep(6)); eq(r:getGlyphData("z"):getSize(), 0)
        local f = g.newFont(r); all({ 7, 5 }, f:getHeight(), f:getWidth("AB"))
    end)
    it("a rasterizer of an image", function()
        local d = love.image.newImageData(7, 3)
        d:mapPixel(function(x) if x == 0 or x == 3 or x == 6 then return 1, 0, 1, 1 end return 1, 1, 1, 1 end)
        local r = love.font.newImageRasterizer(d, "ab", 1)
        all({ 3, 3, 2 }, r:getHeight(), r:getLineHeight(), r:getGlyphCount())
        local b = r:getGlyphData("b"); all({ 2, 3, 3, "rgba8" }, b:getWidth(), b:getHeight(), b:getAdvance(), b:getFormat()); all({ 0, 0 }, b:getBearing())
    end)
    it("a rasterizer of a font file", function()
        for _, r in ipairs({ love.font.newRasterizer(file, 12), love.font.newTrueTypeRasterizer(file, 12) }) do
            eq(r:type(), "Rasterizer"); eq(r:hasGlyphs("ab"), true)
            eq(g.newFont(r):type(), "Font")
            local d, code = r:getGlyphData("A"), love.font.newGlyphData(r, 65)
            eq(d:getGlyph(), 65); eq(d:getGlyphString(), "A"); eq(d:getFormat(), "la8"); eq(d:getSize(), d:getWidth() * d:getHeight() * 2); eq(#d:getString(), d:getSize())
            eq(code:getWidth(), d:getWidth())
        end
        eq(love.font.newRasterizer(12):type(), "Rasterizer"); eq(require("love.font"), love.font)
    end)
    if not pixels then return end

    it("a TrueType font has the size of its em, and widths in whole pixels", function()
        for _, want in ipairs({   -- size, height, ascent, descent, widths of "A", "g", "W", "i", ".", then the kerning of "AV", "To", "LT", "P."
            { 7, 8, 7, -2, 5, 4, 7, 2, 2, 0, 0, 0, 0 },
            { 12, 14, 12, -3, 8, 8, 12, 3, 4, 0, -1, -1, -1 },
            { 13, 15, 13, -4, 9, 8, 13, 4, 4, 0, -1, -1, -1 },
            { 24, 28, 23, -6, 16, 15, 24, 7, 8, -1, -4, -3, -4 },
            { 32, 37, 30, -8, 22, 20, 32, 9, 10, -2, -5, -4, -5 },
            { 48, 56, 45, -12, 33, 30, 47, 13, 15, -3, -8, -7, -7 },
        }) do
            local f = g.newFont(file, want[1])
            all({ want[1], want[2], want[3], want[4], want[3] }, want[1], f:getHeight(), f:getAscent(), f:getDescent(), f:getBaseline())
            all({ want[5], want[6], want[7], want[8], want[9] }, f:getWidth("A"), f:getWidth("g"), f:getWidth("W"), f:getWidth("i"), f:getWidth("."))
            all({ want[10], want[11], want[12], want[13] }, f:getKerning("A", "V"), f:getKerning("T", "o"), f:getKerning("L", "T"), f:getKerning("P", "."))
        end
        eq(g.newFont(file, 13.7):getHeight(), 15); refuses("Invalid TrueType font size: 0", g.newFont, file, 0.5)
    end)
    it("a TrueType rasterizer measures as FreeType does", function()
        local r = love.font.newRasterizer(file, 12)
        all({ 14, 16, 12, -3, 17, 268 }, r:getHeight(), r:getAdvance(), r:getAscent(), r:getDescent(), r:getLineHeight(), r:getGlyphCount()); eq(r:hasGlyphs("\227\129\130"), false)
        local function near(char, w, h, advance, bx, by)
            local d = r:getGlyphData(char)
            local x, y = d:getBearing()
            for i, v in ipairs({ d:getWidth() - w, d:getHeight() - h, d:getAdvance() - advance, x - bx, y - by }) do if math.abs(v) > 1 then fail(2, "%s: value %d is off by %s", char, i, v) end end
        end
        near("A", 9, 9, 8, 0, 9); near("g", 7, 10, 8, 0, 7); near(" ", 0, 0, 4, 0, 0); near(".", 2, 2, 4, 1, 2)
        local x, y, w, h = r:getGlyphData("g"):getBoundingBox()
        local d = r:getGlyphData("g"); local bx, by = d:getBearing()
        all({ bx, d:getHeight() - by, d:getWidth(), 2 * by - d:getHeight() }, x, y, w, h)
    end)

    local canvas = g.newCanvas(12, 16)
    local function shows(want, font, fn)
        local before = g.getFont()
        g.setCanvas(canvas); g.clear(0, 0, 0, 0); g.setFont(font); fn(); g.setCanvas(); g.setFont(before)
        local data, rows = canvas:newImageData(), {}
        for y = 0, 15 do
            local row = {}
            for x = 0, 11 do
                local r, gg, b, a = data:getPixel(x, y)
                row[#row + 1] = a == 0 and "." or r > 0.9 and "R" or gg > 0.9 and "G" or b > 0.9 and "B" or "?"
            end
            rows[#rows + 1] = table.concat(row)
        end
        local got = table.concat(rows, "|"):gsub("[.|]+$", "")
        if got ~= want then fail(2, "want %s, got %s", want, got) end
    end
    local function sharp() local f = bitmap(); f:setFilter("nearest", "nearest"); return f end
    it("the glyphs of a BMFont go where the file says", function()
        shows("..GG........|..GG........|.RGG........|.RRR........|............|............|............|............|.GG.........|.GG.........|" ..
            ".GG..RRR....|.....RRR....|............|............|............|.GG", sharp(), function() g.print("AB", 0, 0); g.print("BA\nB", 1, 8) end)
        shows(".....GG.....|.....GG.....|....RGG.....|....RRR.....|............|............|............|............|............|" ..
            ".....RRR....|.....RRR", sharp(), function() g.printf("AB A", 0, 0, 8, "right") end)
        shows("............|............|............|............|....RRRRRR..|....RRRRRR..|....RRRRRR..|....RRRRRR..|............|............|" ..
            "............|............|........RR..|........RR", sharp(), function() g.print("A\195\169", 2, 0, 0, 2, 2) end)
        local f = sharp(); local text = g.newText(f, "AB")
        for _ = 1, 3 do shows("............|...GG.......|...GG.......|..RGG.......|..RRR", f, function() g.draw(text, 1, 1) end) end
    end)
    it("the pages of a BMFont are files next to it, or the images given", function()
        love.filesystem.createDirectory("fonts")
        pages[1]:encode("png", "fonts/p0.png"); pages[2]:encode("png", "fonts/p1.png"); love.filesystem.write("fonts/test.fnt", TEXT)
        local f = g.newFont("fonts/test.fnt"); f:setFilter("nearest", "nearest")
        shows("..GG........|..GG........|.RGG........|.RRR", f, function() g.print("AB", 0, 0) end)
        f = g.newFont("fonts/test.fnt", { "fonts/p1.png", "fonts/p0.png" }); f:setFilter("nearest", "nearest")
        shows("..RR........|..RR........|.GRR........|.GGG", f, function() g.print("AB", 0, 0) end)
    end)
    it("glyphs in any part of a large page", function()
        local large = love.image.newImageData(600, 530)
        large:mapPixel(function(x, y) if x >= 590 and y >= 520 then return 0, 0, 1, 1 end if x >= 510 and x < 514 and y < 4 then return 1, 0, 0, 1 end return 0, 1, 0, 1 end)
        local f = g.newFont(definition("info size=3\ncommon lineHeight=4 base=4\nchar id=65 x=590 y=520 width=3 height=2 xadvance=4 page=0\n" ..
            "char id=66 x=510 y=0 width=4 height=2 xadvance=4 page=0\n"), large)
        f:setFilter("nearest", "nearest")
        shows("BBB.RRRR....|BBB.RRRR", f, function() g.print("AB", 0, 0) end)
    end)
    it("a fallback's glyph is drawn", function()
        local small = g.newFont(definition("info size=3\ncommon lineHeight=7 base=5\nchar id=67 x=0 y=0 width=2 height=2 xadvance=3 page=0\n"), pages[1])
        small:setFallbacks(sharp()); small:setFilter("nearest", "nearest")
        shows("RR.GG.......|RR.GG.......|...GG", small, function() g.print("CB", 0, 0) end)
    end)
    it("a Text survives new fallbacks", function()
        local f = sharp(); local text = g.newText(f, "AB")
        local want = "..GG........|..GG........|.RGG........|.RRR"
        for _ = 1, 3 do shows(want, f, function() g.draw(text, 0, 0) end) end
        f:setFallbacks(sharp()); for _ = 1, 3 do shows(want, f, function() g.draw(text, 0, 0) end) end
        f:setFallbacks(); shows(want, f, function() g.draw(text, 0, 0) end)
    end)
end
