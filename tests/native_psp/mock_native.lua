-- Mock of the C module `native` (native/src/engine.c): records calls, real files via the shell.
local M = { calls = {} }
local RECORDED = {}
for _, n in ipairs(dofile(os.getenv("TESTDIR") .. "/recorded.lua")) do RECORDED[n] = true end
local function rec(name, ...)
    assert(RECORDED[name], "mock records " .. name .. ", which tests/native_psp/recorded.lua does not list")
    M.calls[#M.calls + 1] = { name, ... }
    return nil
end
local function sh(cmd) local p = io.popen(cmd); local s = p:read("*a"); p:close(); return s end
function M.count(name) local n = 0; for _, c in ipairs(M.calls) do if c[1] == name then n = n + 1 end end return n end
function M.last(name) for i = #M.calls, 1, -1 do if M.calls[i][1] == name then return M.calls[i] end end end
function M.reset() M.calls = {} end
-- A real matrix stack (the C engine's 2x3 affine: x' = a*x + c*y + e, y' = b*x + d*y + f), so the Lua wrappers
-- that read it back are tested against geometry and not against recorded calls.
local m, stk = { 1, 0, 0, 1, 0, 0 }, {}
-- love.graphics.push and pop; save(depth) and restore(depth) belong to push("all")
function M.stack_methods(save, restore)
    assert(type(save) == "function" and type(restore) == "function", "stack_methods(save, restore)")
    return function(kind)
        assert(kind == nil or kind == "all" or kind == "transform", "Invalid graphics stack type")
        assert(#stk < 128, "Maximum stack depth reached (more pushes than pops?)")
        if kind == "all" then save(#stk + 1) end
        stk[#stk + 1] = { all = kind == "all", unpack(m) }
    end, function()
        assert(#stk > 0, "Minimum stack depth reached (more pops than pushes?)")
        m = table.remove(stk)
        if m.all then restore(#stk + 1) end
    end
end
function M.origin() m = { 1, 0, 0, 1, 0, 0 } end
function M.reset_stack() stk = {}; M.origin() end
function M.translate(x, y) m[5] = m[5] + m[1] * x + m[3] * y; m[6] = m[6] + m[2] * x + m[4] * y end
function M.scale(sx, sy) sy = sy or sx; m[1] = m[1] * sx; m[2] = m[2] * sx; m[3] = m[3] * sy; m[4] = m[4] * sy end
function M.rotate(r)
    local c, s = math.cos(r), math.sin(r)
    local a, b, cc, d = m[1], m[2], m[3], m[4]
    m[1], m[2], m[3], m[4] = a * c + cc * s, b * c + d * s, -a * s + cc * c, -b * s + d * c
end
function M.shear(kx, ky)
    kx, ky = kx or 0, ky or 0
    local a, b, c, d = m[1], m[2], m[3], m[4]
    m[1], m[2], m[3], m[4] = a + c * ky, b + d * ky, a * kx + c, b * kx + d
end
for _, n in ipairs({ "origin", "reset_stack", "translate", "scale", "rotate", "shear" }) do
    local real = M[n]
    M[n] = function(...) rec(n, ...); return real(...) end
end
function M.stack_depth() return #stk end
function M.get_matrix() return unpack(m) end
function M.set_matrix(a, b, c, d, e, f) m = { a, b, c, d, e, f } end
function M.mul_matrix(a, b, c, d, e, f)
    local A, B, C, D = m[1], m[2], m[3], m[4]
    local E, F = m[1] * e + m[3] * f + m[5], m[2] * e + m[4] * f + m[6]
    m = { A * a + C * b, B * a + D * b, A * c + C * d, B * c + D * d, E, F }
end
function M.transform_point(x, y) return m[1] * x + m[3] * y + m[5], m[2] * x + m[4] * y + m[6] end
function M.inverse_transform_point(x, y)
    local det = m[1] * m[4] - m[2] * m[3]
    if det == 0 then return x, y end
    x, y = x - m[5], y - m[6]
    return (m[4] * x - m[3] * y) / det, (m[1] * y - m[2] * x) / det
end
-- the `_m` of a love.math Transform, on top of the current matrix or in its place
function M.apply_transform(t) local v = t._m; M.mul_matrix(v[1], v[2], v[4], v[5], v[7], v[8]) end
function M.replace_transform(t) local v = t._m; M.set_matrix(v[1], v[2], v[4], v[5], v[7], v[8]) end
-- the placement arguments of a draw, or a Transform
function M.place(x, y, r, sx, sy, ox, oy, kx, ky)
    if type(x) == "table" then return M.apply_transform(x) end
    r, sx, ox, oy, kx, ky = r or 0, sx or 1, ox or 0, oy or 0, kx or 0, ky or 0
    sy = sy or sx
    local c, s = math.cos(r), math.sin(r)
    local a, b, cc, d = c * sx - ky * s * sy, s * sx + ky * c * sy, kx * c * sx - s * sy, kx * s * sx + c * sy
    M.mul_matrix(a, b, cc, d, (x or 0) - ox * a - oy * cc, (y or 0) - ox * b - oy * d)
end
-- native/src/gstate.c
local box
local function box_of(...)
    local b = { ... }
    for i = 1, 4 do assert(tonumber(b[i]), "number expected"); b[i] = b[i] < 0 and math.ceil(b[i]) or math.floor(b[i]) end
    assert(b[3] >= 0 and b[4] >= 0, "Can't set scissor with negative width and/or height.")
    return b
end
function M.scissor(...)
    if select("#", ...) == 0 or select("#", ...) == 4 and not (... or select(2, ...) or select(3, ...) or select(4, ...)) then box = nil
    else box = box_of(...) end
    return rec("scissor", ...)
end
function M.get_scissor() if box then return box[1], box[2], box[3], box[4] end end
function M.intersect_scissor(...)
    local b = box_of(...)
    if box then for i = 1, 2 do
        local last = math.min(b[i] + b[i + 2], box[i] + box[i + 2])
        b[i] = math.max(b[i], box[i]); b[i + 2] = math.max(0, last - b[i])
    end end
    box = b
end
local MODES = { alpha = 0, add = 0, subtract = 0, screen = 0, replace = 0, none = 0, multiply = 1, lighten = 1, darken = 1 }   -- 1: premultiplied only
local blend, blend_alpha = "alpha", "alphamultiply"
function M.blend(mode, alpha)
    alpha = alpha or "alphamultiply"
    if not MODES[mode] then error("Invalid blend mode '" .. tostring(mode) .. "'") end
    if alpha ~= "alphamultiply" and alpha ~= "premultiplied" then error("Invalid blend alpha mode '" .. tostring(alpha) .. "'") end
    if MODES[mode] == 1 and alpha ~= "premultiplied" then error("The '" .. mode .. "' blend mode must be used with premultiplied alpha.") end
    blend, blend_alpha = mode, alpha
    return rec("blend", mode, alpha)
end
function M.get_blend() return blend, blend_alpha end
-- points(x1, y1, ...), points({ x1, y1, ... }) or points({ { x, y [, r, g, b [, a]] }, ... })
function M.points(...)
    local list = ...
    if type(list) ~= "table" then list = { ... } elseif type(list[1]) == "table" then
        for i, p in ipairs(list) do
            assert(type(p) == "table" and tonumber(p[1]) and tonumber(p[2]), "point " .. i)
            if p[3] then assert(tonumber(p[3]) and tonumber(p[4]) and tonumber(p[5]) and tonumber(p[6] or 1), "colour of point " .. i) end
        end
        for i = 1, #list do assert(type(list[i]) == "table", "point " .. i) end
        return rec("points", ...)
    end
    for i = 1, #list - #list % 2 do assert(tonumber(list[i]), "coordinate " .. i) end
    return rec("points", ...)
end
-- The finished frame holds the clear colour of the frame end_frame closed, as the engine's does when nothing is drawn
-- over it.
local screen, drawing = "\0\0\0\255", "\0\0\0\255"
local function byte(v) return string.char(math.floor((v or 0) * 255 + 0.5)) end
function M.clear(r, g, b, a)
    drawing = byte(r) .. byte(g) .. byte(b) .. "\255"
    return rec("clear", r, g, b, a)
end
function M.end_frame(...) screen = drawing; return rec("end_frame", ...) end
for _, n in ipairs({ "tex_filter", "tex_wrap", "font_filter", "color_mask", "draw", "line_width", "line_join", "point_size", "draw_mesh", "prep_draw", "begin_frame", "font_draw", "font_printf", "cpu", "exit", "tex_mem", "palette", "canvas_set", "suppress" }) do
    M[n] = function(...) return rec(n, ...) end
end
-- native/src/shapes.c. The mock checks the arguments and records them; it draws nothing.
local function numbers(name, first, last, ...)
    for i = first, last do
        local v = select(i, ...)
        assert(tonumber(v), ("bad argument #%d to '%s' (number expected, got %s)"):format(i, name, type(v)))
    end
end
local function mode_of(mode) assert(mode == "fill" or mode == "line", "Invalid draw mode '" .. tostring(mode) .. "'") end
for name, last in pairs({ rectangle = 5, circle = 4, ellipse = 4 }) do
    M[name] = function(...) mode_of((...)); numbers(name, 2, last, ...); return rec(name, ...) end
end
function M.arc(...)
    local mode, kind = ...
    mode_of(mode)
    if type(kind) == "string" then
        assert(kind == "pie" or kind == "open" or kind == "closed", "Invalid arc mode '" .. kind .. "'"); numbers("arc", 3, 7, ...)
    else numbers("arc", 2, 6, ...) end
    return rec("arc", ...)
end
local function coordinates(list, ...)
    if type(list) ~= "table" then list = { list, ... } end
    for i = 1, #list - #list % 2 do assert(tonumber(list[i]), "coordinate " .. i .. " is not a number") end
end
function M.polygon(mode, ...) mode_of(mode); coordinates(...); return rec("polygon", mode, ...) end
function M.line(...) coordinates(...); return rec("line", ...) end
local cr, cg, cb, ca = 1, 1, 1, 1
-- native/src/sprite.c. Every sprite is recorded as a "draw" with the arguments of native.draw; a batch places its sprites inside
-- the transform of the draw and multiplies its colours into the current one.
local sprites = 0
-- x, y, r, sx, sy, ox, oy, kx, ky, each a number or nil, or a Transform
local function placed(x, ...)
    if type(x) == "table" then assert(type(x._m) == "table", "Transform expected"); return end
    assert(x == nil or tonumber(x), "number expected, got " .. type(x))
    for i = 1, select("#", ...) do local v = select(i, ...); assert(v == nil or tonumber(v), "number expected, got " .. type(v)) end
end
local function sprite(...) placed(select(6, ...)); sprites = sprites + 1; rec("draw", ...) end
function M.draw_calls() local n = sprites; sprites = 0; return n end
function M.draw_object(Image, Canvas, Quad, other, Text)
    assert(type(Text) == "table", "draw_object(Image, Canvas, Quad, other, Text)")
    return function(o, a, ...)
        local mt = type(o) == "table" and getmetatable(o)
        if mt == Text and o._text then sprites = sprites + 1; return M.text_draw(o._text, a, ...) end
        if mt ~= Image and mt ~= Canvas then return other(o, a, ...) end
        if not o._tex then if mt == Canvas then return end error("an image without a texture") end
        if type(a) == "table" and getmetatable(a) == Quad then sprite(o._tex, a.x, a.y, a.w, a.h, ...)
        else sprite(o._tex, 0, 0, o.w, o.h, a, ...) end
    end
end
local function batch(sb) assert(type(sb) == "table" and type(sb._batch) == "table" and sb._batch.batch, "SpriteBatch expected"); return sb._batch end
local function entry(b, q, ...)
    if type(q) == "table" and not q._m then
        assert(type(q.x) == "number" and type(q.y) == "number" and type(q.w) == "number" and type(q.h) == "number", "a quad without a numeric viewport")
        return { rect = { q.x, q.y, q.w, q.h }, color = b.color, ... }
    end
    return { color = b.color, q, ... }
end
function M.batch_new() return { batch = true } end
function M.batch_add(sb, ...) local b = batch(sb); b[#b + 1] = entry(b, ...); return #b end
function M.batch_set(sb, i, ...) local b = batch(sb); if type(i) == "number" and i >= 1 and i <= #b then b[math.floor(i)] = entry(b, ...) end end
function M.batch_clear(sb) local b = batch(sb); for i = #b, 1, -1 do b[i] = nil end end
function M.batch_add_layer(sb, layer, ...) local i = M.batch_add(sb, ...); batch(sb)[i].layer = assert(tonumber(layer)); return i end
function M.batch_set_layer(sb, i, layer, ...) M.batch_set(sb, i, ...); if batch(sb)[i] then batch(sb)[i].layer = assert(tonumber(layer)) end end
M.batch_release = M.batch_clear
function M.batch_count(sb) return #batch(sb) end
function M.batch_color(sb, r, g, b, a)
    if r ~= nil then assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "number expected") end
    batch(sb).color = r and { r, g, b, a or 1 } or nil
end
function M.batch_range(sb, first, count) local b = batch(sb); b.first, b.count = first, count end
function M.batch_draw(sb)
    local b, image = batch(sb), sb._image
    if type(image) ~= "table" or not image._tex then return end
    local first, last = 1, #b
    if b.first and b.first > 0 then first = b.first; last = math.min(last, first + b.count - 1) end
    for i = first, last do
        local s = b[i]
        local from = s.layer and image._layers[s.layer] or image
        local r = s.rect or { 0, 0, from.w, from.h }
        sprite(from._tex, r[1], r[2], r[3], r[4], s[1], s[2], s[3], s[4], s[5], s[6], s[7])
        local c = s.color or { 1, 1, 1, 1 }
        M.calls[#M.calls].color = { cr * c[1], cg * c[2], cb * c[3], ca * c[4] }
    end
end
function M.set_color(a, b, c, d)
    if type(a) == "table" then a, b, c, d = a[1], a[2], a[3], a[4] end
    cr, cg, cb, ca = a, b, c, d or 1
    return rec("set_color", cr, cg, cb, ca)
end
function M.get_color() return cr, cg, cb, ca end
local B = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function M.b64encode(d)
    local out = {}
    for i = 1, #d, 3 do
        local a, b, c = d:byte(i, i + 2)
        local v = a * 65536 + (b or 0) * 256 + (c or 0)
        local q = { math.floor(v / 262144) % 64, math.floor(v / 4096) % 64, math.floor(v / 64) % 64, v % 64 }
        out[#out + 1] = B:sub(q[1] + 1, q[1] + 1) .. B:sub(q[2] + 1, q[2] + 1) .. (b and B:sub(q[3] + 1, q[3] + 1) or "=") .. (c and B:sub(q[4] + 1, q[4] + 1) or "=")
    end
    return table.concat(out)
end
function M.b64decode(d)
    local out, acc, bits = {}, 0, 0
    for ch in d:gmatch("[%w%+/]") do
        acc = acc * 64 + (B:find(ch, 1, true) - 1); bits = bits + 6
        if bits >= 8 then bits = bits - 8; out[#out + 1] = string.char(math.floor(acc / 2 ^ bits)); acc = acc % 2 ^ bits end
    end
    return table.concat(out)
end
function M.canvas_new(w, h, unit)
    rec("canvas_new", w, h, unit)
    w, h = math.ceil(w * (unit or 1)), math.ceil(h * (unit or 1))
    if w > 1024 or h > 1024 or w * h * 4 > 0xF0000 then return nil, "larger than the video memory" end
    return { canvas = true }
end
local compare, compare_value = "always", 0
function M.stencil(fn, action, value, keep) assert(type(fn) == "function"); rec("stencil", action or "replace", value or 1, keep); fn() end
function M.set_stencil_test(mode, value) compare, compare_value = mode or "always", mode and assert(tonumber(value)) or 0; rec("set_stencil_test", mode, value) end
function M.get_stencil_test() return compare, compare_value end
function M.mesh_cull(side) assert(side == 0 or side == 1 or side == -1, "mesh_cull(-1, 0 or 1)") end
function M.stats(t) for _, name in ipairs({ "drawcalls", "canvasswitches", "images", "canvases", "fonts", "texturememory" }) do t[name] = 0 end return t end
function M.canvas_free(tex) assert(tex.canvas, "canvas_free(canvas)") end
-- Per-file CPU pixels: M.pixels[basename] = { w, h, fn(x, y) -> r, g, b, a (0-255) }; any other file is 32x16 and transparent.
M.pixels = {}
local function base(p) return p:match("[^/]+$") end
function M.image_load(p, bytes)
    rec("image_load", p, bytes)
    local f = p and io.open(p, "rb")
    if f then
        local head = f:read(4)
        if head == "\137PNG" then
            local rest = f:read("*a")
            if rest:match("^%d+x%d+:") then bytes = head .. rest end   -- one png_encode made
        end
        f:close()
        if head == "DDS " then bytes = head end
    end
    if bytes then
        local w, h, data = bytes:match("^\137PNG(%d+)x(%d+):(.*)$")
        if not w then return nil, "unknown image type" end
        return { tex = "rgba", data = data, w = tonumber(w) }, tonumber(w), tonumber(h)
    end
    local px = M.pixels[base(p)]
    if px then return { tex = p }, px[1], px[2] end
    return { tex = p }, 32, 16
end
-- textures with mipmaps keep them in mips
function M.tex_blocks(kind, w, h, bytes, from)
    assert(kind == 1 or kind == 3 or kind == 5, "tex_blocks(1, 3 or 5, ...)")
    assert(from + math.ceil(w / 4) * math.ceil(h / 4) * (kind == 1 and 8 or 16) <= #bytes, "tex_blocks: bad size")
    return { tex = "blocks", w = w }
end
function M.tex_mips(tex, mips)
    assert(type(tex) == "table", "tex_mips(texture, mips)")
    for _, mip in ipairs(mips or {}) do assert(type(mip) == "table", "tex_mips(texture, mips)") end
    tex.mips = mips or true
end
function M.tex_mip_filter(tex, on, sharpness) assert(type(tex) == "table" and type(on) == "boolean" and type(sharpness) == "number", "tex_mip_filter(texture, on, sharpness)") end
function M.image_from_rgba(w, h, str)
    if #str ~= w * h * 4 then return nil, "bad size" end
    return { tex = "rgba", data = str, w = w }
end
local window_w, window_h = 480, 272
function M.window(w, h)
    window_w, window_h = w or 480, h or 272
    assert(window_w >= 1 and window_h >= 1, "a size of at least 1 x 1 expected")
    local scale = math.min(480 / window_w, 272 / window_h)
    return scale > 1 and math.floor(scale) or scale
end
function M.screen_rgba()
    rec("screen_rgba")
    return string.rep(screen, window_w * window_h), window_w, window_h
end
function M.png_encode(w, h, str)
    rec("png_encode", w, h, str)
    if #str ~= w * h * 4 then return nil, "bad size" end
    return "\137PNG" .. w .. "x" .. h .. ":" .. str
end
function M.tex_pixel(t, x, y)
    if t.data then
        local i = (y * (t.w or 0) + x) * 4
        assert(x >= 0 and y >= 0 and i + 4 <= #t.data, "tex_pixel out of range")
        return t.data:byte(i + 1, i + 4)
    end
    local px = M.pixels[base(t.tex)]
    if not px then return 0, 0, 0, 0 end
    assert(x >= 0 and y >= 0 and x < px[1] and y < px[2], "tex_pixel out of range")
    return px[3](x, y)
end
-- native/src/pixels.c. The pixels of an ImageData are in its _px, a file image that was not written to has only its _tex.
local function image_data(d) assert(type(d) == "table" and type(d.w) == "number" and type(d.h) == "number", "ImageData expected"); return d end
local function pixel_at(d, x, y)
    if d._px then return unpack(d._px[y * d.w + x] or { 0, 0, 0, 0 }) end
    if d._tex then return M.tex_pixel(d._tex, x, y) end
    return 0, 0, 0, 0
end
local function writable(d)
    if d._px then return d._px end
    local px = {}
    if d._tex then for y = 0, d.h - 1 do for x = 0, d.w - 1 do px[y * d.w + x] = { M.tex_pixel(d._tex, x, y) } end end end
    d._px, d._tex = px, nil
    return px
end
local function place(d, x, y)
    assert(type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 and x < d.w and y < d.h, "Attempt to get out-of-range pixel")
    return math.floor(x), math.floor(y)
end
local function to255(v) v = (tonumber(v) or 0) * 255 + 0.5; return not (v > 0) and 0 or v > 255 and 255 or math.floor(v) end
function M.pixels_get(d, x, y)
    x, y = place(image_data(d), x, y)
    local r, g, b, a = pixel_at(d, x, y)
    return r / 255, g / 255, b / 255, a / 255
end
function M.pixels_set(d, x, y, r, g, b, a)
    x, y = place(image_data(d), x, y)
    if type(r) == "table" then r, g, b, a = r[1], r[2], r[3], r[4] end
    writable(d)[y * d.w + x] = { to255(r), to255(g), to255(b), to255(a == nil and 1 or a) }
end
function M.pixels_map(d, fn, sx, sy, sw, sh)
    sx, sy = sx or 0, sy or 0; sw, sh = sw or image_data(d).w - sx, sh or d.h - sy
    assert(type(fn) == "function" and sx >= 0 and sy >= 0 and sx + sw <= d.w and sy + sh <= d.h, "mapPixel(function, a rectangle inside the image)")
    for y = sy, sy + sh - 1 do for x = sx, sx + sw - 1 do M.pixels_set(d, x, y, fn(x, y, M.pixels_get(d, x, y))) end end
end
function M.pixels_paste(d, s, dx, dy, sx, sy, sw, sh)
    sx, sy = sx or 0, sy or 0; sw, sh = sw or image_data(s).w - sx, sh or s.h - sy
    local px, new = writable(image_data(d)), {}
    for y = 0, sh - 1 do for x = 0, sw - 1 do
        local tx, ty, fx, fy = dx + x, dy + y, sx + x, sy + y
        if tx >= 0 and tx < d.w and ty >= 0 and ty < d.h and fx >= 0 and fx < s.w and fy >= 0 and fy < s.h then new[ty * d.w + tx] = { pixel_at(s, fx, fy) } end
    end end
    for i, c in pairs(new) do px[i] = c end
end
function M.pixels_string(d)
    local out = {}
    for y = 0, image_data(d).h - 1 do for x = 0, d.w - 1 do out[#out + 1] = string.char(pixel_at(d, x, y)) end end
    return table.concat(out)
end
function M.pixels_load(d, str)
    assert(#str == image_data(d).w * d.h * 4, "bad size")
    local px = {}
    for i = 0, d.w * d.h - 1 do px[i] = { str:byte(i * 4 + 1, i * 4 + 4) } end
    d._px, d._tex = px, nil
end
function M.pixels_canvas(d) writable(image_data(d)) end
function M.pixels_texture(d) writable(image_data(d)); return M.image_from_rgba(d.w, d.h, M.pixels_string(d)) end
function M.tex_write(tex, d, x, y, own)
    assert(type(tex) == "table" and type(x) == "number" and type(y) == "number", "tex_write(texture, ImageData, x, y, own)")
    writable(image_data(d))
    local w, h = tex.w or 32, tex.data and #tex.data / 4 / tex.w or 16
    local copy = { w = w, h = h, _tex = tex }
    M.pixels_paste(copy, d, x, y)
    local new = M.image_from_rgba(w, h, M.pixels_string(copy))
    if not own then return new end
    tex.data, tex.w = new.data, w
    return tex
end
function M.font_load(p, size, bytes)
    rec("font_load", p, size, bytes)
    if bytes == "junk" then return nil, "bad font" end
    return { font = p }, size * 0.8, -size * 0.2, size end
-- An image font: the glyphs are the columns between those of the colour at the top left. Any other font is 6 pixels a character.
local CHAR = "[%z\1-\127\194-\244][\128-\191]*"
function M.font_image(tex, glyphs, extra)
    assert(tex.tex and type(glyphs) == "string" and type(extra) == "number", "font_image(texture, glyphs, extra)")
    local px = not tex.data and M.pixels[base(tex.tex)]
    local w, ranges, x = tex.w or px[1], {}, 0
    local function spacer(at) return table.concat({ M.tex_pixel(tex, at, 0) }, ",") == table.concat({ M.tex_pixel(tex, 0, 0) }, ",") end
    while x < w do
        while x < w and spacer(x) do x = x + 1 end
        local start = x
        while x < w and not spacer(x) do x = x + 1 end
        if x > start then ranges[#ranges + 1] = x - start end
    end
    local f, n = { font = tex, adv = {}, info = {} }, 0
    for ch in glyphs:gmatch(CHAR) do n = n + 1; f.adv[ch] = (ranges[n] or 0) + extra; f.info[ch] = { ranges[n] or 0, px and px[2] or 3, f.adv[ch], 0, 0, nil, 0, 0 } end
    return f
end
-- glyphs: 8 numbers each, the character first and its advance last; kernings: 3 each
local function utf8_char(c) if c < 128 then return string.char(c) end return string.char(192 + math.floor(c / 64), 128 + c % 64) end
function M.font_bitmap(tex, ascent, height, glyphs, kernings)
    assert(tex.tex and type(ascent) == "number" and type(height) == "number" and #glyphs % 8 == 0 and #kernings % 3 == 0, "font_bitmap(texture, ascent, height, glyphs, kernings)")
    local f = { font = tex, adv = {}, kern = {}, info = {} }
    for i = 1, #glyphs, 8 do
        local _, x, y, w, h, bx, by, advance = unpack(glyphs, i, i + 7)
        local ch = utf8_char(glyphs[i])
        f.adv[ch] = advance; f.info[ch] = { w, h, advance, bx, -by, nil, x, y }
    end
    for i = 1, #kernings, 3 do f.kern[utf8_char(kernings[i]) .. utf8_char(kernings[i + 1])] = kernings[i + 2] end
    return f
end
function M.font_fallbacks(f, list)
    for _, other in ipairs(list) do assert(other.font and not other.adv == not f.adv, "font_fallbacks(font, fonts of the same kind)") end
    f.fallbacks = list
end
local function advance_of(f, ch)
    if f.adv[ch] then return f.adv[ch] end
    for _, other in ipairs(f.fallbacks or {}) do if other.adv[ch] then return other.adv[ch] end end
end
local function kerning_of(f, a, b)
    if f.adv[a] and f.adv[b] then return f.kern and f.kern[a .. b] or 0 end
    for _, other in ipairs(f.fallbacks or {}) do if other.adv[a] and other.adv[b] then return other.kern and other.kern[a .. b] or 0 end end
    return 0
end
function M.font_info(f)
    local n = 0
    for _ in pairs(f.adv or {}) do n = n + 1 end
    return f.adv and 0 or 6, f.adv and n or 256
end
function M.font_glyph(f, code)
    assert(f.font and type(code) == "number", "font_glyph(font, character)")
    if not f.adv then return 5, 7, 6, 0, 7, ("\255\0"):rep(35) end
    return unpack(f.info[utf8_char(code)] or { 0, 0, 0, 0, 0, nil, 0, 0 }, 1, 8)
end
function M.font_line_height(f, factor) assert(f.font and type(factor) == "number", "font_line_height(font, number)") end
-- Font:getWidth for strings and numbers; other(font, text) measures anything else
function M.font_width_method(other)
    return function(font, text)
        assert(type(font) == "table" and font._f, "Font expected")
        if type(text) == "string" or type(text) == "number" then return M.font_width(font._f, tostring(text)) end
        return other(font, text)
    end
end
function M.font_width(f, s)
    local best = 0
    s = s:match("^%Z*")
    for line in s:gmatch("[^\n]+") do
        local w = #line * 6
        if f.adv then
            local last
            w = 0
            for ch in line:gmatch(CHAR) do
                local advance = advance_of(f, ch)
                if advance then w = w + advance + (last and kerning_of(f, last, ch) or 0); last = ch end
            end
        end
        best = math.max(best, w)
    end
    return best
end
local print_font
function M.print_font(f) assert(f == nil or f.font, "print_font(font or nil)"); print_font = f end
function M.print_object(other)
    return function(text, ...)
        placed(...)
        if print_font and (type(text) == "string" or type(text) == "number") then rec("font_draw", print_font, tostring(text), ...)
        else other(text, ...) end
    end
end
function M.font_has(f, s)
    if f.adv then for ch in s:gmatch(CHAR) do if ch ~= "\n" and not advance_of(f, ch) then return false end end end
    return true
end
-- native/src/noise.c: the shared Lua under another name
function M.noise(perm)
    assert(#perm == 511 and perm[0], "noise(the doubled permutation)")
    local lua = love.math.noise
    return function(x, ...) assert(type(x) == "number", "number expected"); return lua(x, ...) end
end
local wrap_text
do
    local outer = rawget(_G, "lv1lua")
    lv1lua = {}
    dofile(os.getenv("TESTDIR") .. "/../../LOVE-WrapLua/core/textwrap.lua")
    wrap_text, lv1lua = lv1lua.core.wrapText, outer
end
function M.font_wrap(f, s, limit)
    assert(type(s) == "string" and type(limit) == "number", "font_wrap(font, string, number)")
    local lines, widths = wrap_text(s, limit, function(part) return M.font_width(f, part) end)
    return math.max(unpack(widths)), lines
end
-- native/src/text.c: every item of a Text, or the whole of a text_print, is recorded as one "font_draw" with its plain string.
local function flat(text)
    if type(text) ~= "table" then assert(type(text) == "string" or type(text) == "number", "a string, a number or a table"); return tostring(text) end
    local parts = {}
    for _, v in ipairs(text) do
        if type(v) == "table" then for k = 1, 3 do assert(type(v[k]) == "number", "a colour of numbers") end
        elseif type(v) == "string" or type(v) == "number" then parts[#parts + 1] = v end
    end
    return table.concat(parts)
end
function M.text_new(f, text)
    assert(f.font, "text_new(font)")
    local t = { font = f, items = {} }
    if text == nil then return t end
    return t, M.text_add(t, text)
end
function M.text_set(t, text) M.text_clear(t); return M.text_add(t, text) end
function M.text_font(t, f) assert(t.items and f.font, "text_font(text, font)"); t.font = f; t.items = {} end
function M.text_clear(t) assert(t.items, "text_clear(text)"); t.items = {} end
function M.text_add(t, text, limit, align, lh, ...)
    assert(t.items, "text_add(text, ...)")
    local s = flat(text)
    t.items[#t.items + 1] = { s, ... }
    if limit then local w, lines = M.font_wrap(t.font, s, limit); return w, #lines end
    return M.font_width(t.font, s), select(2, s:gsub("\n", "")) + 1
end
function M.text_draw(t, ...) for _, it in ipairs(t.items) do rec("font_draw", t.font, it[1], ...) end end
function M.text_print(f, text, limit, align, lh, ...) assert(f.font, "text_print(font, ...)"); rec("font_draw", f, flat(text), ...) end
M.now = 0
function M.power() return "battery", 80, 7200 end
function M.display_sleep(on) M.sleeps = on end
function M.time() M.now = M.now + 1 / 60; return M.now end
function M.sleep() end
function M.pad() return M.mask or 0, M.lx or 0, M.ly or 0 end
function M.mem() return 1e7, 1e7 end
function M.heap() return 2e7, 3e7 end
function M.fpu_traps() return 0, 0 end
function M.stat(p)
    local out = sh("stat -c '%F %s %Y' '" .. p .. "' 2>/dev/null")
    local kind, size, mt = out:match("^(%S+)[^%d]*(%d+) (%d+)")
    if not kind then return nil end
    return out:find("^directory") and "directory" or "file", tonumber(size), tonumber(mt)
end
function M.listdir(p)
    if not M.stat(p) then return nil end
    local t = {}
    for n in sh("ls -A '" .. p .. "'"):gmatch("[^\n]+") do t[#t + 1] = n end
    return t
end
function M.mkdir(p) return os.execute("mkdir '" .. p .. "' 2>/dev/null") == 0 end
function M.remove(p) return os.remove(p) ~= nil end
function M.inflate(d) return d end
function M.deflate(d, level, format) rec("deflate", d, level, format); return d end
-- native/src/filejob.c. A job is on disk after the second poll, or at once for whoever waits.
local job
local function finish()
    if not job or job.done ~= nil then return end
    local f = io.open(job.path, "wb")
    job.done = f ~= nil
    if f then f:write(job.data); f:close() end
end
function M.file_write(path, data)
    rec("file_write", path, data)
    if job then return false end
    job = { path = path, data = data, polls = 0 }
    return true
end
function M.file_poll()
    if not job then return nil end
    job.polls = job.polls + 1
    if job.polls > 1 then finish() end
    local done = job.done
    if done ~= nil then job = nil end
    return done
end
function M.file_wait() finish() end
-- M.leaving = true is the player leaving with HOME
local told = false
function M.exit_wanted() told = M.leaving or false; return told end
function M.exit_due() return told end
function M.emulator() return true end
-- A game of which every look found the same line; a test puts its own numbers in M.profiled.
local profiling
function M.profile_start() profiling = true; return true end
function M.profile_stop() profiling = false end
function M.profile_read()
    if not profiling then return end
    return M.profiled or { all = 1, screen = 0, gpu = 0, sleep = 0, collector = 0, other = 0, functions = { { file = "main.lua", line = 1, self = 1, total = 1 } }, lines = { { file = "main.lua", line = 1, self = 1 } } }
end
function M.osk() end   -- the player cancels
-- Too deep for the C stack: the caller copies in Lua.
function M.table_copy(v)
    local seen, deep = {}, false
    local function copy(x, depth)
        if type(x) ~= "table" or getmetatable(x) then return x end
        if seen[x] then return seen[x] end
        if depth >= 100 then deep = true; return x end
        local c = {}
        seen[x] = c
        for k, y in pairs(x) do c[copy(k, depth + 1)] = copy(y, depth + 1) end
        return c
    end
    local c = copy(v, 0)
    if deep then return false end
    return true, c
end
-- native/src/hash.c: the raw digest, or nil for an unknown name. The desktop reference is the vendored sha2.lua,
-- loaded with `jit` and the backend's ffi shim hidden so it takes its pure Lua path.
local sha2
function M.hash(name, d)
    rec("hash", name)
    if not ({ md5 = 1, sha1 = 1, sha224 = 1, sha256 = 1, sha384 = 1, sha512 = 1 })[name] then return nil end
    if not sha2 then
        local j, l, p = jit, package.loaded.ffi, package.preload.ffi
        jit, package.loaded.ffi, package.preload.ffi = nil, nil, nil
        sha2 = dofile("LOVE-WrapLua/vendor/sha2.lua")
        jit, package.loaded.ffi, package.preload.ffi = j, l, p
    end
    return (sha2[name](d):gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end))
end
-- Audio voices: a state machine with the same contract as native/src/audio.c. Tests move time with M.audio_advance(seconds).
local voices, master = {}, 1
local function audio_check(h) assert(h and h.audio, "not an audio source") return h end
local function voice(h)
    h.audio, h.state, h.pitch, h.loop, h.pos, h.place = true, "stopped", h.pitch or 1, h.loop or false, 0, {}
    voices[#voices + 1] = h
    return h
end
function M.audio_new(path, stream, bytes)
    rec("audio_new", path, stream, bytes)
    if path and not path:find("%.mp3$") or bytes and bytes:sub(1, 3) ~= "ID3" then return nil, "could not decode the MP3 data: no MP3 frame found" end
    return voice({ stream = stream and true or false, rate = 44100, channels = path and path:find("tone") and 1 or 2, samples = 2 * 44100 })
end
function M.audio_sound(sd)
    rec("audio_sound", sd)
    return voice({ stream = false, rate = sd:getSampleRate(), channels = sd:getChannelCount(), samples = sd:getSampleCount() })
end
function M.audio_queueable(rate, channels, size)
    rec("audio_queueable", rate, channels, size)
    return voice({ rate = rate, channels = channels, samples = 0, size = math.min(size, 64), queue = {} })
end
function M.audio_queue(h, sd, first, samples)
    rec("audio_queue", h, sd, first, samples)
    if #audio_check(h).queue >= h.size then return false end
    h.queue[#h.queue + 1] = samples
    return true
end
function M.audio_queued(h)
    local sum = 0
    for _, n in ipairs(audio_check(h).queue) do sum = sum + n end
    return h.size - #h.queue, sum
end
function M.audio_play(h)
    audio_check(h); rec("audio_play")
    if not (h.queue and not h.queue[1]) then h.state = "playing" end
    return true
end
function M.audio_pause(h) audio_check(h); if h.state == "playing" then h.state = "paused" end end
function M.audio_stop(h) audio_check(h); h.state = "stopped"; h.pos = 0; if h.queue then h.queue = {} end end
function M.audio_place(h, what, ...) rec("audio_place", h, what, ...); audio_check(h).place[what] = { ... } end
function M.audio_listener(...) rec("audio_listener", ...) end
function M.audio_pitch(h, p) audio_check(h).pitch = p end
function M.audio_loop(h, b) audio_check(h).loop = b and true or false end
function M.audio_is_playing(h) return audio_check(h).state == "playing" end
function M.audio_is_paused(h) return audio_check(h).state == "paused" end
function M.audio_tell(h) audio_check(h); return h.pos / h.rate, h.pos end
function M.audio_seek(h, at)
    audio_check(h).pos = math.floor(at)
    if h.state == "playing" and at >= h.samples then h.pos = 0; if not h.loop then h.state = "stopped" end end
end
function M.audio_info(h) audio_check(h); return h.rate, h.channels, h.stream or false, h.samples end
function M.audio_clone(h)
    audio_check(h)
    return voice({ stream = h.stream, rate = h.rate, channels = h.channels, samples = h.samples, size = h.size, queue = h.queue and {}, pitch = h.pitch, loop = h.loop })
end
function M.audio_master(v) if v == nil then return master end; master = v end
function M.audio_count()
    local n = 0
    for _, h in ipairs(voices) do if h.state == "playing" then n = n + 1 end end
    return n
end
function M.audio_advance(sec)
    for _, h in ipairs(voices) do
        if h.state == "playing" then
            h.pos = h.pos + sec * h.rate * h.pitch
            while h.queue and h.queue[1] and h.pos >= h.queue[1] do h.pos = h.pos - table.remove(h.queue, 1) end
            if h.queue and not h.queue[1] or not h.queue and h.pos >= h.samples then
                if h.loop then h.pos = h.pos % h.samples else h.state = "stopped"; h.pos = 0 end
            end
        end
    end
end
-- Shaders: the operations core/glsl.lua makes, one pixel at a time (native/src/shader.c runs them on a palette).
function M.shader_new(program)
    assert(#program.once % 5 == 0 and #program.each % 5 == 0 and #program.out == 4, "shader_new")
    return { program = program, images = {}, memory = { unpack(program.scalars) } }
end
function M.shader_set() end
function M.shader_image(shader, number, tex) assert(number < shader.program.images); shader.images[number] = tex end
function M.shader_send(shader, slot, size, count, columns, ...)
    local values, by_column = { ... }, false
    assert(slot >= 4 and slot + size * count <= 4 + shader.program.uniforms, "shader_send")
    if type(values[1]) == "string" then by_column = table.remove(values, 1) == "column" end
    for n = 1, math.min(count, #values) do
        local value = values[n]
        if type(value) ~= "table" then value = { value } end
        for i = 0, size - 1 do
            local v = value[i + 1]
            if type(value[1]) == "table" then v = value[math.floor(i / columns) + 1][i % columns + 1] end
            if type(v) == "boolean" then v = v and 1 or 0 end
            local at = columns > 0 and not by_column and i % columns * columns + math.floor(i / columns) or i
            shader.memory[slot + (n - 1) * size + at + 1] = assert(tonumber(v), "shader_send: a number expected")
        end
    end
end
function M.shader_run(shader, r, g, b, a, cr, cg, cb, ca)
    local program, memory, names = shader.program, shader.memory, {}
    local base = #program.scalars
    for name, code in pairs(lv1lua.core.shaderOps) do names[code] = name end
    memory[1], memory[2], memory[3], memory[4] = cr, cg, cb, ca
    memory[base + 1], memory[base + 2], memory[base + 3], memory[base + 4] = r, g, b, a
    for _, list in ipairs({ program.once, program.each }) do
        for i = 1, #list, 5 do
            local name, x, y, z = names[list[i]], memory[list[i + 2] + 1], memory[list[i + 3] + 1], memory[list[i + 4] + 1]
            local value
            if name == "tex" then
                local tex = shader.images[z]
                value = { M.tex_pixel(tex, math.floor(x * tex.w), math.floor(y * #tex.data / 4 / tex.w)) }
            elseif name == "ch" then value = x[y + 1] / 255
            else value = lv1lua.core.shaderFold[name](x, y, z) end
            memory[list[i + 1] + 1] = value
        end
    end
    local out = {}
    for i = 1, 4 do out[i] = memory[program.out[i] + 1] end
    return unpack(out)
end

-- The samples of a SoundData, in the Lua storage of LOVE-WrapLua/sound.lua loaded apart from the backend's.
local plain
local function plainSound()
    if not plain then
        local outer = lv1lua
        lv1lua = { loadOnce = function() end, util = outer.util }
        local kept = love.sound
        love.sound = {}
        dofile("LOVE-WrapLua/sound.lua")
        plain = { new = love.sound.newSoundData }
        lv1lua, love.sound = outer, kept
    end
    return plain
end
local function wav(samples, rate, bits, channels, bytes)
    local function le(v, n) local s = "" for _ = 1, n do s = s .. string.char(v % 256); v = math.floor(v / 256) end return s end
    return "RIFF    WAVEfmt " .. le(16, 4) .. le(1, 2) .. le(channels, 2) .. le(rate, 4) .. le(0, 6) .. le(bits, 2) .. "data" .. le(#bytes, 4) .. bytes
end
function M.sound_block(samples, rate, bits, channels, bytes)
    if samples == 0 then return {} end
    if not bytes then return plainSound().new(samples, rate, bits, channels) end
    return plainSound().new({ typeOf = function(_, t) return t == "FileData" end, getFilename = function() return "a.wav" end, getString = function() return wav(samples, rate, bits, channels, bytes) end })
end
function M.sound_get(sd, ...) return sd._b:getSample(...) end
function M.sound_set(sd, ...) return sd._b:setSample(...) end
function M.sound_string(sd) return sd._b:getString() end
-- An MP3 decoder of two seconds of silence.
function M.decoder_open(path, bytes)
    if bytes and bytes:sub(1, 3) ~= "ID3" then return nil, "no MP3 frame found" end
    return { at = 0 }, 44100, path and path:find("tone") and 1 or 2, 88200, path
end
function M.decoder_read(d, n)
    n = math.min(n or 88200, 88200 - d.at)
    if n <= 0 then return nil end
    d.at = d.at + n
    return M.sound_block(n, 44100, 16, 1)
end
function M.decoder_seek(d, at) d.at = at end
function M.audio_reset() voices, master = {}, 1 end
return M
