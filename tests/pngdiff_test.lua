-- The screenshot diff in tools/pngdiff.lua (lua tools/lovepsp.lua pngdiff): PNG decoding through every row filter,
-- and the pixel count, bounding box and cell map it reports for two images.

local T = dofile("tests/runner.lua")
local Deflate = dofile("LOVE-WrapLua/vendor/LibDeflate.lua")
local P = dofile("tools/pngdiff.lua")

local function be32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end
local function chunk(kind, body) return be32(#body) .. kind .. body .. "\0\0\0\0" end

-- rows: array of rows, each an array of {r,g,b}; filter: the row filter byte the encoder applies (0-4)
local function png(rows, filter, alpha)
    local h, w = #rows, #rows[1]
    local bpp = alpha and 4 or 3
    local raw, prev = {}, {}
    for i = 1, w * bpp do prev[i] = 0 end
    for y = 1, h do
        local cur = {}
        for x = 1, w do
            local p = rows[y][x]
            for c = 1, 3 do cur[(x - 1) * bpp + c] = p[c] end
            if alpha then cur[x * 4] = 255 end
        end
        local f = filter or 0
        local line = { string.char(f) }
        for i = 1, w * bpp do
            local a = cur[i - bpp] or 0
            local b, c = prev[i], prev[i - bpp] or 0
            local pred = 0
            if f == 1 then pred = a
            elseif f == 2 then pred = b
            elseif f == 3 then pred = math.floor((a + b) / 2)
            elseif f == 4 then
                local p = a + b - c
                local pa, pb, pc = math.abs(p - a), math.abs(p - b), math.abs(p - c)
                if pa <= pb and pa <= pc then pred = a elseif pb <= pc then pred = b else pred = c end
            end
            line[#line + 1] = string.char((cur[i] - pred) % 256)
        end
        raw[#raw + 1] = table.concat(line)
        prev = cur
    end
    local ihdr = be32(w) .. be32(h) .. string.char(8, alpha and 6 or 2, 0, 0, 0)
    return "\137PNG\r\n\26\n" .. chunk("IHDR", ihdr) .. chunk("IDAT", Deflate:CompressZlib(table.concat(raw))) .. chunk("IEND", "")
end

local function image(w, h, fn)
    local rows = {}
    for y = 1, h do
        rows[y] = {}
        for x = 1, w do rows[y][x] = fn(x, y) end
    end
    return rows
end
local gradient = image(5, 4, function(x, y) return { (x * 40 + y * 7) % 256, (y * 60) % 256, (x * y * 13) % 256 } end)

T.describe("pngdiff decode", function()
    for f = 0, 4 do
        T.it("reads rows written with filter " .. f, function()
            local img = P.decode(png(gradient, f))
            T.eq(img.w, 5); T.eq(img.h, 4)
            local r, g, b = P.pixel(img, 4, 3)
            T.eq(r, gradient[3][4][1]); T.eq(g, gradient[3][4][2]); T.eq(b, gradient[3][4][3])
        end)
    end
    T.it("reads RGBA and ignores alpha", function()
        local img = P.decode(png(gradient, 4, true))
        local r, g, b = P.pixel(img, 5, 4)
        T.eq(r, gradient[4][5][1]); T.eq(g, gradient[4][5][2]); T.eq(b, gradient[4][5][3])
    end)
    T.it("rejects a file that is not a PNG", function()
        T.nok(pcall(P.decode, "GIF89a"))
    end)
end)

T.describe("pngdiff compare", function()
    local w, h = 64, 32
    local base = image(w, h, function() return { 100, 100, 100 } end)
    local moved = image(w, h, function(x, y)
        if x >= 40 and x < 50 and y >= 5 and y < 9 then return { 200, 100, 100 } end
        if x == 3 and y == 3 then return { 110, 100, 100 } end
        return { 100, 100, 100 }
    end)
    local d = P.compare(P.decode(png(base, 1)), P.decode(png(moved, 2)), 16, 32)
    T.it("counts only pixels over the threshold", function()
        T.eq(d.count, 40); T.eq(d.total, w * h)
    end)
    T.it("bounds the changed pixels (1-based, inclusive)", function()
        T.eq(d.x1, 40); T.eq(d.y1, 5); T.eq(d.x2, 49); T.eq(d.y2, 8)
    end)
    T.it("maps changed pixels to cells", function()
        T.eq(d.cols, 2); T.eq(d.rows, 1)
        T.eq(d.cells[1][1], 0); T.eq(d.cells[1][2], 40)
    end)
    T.it("refuses images of different sizes", function()
        T.nok(pcall(P.compare, P.decode(png(base)), P.decode(png(gradient)), 16))
    end)
    T.it("identical images report nothing", function()
        local s = P.compare(P.decode(png(base)), P.decode(png(base, 3)), 16)
        T.eq(s.count, 0); T.eq(s.x1, nil)
    end)
end)

return T.summary()
