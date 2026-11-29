-- Screenshot diff for emulator A/B runs: decodes two 8-bit RGB or RGBA PNGs (non-interlaced, the format RetroArch writes)
-- and counts the pixels whose largest channel difference is over a threshold, with their bounding box and a per-cell
-- count, so a moved box (a dense cell) reads differently from softer glyph edges (thin counts spread over the text).

local unpack = table.unpack or unpack
local M = {}

local inflate
local function zlib(s)
    inflate = inflate or dofile("LOVE-WrapLua/vendor/LibDeflate.lua")
    local out = inflate:DecompressZlib(s)
    if not out then error("pngdiff: corrupt image data", 0) end
    return out
end

local function u32(s, i)
    local a, b, c, d = s:byte(i, i + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

-- string.char and string.byte take their values on the C stack, which Lua 5.1 caps near 8000
local SLICE = 4096
local function bytes(s, i, j, out)
    local n = 0
    for k = i, j, SLICE do
        local t = { s:byte(k, math.min(k + SLICE - 1, j)) }
        for m = 1, #t do out[n + m] = t[m] end
        n = n + #t
    end
    return out
end
local function chars(t, n)
    local parts = {}
    for k = 1, n, SLICE do parts[#parts + 1] = string.char(unpack(t, k, math.min(k + SLICE - 1, n))) end
    return table.concat(parts)
end

function M.decode(data)
    if data:sub(1, 8) ~= "\137PNG\r\n\26\n" then error("pngdiff: not a PNG file", 0) end
    local pos, w, h, depth, ctype, interlace = 9, nil, nil, nil, nil, nil
    local idat = {}
    while pos + 7 <= #data do
        local len, kind = u32(data, pos), data:sub(pos + 4, pos + 7)
        if kind == "IHDR" then
            w, h = u32(data, pos + 8), u32(data, pos + 12)
            depth, ctype, interlace = data:byte(pos + 16), data:byte(pos + 17), data:byte(pos + 20)
        elseif kind == "IDAT" then
            idat[#idat + 1] = data:sub(pos + 8, pos + 7 + len)
        elseif kind == "IEND" then
            break
        end
        pos = pos + 12 + len
    end
    if not w then error("pngdiff: no IHDR chunk", 0) end
    if depth ~= 8 or (ctype ~= 2 and ctype ~= 6) or interlace ~= 0 then
        error("pngdiff: only 8-bit RGB or RGBA, non-interlaced PNGs are supported", 0)
    end
    local bpp = ctype == 6 and 4 or 3
    local stride = w * bpp
    local raw = zlib(table.concat(idat))
    if #raw < h * (stride + 1) then error("pngdiff: image data is short", 0) end

    local rows, prev, cur = {}, {}, {}
    for i = 1, stride do prev[i] = 0 end
    for y = 1, h do
        local base = (y - 1) * (stride + 1) + 1
        local f = raw:byte(base)
        bytes(raw, base + 1, base + stride, cur)
        if f == 1 then
            for i = bpp + 1, stride do cur[i] = (cur[i] + cur[i - bpp]) % 256 end
        elseif f == 2 then
            for i = 1, stride do cur[i] = (cur[i] + prev[i]) % 256 end
        elseif f == 3 then
            for i = 1, bpp do cur[i] = (cur[i] + math.floor(prev[i] / 2)) % 256 end
            for i = bpp + 1, stride do cur[i] = (cur[i] + math.floor((cur[i - bpp] + prev[i]) / 2)) % 256 end
        elseif f == 4 then
            for i = 1, bpp do cur[i] = (cur[i] + prev[i]) % 256 end
            for i = bpp + 1, stride do
                local a, b, c = cur[i - bpp], prev[i], prev[i - bpp]
                local p = a + b - c
                local pa, pb, pc = math.abs(p - a), math.abs(p - b), math.abs(p - c)
                local pred
                if pa <= pb and pa <= pc then pred = a elseif pb <= pc then pred = b else pred = c end
                cur[i] = (cur[i] + pred) % 256
            end
        elseif f ~= 0 then
            error("pngdiff: unknown row filter " .. tostring(f), 0)
        end
        rows[y] = chars(cur, stride)
        prev, cur = cur, prev
    end
    return { w = w, h = h, bpp = bpp, rows = rows }
end

function M.read(path)
    local f = io.open(path, "rb")
    if not f then error("pngdiff: cannot open " .. tostring(path), 0) end
    local s = f:read("*a")
    f:close()
    return M.decode(s)
end

-- 1-based x, y; returns r, g, b
function M.pixel(img, x, y)
    local i = (x - 1) * img.bpp + 1
    return img.rows[y]:byte(i, i + 2)
end

function M.compare(a, b, threshold, cell)
    if a.w ~= b.w or a.h ~= b.h then
        error(("pngdiff: sizes differ, %dx%d and %dx%d"):format(a.w, a.h, b.w, b.h), 0)
    end
    threshold, cell = threshold or 16, cell or 32
    local cols, nrows = math.ceil(a.w / cell), math.ceil(a.h / cell)
    local cells = {}
    for r = 1, nrows do
        cells[r] = {}
        for c = 1, cols do cells[r][c] = 0 end
    end
    local d = { count = 0, total = a.w * a.h, cols = cols, rows = nrows, cell = cell, cells = cells, threshold = threshold }
    local pa, pb = {}, {}
    for y = 1, a.h do
        local ra, rb = a.rows[y], b.rows[y]
        if ra ~= rb then
            bytes(ra, 1, #ra, pa)
            bytes(rb, 1, #rb, pb)
            local crow = cells[math.floor((y - 1) / cell) + 1]
            for x = 1, a.w do
                local ia, ib = (x - 1) * a.bpp, (x - 1) * b.bpp
                local m = math.abs(pa[ia + 1] - pb[ib + 1])
                local g = math.abs(pa[ia + 2] - pb[ib + 2])
                local bl = math.abs(pa[ia + 3] - pb[ib + 3])
                if g > m then m = g end
                if bl > m then m = bl end
                if m > threshold then
                    d.count = d.count + 1
                    local c = math.floor((x - 1) / cell) + 1
                    crow[c] = crow[c] + 1
                    if not d.x1 or x < d.x1 then d.x1 = x end
                    if not d.x2 or x > d.x2 then d.x2 = x end
                    if not d.y1 then d.y1 = y end
                    d.y2 = y
                end
            end
        end
    end
    return d
end

-- One character per cell: '.' none, ':' under 2% of the cell, '+' under 20%, '#' 20% or more.
function M.report(d)
    local out = { ("%d of %d pixels differ by more than %d (%.3f%%)"):format(d.count, d.total, d.threshold, 100 * d.count / d.total) }
    if d.x1 then
        out[#out + 1] = ("bounding box x %d-%d, y %d-%d"):format(d.x1, d.x2, d.y1, d.y2)
        local area = d.cell * d.cell
        for r = 1, d.rows do
            local line = {}
            for c = 1, d.cols do
                local n = d.cells[r][c]
                line[c] = (n == 0 and ".") or (n < area * 0.02 and ":") or (n < area * 0.2 and "+") or "#"
            end
            out[#out + 1] = table.concat(line)
        end
    end
    return table.concat(out, "\n")
end

return M
