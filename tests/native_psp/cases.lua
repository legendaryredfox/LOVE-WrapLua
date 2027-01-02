local N = native
describe("config", function()
    it("identity/title/os come from PSP_CONFIG", function()
        eq(love.filesystem.getIdentity(), "t"); eq(love.window.getTitle(), "T"); eq(love.system.getOS(), "TestOS")
    end)
    it("no Balatro strings leak", function() ok(love.system.getOS() ~= "ps4") end)
end)

describe("capabilities", function()
    local b = love._backend
    it("schema matches the wrapper", function()
        for _, k in ipairs({ "renderer", "tier", "limits", "supported", "features", "emulator", "rendersensitive", "system", "audio", "blend" }) do ok(b[k] ~= nil, k) end
        ok(b.tier >= 1 and b.tier <= 3)
    end)
    it("is the PSPNative record of core/capabilities.lua", function()
        eq(b, lv1lua.core.capabilities("PSPNative")); eq(b.renderer, "PSP native (GU)")
    end)
    it("getSupported/getSystemLimits read the table", function()
        eq(love.graphics.getSupported(), b.supported); eq(love.graphics.getSystemLimits(), b.limits)
    end)
    it("blend modes in the table are the ones forwarded", function()
        for m in pairs(b.blend.modes) do love.graphics.setBlendMode(m, "premultiplied"); eq(love.graphics.getBlendMode(), m) end
        love.graphics.setBlendMode("alpha")
    end)
end)

describe("filesystem", function()
    local fs = love.filesystem
    it("reads shipped file", function() eq(fs.read("hello.txt"), "hi\n") end)
    it("missing file returns nil+err", function() local d, e = fs.read("nope"); eq(d, nil); ok(e) end)
    it("write goes to save and shadows game", function()
        ok(fs.write("hello.txt", "mine")); eq(fs.read("hello.txt"), "mine")
        eq(fs.getInfo("hello.txt").type, "file")
    end)
    it("write creates nested dirs, append works", function()
        ok(fs.write("a/b/c.txt", "1")); ok(fs.append("a/b/c.txt", "2")); eq(fs.read("a/b/c.txt"), "12")
        eq(fs.getInfo("a/b").type, "directory")
    end)
    it("append creates missing file", function() ok(fs.append("new.log", "x")); eq(fs.read("new.log"), "x") end)
    it("getDirectoryItems merges game+save, sorted", function()
        local l = fs.getDirectoryItems("")
        local s = table.concat(l, ",")
        ok(s:find("hello.txt") and s:find("new.log") and s:find("sub"), s)
        for i = 2, #l do ok(l[i - 1] <= l[i], "unsorted") end
    end)
    it("remove only touches save", function() ok(fs.remove("new.log")); eq(fs.getInfo("new.log"), nil) end)
    it("load compiles lua from game", function() eq(fs.load("chunk.lua")(), 42) end)
    it("getInfo filter", function() eq(fs.getInfo("hello.txt", "directory"), nil) end)
end)

describe("graphics state", function()
    local g = love.graphics
    it("size is 480x272", function() local w, h = g.getDimensions(); eq(w, 480); eq(h, 272) end)
    it("setColor/getColor roundtrip", function()
        g.setColor(0.1, 0.2, 0.3, 0.4)
        local r, gg, b, a = g.getColor()   -- single precision, as in LÖVE
        for i, v in ipairs({ r, gg, b, a }) do ok(math.abs(v - i / 10) < 1e-6, v) end
    end)
    it("setColor accepts table", function() g.setColor({ 1, 0, 0 }); local r = g.getColor(); eq(r, 1) end)
    it("blend mode forwarded", function()
        g.setBlendMode("add"); eq(N.last("blend")[2], "add"); g.setBlendMode("alpha", "premultiplied"); eq(N.last("blend")[3], "premultiplied")
        local mode, alpha = g.getBlendMode(); eq(mode, "alpha"); eq(alpha, "premultiplied"); g.setBlendMode("alpha")
        mode, alpha = g.getBlendMode(); eq(alpha, "alphamultiply")
    end)
    it("scissor set/clear", function()
        g.setScissor(1, 2, 3, 4); eq(N.last("scissor")[2], 1)
        local x, y, w, h = g.getScissor(); eq(w, 3)
        g.setScissor(); eq(g.getScissor(), nil)
        g.setScissor(1.7, 2.2, 30.9, 40.5); x, y, w, h = g.getScissor(); eq(x, 1); eq(y, 2); eq(w, 30); eq(h, 40)
        g.setScissor(nil, nil, nil, nil); eq(g.getScissor(), nil)
        ok(not pcall(g.setScissor, 1, 1, -5, 5)); ok(not pcall(g.setScissor, 1, 2, 3)); ok(not pcall(g.setScissor, nil)); ok(not pcall(g.setScissor, "a", 1, 5, 5))
        ok(not pcall(g.intersectScissor, 1, 1, 5, -5)); eq(g.getScissor(), nil)
    end)
    it("blend modes refuse what LOVE refuses", function()
        for _, m in ipairs({ "multiply", "lighten", "darken" }) do ok(not pcall(g.setBlendMode, m), m); g.setBlendMode(m, "premultiplied") end
        ok(not pcall(g.setBlendMode, "zz")); ok(not pcall(g.setBlendMode)); ok(not pcall(g.setBlendMode, "alpha", "x")); eq(g.getBlendMode(), "darken")
        g.setBlendMode("alpha")
    end)
    it("scissor and blend mode stay when the frame or the canvas changes", function()
        g.setScissor(1, 2, 3, 4); g.setBlendMode("add"); g.present()
        eq(select(4, g.getScissor()), 4); eq(g.getBlendMode(), "add")
        g.setCanvas(g.newCanvas(8, 8)); eq(select(3, g.getScissor()), 3); g.setCanvas(); eq((g.getScissor()), 1)
        g.setScissor(); g.setBlendMode("alpha")
    end)
    local function state()
        return table.concat({ table.concat({ g.getColor() }, ","), table.concat({ g.getBackgroundColor() }, ","), table.concat({ g.getBlendMode() }, ","),
            g.getLineWidth(), g.getLineStyle(), g.getLineJoin(), g.getPointSize(), table.concat({ g.getScissor() }, ","), tostring(g.getCanvas()),
            g.getFont():getHeight(), (g.getDefaultFilter()), tostring((g.getColorMask())), tostring(g.isWireframe()), (g.getDepthMode()), g.getMeshCullMode(),
            g.getFrontFaceWinding(), select(2, g.transformPoint(1, 1)) }, " | ")
    end
    it("push all saves the whole state, a plain push only the transform", function()
        g.origin(); g.setColor(1, 1, 1, 1); local before, canvas = state(), g.newCanvas(8, 8)
        local function change()
            g.setColor(1, 0, 0, 0.5); g.setBackgroundColor(1, 1, 1); g.setBlendMode("add"); g.setLineWidth(4); g.setLineStyle("rough"); g.setLineJoin("bevel")
            g.setPointSize(3); g.setCanvas(canvas); g.setScissor(1, 2, 3, 4); g.setFont(g.newFont(30)); g.setDefaultFilter("linear"); g.setColorMask(false, true, true, true)
            g.setWireframe(true); g.setDepthMode("less", true); g.setMeshCullMode("back"); g.setFrontFaceWinding("cw"); g.translate(5, 5)
        end
        g.push("all"); change()
        g.push("all"); local inner = state(); g.reset(); g.setCanvas(); g.setScissor(9, 9, 9, 9); g.pop(); eq(state(), inner)
        g.pop(); eq(state(), before)
        g.push(); g.setLineWidth(4); g.setScissor(1, 2, 3, 4); g.pop(); eq(g.getLineWidth(), 4); eq((g.getScissor()), 1)
        g.push("transform"); g.translate(1, 1); g.pop(); g.setLineWidth(1); g.setScissor(); eq(state(), before)
    end)
    it("push and pop refuse what LOVE refuses", function()
        local depth = g.getStackDepth()
        ok(not pcall(g.push, "x")); eq(g.getStackDepth(), depth)
        for _ = depth + 1, 128 do g.push() end
        ok(not pcall(g.push)); ok(not pcall(g.push, "all"))
        for _ = 1, 128 do g.pop() end
        ok(not pcall(g.pop)); g.origin()
    end)
    it("line width", function() g.setLineWidth(3); eq(g.getLineWidth(), 3) end)
    it("capabilities report canvas but no shader", function() local s = g.getSupported(); eq(s.canvas, true); eq(s.shader, false) end)
end)

describe("graphics drawing", function()
    local g = love.graphics
    it("image load + draw places one sprite", function()
        local img = g.newImage("pic.png"); eq(img:getWidth(), 32); eq(img:getHeight(), 16)
        N.reset(); N.draw_calls(); g.draw(img, 10, 20); eq(N.draw_calls(), 1)
        local c = N.last("draw")   -- the engine draws without native.draw: only the mock has the arguments
        if c then eq(c[7], 10); eq(c[8], 20) end
    end)
    it("quad draw uses quad rect", function()
        local img = g.newImage("pic.png"); local q = g.newQuad(4, 2, 8, 6, 32, 16)
        N.reset(); N.draw_calls(); g.draw(img, q, 1, 2); eq(N.draw_calls(), 1)
        local c = N.last("draw")
        if c then eq(c[3], 4); eq(c[4], 2); eq(c[5], 8); eq(c[6], 6); eq(c[7], 1); eq(c[8], 2) end
    end)
    it("getWrap breaks lines after blanks and inside long words, and gives the widest line", function()
        local f = g.newFont(12)
        local function wrapped(text, limit)   -- LÖVE's rule, one character at a time, by the widths the font reports
            local lines, best, line = {}, 0, ""
            local function push(whole) lines[#lines + 1] = whole; best = math.max(best, f:getWidth((whole:gsub(" +$", "")))) end
            for c in text:gmatch("[^\128-\191][\128-\191]*") do
                if c == "\n" then push(line); line = ""
                else
                    while c ~= " " and c and f:getWidth(line .. c) > limit do
                        local kept, rest = line:match("^(.* )(.-)$")
                        push(kept or line)
                        if line == "" then c = nil else line = kept and rest or "" end
                    end
                    line = line .. (c or "")
                end
            end
            push(line)
            return best, lines
        end
        for _, text in ipairs({ "", " ", "\n", "one", "one two\n", "\n\n a  b\tc ", "AVATAR To We. The quick brown fox jumps over it",
            "supercalifragilistic words", "\195\129gua a\195\167\195\163o r\195\161pida" }) do
            for _, limit in ipairs({ 0, 30, 60.5, 1000 }) do
                local w, lines = f:getWrap(text, limit); local w2, lines2 = wrapped(text, limit)
                eq(table.concat(lines, "|"), table.concat(lines2, "|")); eq(#lines, #lines2); ok(math.abs(w - w2) < 0.01, w .. " against " .. w2)
            end
        end
    end)
    it("printf hands the whole text, limit and alignment to the engine", function()
        local f = g.newFont(12); g.setFont(f); f:setLineHeight(2)
        N.reset(); g.printf("a b c", 5, 6, 70, "right", 0.5); local c = N.last("font_printf")
        eq(c[3], "a b c"); eq(c[4], 70); eq(c[5], "right"); eq(c[6], 2 * f:getHeight()); eq(c[7], 5); eq(c[8], 6); eq(c[9], 0.5)
        g.printf(12, 0, 0, 70); g.printf("", 0, 0, 70, "center"); g.printf("a", 0, 0, 0, "justify")
    end)
    it("rectangles go to the engine as they are", function()
        N.reset(); g.rectangle("line", 1, 2, 30, 20); local c = N.last("rectangle")
        eq(c[2], "line"); eq(c[3], 1); eq(c[6], 20); eq(c[7], nil)
        g.rectangle("fill", 1, 2, 30, 20, 5, 4, 8); c = N.last("rectangle"); eq(c[2], "fill"); eq(c[7], 5); eq(c[9], 8)
        g.rectangle("fill", 1, 2, 30, 20, 0); g.rectangle("line", 5, 5, 0, 0); g.rectangle("fill", 9, 9, -4, -4, 3); eq(N.count("rectangle"), 5)
    end)
    it("the engine keeps the line width and the join, and reset restores them", function()
        N.reset(); g.setLineWidth(3); eq(g.getLineWidth(), 3); eq(N.last("line_width")[2], 3)
        g.setLineJoin("bevel"); eq(g.getLineJoin(), "bevel"); eq(N.last("line_join")[2], "bevel"); ok(not pcall(g.setLineJoin, "round"))
        g.reset(); eq(g.getLineWidth(), 1); eq(g.getLineJoin(), "miter"); eq(N.last("line_width")[2], 1); eq(N.last("line_join")[2], "miter")
    end)
    it("a shape refuses an unknown draw mode and coordinates that are not numbers", function()
        for _, shape in ipairs({ g.rectangle, g.circle, g.ellipse, g.arc, g.polygon }) do
            ok(not pcall(shape, "outline", 1, 2, 3, 4, 5, 6)); ok(not pcall(shape, nil, 1, 2, 3, 4, 5, 6)); ok(not pcall(shape, "fill", 1, "x", 3, 4, 5, 6))
        end
        ok(not pcall(g.line, 1, 2, 3, "x")); ok(not pcall(g.line, { 1, 2, 3, {} }))
    end)
    it("polygon and line take a table or coordinates", function()
        N.reset(); g.polygon("fill", 0, 0, 9, 0, 9, 9); g.polygon("line", { 0, 0, 9, 0, 9, 9 }); eq(N.count("polygon"), 2)
        local c = N.calls[1]; eq(c[2], "fill"); eq(c[3], 0); eq(c[8], 9); c = N.calls[2]; eq(c[2], "line"); eq(c[3][3], 9)
        N.reset(); g.line({ 0, 0, 5, 5, 9, 0 }); g.line(1, 2, 3, 4); eq(N.count("line"), 2); eq(N.last("line")[5], 4)
        g.line({ 1, 2, 3, 4, 5 }); g.line(1, 2, 1, 2); g.line(1, 2, 3, 4, 1, 2)
        g.line(); g.line(1, 2); g.line({}); g.polygon("fill", {}); g.polygon("line", { 1, 2, 3, 4 })
    end)
    it("circle and ellipse pass radii and segments, however few or many", function()
        N.reset(); g.circle("line", 5, 6, 7); local c = N.last("circle"); eq(c[2], "line"); eq(c[3], 5); eq(c[5], 7); eq(c[6], nil)
        g.ellipse("fill", 5, 6, 7, 8, 40); c = N.last("ellipse"); eq(c[2], "fill"); eq(c[6], 8); eq(c[7], 40)
        g.circle("line", 5, 6, -3); g.circle("fill", 5, 6, 1e6); g.ellipse("line", 5, 6, 0, 4); g.ellipse("line", 5, 6, 4)
        g.circle("fill", 5, 6, 7, 1); g.circle("fill", 5, 6, 7, 1000); g.circle("line", 5, 6, 0)
    end)
    it("line", function() N.reset(); g.line(0, 0, 10, 10); eq(N.count("line"), 1) end)
    it("transform stack push/pop", function()
        local depth = g.getStackDepth()
        g.push(); eq(g.getStackDepth(), depth + 1); g.translate(1, 2); g.pop(); eq(g.getStackDepth(), depth)
    end)
    it("a canvas and a shader that cannot be read do not crash", function()
        local c = g.newCanvas(10, 10); g.setCanvas(c); g.setCanvas()
        local s = g.newShader("x"); s:send("a", 1); g.setShader(s); g.setShader()
        g.draw(c, 0, 0)
    end)
    it("canvas has pixel size", function() local c = g.newCanvas(10, 20); eq(c:getPixelWidth(), 10); eq(c:getPixelHeight(), 20) end)
    it("font width and print", function()
        local f = g.newFont(12); ok(f:getWidth("abcd") > f:getWidth("ab") and f:getWidth("ab") > 0); g.setFont(f)
    end)
    -- the engine does not log what love.graphics.print draws, so the text is looked for in the finished frame
    it("print puts strings, numbers and coloured text on the screen, in the current font", function()
        local function prints(text, font, x)
            g.setFont(font); g.clear(0, 0, 0, 1); g.setColor(1, 1, 1, 1); N.reset(); g.print(text, x or 20, 20)
            if N.count("font_draw") > 0 then return true end
            local shot; g.captureScreenshot(function(d) shot = d end); g.present()
            for py = 20, 50 do for px = 20, 60 do if shot:getPixel(px, py) > 0.5 then return true end end end
            return false
        end
        local f = g.newFont(24)
        ok(prints("HI", f), "a string"); ok(prints(15, f), "a number"); ok(prints({ { 1, 1, 1 }, "HI" }, f), "coloured text")
        ok(prints(nil, f), "nil prints as text"); ok(prints("HI", nil), "the default font"); ok(prints("HI", g.setNewFont(20)), "setNewFont")
        g.setFont(f); g.print("", 0, 0); g.print("far away", 1e9, -1e9); g.print("HI")
        g.setFont(g.newFont(12))
    end)
    -- the finished frame after draw(), or nil on the mock, which draws no text
    local function frame(draw)
        g.clear(0, 0, 0, 1); g.setColor(1, 1, 1, 1); N.reset(); draw()
        if N.text_draw then g.present(); return nil end
        local shot; g.captureScreenshot(function(d) shot = d end); g.present()
        return shot
    end
    local function same(a, b, what)   -- the frames have the same pixels, and not all of them black
        local one, two = frame(a), frame(b)
        if not one then return end
        local ink = 0
        for y = 0, 90 do for x = 0, 200 do
            local r, gg, bb = one:getPixel(x, y); local r2, g2, b2 = two:getPixel(x, y)
            if r ~= r2 or gg ~= g2 or bb ~= b2 then error((what or "") .. " differs at " .. x .. "," .. y, 2) end
            if r + gg + bb > 0 then ink = ink + 1 end
        end end
        if ink < 20 then error((what or "") .. ": nothing drawn", 2) end
    end
    local WORDS = "AVATAR To We. The quick brown fox jumps over the lazy dog"
    it("a Text draws what print and printf draw", function()
        local f = g.newFont(12); g.setFont(f)
        local t = g.newText(f, "AVATAR To\nWe. fox")
        same(function() g.draw(t, 10, 5) end, function() g.print("AVATAR To\nWe. fox", 10, 5) end, "set")
        same(function() g.draw(t, 60, 40, 0.5, 2, 1.5, 5, 6) end, function() g.print("AVATAR To\nWe. fox", 60, 40, 0.5, 2, 1.5, 5, 6) end, "a placed Text")
        same(function() g.draw(t, 10, 5) end, function() g.print("AVATAR To\nWe. fox", 10, 5) end, "a Text drawn at its first size again")
        for _, align in ipairs({ "left", "center", "right" }) do
            t:setf(WORDS, 120, align)
            same(function() g.draw(t, 10, 5) end, function() g.printf(WORDS, 10, 5, 120, align) end, align)
        end
        t:set(12.5); same(function() g.draw(t, 10, 5) end, function() g.print(12.5, 10, 5) end, "a number")
    end)
    it("a Transform or kx and ky place what x, y, r and the rest place", function()
        local f = g.newFont(12); g.setFont(f)
        local d = love.image.newImageData(8, 8); d:mapPixel(function(x, y) return (x + 1) / 8, 1, (y + 1) / 8, 1 end)
        local img, quad = g.newImage(d), g.newQuad(2, 2, 5, 4, 8, 8)
        img:setFilter("nearest")
        local place = { 40, 30, 0.3, 3, 2, 1, 2, 0.4, 0.1 }
        local tr = love.math.newTransform():setTransformation(unpack(place))
        local t, batch, mesh = g.newText(f, "Text"), g.newSpriteBatch(img), g.newMesh({ { 0, 0 }, { 9, 0 }, { 9, 9 } })
        batch:add(quad, 1, 1); batch:add(4, 4)
        local function both(draw, what)
            same(function() draw(tr) end, function() draw(unpack(place)) end, what)
            same(function() draw(tr) end, function() g.push(); g.applyTransform(tr); draw(); g.pop() end, what .. " under applyTransform")
        end
        both(function(...) g.draw(img, ...) end, "image"); both(function(...) g.draw(img, quad, ...) end, "quad"); both(function(...) g.draw(t, ...) end, "Text")
        both(function(...) g.draw(batch, ...) end, "SpriteBatch"); both(function(...) g.draw(mesh, ...) end, "Mesh")
        both(function(...) g.print("Text", ...) end, "print"); both(function(...) g.print({ { 1, 0, 1 }, "Text" }, ...) end, "coloured print")
        both(function(...) batch:clear(); batch:add(quad, ...); g.draw(batch) end, "SpriteBatch:add"); both(function(...) batch:clear(); batch:add(...); g.draw(batch) end, "SpriteBatch:add, whole")
        both(function(...) t:clear(); t:add("Text", ...); g.draw(t) end, "Text:add"); both(function(...) t:clear(); t:addf("Text", 40, "right", ...); g.draw(t) end, "Text:addf")
        for _, align in ipairs({ "right", "justify" }) do
            same(function() g.printf("a Text b", tr, 30, align) end, function() g.printf("a Text b", 40, 30, 30, align, 0.3, 3, 2, 1, 2, 0.4, 0.1) end, "printf " .. align)
        end
        ok(not pcall(g.draw, img, {})); ok(not pcall(g.print, "a", {})); ok(not pcall(g.draw, img, "x"))
    end)
    it("a text printed in frame after frame keeps its picture", function()
        local font, image = g.newFont(12), nil
        local d = love.image.newImageData(13, 5)
        d:mapPixel(function(x, y) if x % 6 == 0 then return 1, 0, 1, 1 end return 1, 1, 1, (x + y) % 2 end)
        image = g.newImageFont(d, "ab")
        local draws = {
            print = function() g.print("AVATAR To We.\nfox", 10, 5) end, fractions = function() g.print("AVATAR To We.\nfox", 10.7, 5.4) end,
            ["off the left and the top"] = function() g.print("AVATAR To We.\nfox", -20.5, -6) end, scaled = function() g.print("AVATAR", 3, 3, 0, 2, 2) end,
            stretched = function() g.print("AVATAR", 3, 3, 0, 3, 1) end, turned = function() g.print("AVATAR", 30, 30, 0.5) end,
            huge = function() g.print("AV", 3, 3, 0, 8, 8) end, wrapped = function() g.printf(WORDS, 5.3, 5, 121, "center") end, right = function() g.printf(WORDS, 5, 5, 90.5, "right") end,
            colour = function() g.setColor(1, 0.5, 0); g.print("AVATAR", 3, 3); g.setColor(0, 0.5, 1); g.print("AVATAR", 3, 40) end,
            ["image font"] = function() g.setFont(image); g.print("abba\nab", 10, 5); g.printf("ab ab ab", 40, 5, 30, "right"); g.print("ab", 10.5, 40.5) end,
        }
        for what, draw in pairs(draws) do
            g.setFont(font); local first = frame(draw)
            for i = 2, 4 do
                g.setFont(font); local shot = frame(draw)
                for y = 0, first and 90 or -1 do for x = 0, 200 do
                    local r, gg, b = first:getPixel(x, y); local r2, g2, b2 = shot:getPixel(x, y)
                    if r ~= r2 or gg ~= g2 or b ~= b2 then error(what .. ": frame " .. i .. " differs at " .. x .. "," .. y) end
                end end
            end
        end
        g.setFont(font)
    end)
    it("a kept text follows the limit, the line height and the font", function()
        local f = g.newFont(12); g.setFont(f); local t = g.newText(f)
        for _ = 1, 3 do same(function() g.printf(WORDS, 5, 5, 90) end, function() t:setf(WORDS, 90, "left"); g.draw(t, 5, 5) end, "90 wide") end
        for _ = 1, 3 do same(function() g.printf(WORDS, 5, 5, 120) end, function() t:setf(WORDS, 120, "left"); g.draw(t, 5, 5) end, "120 wide") end
        for _ = 1, 3 do same(function() g.print("one\ntwo", 5, 5) end, function() g.print("one", 5, 5); g.print("\ntwo", 5, 5) end, "two lines") end
        f:setLineHeight(2)
        for _ = 1, 3 do same(function() g.print("one\ntwo", 5, 5) end, function() g.print("one", 5, 5); g.print("\ntwo", 5, 5) end, "two lines, further apart") end
        local far; far = frame(function() g.print("one\ntwo", 5, 5) end); f:setLineHeight(1); local near = frame(function() g.print("one\ntwo", 5, 5) end)
        local function last(shot) local at = 0; for y = 0, shot and 90 or -1 do for x = 0, 60 do if shot:getPixel(x, y) > 0.3 then at = y end end end return at end
        if far then ok(last(far) > last(near) + 5, last(far) .. " and " .. last(near)) end
        for i = 1, 300 do g.print("text " .. i, 5, 5); g.print("text " .. i, 5, 5) end   -- more than are kept
        for _ = 1, 3 do g.setFont(g.newFont(20)); g.print("one\ntwo", 5, 5); g.setFont(f); collectgarbage() end
    end)
    it("Text:add and addf place each text and return its index", function()
        local f = g.newFont(12); g.setFont(f)
        local t = g.newText(f)
        eq(t:getWidth(), 0); eq(t:getHeight(), 0)
        eq(t:add("one", 5, 0), 1); eq(t:add("three\nfour", 10, 14, 0, 2, 2), 2); eq(t:addf(WORDS, 100, "right", 80, 20), 3)
        eq(t:getWidth(1), f:getWidth("one")); eq(t:getHeight(1), f:getHeight()); eq(t:getWidth(2), f:getWidth("three")); eq(t:getHeight(2), 2 * f:getHeight())
        local w, lines = f:getWrap(WORDS, 100); eq(t:getWidth(), w); eq(t:getHeight(), #lines * f:getHeight()); eq(t:getWidth(3), w); eq(t:getWidth(9), 0)
        same(function() g.draw(t, 3, 4) end, function()
            g.print("one", 8, 4); g.print("three\nfour", 13, 18, 0, 2, 2); g.printf(WORDS, 83, 24, 100, "right")
        end, "added texts")
        t:clear(); eq(t:getWidth(), 0); eq(t:getHeight(), 0); eq(t:add("x"), 1)
        t:set("one"); eq(t:add("two", 50), 2); eq(t:getWidth(1), f:getWidth("one"))
        t:set(); eq(t:getWidth(), 0); g.draw(t, 0, 0)
        t:release(); g.draw(t, 0, 0)
    end)
    it("Text:setFont lays the texts out again", function()
        local f, big = g.newFont(12), g.newFont(20)
        local t = g.newText(f, "one"); eq(t:getFont(), f)
        t:setFont(big); eq(t:getFont(), big); eq(t:getWidth(), big:getWidth("one")); eq(t:getHeight(), big:getHeight())
        g.setFont(big); same(function() g.draw(t, 5, 5) end, function() g.print("one", 5, 5) end)
        t:setf(WORDS, 90, "center", 1); t:add("two", 90, 0); t:setFont(f); g.setFont(f); eq(t:getWidth(2), f:getWidth("two"))
        same(function() g.draw(t, 5, 5) end, function() g.printf(WORDS, 5, 5, 90, "center"); g.print("two", 95, 5) end)
        eq(t:type(), "Text"); ok(t:typeOf("Drawable")); ok(g.newTextBatch(f, "a"):typeOf("Text"))
    end)
    it("coloured text has the shapes of plain text and a colour for each part", function()
        local f = g.newFont(12); g.setFont(f)
        local parts = { { 1, 0, 0 }, "AVATAR To We.", " The qu", { 0, 1, 0, 1 }, "ick brown fox ", 12, { 0, 0, 1 }, " lazy\ndog" }
        local whole = "AVATAR To We. The quick brown fox 12 lazy\ndog"
        local t = g.newText(f, parts); ok(math.abs(t:getWidth() - f:getWidth(whole)) < 0.01); eq(t:getHeight(), 2 * f:getHeight())
        for _, limit in ipairs({ false, 70, 250 }) do
            local a = frame(function() if limit then g.printf(parts, 4, 5, limit, "center") else g.print(parts, 4, 5) end end)
            local b = frame(function() if limit then g.printf(whole, 4, 5, limit, "center") else g.print(whole, 4, 5) end end)
            local seen = { 0, 0, 0 }
            if a then
                for y = 0, 90 do for x = 0, 300 do
                    local c, v = { a:getPixel(x, y) }, b:getPixel(x, y)
                    if math.abs(c[1] + c[2] + c[3] - v) > 0.01 then error("another shape at " .. x .. "," .. y .. ", limit " .. tostring(limit)) end
                    for k = 1, 3 do if c[k] > 0.5 then seen[k] = seen[k] + 1 end end
                end end
                for k = 1, 3 do ok(seen[k] > 20, "colour " .. k .. " is missing, limit " .. tostring(limit)) end
            end
        end
        t:setf(parts, 70, "center")
        same(function() g.draw(t, 4, 5) end, function() g.printf(parts, 4, 5, 70, "center") end, "a wrapped Text")
        g.print({}, 0, 0); g.printf({ { 1, 1, 1 } }, 0, 0, 50); g.print({ { 1, 1, 1 }, "" }, 0, 0)
        ok(not pcall(g.print, { { "red" }, "a" }, 0, 0))
    end)
    it("the colours of a Text are multiplied by the current one", function()
        local f = g.newFont(24); local t = g.newText(f, { { 1, 0.5, 1 }, "HI" })
        local shot = frame(function() g.setColor(0.5, 1, 0); g.draw(t, 5, 5); g.setColor(1, 1, 1) end)
        local r, gg, b = 0, 0, 0
        if shot then
            for y = 5, 35 do for x = 5, 40 do local pr, pg, pb = shot:getPixel(x, y); r = math.max(r, pr); gg = math.max(gg, pg); b = math.max(b, pb) end end
            ok(math.abs(r - 0.5) < 0.02 and math.abs(gg - 0.5) < 0.02 and b == 0, r .. "," .. gg .. "," .. b)
        end
    end)
    it("justify stretches the blanks of a line to the limit", function()
        local f = g.newFont(12); g.setFont(f)
        local shot = frame(function() g.printf("ab cd ef", 5, 5, 100, "justify"); g.printf("abcd", 5, 40, 100, "justify") end)
        if shot then
            local last, second = 0, 0
            for x = 0, 200 do
                for y = 5, 25 do if shot:getPixel(x, y) > 0.3 then last = x end end
                for y = 40, 60 do if shot:getPixel(x, y) > 0.3 then second = x end end
            end
            ok(last > 96 and last <= 106, "ends at " .. last); ok(second < 60, "one word ends at " .. second)
        end
    end)
    it("default font falls back to configured TTF", function() N.reset(); g.setFont(g.newFont(12)); eq(N.last("font_load")[2], "game/default.ttf") end)
    it("present ends frame", function() N.reset(); g.present(); eq(N.count("end_frame"), 1) end)
end)

describe("timer/event/input", function()
    it("timer advances", function() local a = love.timer.getTime(); love.timer.step(); ok(love.timer.getTime() >= a) end)
    it("event push/poll order", function()
        love.event.clear(); love.event.push("a", 1); love.event.push("b", 2)
        local got = {}; for n, v in love.event.poll() do got[#got + 1] = n .. v end
        eq(table.concat(got, ","), "a1,b2")
    end)
    it("pad press/release become gamepad events", function()
        love.event.clear(); N.mask = 0x4000; love.event.pump()
        local evs = {}; for n, j, b in love.event.poll() do evs[#evs + 1] = n .. ":" .. tostring(b) end
        local s = table.concat(evs, ","); ok(s:find("gamepadpressed:a"), s)
        N.mask = 0; love.event.pump()
        evs = {}; for n, j, b in love.event.poll() do evs[#evs + 1] = n .. ":" .. tostring(b) end
        ok(table.concat(evs, ","):find("gamepadreleased:a"))
    end)
    it("quit event", function() love.event.clear(); love.event.quit(0); local n = love.event.poll()(); eq(n, "quit") end)
    it("joystick present", function() eq(#love.joystick.getJoysticks(), 1) end)
end)

describe("the pad as a keyboard", function()
    local CROSS, START, UP, RIGHT = 0x4000, 0x8, 0x10, 0x20
    -- runs fn as a game that has never asked for a joystick; `keys` is lv1luaconf.keys
    local function game(keys, fn)
        local conf, asked = lv1luaconf, lv1lua.padkeys.asked
        lv1luaconf, lv1lua.padkeys.asked = { keys = keys }, false
        N.mask, N.lx, N.ly = 0, 0, 0; love.event.pump(); love.event.clear()
        local fine, err = pcall(fn)
        N.mask, N.lx, N.ly = 0, 0, 0; love.event.pump(); love.event.clear()
        love.keyboard.setKeyRepeat(false); love.gamepadpressed = nil
        lv1luaconf, lv1lua.padkeys.asked = conf, asked
        if not fine then error(err, 0) end
    end
    local function keys(mask, lx, ly)
        N.mask, N.lx, N.ly = mask, lx or 0, ly or 0; love.event.pump()
        local out = {}
        for n, key, code, rep in love.event.poll() do
            if n:find("^key") then eq(key, code); out[#out + 1] = n:sub(4) .. ":" .. key .. (rep and ":repeat" or "") end
        end
        return table.concat(out, " ")
    end
    it("buttons are keys for a game that does not use a gamepad", function()
        game(nil, function()
            eq(keys(CROSS), "pressed:space"); eq(keys(CROSS), ""); ok(love.keyboard.isDown("space")); ok(love.keyboard.isScancodeDown("space"))
            ok(love.keyboard.isDown("q", "space")); ok(love.keyboard.isDown({ "q", "space" })); ok(not love.keyboard.isDown("q"))
            eq(keys(CROSS + START), "pressed:return"); eq(keys(0), "released:return released:space"); ok(not love.keyboard.isDown("space"))
        end)
    end)
    it("the d-pad is the arrows, and wasd for isDown", function()
        game(nil, function()
            eq(keys(UP), "pressed:up"); ok(love.keyboard.isDown("up")); ok(love.keyboard.isDown("w")); ok(not love.keyboard.isDown("s"))
            eq(keys(0), "released:up"); ok(not love.keyboard.isDown("w"))
        end)
    end)
    it("the stick is the arrows too, and one key held twice is one press", function()
        game(nil, function()
            eq(keys(0, 0.3), ""); eq(keys(0, 1), "pressed:right"); eq(keys(RIGHT, 1), ""); eq(keys(RIGHT, 0), "")
            ok(love.keyboard.isDown("right")); eq(keys(0), "released:right")
            eq(keys(0, -1), "pressed:left"); eq(keys(0, 1), "released:left pressed:right"); eq(keys(0, 1, -1), "pressed:up")
        end)
    end)
    it("a game with gamepad functions gets no keys", function()
        game(nil, function() love.gamepadpressed = function() end; eq(keys(CROSS), ""); ok(not love.keyboard.isDown("space")) end)
        game(nil, function() love.joystick.getJoysticks(); eq(keys(CROSS), "") end)
        game(nil, function() love.joystick.getJoystickCount(); eq(keys(CROSS), "") end)
    end)
    it("lv1luaconf.keys chooses the keys, or none", function()
        game({ a = "z", start = false, x = { "lshift", "k" } }, function()
            love.gamepadpressed = function() end
            eq(keys(CROSS), "pressed:z"); eq(keys(CROSS + START), ""); eq(keys(0x8000), "released:z pressed:lshift"); ok(love.keyboard.isDown("k"))
            eq(keys(UP), "pressed:up released:lshift")
        end)
        game(false, function() eq(keys(CROSS), "") end)
    end)
    it("a button can open the on-screen keyboard", function()
        game({ y = "textinput" }, function() eq(keys(0x1000), ""); ok(lv1lua.padkeys.text); love.keyboard.setTextInput(false); ok(not lv1lua.padkeys.text) end)
    end)
    it("the last key held repeats when the game asks for it", function()
        game(nil, function()
            local real, now = love.timer.getTime, 100
            lv1lua.padkeys.clock = function() return now end
            local fine, err = pcall(function()
                eq(keys(UP), "pressed:up"); now = 101; eq(keys(UP), "")
                love.keyboard.setKeyRepeat(true)
                eq(keys(UP + CROSS), "pressed:space"); now = 101.3; eq(keys(UP + CROSS), ""); now = 101.45; eq(keys(UP + CROSS), "pressed:space:repeat")
                now = 101.47; eq(keys(UP + CROSS), ""); now = 101.51; eq(keys(UP + CROSS), "pressed:space:repeat")
                eq(keys(UP), "released:space"); now = 103; eq(keys(UP), "")
            end)
            lv1lua.padkeys.clock = real
            if not fine then error(err, 0) end
        end)
    end)
end)

describe("writing on the on-screen keyboard", function()
    -- presents a frame with a keyboard that answers `answer`; returns the letters the game gets and what the keyboard was opened with
    local function written(answer)
        local real, opened = N.osk, nil
        N.osk = function(...) opened = { ... }; return answer end
        love.event.clear()
        local fine, err = pcall(love.graphics.present)
        N.osk = real
        if not fine then error(err, 0) end
        local letters = {}
        for n, letter in love.event.poll() do if n == "textinput" then letters[#letters + 1] = letter end end
        return table.concat(letters, "|"), opened
    end
    it("setTextInput opens it after the frame, and every letter is a textinput", function()
        love.keyboard.setTextInput(true); ok(love.keyboard.hasTextInput())
        local letters, opened = written("Ana\195\169")
        eq(letters, "A|n|a|\195\169"); ok(opened); ok(not love.keyboard.hasTextInput())
        letters, opened = written("x"); eq(letters, ""); eq(opened, nil)
    end)
    it("nothing arrives when the player cancels or the game takes it back", function()
        love.keyboard.setTextInput(true); eq((written(nil)), "")
        love.keyboard.setTextInput(true); love.keyboard.setTextInput(false); local _, opened = written("a"); eq(opened, nil)
    end)
    it("takes a header, a text and a limit as on the other consoles", function()
        love.keyboard.showTextInput({ header = "Name", text = "Bob", limit = 8 })
        local _, opened = written("Bobby"); eq(opened[1], "Name"); eq(opened[2], "Bob"); eq(opened[3], 8)
    end)
end)

describe("love.joystick from the shared module", function()
    local function pump(mask, lx, ly) N.mask, N.lx, N.ly = mask, lx, ly; love.event.pump(); love.event.clear() end
    local j = love.joystick.getJoysticks()[1]
    it("the gamepad events carry the joystick getJoysticks returns", function()
        love.event.clear(); N.mask = 0x4000; love.event.pump()
        local got
        for n, js in love.event.poll() do if n == "gamepadpressed" then got = js end end
        ok(got ~= nil, "no gamepadpressed event"); eq(got, j)
        pump(0)
    end)
    it("raw buttons, counts and isGamepadDown follow the pad", function()
        pump(0x4000 + 0x8)
        ok(j:isDown(1)); ok(j:isDown(7)); ok(not j:isDown(2))
        ok(j:isGamepadDown("a")); ok(j:isGamepadDown("start")); ok(not j:isGamepadDown("b"))
        ok(j:isGamepadDown("b", "x", "a")); ok(not j:isGamepadDown("b", "x")); ok(j:isDown(2, 7)); ok(not j:isDown()); ok(not j:isGamepadDown("nope"))
        eq(j:getButtonCount(), 15); eq(j:getAxisCount(), 6); eq(j:getHatCount(), 1)
        pump(0); ok(not j:isDown(1)); ok(not j:isGamepadDown("a"))
    end)
    it("the d-pad is hat 1, horizontal first as in LOVE", function()
        pump(0x10); eq(j:getHat(1), "u")
        pump(0x10 + 0x80); eq(j:getHat(1), "lu")
        pump(0x40 + 0x20); eq(j:getHat(1), "rd")
        pump(0); eq(j:getHat(1), "c")
    end)
    it("the analog stick is axes 1 and 2 after the dead zone", function()
        pump(0, 0.5, -1)
        eq(j:getAxis(1), 0.5); eq(j:getAxis(2), -1); eq(j:getGamepadAxis("leftx"), 0.5)
        local x, y = j:getAxes(); eq(x, 0.5); eq(y, -1)
        pump(0, 0.1, 0); eq(j:getAxis(1), 0)
    end)
    it("no vibration motor, a PSP name, and the PSP gamepad mapping string", function()
        ok(not j:isVibrationSupported()); eq(j:setVibration(1, 1), false)
        ok(tostring(j:getName()):find("PSP", 1, true), j:getName())
        ok(love.joystick.getGamepadMappingString(j:getGUID()):find("a:b0", 1, true)); eq(love.joystick.getGamepadMappingString("other"), nil)
        local name = love.joystick.getJoysticks()[1]:getGamepadMappingString():match("^%x*,(.-),")   -- as games pick button pictures
        ok(name and name:match("Play[Ss]tation"))
        eq(package.loaded["love.joystick"], love.joystick)
    end)
end)

describe("misc modules", function()
    it("love.math random is deterministic with seed", function()
        love.math.setRandomSeed(7); local a = love.math.random(); love.math.setRandomSeed(7); eq(love.math.random(), a)
    end)
    it("data compress/decompress roundtrip", function()
        eq(love.data.decompress("string", "zlib", love.data.compress("string", "zlib", "abc")), "abc")
    end)
    it("a playable source and a silent one both survive play and stop", function()
        local s = love.audio.newSource("tone.wav", "static"); s:play(); s:stop()
        local silent = love.audio.newSource("pic.png", "static"); silent:play(); silent:stop()
    end)
    it("thread module exists", function() ok(love.thread and love.thread.newThread) end)
end)

describe("extra API", function()
    it("base64 roundtrip", function() eq(love.data.encode("string", "base64", "hello!"), "aGVsbG8h"); eq(love.data.decode("string", "base64", "aGVsbG8h"), "hello!") end)
    it("hex encode", function() eq(love.data.encode("string", "hex", "AB"), "4142") end)
    it("ellipse draws", function() N.reset(); love.graphics.ellipse("fill", 0, 0, 4, 2); eq(N.count("ellipse"), 1) end)
    it("stencil runs its function, setStencilTest keeps its arguments", function()
        local g, ran = love.graphics, 0
        g.stencil(function() ran = ran + 1 end); eq(ran, 1)
        g.setStencilTest("gequal", 3); eq(g.getStencilTest(), "gequal"); eq(select(2, g.getStencilTest()), 3)
        g.push("all"); g.setStencilTest("less", 1); g.pop(); eq(g.getStencilTest(), "gequal")
        g.setStencilTest(); eq(g.getStencilTest(), "always"); eq(select(2, g.getStencilTest()), 0)
        if not N.PICTURES then return end
        eq(pcall(g.setStencilTest, "above", 1), false); eq(pcall(g.stencil, function() end, "paint"), false)
        local good, message = pcall(g.stencil, function() error("inside", 0) end); eq(good, false); eq(message, "inside")
    end)
end)

describe("threads", function()
    it("a thread that loops on timer.sleep does not block the main thread", function()
        local code = "local out = love.thread.getChannel('t_out')\nwhile true do out:push(1); love.timer.sleep(0.01) end\n-- thread"
        local t = love.thread.newThread(code); t:start()
        ok(t:isRunning()); eq(love.thread.getChannel("t_out"):getCount(), 1)
    end)
    it("a thread blocked on demand resumes when the main thread pushes", function()
        local code = "local i = love.thread.getChannel('t_in'):demand()\nlove.thread.getChannel('t_res'):push(i * 2)\n-- thread"
        local t = love.thread.newThread(code); t:start()
        love.thread.getChannel("t_in"):push(21); love.thread._step()
        eq(love.thread.getChannel("t_res"):pop(), 42)
    end)
    it("timer.sleep in a thread lasts as long as asked", function()
        if not N.PICTURES then return end
        local t = love.thread.newThread("love.timer.sleep(0.05)\n"); t:start()
        local start = love.timer.getTime(); t:wait(); local took = love.timer.getTime() - start
        ok(took > 0.04 and took < 0.2, took)
    end)
    it("a thread that computes for long leaves the main thread its time", function()
        if not N.PICTURES then return end   -- the engine has the clock for it
        local out, stop = love.thread.getChannel("t_long"), love.thread.getChannel("t_stop")
        local t = love.thread.newThread([[
            local out, stop = love.thread.getChannel("t_long"), love.thread.getChannel("t_stop")
            local n, sum = 0, 0
            while not stop:peek() do
                local good, value = pcall(function() for i = 1, 100 do sum = sum + math.sqrt(i) end if n % 7 == 0 then error("x", 0) end return n end)
                if good ~= (n % 7 ~= 0) or value ~= (good and n or "x") then error("wrong after a stop") end
                n = n + 1
                out:performAtomic(function(ch) ch:clear() for i = 1, 200 do sum = sum + 1 end ch:push(n) end)
            end
            out:clear() out:push("end")]])
        local start = love.timer.getTime(); t:start()
        local first, before = love.timer.getTime() - start, 0
        ok(t:isRunning() and first > 0.004 and first < 0.03, first)
        for _ = 1, 20 do
            love.thread._step()
            eq(out:getCount(), 1); local n = out:peek(); ok(n >= before); before = n
        end
        ok(before > 10, before); stop:push(true); t:wait(); eq(t:getError(), nil); eq(out:pop(), "end"); stop:clear()
    end)
end)

describe("files written by a thread", function()
    local fs, th = love.filesystem, love.thread
    local function writer(tag, file, size)
        local t = th.newThread(("local ok = love.filesystem.write('%s', string.rep('x', %d))\nlove.thread.getChannel('%s'):push(tostring(ok))\n-- %s"):format(file, size, tag, tag))
        t:start()
        return t, th.getChannel(tag)
    end
    local function finish(ch)
        for _ = 1, 2000 do
            if ch:getCount() > 0 then return ch:pop() end
            th._step(); love.timer.sleep(0.001)
        end
    end
    it("are written in the background, and the thread gets the result", function()
        N.reset()
        local _, ch = writer("fw1", "fw1.txt", 5000)
        eq(ch:getCount(), 0); eq(N.count("file_write"), 1)
        eq(finish(ch), "true"); eq(#fs.read("fw1.txt"), 5000)
    end)
    it("are whole for a main thread that reads them at once", function()
        local _, ch = writer("fw2", "fw2.txt", 60000)
        eq(#(fs.read("fw2.txt")), 60000); eq(finish(ch), "true")
    end)
    it("two threads writing at the same time both finish", function()
        local _, a = writer("fw3", "fw3.txt", 3000)
        local _, b = writer("fw4", "fw4.txt", 4000)
        eq(finish(a), "true"); eq(finish(b), "true")
        eq(#fs.read("fw3.txt"), 3000); eq(#fs.read("fw4.txt"), 4000)
    end)
    it("Thread:wait returns with the file written", function()
        local t, ch = writer("fw5", "fw5.txt", 2000); t:wait()
        ok(not t:isRunning()); eq(ch:pop(), "true"); eq(#fs.read("fw5.txt"), 2000)
    end)
    it("are finished before the program exits", function()
        local _, ch = writer("fw6", "fw6.txt", 2000)
        N.exit(); eq(ch:pop(), "true"); eq(#fs.read("fw6.txt"), 2000)
    end)
    it("a write from the main thread is done when it returns", function()
        N.reset(); ok(fs.write("fw7.txt", "abc")); eq(N.count("file_write"), 0); eq((fs.read("fw7.txt")), "abc")
    end)
end)
describe("love.data.compress", function()
    it("passes the level on", function()
        N.reset()
        local z = love.data.compress("string", "zlib", "aaaaaaaaaa", 1)
        eq(N.last("deflate")[3], 1)
        eq(love.data.decompress("string", "zlib", z), "aaaaaaaaaa")
    end)
end)
describe("utf8", function()
    local u = require("utf8")
    it("len/char/codepoint", function()
        eq(u.len("aé€😀"), 4); eq(u.char(97, 233, 8364, 128512), "aé€😀"); eq(select("#", u.codepoint("aé€", 1, -1)), 3)
        eq(u.codepoint("é"), 233)
    end)
    it("invalid sequence", function() local n, pos = u.len("a\255b"); eq(n, nil); eq(pos, 2) end)
    it("charpattern gives one character at a time", function()
        local t = {}; for c in ("a\0é€😀"):gmatch(u.charpattern) do t[#t + 1] = #c end
        eq(table.concat(t, ","), "1,1,2,3,4")
    end)
    it("overlong and too large sequences are invalid, positions out of the string raise", function()
        eq(u.len("\192\128"), nil); eq(u.len("\224\128\128"), nil); eq(u.len("\244\144\128\128"), nil); eq(u.len(""), 0)
        ok(not pcall(u.len, "ab", 4)); ok(not pcall(u.len, "ab", 1, 3)); ok(not pcall(u.codepoint, "ab", 1, 3)); ok(not pcall(u.offset, "ab", 1, 5)); ok(not pcall(u.char, -1))
        eq(u.offset("aé", -1), 2); eq(u.offset("aé", 0, 3), 2); eq(u.offset("aé", 3), 4); eq(u.offset("aé", 4), nil)
    end)
    it("offset and codes", function()
        eq(u.offset("aé€", 3), 4)
        local t = {}; for p, c in u.codes("aé€") do t[#t + 1] = p .. ":" .. c end
        eq(table.concat(t, ","), "1:97,2:233,4:8364")
    end)
end)

describe("ffi shim", function()
    local ffi = dofile("psp_ffi.lua")
    it("byte buffer new/copy/string with pointer arithmetic", function()
        local b = ffi.new("uint8_t[?]", 16); ffi.copy(b, "hello", 5); ffi.copy(b + 5, " you", 4)
        eq(ffi.string(b, 9), "hello you"); b[0] = 72; eq(ffi.string(b, 3), "Hel"); eq(b[1], 101)
    end)
    it("int16/int32 roundtrip through bytes (incl. negatives)", function()
        local b = ffi.new("uint8_t[?]", 8)
        ffi.copy(b, ffi.new("int16_t[1]", -2), 2); eq(b[0], 254); eq(b[1], 255)
        local x = ffi.new("int16_t[1]"); ffi.copy(x, b, 2); eq(x[0], -2)
        ffi.copy(b, ffi.new("int32_t[1]", -100000), 4)
        local y = ffi.new("int32_t[1]"); ffi.copy(y, b, 4); eq(y[0], -100000)
    end)
    it("double roundtrip", function()
        for _, v in ipairs({ 0, 1, -1, 0.5, 3.25, -1234.5, 1e10, 1 / 3 }) do
            local b = ffi.new("uint8_t[?]", 8); ffi.copy(b, ffi.new("double[1]", v), 8)
            local d = ffi.new("double[1]"); ffi.copy(d, b, 8)
            ok(math.abs(d[0] - v) <= math.abs(v) * 1e-6, "double " .. v .. " -> " .. d[0])
        end
        local b = ffi.new("uint8_t[?]", 8); ffi.copy(b, ffi.new("double[1]", 1), 8)
        eq(b[7], 0x3F); eq(b[6], 0xF0)  -- IEEE-754 1.0 = 3FF0 0000 0000 0000
    end)
    it("cast of a string and sizeof", function()
        local p = ffi.cast("uint8_t*", "AB"); eq(p[0], 65); eq(p[1], 66); eq(ffi.sizeof("double[2]"), 16)
    end)
    it("struct typedef + metatype + istype", function()
        ffi.cdef("typedef struct { unsigned short id; char x; } t1;")
        local T = ffi.metatype("t1", {})
        local t = T(7, 3); eq(t.id, 7); eq(t.x, 3); t.id = 9; eq(t.id, 9)
        ok(ffi.istype(T, t)); ok(not ffi.istype(T, {})); eq(t.__isGCTile, true); eq(T().id, 0)
    end)
    it("jit and table stubs", function() ok(jit.off); jit.off(); jit.opt.start(3); local t = { 1 }; table.clear(t); eq(next(t), nil) end)
    it("newFileData(path) + getPointer feed ffi.cast", function()
        local fd = love.filesystem.newFileData("chunk.lua"); eq(fd:getSize(), 10)
        local p = ffi.cast("uint8_t*", fd:getPointer()); eq(p[0], 114)  -- "r" of "return 42"
    end)
end)

describe("gc policy", function()
    it("collectgarbage('stop') is ignored, 'step' and 'count' work", function()
        collectgarbage("restart"); collectgarbage("stop")
        local before = collectgarbage("count"); local t = {}; for i = 1, 1e4 do t[i] = { i } end; t = nil
        collectgarbage("collect"); ok(collectgarbage("count") <= before + 200)
        ok(type(collectgarbage("step", 1)) == "boolean")
    end)
    it("frames that wait for the screen collect garbage meanwhile", function()
        collectgarbage("collect")
        local base, t = collectgarbage("count"), nil
        while collectgarbage("count") < base * 1.22 do t = { {}, {} } end
        t = nil
        if N.text_draw then return end   -- the mock has no frames
        local low = collectgarbage("count"); ok(low > base * 1.15, "the garbage was collected before the frames")
        for _ = 1, 120 do love.graphics.clear(0, 0, 0, 1); love.graphics.present(); low = math.min(low, collectgarbage("count")) end
        ok(low < base * 1.08, ("%d KB at first, %d at best"):format(base, low))
    end)
end)

describe("ffi shim: big buffers", function()
    local ffi = dofile("psp_ffi.lua")
    local big = string.rep("0123456789abcdef", 600)   -- 9600 bytes
    it("lazy array reads zero, copy from string keeps contents", function()
        local b = ffi.new("uint8_t[?]", #big); eq(b[100], 0)
        ffi.copy(b, big, #big); eq(b[0], 48); eq(b[9599], 102); eq(ffi.string(b, #big), big)
        eq(ffi.string(b + 16, 4), "0123")
    end)
    it("writes after a string fill shadow the string", function()
        local b = ffi.new("uint8_t[?]", #big); ffi.copy(b, big, #big); b[1] = 90
        eq(ffi.string(b, 3), "0Z2"); local i = ffi.new("int16_t[1]"); ffi.copy(i, b + 1, 2); eq(i[0] % 256, 90)
    end)
    it("cast of a big string", function() local p = ffi.cast("uint8_t*", big); eq(p[15], 102); eq(ffi.string(p + 10, 6), "abcdef") end)
    it("partial writes into a lazy array", function()
        local b = ffi.new("uint8_t[?]", 4096); ffi.copy(b + 2, "hi", 2); eq(ffi.string(b, 5), "\0\0hi\0")
    end)
end)

describe("channels copy tables", function()
    it("push copies a table; later mutation of the original does not change the queued value", function()
        local ch = love.thread.newChannel(); local t = { "a", 1, nested = { x = 1 } }
        ch:push(t); t[1] = "b"; t.nested.x = 2; ch:push(t)
        local a, b = ch:pop(), ch:pop(); eq(a[1], "a"); eq(a.nested.x, 1); eq(b[1], "b"); eq(b.nested.x, 2)
    end)
    it("cycles and strings survive", function()
        local deep = {}; local d = deep
        for _ = 1, 300 do d.n = {}; d = d.n end
        d.leaf = 7
        local chd = love.thread.newChannel(); chd:push(deep); d.leaf = 8
        local g = chd:pop(); for _ = 1, 300 do g = g.n end; eq(g.leaf, 7)
        local ch = love.thread.newChannel(); local t = {}; t.self = t; ch:push(t); local r = ch:pop(); eq(r.self, r)
        ch:push("str"); eq(ch:pop(), "str")
    end)
end)

describe("ImageData", function()
    it("newImageData(path) + newImage(imageData) share the texture; release is safe", function()
        local d = love.image.newImageData("pic.png"); eq(d:getWidth(), 32); eq(d:getHeight(), 16)
        local ch = love.thread.newChannel(); ch:push(d); local d2 = ch:pop(); eq(d2, d)   -- objects pass by reference
        d:release()
        local img = love.graphics.newImage(d2); eq(img:getWidth(), 32); d2:release()
    end)
    it("require('love.image') works inside thread code", function()
        local t = love.thread.newThread("require('love.image'); love.thread.getChannel('im'):push(love.image.newImageData('pic.png'):getWidth())\n-- t")
        t:start(); eq(love.thread.getChannel("im"):pop(), 32)
    end)
end)

describe("canvas", function()
    local g = love.graphics
    it("setCanvas redirects, draw of a canvas reaches native.draw, getCanvas tracks", function()
        N.reset(); local c = g.newCanvas(400, 240); ok(not c._null); eq(c:getWidth(), 400)
        g.setCanvas({ c, stencil = true }); eq(g.getCanvas(), c); eq(N.last("canvas_set")[2], c._tex); eq(N.last("canvas_set")[3], true)
        g.setCanvas(c); eq(N.last("canvas_set")[3], nil)
        g.setCanvas(); eq(g.getCanvas(), nil); eq(N.last("canvas_set")[2], nil)
        g.draw(c, 0, 0); ok(N.PICTURES or N.count("draw") >= 1); eq(c:release(), true); eq(c:release(), false)
    end)
    it("a canvas that never fits is null: setCanvas keeps the target, drawing it draws nothing, setFilter is safe", function()
        local big = g.newCanvas(1920, 1080); ok(big._null); eq(big:getWidth(), 1920)
        N.reset(); g.setCanvas(big); eq(N.count("canvas_set"), 0); g.setCanvas()
        g.draw(big, 0, 0); eq(N.count("draw"), 0); big:setFilter("nearest", "nearest")
    end)
    it("renderTo restores the previous canvas and passes its arguments on", function()
        local c, hit = g.newCanvas(400, 240), nil
        c:renderTo(function(value) hit = value; eq(g.getCanvas(), c) end, 7); eq(hit, 7); eq(g.getCanvas(), nil)
    end)
end)

describe("transform stack in C", function()
    local g = love.graphics
    -- the default EBOOT runs single precision numbers
    local function near(a, b) ok(math.abs(a - b) < 1e-5, "want " .. b .. ", got " .. a) end
    it("shear(kx, ky) maps x' = x + kx*y and y' = y + ky*x", function()
        g.origin(); g.shear(0.5, 0.25)
        local x, y = g.transformPoint(4, 8); near(x, 8); near(y, 9)
        g.origin()
    end)
    it("a rotation turns the positions that follow it, translate after rotate moves along the turned axes", function()
        g.origin(); g.rotate(math.pi / 2); g.translate(10, 0)
        local x, y = g.transformPoint(0, 0); near(x, 0); near(y, 10)
        g.origin()
    end)
    it("push and pop restore the matrix", function()
        g.origin(); g.translate(5, 6); g.push(); g.scale(2); g.shear(1, 0); g.pop()
        local x, y = g.transformPoint(1, 1); near(x, 6); near(y, 7)
        g.origin()
    end)
    it("inverseTransformPoint undoes translate, scale, rotate and shear", function()
        g.origin(); g.translate(10, 20); g.scale(2, 3); g.rotate(0.4); g.shear(0.5, 0.2)
        local sx, sy = g.transformPoint(7, -3)
        local x, y = g.inverseTransformPoint(sx, sy); near(x, 7); near(y, -3)
        g.origin()
    end)
    it("applyTransform composes a Transform, replaceTransform replaces the matrix", function()
        g.origin(); g.translate(100, 0)
        local t = { _m = { 2, 0, 0, 0, 3, 0, 5, 6, 1 } }
        g.applyTransform(t)
        local x, y = g.transformPoint(1, 1); near(x, 107); near(y, 9)
        g.replaceTransform(t)
        x, y = g.transformPoint(1, 1); near(x, 7); near(y, 9)
        g.origin()
    end)
    it("a singular matrix leaves inverseTransformPoint unchanged", function()
        g.origin(); g.scale(0, 1)
        local x, y = g.inverseTransformPoint(3, 4); near(x, 3); near(y, 4)
        g.origin()
    end)
end)

describe("shared love.math and love.data", function()
    it("the rest of love.math is the shared Lua", function()
        for _, f in ipairs({ "noise", "newTransform", "triangulate", "newBezierCurve", "newRandomGenerator",
                             "isConvex", "colorFromBytes", "colorToBytes", "gammaToLinear" }) do
            ok(type(love.math[f]) == "function", f)
        end
        local n = love.math.noise(1.5, 2.5); ok(n >= 0 and n <= 1)
        eq(#love.math.triangulate({ 0, 0, 10, 0, 10, 10, 0, 10 }), 2)
    end)
    it("noise is the engine's, with the values of the shared Lua", function()
        local native = love.math.noise
        love.math.noise = nil
        dofile("LOVE-WrapLua/math/noise.lua")
        local lua = love.math.noise
        love.math.noise = native
        ok(native ~= lua)
        for i = 0, 40 do
            local a, b, c, d = i * 7.37 - 150, i * 0.61, 300 - i * 13.1, i * 0.23
            ok(math.abs(native(a) - lua(a)) < 1e-4, "1D " .. i); ok(math.abs(native(a, b) - lua(a, b)) < 1e-4, "2D " .. i)
            ok(math.abs(native(a, b, c) - lua(a, b, c)) < 1e-4, "3D " .. i); ok(math.abs(native(a, b, c, d) - lua(a, b, c, d)) < 1e-4, "4D " .. i)
        end
        ok(not pcall(native)); ok(not pcall(native, "x"))
    end)
    it("a Transform gives the numbers of the shared Lua", function()
        local kept = love.math
        love.math = {}
        dofile("LOVE-WrapLua/math/transform.lua")
        local lua = love.math
        love.math = kept
        local function same(a, b, what)
            local m, n = { a:getMatrix() }, { b:getMatrix() }
            for i = 1, 16 do ok(math.abs(m[i] - n[i]) < 2e-3, what .. " " .. i .. ": want " .. n[i] .. ", got " .. m[i]) end
        end
        local a, b = love.math.newTransform(3, 4, 0.7, 2, -3, 5, 6, 0.2, 0.1), lua.newTransform(3, 4, 0.7, 2, -3, 5, 6, 0.2, 0.1)
        same(a, b, "new")
        for _, call in ipairs({ { "translate", 5, -7 }, { "rotate", 1.1 }, { "scale", 2 }, { "scale", 0.5, 3 }, { "shear", 0.3, 0.1 }, { "translate", 0.5, 2 } }) do
            eq(a[call[1]](a, call[2], call[3]), a); b[call[1]](b, call[2], call[3]); same(a, b, call[1])
        end
        local x, y = a:transformPoint(3, -2); local u, v = b:transformPoint(3, -2); ok(math.abs(x - u) < 5e-3); ok(math.abs(y - v) < 5e-3)
        x, y = a:inverseTransformPoint(x, y); ok(math.abs(x - 3) < 5e-3); ok(math.abs(y + 2) < 5e-3)
        local c, d = a:clone(), b:clone()
        eq(a:apply(love.math.newTransform(1, 2, 0.5)), a); b:apply(lua.newTransform(1, 2, 0.5)); same(a, b, "apply"); same(c, d, "clone")
        a:apply(a); b:apply(b); same(a, b, "apply itself")
        eq(a:setTransformation(1, 2), a); b:setTransformation(1, 2); same(a, b, "setTransformation"); same(a:reset(), b:reset(), "reset")
        x, y = a:scale(0):inverseTransformPoint(3, 4); eq(x, 3); eq(y, 4)
        ok(not pcall(a.translate, a, "x", 1)); ok(not pcall(a.translate, {}, 1, 1)); ok(not pcall(a.apply, a, {})); ok(not pcall(a.rotate, a))
    end)
    it("love.math.newTransform composes", function()
        local t = love.math.newTransform(5, 6, 0, 2, 3)
        local x, y = t:transformPoint(1, 1); eq(x, 7); eq(y, 9)
    end)
    it("encode and decode use the native base64 and hex for strings", function()
        N.reset()
        eq(love.data.decode("string", "base64", love.data.encode("string", "base64", "hello")), "hello")
        eq(love.data.encode("string", "hex", "AB"), "4142"); eq(love.data.decode("string", "hex", "4142"), "AB")
    end)
    it("compress and decompress take the zlib fast path for strings", function()
        eq(love.data.decompress("string", "zlib", love.data.compress("string", "zlib", "abc")), "abc")
    end)
    it("pack and unpack come from the shared module", function()
        local s = love.data.pack("string", "<I2", 513); eq(#s, 2); eq((love.data.unpack("<I2", s)), 513)
        local d = love.data.pack("data", ">i4 z", -2, "ab"); eq(d:getSize(), 7)
        local a, b, nxt = love.data.unpack(">i4 z", d); eq(a, -2); eq(b, "ab"); eq(nxt, 8)
    end)
    it("hash is the engine's C digest (native.hash), raw bytes", function()
        N.reset()
        local hex = function(s) return love.data.encode("string", "hex", s) end
        eq(hex(love.data.hash("md5", "abc")), "900150983cd24fb0d6963f7d28e17f72")
        eq(hex(love.data.hash("sha256", "abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        eq(#love.data.hash("sha512", ""), 64)
        eq(N.count("hash"), 3)
    end)
    it("hash takes a Data object", function()
        local d = love.data.newByteData("abc")
        eq(love.data.hash("sha1", d), love.data.hash("sha1", "abc"))
    end)
    it("hash rejects an unknown function by name", function()
        local okc, err = pcall(love.data.hash, "crc32", "abc")
        ok(not okc); ok(tostring(err):find("crc32", 1, true), err)
    end)
end)

describe("audio sources", function()
    local a = love.audio
    local function fresh() N.audio_reset(); return a.newSource("tone.wav", "static") end
    it("a .ogg or .wav name plays the packaged .mp3 sibling, and an .mp3 name plays itself", function()
        N.reset()
        a.newSource("song.ogg", "static"); eq(N.last("audio_new")[2], "game/song.mp3")
        a.newSource("song.wav", "static"); eq(N.last("audio_new")[2], "game/song.mp3")
        a.newSource("song.mp3", "stream"); eq(N.last("audio_new")[2], "game/song.mp3")
        a.newSource("both.ogg", "static"); eq(N.last("audio_new")[2], "game/both.mp3")
    end)
    it("an .ogg or .wav without an .mp3 sibling is a silent source", function()
        N.reset()
        local s = a.newSource("only.ogg", "static"); ok(s._stub)
        ok(a.newSource("pic.png", "static")._stub)
    end)
    it("play, pause, resume and stop move through the states", function()
        local s = fresh()
        ok(s:isStopped()); ok(not s:isPlaying())
        s:play(); ok(s:isPlaying()); ok(not s:isPaused())
        s:pause(); ok(s:isPaused()); ok(not s:isPlaying())
        s:resume(); ok(s:isPlaying())
        s:stop(); ok(s:isStopped()); eq(s:tell(), 0)
    end)
    it("a source stops by itself at the end and loops when asked", function()
        local s = fresh()
        s:play(); N.audio_advance(3); ok(s:isStopped())
        s:setLooping(true); ok(s:isLooping()); s:play(); N.audio_advance(3); ok(s:isPlaying())
    end)
    it("volume, pitch and looping read back; pitch scales the position", function()
        local s = fresh()
        s:setVolume(0.5); eq(s:getVolume(), 0.5); s:setPitch(2); eq(s:getPitch(), 2)
        s:play(); N.audio_advance(0.5); eq(s:tell(), 1)
    end)
    it("seek and tell work in seconds and samples; duration too", function()
        local s = fresh()
        s:seek(1.5); eq(s:tell(), 1.5); eq(s:tell("samples"), 1.5 * 44100)
        s:seek(44100, "samples"); eq(s:tell(), 1)
        eq(s:getDuration(), 2); eq(s:getDuration("samples"), 2 * 44100); eq(s:getChannelCount(), 1)
    end)
    it("clone makes an independent voice with the same settings", function()
        local s = fresh(); s:setVolume(0.25); s:setLooping(true)
        local c = s:clone(); eq(c:getVolume(), 0.25); ok(c:isLooping())
        s:play(); ok(not c:isPlaying())
    end)
    it("type, typeOf and getType", function()
        local s = a.newSource("tone.wav", "stream")
        eq(s:type(), "Source"); ok(s:typeOf("Object")); eq(s:getType(), "stream")
    end)
    it("love.audio.play/pause/stop take sources and, without arguments, act on all", function()
        N.audio_reset()
        local s1, s2 = a.newSource("tone.wav"), a.newSource("tone.wav")
        a.play(s1, s2); eq(a.getActiveSourceCount(), 2)
        a.pause(); ok(s1:isPaused() and s2:isPaused())
        a.play({ s1, s2 }); ok(s1:isPlaying())
        a.stop(s1); ok(s1:isStopped() and s2:isPlaying())
        a.stop(); ok(s2:isStopped())
    end)
    it("master volume", function()
        a.setVolume(0.5); eq(a.getVolume(), 0.5); a.setVolume(1)
    end)
    it("an unsupported or missing file gives a silent source, not an error", function()
        local s = a.newSource("pic.png"); ok(s._stub); s:play(); ok(not s:isPlaying())
        local m = a.newSource("nope.ogg"); ok(m._stub)
    end)
    it("the capability table says what the mixer does", function()
        local b = love._backend.audio
        eq(b.seek, true); eq(b.pitch, true); ok(b.voices > 0)
    end)
end)

-- What the engine draws is read from the finished frame: row() lists the colours of a piece of a line, lit() writes one character
-- a pixel, "|" for white. The mock only keeps the calls.
local function row(y, x0, x1)
    local px, out = N.screen_rgba(), {}
    for x = x0, x1 do local i = (y * 480 + x) * 4; out[#out + 1] = px:byte(i + 1) .. "," .. px:byte(i + 2) .. "," .. px:byte(i + 3) end
    return out
end
local function lit(y, x0, x1)
    local out = row(y, x0, x1)
    for i, c in ipairs(out) do out[i] = c == "0,0,0" and "." or c == "255,255,255" and "|" or c == "255,0,0" and "r" or c == "0,255,0" and "g" or "?" end
    return table.concat(out)
end
local function picture(fn)
    love.graphics.present(); love.graphics.clear(0, 0, 0, 1); love.graphics.setColor(1, 1, 1, 1); fn(); love.graphics.setColor(1, 1, 1, 1); love.graphics.present()
end

describe("api added by extras.lua", function()
    local g = love.graphics
    local function near(a, b) ok(math.abs(a - b) < 1e-9, "want " .. b .. ", got " .. a) end
    it("a stencil on the screen cuts what is drawn after it", function()
        if not N.PICTURES then return end
        local function bar(x, w) g.rectangle("fill", x, 0, w, 1) end
        local function masked(first, compare, value, more)
            picture(function()
                first()
                g.setStencilTest(compare, value); bar(0, 10); g.setStencilTest()
                if more then more() end
            end)
            return compare .. " " .. value .. " " .. lit(0, 0, 9)
        end
        local function middle() g.stencil(function() bar(3, 4) end) end
        eq(masked(middle, "greater", 0), "greater 0 ...||||..."); eq(masked(middle, "equal", 0), "equal 0 |||....|||"); eq(masked(middle, "less", 1), "less 1 |||....|||")
        eq(masked(middle, "gequal", 1), "gequal 1 ...||||..."); eq(masked(middle, "lequal", 0), "lequal 0 |||....|||"); eq(masked(middle, "notequal", 1), "notequal 1 |||....|||")
        eq(masked(middle, "never", 0), "never 0 .........."); eq(masked(middle, "always", 0), "always 0 ||||||||||")
        eq(masked(function() middle(); g.stencil(function() bar(5, 4) end, "increment", 1, true) end, "equal", 2), "equal 2 .....||...")
        eq(masked(function() middle(); g.stencil(function() bar(5, 4) end, "decrement", 1, true) end, "equal", 1), "equal 1 ...||.....")
        eq(masked(function() middle(); g.stencil(function() bar(5, 4) end, "replace", 7, true) end, "equal", 7), "equal 7 .....||||.")
        eq(masked(function() middle(); g.stencil(function() bar(5, 4) end, "invert", 1, true) end, "greater", 200), "greater 200 .....||||.")
        eq(masked(function() middle(); g.stencil(function() bar(5, 4) end, "replace", 2) end, "greater", 0), "greater 0 .....||||.")
        eq(masked(function() middle(); g.stencil(function() bar(5, 4) end, "replace", 2, 5) end, "equal", 5), "equal 5 |||||....|")
        eq(masked(middle, "greater", 0, function() g.setColor(1, 0, 0); bar(8, 2) end), "greater 0 ...||||.rr")
        eq(masked(function() middle(); g.clear(0, 0, 0, 1) end, "greater", 0), "greater 0 ..........")
        local canvas = g.newCanvas(10, 1)
        picture(function()
            middle(); g.setStencilTest("greater", 0)
            g.setCanvas(canvas); g.clear(1, 0, 0, 1); g.setCanvas(); g.draw(canvas); g.setStencilTest()
        end)
        eq(lit(0, 0, 9), "...rrrr..."); canvas:release()
    end)
    it("points draws a square per point, from numbers, a flat table or coloured tables", function()
        N.reset(); g.setPointSize(3); eq(g.getPointSize(), 3); eq(N.last("point_size")[2], 3)
        g.points(10, 20, 30, 40); eq(N.last("points")[4], 30)
        g.points({ 1, 2, 3, 4, 5, 6 }); g.points({ { 1, 2, 1, 0, 0, 1 }, { 3, 4 } }); eq(N.count("points"), 3)
        g.points(); g.points({}); g.points(1)
        ok(not pcall(g.points, "x", 1)); ok(not pcall(g.points, { { 1 } })); ok(not pcall(g.points, { { 1, 2 }, 3 }))
        g.setPointSize(1); g.setColor(1, 1, 1, 1)
    end)
    it("points are squares of the point size, in their own colours, under the transform", function()
        if not N.PICTURES then return end
        picture(function()
            g.setPointSize(3); g.points(11.5, 20.5, 21.5, 20.5); g.points({ 31.5, 20.5 })
            g.points({ { 41.5, 20.5, 1, 0, 0 }, { 51.5, 20.5, 0, 1, 0, 1 }, { 61.5, 20.5 } })
            g.setPointSize(1); g.points(71.5, 20.5)
            g.push(); g.translate(80, 20); g.scale(4); g.points(0.5, 0.5); g.pop()
        end)
        eq(lit(20, 9, 13), ".|||."); eq(lit(19, 19, 23), ".|||."); eq(lit(21, 29, 33), ".|||."); eq(lit(18, 9, 33), ("."):rep(25)); eq(lit(22, 9, 33), ("."):rep(25))
        eq(lit(20, 39, 43), ".rrr."); eq(lit(20, 49, 53), ".ggg."); eq(lit(20, 59, 63), ".ggg."); eq(lit(20, 70, 72), ".|."); eq(lit(23, 79, 84), ".||||.")
        local cr, cg, cb = g.getColor(); eq(cr, 1); eq(cg, 1); eq(cb, 1)
    end)
    it("line style, join, point size, wireframe, colour mask and depth mode read back", function()
        eq(g.getLineStyle(), "smooth"); g.setLineStyle("rough"); eq(g.getLineStyle(), "rough")
        eq(g.getLineJoin(), "miter"); g.setLineJoin("bevel"); eq(g.getLineJoin(), "bevel")
        ok(not pcall(g.setLineStyle, "dotted")); ok(not pcall(g.setLineJoin, "round"))
        g.setPointSize(4); eq(g.getPointSize(), 4); g.setPointSize()
        eq(g.getPointSize(), 1)
        g.setWireframe(true); ok(g.isWireframe()); g.setWireframe(false)
        g.setColorMask(true, false, true, false); local r, gr, b, a = g.getColorMask()
        ok(r and not gr and b and not a); g.setColorMask(); ok(g.getColorMask())
        g.setDepthMode("lequal", true); local m, w = g.getDepthMode(); eq(m, "lequal"); ok(w)
        g.setLineStyle("smooth"); g.setLineJoin("miter")
    end)
    if N.PICTURES then
        it("a scissor cuts to the pixel, on the screen and on a canvas, and an empty one lets nothing through", function()
            local canvas = g.newCanvas(32, 16)
            picture(function()
                g.setScissor(30, 20, 4, 2); g.rectangle("fill", 0, 0, 480, 272)
                g.setScissor(-5, 40, 7, 1); g.rectangle("fill", 0, 0, 480, 272); g.setScissor(478, 60, 50, 1); g.rectangle("fill", 0, 0, 480, 272)
                g.setScissor(0, 0, 0, 5); g.rectangle("fill", 0, 0, 480, 272); g.setScissor(600, 5, 5, 5); g.rectangle("fill", 0, 0, 480, 272); g.clear(1, 1, 1)
                g.setScissor(3, 2, 5, 3); g.setCanvas(canvas); g.rectangle("fill", 0, 0, 32, 16); g.setCanvas(); g.setScissor(); g.draw(canvas, 100, 100)
            end)
            eq(lit(19, 28, 35), "........"); eq(lit(20, 28, 35), "..||||.."); eq(lit(21, 28, 35), "..||||.."); eq(lit(22, 28, 35), "........")
            eq(lit(40, 0, 3), "||.."); eq(lit(60, 476, 479), "..||"); eq(lit(0, 0, 9), ".........."); eq(lit(5, 470, 479), "..........")
            eq(lit(101, 102, 109), "........"); eq(lit(102, 102, 109), ".|||||.."); eq(lit(104, 102, 109), ".|||||.."); eq(lit(105, 102, 109), "........")
        end)
        it("a scissor kept over a frame cuts the next one", function()
            g.setScissor(10, 10, 3, 1); picture(function() g.rectangle("fill", 0, 0, 480, 272) end); g.setScissor()
            eq(lit(10, 8, 14), "..|||..")
        end)
        it("every blend mode gives the colours LOVE gives", function()
            local d, s, a = { 0.6, 0.2, 0.8 }, { 0.4, 0.8, 0.5 }, 0.5
            local function each(f) return function(p) local out = {}; for i = 1, 3 do out[i] = math.max(0, math.min(1, f(p and s[i] or s[i] * a, d[i]))) end return out end end
            local want = {
                alpha = each(function(c, b) return c + b * (1 - a) end), add = each(function(c, b) return c + b end), subtract = each(function(c, b) return b - c end),
                multiply = each(function(c, b) return c * b end), lighten = each(math.max), darken = each(math.min), replace = each(function(c) return c end),
            }
            want.screen = function(p) local out = {}; for i = 1, 3 do out[i] = (p and s[i] or s[i] * a) + d[i] * (1 - s[i]) end return out end
            want.none = function() return s end
            local list = {}
            for mode in pairs(want) do
                list[#list + 1] = { mode, "premultiplied" }
                if mode ~= "multiply" and mode ~= "lighten" and mode ~= "darken" then list[#list + 1] = { mode, "alphamultiply" } end
            end
            picture(function()
                g.setColor(d); g.rectangle("fill", 0, 0, 480, 20); g.setColor(s[1], s[2], s[3], a)
                for i, m in ipairs(list) do g.setBlendMode(m[1], m[2]); g.rectangle("fill", i * 10, 0, 10, 10) end
                g.setBlendMode("alpha")
            end)
            for i, m in ipairs(list) do
                local got, w = row(5, i * 10 + 5, i * 10 + 5)[1], want[m[1]](m[2] == "premultiplied")
                local r, gg, b = got:match("(%d+),(%d+),(%d+)")
                for k, v in ipairs({ r, gg, b }) do ok(math.abs(v - w[k] * 255) <= 3, table.concat(m, " ") .. ": " .. got .. " for " .. w[k] * 255 .. " in place " .. k) end
            end
        end)
    end
    it("intersectScissor keeps only the overlap", function()
        g.setScissor(); g.intersectScissor(10, 20, 30, 40)
        local x, y, w, h = g.getScissor(); eq(x, 10); eq(w, 30)
        g.intersectScissor(20, 30, 100, 100)
        x, y, w, h = g.getScissor(); eq(x, 20); eq(y, 30); eq(w, 20); eq(h, 30)
        g.intersectScissor(500, 500, 10, 10); x, y, w, h = g.getScissor(); eq(w, 0); eq(h, 0)
        g.setScissor()
    end)
    it("getStackDepth follows push and pop", function()
        g.origin(); local d = g.getStackDepth(); g.push(); g.push(); eq(g.getStackDepth(), d + 2); g.pop(); g.pop()
        eq(g.getStackDepth(), d)
    end)
    it("arc draws an outline and a fill", function()
        N.reset(); g.arc("line", "open", 100, 100, 20, 0, 3, 8); local c = N.last("arc"); eq(c[2], "line"); eq(c[3], "open"); eq(c[6], 20); eq(c[8], 3); eq(c[9], 8)
        g.arc("line", 100, 90, 20, 0, 3); c = N.last("arc"); eq(c[3], 100); eq(c[4], 90); eq(c[8], nil)
        g.arc("fill", 100, 100, 20, 0, 4, 8); g.arc("fill", 100, 100, 20, 0, 4, 0); g.arc("line", "closed", 100, 100, 20, 1, 1); g.arc("line", 100, 100, 20, 0, 9)
        eq(N.count("arc"), 6); ok(not pcall(g.arc, "line", "round", 100, 100, 20, 0, 3))
    end)
    if N.PICTURES then
        it("outlines join as in LOVE: miter, bevel, none", function()
            local corner = { miter = "||||", bevel = "...|", none = "...." }
            for join, want in pairs(corner) do
                picture(function() g.setLineJoin(join); g.setLineWidth(9); g.rectangle("line", 20, 20, 40, 40); g.line(100, 60, 100, 20, 140, 20) end)
                g.setLineWidth(1); g.setLineJoin("miter")
                eq(lit(16, 16, 19), want, join); eq(lit(17, 96, 97), join == "miter" and "||" or "..", join)
                eq(lit(40, 13, 14) .. lit(40, 16, 23) .. lit(40, 25, 26), "..||||||||..", join)
            end
        end)
        it("a line that ends where it starts is closed", function()
            picture(function() g.setLineWidth(8); g.line(20, 20, 60, 20, 60, 60, 20, 60, 20, 20); g.setLineWidth(1) end)
            eq(lit(17, 14, 21), "..||||||")
        end)
        it("a circle gets more segments the larger it is drawn, an arc its share of them", function()
            picture(function() g.push(); g.scale(20, 20); g.circle("fill", 0, 0, 13); g.pop() end)
            eq(lit(34, 252, 256), "|||||")
            picture(function() g.push(); g.scale(20, 20); g.arc("fill", 0, 0, 13, 0, 1.5707); g.pop() end)
            eq(lit(34, 252, 256), "|||||")
        end)
        it("a filled closed arc has no corner at the centre, a pie has", function()
            picture(function() g.arc("fill", "closed", 50, 50, 20, 0, 1.5707); g.arc("fill", "pie", 150, 50, 20, 0, 1.5707) end)
            eq(lit(53, 52, 55), "...."); eq(lit(53, 152, 155), "||||")
        end)
    end
    it("Font:getWidth takes strings, numbers and coloured text, again and again", function()
        local f, big = g.newFont(12), g.newFont(24)
        for _ = 1, 3 do
            local w = f:getWidth("Score 10"); ok(big:getWidth("Score 10") > w * (N.PICTURES and 1.5 or 0.5)); eq(f:getWidth("Score 10"), w)
            eq(f:getWidth({ { 1, 0, 0 }, "Score ", { 0, 1, 0 }, 10 }), w); eq(f:getWidth(105), f:getWidth("105"))
            eq(f:getWidth(("Score 10"):rep(9) .. "\n1"), f:getWidth(("Score 10"):rep(9))); eq(f:getWidth("a\0b"), f:getWidth("a"))
        end
        ok(not pcall(f.getWidth, {}, "a"))
    end)
    it("a SpriteBatch counts, replays every sprite and clears", function()
        local img = g.newImage("pic.png"); local q = g.newQuad(0, 0, 8, 8, 32, 16)
        local sb = g.newSpriteBatch(img, 10)
        eq(sb:add(q, 1, 2), 1); eq(sb:add(3, 4), 2); eq(sb:getCount(), 2)
        local depth = g.getStackDepth()
        N.reset(); N.draw_calls(); g.draw(sb, 5, 6); eq(N.draw_calls(), 2); eq(g.getStackDepth(), depth)
        local c = N.calls[1]
        if c then eq(c[1], "draw"); eq(c[5], 8); eq(c[7], 1); eq(c[8], 2); eq(N.last("draw")[5], 32); eq(N.last("draw")[7], 3) end
        sb:clear(); eq(sb:getCount(), 0); g.draw(sb); eq(N.draw_calls(), 0)
    end)
    it("a SpriteBatch replaces sprites, keeps the colour each was added with and leaves the current colour alone", function()
        local img, other = g.newImage("pic.png"), g.newImage("pic.png"); local q = g.newQuad(4, 2, 8, 6, 32, 16)
        local sb = g.newSpriteBatch(img, 10)
        eq(sb:getBufferSize(), 10); eq(sb:getTexture(), img); eq(sb:type(), "SpriteBatch"); ok(sb:typeOf("Drawable")); eq(sb:getColor(), nil)
        sb:setColor(1, 0.5, 0.25); local r, gr, b, a = sb:getColor(); eq(r, 1); eq(gr, 0.5); eq(b, 0.25); eq(a, 1)
        sb:add(0, 0); sb:setColor({ 0.5, 0.5, 0.5, 0.5 }); eq(select(4, sb:getColor()), 0.5); sb:setColor(); sb:add(1, 1)
        sb:set(2, q, 7, 8); sb:set(3, q, 0, 0); sb:set(0, q, 0, 0); eq(sb:getCount(), 2)
        g.setColor(0.5, 1, 1, 1); N.reset(); N.draw_calls(); g.draw(sb); eq(N.draw_calls(), 2)
        eq(select(1, g.getColor()), 0.5); g.setColor(1, 1, 1, 1)
        local c = N.last("draw")
        if c then eq(c[3], 4); eq(c[7], 7); eq(c.color[1], 0.5); eq(N.calls[1].color[1], 0.5); eq(N.calls[1].color[2], 0.5) end
        sb:setTexture(other); eq(sb:getImage(), other)
        for i = 1, 200 do sb:add(i, i) end
        eq(sb:getCount(), 202); ok(sb:release()); eq(sb:getCount(), 0)
        ok(not pcall(sb.add, {}, 1, 2)); ok(not pcall(sb.add, sb, {}, 1, 2))
    end)
    it("a ParticleSystem emits and draws one sprite per particle", function()
        local img = g.newImage("pic.png")
        local ps = g.newParticleSystem(img, 20)
        ps:setPosition(10, 10); ps:setSpeed(0, 0); ps:setParticleLifetime(1, 1)
        ps:setSizes(1, 2); ps:emit(3); eq(ps:getCount(), 3)
        N.draw_calls(); g.draw(ps, 0, 0); eq(N.draw_calls(), 3)
        ps:update(2); eq(ps:getCount(), 0)
    end)
    it("a ParticleSystem emits at its rate, stops at its buffer, resets and draws with every curve", function()
        local ps = g.newParticleSystem(g.newImage("pic.png"), 100)
        ps:pause(); ps:setParticleLifetime(1, 2); ps:setEmissionRate(10); ps:update(1); eq(ps:getCount(), 0)
        ps:start(); ps:update(0.25); eq(ps:getCount(), 2); ps:update(0.3); eq(ps:getCount(), 5)
        ps:emit(500); eq(ps:getCount(), 100); ps:stop(); ps:update(0.1); eq(ps:getCount(), 100)
        ps:setSizes(1, 2, 0); ps:setColors(1, 1, 1, 1, 0, 0, 0, 0); ps:setSizeVariation(1); ps:setRotation(1, 2); ps:setSpin(1)
        local d = g.getStackDepth(); g.setColor(0.5, 1, 1, 1); N.draw_calls(); g.draw(ps, 5, 5, 1, 2, 2); eq(N.draw_calls(), 100)
        eq(g.getStackDepth(), d); eq((g.getColor()), 0.5); g.setColor(1, 1, 1, 1)
        ps:reset(); eq(ps:getCount(), 0); g.draw(ps); eq(N.draw_calls(), 0); eq(ps:clone():getCount(), 0)
    end)
    it("newFile reads, writes, appends, seeks and reports its size", function()
        local f = love.filesystem.newFile("note.txt", "w"); ok(f:isOpen()); eq(f:getMode(), "w")
        ok(f:write("hello\nworld")); f:close(); ok(not f:isOpen())
        local r = love.filesystem.newFile("note.txt"); ok(not r:isOpen()); ok(r:open("r"))
        eq(r:getSize(), 11); eq((r:read(5)), "hello"); eq(r:tell(), 5); r:seek(0)
        local n = 0; for _ in r:lines() do n = n + 1 end; eq(n, 2)
        r:seek(0); eq((r:read()), "hello\nworld"); ok(r:isEOF()); r:close()
        local a = love.filesystem.newFile("note.txt", "a"); a:write("!"); a:close()
        eq(love.filesystem.read("note.txt"), "hello\nworld!")
        ok(not love.filesystem.newFile("missing.txt", "r"))
        local x = love.filesystem.newFile("x.txt"); ok(not pcall(x.open, x, "q")); eq(x:type(), "File")
    end)
    it("window, mouse, touch, audio and system probes answer", function()
        eq(select("#", love.window.getPosition()), 3); ok(not love.window.isMaximized()); ok(not love.window.isMinimized())
        love.window.close(); love.mouse.setX(1); ok(love.mouse.getCursor() == nil)
        eq(love.touch.getPressure(1), 0); eq(love.audio.getDopplerScale(), 1); ok(not love.system.hasBackgroundMusic())
        local state, percent, seconds = love.system.getPowerInfo()
        ok(({ battery = true, charging = true, charged = true, nobattery = true })[state], state)
        ok(percent == nil or percent >= 0 and percent <= 100); ok(seconds == nil or seconds > 0)
        love.system.vibrate(0.1); ok(love.keyboard.hasScreenKeyboard())
    end)
    it("getStats and the image/canvas format tables exist", function()
        ok(type(g.getStats().texturememory) == "number"); ok(g.getImageFormats().normal); ok(g.getCanvasFormats().normal)
    end)
end)

describe("physics", function()
    -- Box2D is part of the engine: a host without it has no love.physics, as LÖVE built without the module
    if not N.PICTURES then it("only the engine has it", function() eq(love.physics, nil) end) return end
    physics_cases(it)
    it("require finds the module", function() eq(require("love.physics"), love.physics) end)
end)

describe("files as in LÖVE", function() file_cases(it) end)
describe("archives and data in memory", function() loading_cases(it, true, "default.ttf") end)

-- not on the Lua 5.1 the mock may run in
local probe = coroutine.create(function() return pcall(coroutine.yield) end)
coroutine.resume(probe)
if coroutine.status(probe) == "suspended" then
    describe("coroutines", function() coroutine_cases(it) end)
    describe("the language of LuaJIT", function() language_cases(it) end)
end

describe("kept settings", function() kept_cases(it) end)
describe("love.sound and its Sources", function()
    -- the engine's mixer runs on its own clock: wait for the frames it plays from now on
    local function tap(frames)
        love.audio.setDopplerScale(1)
        N.audio_tap(frames)
        local bytes
        repeat love.timer.sleep(0.01); bytes = N.audio_tap() until bytes
        return function(frame, ear)
            local at = frame * 4 + ear * 2 - 1
            local v = bytes:byte(at) + bytes:byte(at + 1) * 256
            return (v < 32768 and v or v - 65536) / 32768
        end
    end
    sound_cases(it, { tap = N.PICTURES and tap })
end)

describe("love.math as in LÖVE", function() math_cases(it, N.PICTURES) end)

describe("state", function() state_cases(it) end)

describe("pictures", function()
    if N.PICTURES then picture_cases(it); canvas_cases(it) end   -- the mock draws nothing
end)

describe("shaders", function()
    local g = love.graphics
    shader_cases(it, not N.PICTURES and function(shader, t, c) return N.shader_run(shader._program, t[1], t[2], t[3], t[4], c[1], c[2], c[3], c[4]) end or nil)
    it("a shader that cannot be drawn says why and changes nothing", function()
        for code, why in pairs({
            ["garbage"] = "'garbage' is no type",
            ["vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { return vec4(uv, 0.0, 1.0); }"] = "depends on the position",
            ["vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { return Texel(t, s / 100.0); }"] = "read from a computed place",
            ["uniform float n; vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { for (float i = 0.0; i < n; i++) c.r += 0.1; return c; }"] = "a loop whose length is not known",
            ["vec4 position(mat4 m, vec4 p) { return m * p; }"] = "there is no effect()",
        }) do
            local shader = g.newShader(code)
            ok(shader:getWarnings():find(why, 1, true), shader:getWarnings())
            g.setShader(shader); eq(g.getShader(), shader); g.setShader()
        end
        local shader = g.newShader("uniform float time; vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { return c * sin(time + uv.x); }")
        ok(shader:hasUniform("time")); shader:send("time", 1); ok(not pcall(shader.send, shader, "tim", 1))
    end)
    it("a displaced picture is drawn in place", function()
        local shader = g.newShader("uniform float time;\nvec4 effect(vec4 c, Image t, vec2 uv, vec2 s) {\nuv.x += sin(s.y + time) * 0.1; return Texel(t, uv) * c; }")
        eq(shader:getWarnings(), "")
    end)
    it("the code can be a file, and come with a vertex shader", function()
        love.filesystem.write("tint.glsl", "uniform float v; vec4 effect(vec4 c, Image t, vec2 uv, vec2 s) { return c * v; }")
        local vertex = "uniform mat4 view; vec4 position(mat4 m, vec4 p) { return view * m * p; }"
        for _, shader in ipairs({ g.newShader("tint.glsl"), g.newShader(vertex, "tint.glsl"), g.newShader("tint.glsl", vertex) }) do
            eq(shader:getWarnings(), ""); shader:send("v", 0.5)
        end
        g.newShader(vertex, "tint.glsl"):send("view", { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 })
        love.filesystem.write("tint.glsl", "")
        local empty = g.newShader("tint.glsl")
        empty:send("time", 1); eq(empty:hasUniform("time"), false); g.setShader(empty); g.setShader()
        love.filesystem.remove("tint.glsl")
    end)
end)

describe("objects", function()
    local g = love.graphics
    object_cases({
        it = it, source = love.audio.newSource("tone.mp3"), zip = N.PICTURES and { "zlib", "gzip", "deflate", "lz4" },
        image = function(w, h) return g.newImage(love.image.newImageData(w, h)) end,
        drawn = function(fn) N.draw_calls(); fn(); return N.draw_calls() end,
    })
    it("the space between two characters", function()
        local f = g.newFont(12)
        eq(f:getKerning("a", "b"), f:getWidth("ab") - f:getWidth("a") - f:getWidth("b")); eq(f:getKerning(97, 98), f:getKerning("a", "b"))
    end)
    it("functions with one answer here", function()
        eq(g.getDefaultMipmapFilter(), "linear"); g.setDefaultMipmapFilter("nearest", 1); eq(select(2, g.getDefaultMipmapFilter()), 1); g.setDefaultMipmapFilter("linear")
        eq(love.image.isCompressed("pic.png"), false); eq(love.window.getNativeDPIScale(), 1); eq(love.audio.getSourceCount(), love.audio.getActiveSourceCount())
        eq(love.image.newImageData(4, 2):getSize(), 32)
    end)
end)

describe("BMFont files, fallbacks and love.font", function() font_cases(it, N.PICTURES, "default.ttf") end)

describe("image layers and pixels", function()
    image_cases(it, function(w, h, r, gg, b, source)
        local d = love.image.newImageData(w, h)
        d:mapPixel(function() return r, gg, b, 1 end)
        return source and d or love.graphics.newImage(d)
    end, N.PICTURES, function(fn) N.draw_calls(); fn(); return N.draw_calls() end)
    it("volume and cube images are refused", function()
        ok(not pcall(love.graphics.newVolumeImage, {})); ok(not pcall(love.graphics.newCubeImage, {})); eq(love.graphics.getTextureTypes().array, true)
    end)
end)

describe("compressed images and mipmaps", function()
    local g = love.graphics
    texture_cases(it, N.PICTURES)
    if not N.PICTURES then return end
    local function blocks(color) return ("\255"):rep(8) .. string.char(color % 256, math.floor(color / 256)) .. ("\0"):rep(6) end
    it("images nobody holds are collected before memory runs out, by a stopped collector too", function()
        local bytes, wide = blocks(0xF800):rep(128 * 128), nil
        collectgarbage(); collectgarbage("stop")
        local before = g.getStats().texturememory
        for i = 1, 200 do   -- 50 MB
            wide = N.tex_blocks(5, 512, 512, bytes, 0) or error("no memory for image " .. i)
        end
        local left = g.getStats().texturememory - before
        ok(left < 8 * 1024 * 1024, "still held: " .. left)
        local count = collectgarbage("count")
        for _ = 1, 2000 do local _ = { 1, 2, 3, 4 } end
        ok(collectgarbage("count") > count + 50, "the collector is still stopped")
        collectgarbage("restart"); wide = nil; collectgarbage()
        eq(g.getStats().texturememory <= before, true)
    end)
    it("mipmaps take less than the image, a palette and all", function()
        local d, seed = love.image.newImageData(256, 256), 1
        d:mapPixel(function() seed = seed * 75 % 65537; local v = seed % 16; return v / 15, v % 4 / 3, v % 3 / 2, v == 0 and 0 or 1 end)
        local function memory(settings)
            collectgarbage(); collectgarbage()
            local before = g.getStats().texturememory
            local image = g.newImage(d, settings)
            return g.getStats().texturememory - before, image
        end
        local plain, mips = memory(), memory({ mipmaps = true })
        ok(mips <= plain * 2, plain .. " bytes, with mipmaps " .. mips)
        d:release()
    end)
    it("an image that was drawn and dropped in the same frame was still drawn", function()
        local canvas = g.newCanvas(8, 4)
        g.setCanvas(canvas); g.clear(0, 0, 0, 1)
        g.draw(setmetatable({ _tex = N.tex_blocks(5, 512, 512, blocks(0xF800):rep(128 * 128), 0), w = 512, h = 512 }, g._Image))
        collectgarbage()
        local other = N.tex_blocks(5, 512, 512, blocks(0x07E0):rep(128 * 128), 0)
        g.setCanvas()
        local r, gg = canvas:newImageData():getPixel(3, 3)
        ok(other and r > 0.9 and gg < 0.1, "the first image")
    end)
end)

describe("ParticleSystem", function()
    local g = love.graphics
    local env = { it = it, pixels = N.PICTURES }
    function env.image(w, h)
        local d = love.image.newImageData(w, h)
        d:mapPixel(function(x) if w > 8 and w < 40 and x >= w / 2 then return 0, 1, 0, 1 end return 1, 1, 1, 1 end)
        local img = g.newImage(d); img:setFilter("nearest", "nearest")
        return img
    end
    if N.PICTURES then
        local dark = ("\0\0\0\255"):rep(128)
        function env.see(ps, ...)
            local args, n, color = { ... }, select("#", ...), { g.getColor() }
            picture(function() g.setColor(color); g.draw(ps, unpack(args, 1, n)) end)
            g.setColor(color)
            local px, b = N.screen_rgba(), nil
            for y = 0, 127 do
                local line = px:sub(y * 1920 + 1, y * 1920 + 512)
                if line ~= dark then
                    for x = 0, 127 do
                        local r, gg, bb = line:byte(x * 4 + 1, x * 4 + 3)
                        if r + gg + bb > 0 then
                            b = b or { x, y, x + 1, y + 1 }
                            b[1], b[3], b[4] = math.min(b[1], x), math.max(b[3], x + 1), y + 1
                        end
                    end
                end
            end
            if b then
                local at = math.floor((b[2] + b[4]) / 2) * 1920 + math.floor((b[1] + b[3]) / 2) * 4
                for k = 1, 3 do b[4 + k] = px:byte(at + k) / 255 end
            end
            return b
        end
    else
        env.see = particle_draws
    end
    particle_cases(env)
end)

describe("Mesh", function()
    local g = love.graphics
    local function tri() return g.newMesh({ { 0, 0, 0, 0, 1, 0, 0, 1 }, { 10, 0, 1, 0, 0, 1, 0, 1 }, { 0, 10, 0, 1 } }, "triangles") end
    it("newMesh from a vertex list fills the defaults and reports its size and mode", function()
        local m = tri()
        eq(m:getVertexCount(), 3); eq(m:getDrawMode(), "triangles")
        local x, y, u, v, r, gg, b, a = m:getVertex(3)
        eq(x, 0); eq(y, 10); eq(u, 0); eq(v, 1); eq(r, 1); eq(gg, 1); eq(b, 1); eq(a, 1)
        eq(m:type(), "Mesh"); ok(m:typeOf("Mesh")); ok(m:typeOf("Drawable"))
    end)
    it("newMesh(count) makes empty vertices at the origin and the default mode is fan", function()
        local m = g.newMesh(4)
        eq(m:getVertexCount(), 4); eq(m:getDrawMode(), "fan")
        local x, y, u, v, r, gg, b, a = m:getVertex(2)
        eq(x, 0); eq(y, 0); eq(r, 0); eq(a, 0)
    end)
    it("an unknown draw mode raises", function()
        ok(not pcall(g.newMesh, 3, "quads"))
        local m = tri(); ok(not pcall(m.setDrawMode, m, "quads"))
    end)
    it("setVertex and setVertices replace vertices", function()
        local m = tri()
        m:setVertex(2, 5, 6, 0.5, 0.25, 0, 0, 1, 0.5)
        local x, y, u, v, r, gg, b, a = m:getVertex(2)
        eq(x, 5); eq(y, 6); eq(u, 0.5); eq(v, 0.25); eq(b, 1); eq(a, 0.5)
        m:setVertex(1, { 7, 8 }); eq((m:getVertex(1)), 7)
        m:setVertices({ { 1, 1 }, { 2, 2 }, { 3, 3 } }); eq((m:getVertex(3)), 3); eq(m:getVertexCount(), 3)
        ok(not pcall(m.setVertices, m, { { 1, 1 }, { 2, 2 }, { 3, 3 }, { 4, 4 } }))
        eq(#m:getVertices(), 3); eq(m:getVertices()[2][1], 2)
        ok(not pcall(m.getVertex, m, 9))
    end)
    it("draw sends the flat vertices, the mode and no texture to native.draw_mesh", function()
        local m = tri()
        N.reset(); g.draw(m)
        local c = N.last("draw_mesh")
        ok(c, "no draw_mesh call"); eq(c[2], nil); eq(#c[3], 24); eq(c[3][1], 0); eq(c[3][2], 0); eq(c[3][5], 1); eq(c[3][9], 10)
        eq(c[4], 3)
        local fan = g.newMesh(4); N.reset(); g.draw(fan); eq(N.last("draw_mesh")[4], 1)
        local strip = g.newMesh(4, "strip"); N.reset(); g.draw(strip); eq(N.last("draw_mesh")[4], 2)
    end)
    it("a texture is passed through", function()
        local img = g.newImage("pic.png"); local m = tri()
        m:setTexture(img); eq(m:getTexture(), img)
        N.reset(); g.draw(m); eq(N.last("draw_mesh")[2], img._tex)
        m:setTexture(); eq(m:getTexture(), nil)
    end)
    it("a vertex map and a draw range are passed through", function()
        local m = g.newMesh(4, "triangles")
        eq(m:getVertexMap(), nil)
        m:setVertexMap({ 1, 2, 3, 3, 2, 4 })
        local map = m:getVertexMap(); eq(#map, 6); eq(map[6], 4)
        N.reset(); g.draw(m); local c = N.last("draw_mesh")
        eq(c[5][5], 2); eq(c[6], 1); eq(c[7], 6)
        m:setDrawRange(2, 3); local mn, cnt = m:getDrawRange(); eq(mn, 2); eq(cnt, 3)
        N.reset(); g.draw(m); c = N.last("draw_mesh"); eq(c[6], 2); eq(c[7], 4)
        m:setDrawRange(); mn, cnt = m:getDrawRange(); eq(mn, nil); eq(cnt, nil)
        m:setVertexMap(); eq(m:getVertexMap(), nil)
    end)
    it("draw places the mesh like any drawable", function()
        local m = tri()
        local depth = g.getStackDepth(); g.push(); g.translate(3, 4)
        N.reset(); g.draw(m, 10, 20, 0, 2, 2); eq(N.count("draw_mesh"), 1)
        local x, y = g.transformPoint(0, 0); eq(x, 3); eq(y, 4); eq(g.getStackDepth(), depth + 1); g.pop()
    end)
    it("points, one for each vertex of the range", function()
        local m = g.newMesh({ { 1, 2, 0, 0, 1, 0, 0 }, { 3, 4 }, { 5, 6 } }, "points"); m:setDrawRange(2, 9)
        N.reset(); g.draw(m); eq(N.count("draw_mesh"), 0); eq(N.count("points"), 1)
    end)
end)

describe("ImageFont", function()
    local g = love.graphics
    local SPACER, GLYPH, CLEAR = { 255, 0, 255, 255 }, { 255, 255, 255, 255 }, { 0, 0, 0, 0 }
    -- 8x4 image: top row marks the glyphs, spacer columns at 0, 4 and 7: "a" is columns 1-3, "b" columns 5-6
    N.pixels["imgfont.png"] = { 8, 4, function(x, y)
        local c
        if y > 0 then c = CLEAR elseif x == 0 or x == 4 or x == 7 then c = SPACER else c = GLYPH end
        return c[1], c[2], c[3], c[4]
    end }

    it("ImageData:getPixel reads the texture in 0-1 floats", function()
        local d = love.image.newImageData("imgfont.png")
        local r, gg, b, a = d:getPixel(0, 0); eq(r, 1); eq(gg, 0); eq(b, 1); eq(a, 1)
        r, gg, b, a = d:getPixel(1, 3); eq(r, 0); eq(a, 0)
        ok(not pcall(d.getPixel, d, 8, 0))
    end)
    it("newImageFont reports the image height and the glyph widths", function()
        local f = g.newImageFont("imgfont.png", "ab")
        eq(f:type(), "Font"); ok(f:typeOf("Font"))
        eq(f:getHeight(), 4); eq(f:getAscent(), 4); eq(f:getDescent(), 0); eq(f:getBaseline(), 4)
        eq(f:getWidth("a"), 3); eq(f:getWidth("b"), 2); eq(f:getWidth("ab"), 5); eq(f:getWidth(""), 0)
        ok(f:hasGlyphs("ab")); ok(not f:hasGlyphs("abc"))
    end)
    it("extra spacing widens every glyph advance", function()
        local f = g.newImageFont("imgfont.png", "ab", 1)
        eq(f:getWidth("ab"), 7)
    end)
    it("getWidth of a multi-line string is the widest line", function()
        local f = g.newImageFont("imgfont.png", "ab")
        eq(f:getWidth("ab\nb"), 5)
    end)
    it("a glyph count that does not match the string is taken as it is", function()
        eq(g.newImageFont("imgfont.png", "abc"):getWidth("abc"), 5); eq(g.newImageFont("imgfont.png", "a"):getWidth("ab"), 3)
        ok(not pcall(g.newImageFont, "nope.png", "ab"))
    end)
    it("an Image and an ImageData are accepted", function()
        eq(g.newImageFont(g.newImage("imgfont.png"), "ab"):getWidth("ab"), 5)
        eq(g.newImageFont(love.image.newImageData("imgfont.png"), "ab"):getWidth("ab"), 5)
    end)
    it("print, printf and Text go through the engine's font calls", function()
        local f = g.newImageFont("imgfont.png", "ab"); g.setFont(f)
        N.reset(); g.print("ab", 10, 20); eq(N.count("draw"), 0)
        if not N.PICTURES then eq(N.last("font_draw")[2], f._f); eq(N.last("font_draw")[4], 10) end   -- the engine's print makes no Lua call
        g.printf("ab", 0, 0, 25, "center"); eq(N.count("font_printf"), 1)
        g.setFont(g.newFont(12))
    end)
    it("glyphs stand side by side, a new line below, a gap for the extra spacing", function()
        if not N.PICTURES then return end
        local f, wide = g.newImageFont("imgfont.png", "ab"), g.newImageFont("imgfont.png", "ab", 2)
        f:setFilter("nearest")
        picture(function()
            g.setFont(f); g.print("ab\nb", 10, 20); g.print("zaz", 40, 20); g.printf("ab", 60, 20, 25, "right")
            g.print("ab", 100, 20, 0, 2, 2); g.print("a", 130, 20, 0, 1, 1, 3, 0); g.print("ab", 200.5, 40.25)
            g.setFont(wide); g.print("ab", 150, 20)
        end)
        eq(lit(20, 9, 15), ".|||||."); eq(lit(21, 9, 15), "......."); eq(lit(24, 9, 12), ".||."); eq(lit(20, 39, 43), ".|||.")
        eq(lit(20, 79, 85), ".|||||."); eq(lit(20, 99, 110), ".||||||||||."); eq(lit(21, 99, 110), ".||||||||||."); eq(lit(22, 99, 110), "............")
        eq(lit(20, 126, 130), ".|||."); eq(lit(20, 149, 157), ".|||..||.")
        g.setFont(g.newFont(12))
    end)
    it("coloured texts, a Text and a wider line height", function()
        if not N.PICTURES then return end
        local f = g.newImageFont("imgfont.png", "ab")
        local parts = { { 1, 0, 0 }, "a", { 0, 1, 0 }, "b a" }
        local t = g.newText(f, { { 1, 0, 0, 1 }, "a", { 0, 1, 0, 1 }, "b" })
        eq(t:add("a", 10, 1), 2)
        picture(function()
            g.setFont(f); g.printf(parts, 10, 20, 5); g.draw(t, 40, 20)
            f:setLineHeight(2); g.print("a\na", 70, 20); f:setLineHeight(1)
        end)
        eq(lit(20, 9, 15), ".rrrgg."); eq(lit(24, 9, 13), ".ggg."); eq(lit(20, 39, 45), ".rrrgg."); eq(lit(21, 49, 53), ".|||.")
        eq(lit(24, 69, 73), "....."); eq(lit(28, 69, 73), ".|||.")
        local r, gg = g.getColor(); eq(r, 1); eq(gg, 1)
        g.setFont(g.newFont(12))
    end)
    it("aligned lines start on whole pixels and stretched blanks end on them, as in LOVE", function()
        if not N.PICTURES then return end
        local d = love.image.newImageData(17, 5)
        d:mapPixel(function(x) if x == 0 or x == 6 or x == 12 or x == 16 then return 1, 0, 1, 1 end return 1, 1, 1, 1 end)
        local f = g.newImageFont(d, "ab ")
        for _ = 1, 3 do   -- drawn, then kept
            picture(function()
                g.setFont(f); g.printf("a", 0, 0, 20, "center"); g.printf("a", 0, 10, 20.5, "right"); g.printf("a a a b b", 0, 20, 34, "justify")
                local t = g.newText(f); t:setf("a", 20, "center"); g.draw(t, 0, 40)
            end)
            eq(lit(2, 0, 14), ".......|||||..."); eq(lit(12, 13, 21), "..|||||.."); eq(lit(22, 0, 32), "||||||||.||||||||.||||||||.||||||"); eq(lit(42, 0, 14), ".......|||||...")
        end
        g.setFont(g.newFont(12))
    end)
    it("a glyph for the blank is drawn, and measured", function()
        local d = love.image.newImageData(6, 2)
        d:setPixel(0, 0, 1, 0, 1, 1); d:setPixel(3, 0, 1, 0, 1, 1)
        for _, x in ipairs({ 1, 2, 4, 5 }) do d:setPixel(x, 0, 1, 1, 1, 1) end
        local f = g.newImageFont(d, "a "); eq(f:getWidth("a a"), 6)
        local _, lines = f:getWrap("a a a", 6); eq(#lines, 2); eq(lines[1], "a a "); eq(lines[2], "a")
        if not N.PICTURES then return end
        picture(function() g.setFont(f); g.print("a a", 10, 20); g.printf({ { 1, 0, 0 }, "a a" }, 30, 20, 50) end)
        eq(lit(20, 9, 16), ".||||||."); eq(lit(20, 29, 36), ".rrrrrr.")
        g.setFont(g.newFont(12))
    end)
    it("a Text holds several texts and follows setFont", function()
        local f = g.newImageFont("imgfont.png", "ab")
        local t = g.newText(f, "ab"); eq(t:add("b\na", 10, 1), 2); eq(t:addf("a b a", 4, "right", 0, 20), 3)
        eq(t:getWidth(1), 5); eq(t:getHeight(1), 4); eq(t:getHeight(2), 8); eq(t:getHeight(3), 12)
        t:setFont(g.newFont(12)); ok(t:getWidth(1) > 5); t:setFont(f); eq(t:getWidth(1), 5); eq(t:getHeight(3), 12)
    end)
    it("an unknown character advances by nothing", function()
        local f = g.newImageFont("imgfont.png", "ab"); eq(f:getWidth("zaz"), 3)
    end)
end)

describe("blank ImageData", function()
    local g = love.graphics
    local function b255(v) return math.floor(v * 255 + 0.5) end
    it("starts transparent black and reports its size", function()
        local d = love.image.newImageData(3, 2)
        eq(d:getWidth(), 3); eq(d:getHeight(), 2)
        local r, gg, b, a = d:getPixel(2, 1); eq(r, 0); eq(gg, 0); eq(b, 0); eq(a, 0)
    end)
    it("setPixel then getPixel round-trips in 0-1 floats", function()
        local d = love.image.newImageData(3, 2)
        d:setPixel(1, 0, 1, 0.2, 0, 0.6)
        local r, gg, b, a = d:getPixel(1, 0)
        eq(b255(r), 255); eq(b255(gg), 51); eq(b255(b), 0); eq(b255(a), 153)
        r, gg, b, a = d:getPixel(0, 0); eq(a, 0)
    end)
    it("setPixel and getPixel reject coordinates outside the image", function()
        local d = love.image.newImageData(2, 2)
        ok(not pcall(d.setPixel, d, 2, 0, 1, 1, 1, 1))
        ok(not pcall(d.getPixel, d, 0, -1))
    end)
    it("newImage builds a texture from the pixels, bytes in RGBA order", function()
        local d = love.image.newImageData(2, 1)
        d:setPixel(0, 0, 1, 0, 0, 1); d:setPixel(1, 0, 0, 0, 1, 0.5)
        local img = g.newImage(d)
        eq(img:getWidth(), 2); eq(img:getHeight(), 1)
        eq(table.concat({ N.tex_pixel(img._tex, 0, 0) }, ","), "255,0,0,255"); eq(table.concat({ N.tex_pixel(img._tex, 1, 0) }, ","), "0,0,255,128")
    end)
    it("a large ImageData uploads", function()
        local d = love.image.newImageData(600, 20)
        d:setPixel(599, 19, 1, 1, 1, 1)
        local img = g.newImage(d)
        eq((N.tex_pixel(img._tex, 599, 19)), 255); eq((N.tex_pixel(img._tex, 598, 19)), 0)
    end)
    it("setPixel takes a table, clamps, and takes a missing alpha as 1", function()
        local d = love.image.newImageData(2, 1)
        d:setPixel(0, 0, { 2, -1, 0.2 }); local r, gg, b, a = d:getPixel(0, 0)
        eq(b255(r), 255); eq(b255(gg), 0); eq(b255(b), 51); eq(a, 1)
        d:setPixel(1, 0, 0 / 0, 1, 1); eq((d:getPixel(1, 0)), 0)
        ok(not pcall(d.getPixel, d, "x", 0)); ok(not pcall(d.setPixel, d, 0, 0 / 0, 1, 1, 1))
    end)
    it("an Image does not follow later setPixel calls", function()
        local d = love.image.newImageData(1, 1)
        d:setPixel(0, 0, 1, 1, 1, 1)
        local img = g.newImage(d)
        d:setPixel(0, 0, 0, 0, 0, 0)
        local second = g.newImage(d)
        ok(img._tex ~= second._tex)
        eq((N.tex_pixel(img._tex, 0, 0)), 255); eq((N.tex_pixel(second._tex, 0, 0)), 0)
    end)
    it("setPixel on a file image copies its pixels first", function()
        N.pixels["two.png"] = { 2, 1, function(x) if x == 0 then return 10, 20, 30, 255 end return 0, 0, 0, 0 end }
        local d = love.image.newImageData("two.png")
        d:setPixel(1, 0, 1, 1, 1, 1)
        local r, gg, b, a = d:getPixel(0, 0); eq(b255(r), 10); eq(b255(gg), 20); eq(b255(b), 30); eq(a, 1)
        r = d:getPixel(1, 0); eq(r, 1)
        local img = g.newImage(d)
        eq(table.concat({ N.tex_pixel(img._tex, 0, 0) }, ",") .. "," .. table.concat({ N.tex_pixel(img._tex, 1, 0) }, ","), "10,20,30,255,255,255,255,255")
    end)
    it("an unmodified file ImageData still shares its texture", function()
        local d = love.image.newImageData("two.png")
        local img = g.newImage(d)
        ok(img._tex == d._tex); d:getPixel(0, 0); ok(img._tex == d._tex)
    end)
    it("mapPixel rewrites every pixel", function()
        local d = love.image.newImageData(2, 2)
        d:mapPixel(function(x, y) return x, y, 0, 1 end)
        local r, gg = d:getPixel(1, 0); eq(r, 1); eq(gg, 0)
        r, gg = d:getPixel(1, 1); eq(r, 1); eq(gg, 1)
    end)
    it("mapPixel gives the old colour, keeps to its rectangle and passes an error on", function()
        local d = love.image.newImageData(3, 3)
        d:mapPixel(function() return 1, 0, 0, 1 end, 1, 1, 2, 1)
        local n = 0
        d:mapPixel(function(x, y, r, gg, b, a) if r == 1 and a == 1 then n = n + 1; ok(y == 1 and x >= 1) end return r, 1, b, a end)
        eq(n, 2); eq(select(2, d:getPixel(0, 0)), 1); eq((d:getPixel(2, 1)), 1)
        ok(not pcall(d.mapPixel, d, function() return 1, 1, 1, 1 end, 2, 0, 2, 1))
        ok(not pcall(d.mapPixel, d, function() error("stop") end)); ok(not pcall(d.mapPixel, d))
    end)
end)

describe("ImageData paste and clone", function()
    local function b255(v) return math.floor(v * 255 + 0.5) end
    it("clone copies the pixels and stays independent", function()
        local d = love.image.newImageData(2, 2)
        d:setPixel(1, 1, 1, 0, 0, 1)
        local c = d:clone()
        eq(c:getWidth(), 2); eq(c:getHeight(), 2); eq(c:type(), "ImageData")
        eq(c:getPixel(1, 1), 1)
        c:setPixel(1, 1, 0, 0, 0, 0); eq(d:getPixel(1, 1), 1)
        d:setPixel(0, 0, 1, 1, 1, 1); eq(c:getPixel(0, 0), 0)
    end)
    it("clone of a file ImageData reads the same pixels", function()
        N.pixels["two.png"] = { 2, 1, function(x) if x == 0 then return 10, 20, 30, 255 end return 0, 0, 0, 0 end }
        local r, gg, b, a = love.image.newImageData("two.png"):clone():getPixel(0, 0)
        eq(b255(r), 10); eq(b255(gg), 20); eq(b255(b), 30); eq(a, 1)
    end)
    it("paste copies a source rectangle to a destination", function()
        local src = love.image.newImageData(3, 3)
        for y = 0, 2 do for x = 0, 2 do src:setPixel(x, y, x / 2, y / 2, 0, 1) end end
        local dst = love.image.newImageData(4, 4)
        dst:paste(src, 1, 1, 1, 1, 2, 2)
        local r, gg = dst:getPixel(1, 1); eq(b255(r), 128); eq(b255(gg), 128)
        r, gg = dst:getPixel(2, 2); eq(r, 1); eq(gg, 1)
        eq(select(4, dst:getPixel(0, 0)), 0); eq(select(4, dst:getPixel(3, 3)), 0)
    end)
    it("paste defaults to the whole source and clips at the destination edge", function()
        local src = love.image.newImageData(2, 2)
        src:mapPixel(function() return 1, 1, 1, 1 end)
        local dst = love.image.newImageData(3, 3)
        dst:paste(src, 2, 2)
        eq(dst:getPixel(2, 2), 1); eq(select(4, dst:getPixel(1, 1)), 0)
    end)
    it("paste takes a file image, negative positions and itself", function()
        N.pixels["two.png"] = { 2, 1, function(x) if x == 0 then return 10, 20, 30, 255 end return 0, 0, 0, 0 end }
        local d = love.image.newImageData(4, 1)
        d:paste(love.image.newImageData("two.png"), 1, 0); eq(b255((d:getPixel(1, 0))), 10); eq(select(4, d:getPixel(2, 0)), 0)
        d:paste(d, 2, 0, 1, 0, 1, 1); eq(b255((d:getPixel(2, 0))), 10)
        d:paste(d, -1, 0); eq(b255((d:getPixel(0, 0))), 10); eq(b255((d:getPixel(1, 0))), 10); eq(select(4, d:getPixel(2, 0)), 0)
    end)
    it("getFormat is rgba8", function() eq(love.image.newImageData(1, 1):getFormat(), "rgba8") end)
end)

describe("ImageData getString and encode", function()
    local function hex(str) return (str:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
    local function sample()
        local d = love.image.newImageData(2, 1)
        d:setPixel(0, 0, 1, 0, 0, 1); d:setPixel(1, 0, 0, 0, 1, 0.5)
        return d
    end
    it("getString returns the RGBA bytes", function()
        eq(hex(sample():getString()), "ff0000ff" .. "0000ff80")
        eq(#love.image.newImageData(3, 2):getString(), 24)
    end)
    it("encode png returns a FileData holding the native PNG bytes", function()
        local fd = sample():encode("png")
        eq(fd:type(), "FileData")
        eq(fd:getString():sub(1, 4), "\137PNG")
        eq(fd:getFilename(), "Image.png")
    end)
    it("encode with a filename writes it to the save directory", function()
        local fd = sample():encode("png", "shot.png")
        eq(love.filesystem.read("shot.png"), fd:getString())
        eq(fd:getFilename(), "shot.png")
        love.filesystem.remove("shot.png")
    end)
    it("an unsupported format raises", function()
        ok(not pcall(sample().encode, sample(), "tga"))
    end)
    it("encode of a file ImageData reads the texture pixels", function()
        N.pixels["two.png"] = { 2, 1, function(x) if x == 0 then return 10, 20, 30, 255 end return 0, 0, 0, 0 end }
        eq(hex(love.image.newImageData("two.png"):getString()), "0a141eff" .. "00000000")
    end)
end)

-- the engine's interpreter does the common cases of these itself (third_party/lua-5.1.5-psp.patch)
describe("interpreter", function()
    it("a field is looked up through tables and functions in __index", function()
        local A = { a = 1, no = false }; A.__index = A
        local B = setmetatable({ b = 2 }, A); B.__index = B
        local o = setmetatable({}, B)
        eq(o.a, 1); eq(o.b, 2); eq(o.no, false); eq(o.c, nil); A.c = 3; eq(o.c, 3)
        setmetatable(A, { __index = function(t, k) ok(t == A); return k .. "!" end }); eq(o.zz, "zz!"); eq(o[7], "7!")
        function A:get() return self end; ok(o:get() == o); eq(("abc"):upper(), "ABC")
        ok(not pcall(function() return (nil).x end)); ok(not pcall(function() return o:none() end))
        eq(setmetatable({}, { __index = "abc" }).len, string.len)
    end)
    it("__index of a class changes after it was used", function()
        local C = {}; C.__index = C; C.a = 1; local o = setmetatable({}, C); eq(o.a, 1); eq(o.a, 1); C.__index = { a = 2 }; eq(o.a, 2); C.__index = C; eq(o.a, 1)
        C.__index = function() return 3 end; eq(o.a, 3); C.__index = nil; eq(o.a, nil); rawset(C, "__index", { a = 9 }); eq(o.a, 9)
    end)
    it("loops over pairs that remove keys, yield and run under a hook", function()
        local t, n, sum = { 1, 2, 3, x = 4, y = 5, [true] = 6, [100] = 7 }, 0, 0
        for k, v in pairs(t) do n = n + 1; sum = sum + v; t[k] = nil; collectgarbage("step") end; eq(n, 7); eq(sum, 28); eq(next(t), nil)
        for i = 1, 100 do t["k" .. i] = i; t[i] = i end
        local co = coroutine.wrap(function() for k in pairs(t) do coroutine.yield(k) end end); local k = next(t); while k do eq(co(), k); k = next(t, k) end
        sum = 0; debug.sethook(function() end, "", 7); for _, v in pairs(t) do for i, w in ipairs({ 1, 2 }) do sum = sum + v * w end end; debug.sethook(); eq(sum, 2 * 5050 * 3)
        n = 0; for k2, v in next, { 1, 2, 3 }, 1 do n = n + k2 * v end; eq(n, 13)
    end)
    it("a write to a missing field goes to __newindex, one to a present field does not", function()
        local log = {}
        local o = setmetatable({ x = 1, 10 }, { __newindex = function(t, k, v) log[#log + 1] = k; rawset(t, k, v) end })
        o.x = 2; o[1] = 11; eq(#log, 0); o.y = 3; o[2] = 12; eq(#log, 2); o.y = 4; eq(#log, 2); o.y = nil; o.y = 5; eq(#log, 3); eq(o[2], 12)
        local mt = {}; local p = setmetatable({}, mt); eq(p.q, nil); mt.__index = { q = 1 }; eq(p.q, 1); mt.__index = nil; eq(p.q, nil)
    end)
    it("array places, fractions and odd keys", function()
        local t = { 1, 2, 3 }
        eq(t[0], nil); eq(t[4], nil); eq(t[1.5], nil); eq(t[-1], nil); eq(t[2 ^ 40], nil); eq(t[3], 3)
        t[1.5] = "f"; t[-1] = "n"; t[2 ^ 40] = "b"; t[true] = "t"; eq(t[1.5] .. t[-1] .. t[2 ^ 40] .. t[true], "fnbt"); eq(#t, 3)
        ok(not pcall(function() t[nil] = 1 end)); ok(not pcall(function() t[0 / 0] = 1 end)); eq(t[0 / 0], nil)
    end)
    it("comparisons", function()
        local nan = 0 / 0
        ok(nan ~= nan and not (nan < 1) and not (nan >= 1)); ok("a" < "b" and "a" <= "a" and not ("b" < "a")); ok(1 ~= "1" and nil ~= false)
        local mt = { __eq = function(a, b) return a.v == b.v end, __lt = function(a, b) return a.v < b.v end }
        local a, b = setmetatable({ v = 1 }, mt), setmetatable({ v = 1 }, mt)
        ok(a == b); b.v = 2; ok(a ~= b and a < b and a <= b); ok(not pcall(function() return 1 < "2" end))
    end)
    it("calls: missing and extra arguments and results, varargs, tail calls, deep recursion", function()
        local function two() return 1, 2 end
        local function show(a, b, c) return tostring(a) .. tostring(b) .. tostring(c) end
        eq(show(1), "1nilnil"); eq(show("a", "b", "c", "d"), "abc"); eq(show(two()), "12nil"); eq(show(two(), "x"), "1xnil")
        eq(select("#", (function(...) return ... end)(nil, nil, nil)), 3); local x, y, z = two(); eq(z, nil); eq(y, 2)
        local function sum(n, acc) if n == 0 then return acc end return sum(n - 1, acc + 1) end; eq(sum(5000, 0), 5000)
        local function depth(n) return n == 0 and 0 or 1 + depth(n - 1) end; eq(depth(3000), 3000)
        local fs = {}; for i = 1, 3 do fs[i] = function() i = i + 1; return i end end; fs[1](); eq(fs[1](), 3); eq(fs[2](), 3)
        local function forever() return 1 + forever() end; ok(not pcall(forever)); eq(show(two()), "12nil")
    end)
    it("coroutines yield out of nested Lua calls", function()
        local function deep(n) if n == 0 then return coroutine.yield("y") end return (deep(n - 1)) end
        local co = coroutine.create(function(a) return deep(10) + a end)
        local _, v = coroutine.resume(co, 5); eq(v, "y"); _, v = coroutine.resume(co, 37); eq(v, 42); eq(coroutine.status(co), "dead")
    end)
    it("a hook set while a function runs starts and stops at once", function()
        local n = 0
        debug.sethook(function() n = n + 1 end, "", 10)
        for i = 1, 200 do local _ = i * 2 end
        debug.sethook(); local seen = n
        for i = 1, 200 do local _ = i * 2 end
        ok(seen > 20, seen); eq(n, seen)
    end)
    it("blocks of every size survive collection", function()
        local keep = {}
        for i = 1, 600 do keep[i] = ("x"):rep(i % 300) .. i; local t = {}; for j = 1, i % 20 do t[j] = { j }; t["k" .. j] = j end; keep[-i] = t end
        for i = 1, 600, 2 do keep[i] = nil; keep[-i] = nil end
        collectgarbage(); collectgarbage()
        for i = 601, 900 do keep[i] = ("y"):rep(i % 300) .. i end
        for i = 2, 600, 2 do eq(keep[i], ("x"):rep(i % 300) .. i); for j = 1, i % 20 do eq(keep[-i][j][1], j); eq(keep[-i]["k" .. j], j) end end
    end)
end)

describe("numbers as text", function()
    local values = { 0.5, -12.25, 1234.5, 0.1, 1 / 3, 99.995, 0.0001, 0.00012345678, 9.5e-5, 999999.94, 8388607.5, 3e-12, 1e30, 2.5, 3.5, 0.125, -0.001 }
    for i = 1, 400 do values[#values + 1] = (i * 7919 % 4001 - 2000) * 1.37 ^ (i % 40 - 20) end
    it("%.Nf gives what the C library gives", function()
        -- a flag makes the engine leave the item to the C library
        for _, v in ipairs(values) do for d = 0, 9 do eq(("%." .. d .. "f"):format(v), ("%0." .. d .. "f"):format(v)) end end
    end)
    it("tostring and .. give what the C library gives", function()
        local digits = 16777216 + 1 == 16777216 and "%.7g" or "%.14g"
        for _, v in ipairs(values) do
            if v % 1 ~= 0 then eq(tonumber(tostring(v)), tonumber(digits:format(v))) end   -- LuaJIT and Lua 5.4 spell some of them differently
            if digits == "%.7g" then eq(tostring(v), digits:format(v)); eq("n" .. v, "n" .. digits:format(v)) end
        end
        for _, v in ipairs({ 0, 7, 10, -45, 1000, 9999999 }) do eq(("n" .. v):sub(1, #("%d"):format(v) + 1), "n" .. ("%d"):format(v)) end
    end)
end)

describe("captureScreenshot", function()
    local g = love.graphics
    local function count(name) local n = 0; for _, c in ipairs(N.calls) do if c[1] == name then n = n + 1 end end return n end
    it("a filename is written as a PNG of the finished frame at the next present", function()
        N.reset(); love.filesystem.remove("shot.png")
        g.captureScreenshot("shot.png")
        eq(count("screen_rgba"), 0); ok(not love.filesystem.getInfo("shot.png"))
        g.present()
        eq(count("screen_rgba"), 1)
        local c; for _, k in ipairs(N.calls) do if k[1] == "png_encode" then c = k end end
        eq(c[2], 480); eq(c[3], 272); eq(#c[4], 480 * 272 * 4)
        eq(love.filesystem.read("shot.png"):sub(1, 4), "\137PNG")
        g.present(); eq(count("screen_rgba"), 1)
        love.filesystem.remove("shot.png")
    end)
    it("a callback receives an ImageData of the frame", function()
        local got
        g.captureScreenshot(function(d) got = d end)
        g.clear(10 / 255, 20 / 255, 30 / 255, 1)
        ok(got == nil); g.present()
        eq(got:type(), "ImageData"); eq(got:getWidth(), 480); eq(got:getHeight(), 272)
        local r, gg, b, a = got:getPixel(479, 271)
        local function near255(v, want) ok(math.abs(v * 255 - want) <= 1, "want " .. want .. ", got " .. v * 255) end
        near255(r, 10); near255(gg, 20); near255(b, 30); eq(a, 1)
    end)
    it("several pending captures share one readback", function()
        local n = 0
        N.reset()
        g.captureScreenshot(function() n = n + 1 end); g.captureScreenshot(function() n = n + 1 end)
        g.present(); eq(n, 2); eq(count("screen_rgba"), 1)
    end)
    it("a bad argument raises", function()
        ok(not pcall(g.captureScreenshot, 42))
        ok(not pcall(g.captureScreenshot))
    end)
end)

describe("math.randomseed with fractional seeds", function()
    -- Balatro seeds with pseudoseed() values in [0, 1); LuaJIT seeds from the whole double, PUC Lua 5.1 casts to int
    local function pick(seed) math.randomseed(seed); return math.random(1000000) end
    it("different fractions give different sequences", function()
        local seen, distinct = {}, 0
        for i = 1, 20 do
            local v = pick(i / 21)
            if not seen[v] then seen[v] = true; distinct = distinct + 1 end
        end
        ok(distinct >= 18, "only " .. distinct .. " distinct first draws for 20 seeds")
    end)
    it("the same fraction repeats its sequence", function() eq(pick(0.123456), pick(0.123456)) end)
    it("integer seeds keep their sequence", function()
        local a = pick(42); math.randomseed(42); eq(math.random(1000000), a)
    end)
    it("a negative fraction is accepted", function() ok(pcall(pick, -0.5)) end)
end)

describe("a game that goes around love", function()
    it("io.open and io.lines find the files of the game", function()
        local f = assert(io.open("hello.txt")); eq(f:read("*l"), "hi"); f:close()
        for line in io.lines("hello.txt") do eq(line, "hi") end
        local pieces = {}
        for a, b in io.lines("hello.txt", 1, "*a") do pieces[#pieces + 1] = a .. "|" .. b end
        eq(table.concat(pieces), "h|i\n")
        local none, err = io.open("nope.txt"); eq(none, nil); eq(err, "nope.txt: No such file or directory")
        ok(not pcall(io.lines, "nope.txt"))
    end)
    it("debug.getregistry has the classes of the objects", function()
        local r = debug.getregistry()
        local image = love.graphics.newImage("pic.png")
        local objects = { Image = image, Quad = love.graphics.newQuad(0, 0, 1, 1, 2, 2), Font = love.graphics.getFont(),
            ImageData = love.image.newImageData(2, 2), SpriteBatch = love.graphics.newSpriteBatch(image), ParticleSystem = love.graphics.newParticleSystem(image),
            Canvas = love.graphics.newCanvas(8, 8), Mesh = love.graphics.newMesh(3), Text = love.graphics.newText(love.graphics.getFont(), "a"),
            Shader = love.graphics.newShader(""), Transform = love.math.newTransform(), RandomGenerator = love.math.newRandomGenerator(),
            BezierCurve = love.math.newBezierCurve(0, 0, 1, 1), Source = love.audio.newSource("tone.wav", "static"), SoundData = love.sound.newSoundData(8),
            ByteData = love.data.newByteData(4), File = love.filesystem.newFile("hello.txt"), FileData = love.filesystem.newFileData("a", "b"),
            Channel = love.thread.newChannel(), Thread = love.thread.newThread("return"), Joystick = love.joystick.getJoysticks()[1] }
        for name, object in pairs(objects) do
            local class = r[name]
            ok(type(class) == "table", "no class " .. name)
            class.addedByGame = function(self) return self == object end
            local fine, found = pcall(object.addedByGame, object)
            class.addedByGame = nil
            ok(fine and found, name .. ": a method added to the class is not one of the object")
            ok(type(class.type) == "function", name .. " has no type()")
        end
    end)
end)

describe("FPU traps", function()
    it("are off in the main thread", function() eq((N.fpu_traps()), 0) end)
    it("are off in the mixer thread", function()
        local s = love.audio.newSource("tone.wav", "static")
        s:play()
        local _, mixer = N.fpu_traps()
        s:stop()
        eq(mixer, 0)
    end)
end)

-- A window that is not of the size of the screen (window.lua, native.window).
describe("the stick as a mouse", function()
    local m = love.mouse
    local CROSS, CIRCLE, SQUARE, L, R, RIGHT = 0x4000, 0x2000, 0x8000, 0x100, 0x200, 0x20
    local now = 1000
    local function rest()   -- on the device the pad is at rest, and cases that set it are skipped
        if not N.PICTURES then N.mask, N.lx, N.ly = 0, 0, 0 end
        love.event.pump(); love.event.clear()
    end
    -- runs fn as a game that has asked for nothing yet, in a window of w x h; `conf` is lv1luaconf
    local function game(conf, fn, w, h)
        local before, keys, pointer = lv1luaconf, lv1lua.padkeys, lv1lua.pointer
        local asked, clock, mouse = keys.asked, pointer.clock, pointer.asked
        rest()
        lv1luaconf, keys.asked, pointer.asked, keys.clicking, now = conf, false, false, true, now + 100
        pointer.clock = function() return now end
        love.window.setMode(w or 480, h or 272)
        local fine, err = pcall(fn)
        rest()
        for _, name in ipairs({ "mousepressed", "mousemoved", "gamepadpressed", "keypressed" }) do love[name] = nil end
        m.setRelativeMode(false); m.setVisible(true); m.setCursor()
        love.window.setMode(480, 272); love.event.clear()
        lv1luaconf, keys.asked, pointer.asked, pointer.clock, keys.clicking = before, asked, mouse, clock, true
        if not fine then error(err, 0) end
    end
    -- one frame, `dt` seconds after the last: the events of keys and mouse
    local function events(mask, lx, ly, dt)
        N.mask, N.lx, N.ly = mask, lx or 0, ly or 0; now = now + (dt or 0.1); love.event.pump()
        local out = {}
        for n, a, b, c, d, e in love.event.poll() do
            if n:find("^mouse[pr]") then out[#out + 1] = ("%s:%d,%d,%d,%s,%d"):format(n:sub(6), a, b, c, tostring(d), e)
            elseif n == "mousemoved" then out[#out + 1] = ("moved:%d,%d,%d,%d"):format(a, b, c, d)
            elseif n == "wheelmoved" then out[#out + 1] = ("wheel:%d,%d"):format(a, b)
            elseif n:find("^key") then out[#out + 1] = n .. ":" .. a end
        end
        return table.concat(out, " ")
    end
    it("a game that asks for the mouse gets a pointer", function()
        game({}, function()
            m.setPosition(240, 136); ok(not lv1lua.pointer.active()); eq(events(0, 1), "keypressed:right"); eq(events(0), "keyreleased:right")
            eq(m.getX(), 240); eq(m.getY(), 136); ok(lv1lua.pointer.active()); ok(love.window.hasMouseFocus())
            eq(events(0, 1), "moved:245,136,5,0"); eq(events(0, 1), "moved:281,136,36,0"); eq(m.getX(), 281)
            eq(events(0, 0.1, 0.1), ""); eq(events(0, 0, -1), "moved:281,131,0,-5")
        end)
        game({}, function() m.isDown(1); ok(lv1lua.pointer.active()) end)
        game({}, function() love.mousepressed = function() end; ok(lv1lua.pointer.active()) end)
    end)
    it("a small tilt is slow, and the pointer stays in the window", function()
        game({ pointer = true }, function()
            m.setPosition(0, 0); events(0); events(0, 0.4)
            local x = m.getX(); for _ = 1, 10 do events(0, 0.4) end
            ok(m.getX() - x >= 20 and m.getX() - x <= 35, "one second went " .. m.getX() - x)
            for _ = 1, 40 do events(0, 1, 1) end; eq(m.getX(), 479); eq(m.getY(), 271); eq(events(0, 1, 1), "")
            for _ = 1, 40 do events(0, -1, -1) end; eq(m.getX(), 0); eq(m.getY(), 0)
        end)
    end)
    it("it crosses a large window as fast as the screen", function()
        game({ pointer = true }, function()
            m.setPosition(0, 0); events(0); events(0, 1); local x = m.getX(); for _ = 1, 5 do events(0, 1) end
            ok(math.abs(m.getX() - x - 177.5 / 0.375) <= 2, "half a second went " .. m.getX() - x)
        end, 1280, 720)
    end)
    it("lv1luaconf.pointer turns it on, off, or sets the speed", function()
        game({ pointer = false }, function() m.getPosition(); eq(events(0, 1), "keypressed:right"); eq(events(CROSS, 1), "keypressed:space") end)
        game({ pointer = true }, function() love.gamepadpressed = function() end; ok(lv1lua.pointer.active()); m.setPosition(9, 9); events(0); eq(events(CROSS), "pressed:9,9,1,false,1") end)
        game({ pointer = { speed = 100 } }, function() m.setPosition(0, 0); events(0); events(0, 1); local x = m.getX(); events(0, 1); ok(m.getX() - x >= 11 and m.getX() - x <= 12) end)
        game({ keys = false }, function() m.getPosition(); ok(not lv1lua.pointer.active()) end)
    end)
    it("a game with gamepad functions gets no pointer", function()
        game({}, function() love.gamepadpressed = function() end; m.getPosition(); eq(events(CROSS, 1), ""); ok(not m.isDown(1)) end)
        game({}, function() love.joystick.getJoysticks(); m.getPosition(); eq(events(CROSS, 1), "") end)
    end)
    it("cross and R are the left button, circle and L the right one", function()
        game({}, function()
            love.mousepressed = function() end; m.setPosition(10, 20); events(0)
            eq(events(CROSS), "pressed:10,20,1,false,1"); ok(m.isDown(1)); ok(not m.isDown(2)); ok(m.isDown(2, 1)); ok(m.isDown({ 2, 1 }))
            eq(events(CROSS + R), ""); eq(events(R), ""); ok(m.isDown(1)); eq(events(0), "released:10,20,1,false,1"); ok(not m.isDown(1))
            eq(events(CIRCLE), "pressed:10,20,2,false,1"); eq(events(CIRCLE + SQUARE), "keypressed:z"); ok(m.isDown(2))
        end)
    end)
    it("clicks at one place in half a second are counted", function()
        game({}, function()
            love.mousepressed = function() end; m.setPosition(10, 20); events(0)
            events(CROSS); events(0); eq(events(CROSS), "pressed:10,20,1,false,2"); eq(events(0), "released:10,20,1,false,2")
            now = now + 1; m.setPosition(10, 20); eq(events(CROSS), "pressed:10,20,1,false,1"); events(0)
            m.setPosition(50, 20); events(0); eq(events(CROSS), "pressed:50,20,1,false,1"); eq(events(CROSS + L), "pressed:50,20,2,false,1")
        end)
    end)
    it("after the d-pad cross and circle are keys, until the stick moves", function()
        game({}, function()
            love.mousepressed = function() end; love.keypressed = function() end; m.setPosition(10, 20); events(0)
            eq(events(RIGHT), "keypressed:right"); eq(events(0), "keyreleased:right"); eq(events(CROSS), "keypressed:space"); eq(events(0), "keyreleased:space")
            eq(events(R), "pressed:10,20,1,false,1"); eq(events(0), "released:10,20,1,false,1")
            eq(events(0, 1), "moved:15,20,5,0"); eq(events(CROSS), "pressed:15,20,1,false,1")
        end)
    end)
    it("lv1luaconf.keys names mouse buttons and the wheel", function()
        game({ keys = { a = "space", y = "mouse3", leftshoulder = "wheelup", rightshoulder = "wheeldown" } }, function()
            love.mousepressed = function() end; m.setPosition(1, 2); events(0)
            eq(events(CROSS), "keypressed:space"); eq(events(0), "keyreleased:space"); eq(events(0x1000), "pressed:1,2,3,false,1"); ok(m.isDown(3)); events(0)
            eq(events(L), "wheel:0,1"); eq(events(0), ""); eq(events(R), "wheel:0,-1"); eq(events(0), "")
        end)
    end)
    it("setPosition moves the pointer and says so", function()
        game({ pointer = true }, function()
            m.setPosition(10, 20); love.event.clear(); m.setPosition(15.7, 18.2); eq(m.getX(), 15); eq(m.getY(), 18); eq(events(0), "moved:15,18,0,0")
            m.setX(15); eq(events(0), ""); m.setY(9999); eq(m.getY(), 271); ok(not pcall(m.setPosition, 1))
        end)
    end)
    it("relative mode goes on at the edge of the window", function()
        game({ pointer = true }, function()
            m.setPosition(10, 20); events(0); m.setRelativeMode(true)
            eq(events(0, 1), "moved:15,20,5,0"); m.setPosition(479, 20); events(0); events(0, 1); eq(events(0, 1), "moved:479,20,36,0")
        end)
    end)
    it("a library that defines every callback does not make a gamepad game", function()
        local defined, before = {}, {}
        for name in pairs(love.handlers) do defined[#defined + 1] = name; before[name] = love[name] end
        ok(#defined >= 30, "love.handlers has " .. #defined .. " names")
        local fine, err = pcall(game, {}, function()
            for _, name in ipairs(defined) do love[name] = function() end end
            m.setPosition(240, 136); ok(not lv1lua.pointer.active()); eq(events(CROSS, 1), "keypressed:space keypressed:right"); events(0)
            eq(events(0x1000), "keypressed:c"); events(0); m.getPosition(); eq(events(CROSS), "pressed:240,136,1,false,1")
        end)
        for _, name in ipairs(defined) do love[name] = before[name] end
        if not fine then error(err, 0) end
    end)
    if not N.PICTURES then it("the cursor is drawn for a game with a pointer, unless hidden", function()   -- the engine draws without native.draw
        local function drawn() N.reset(); love.graphics.present(); return N.count("draw") end
        game({ pointer = true }, function()
            drawn(); eq(drawn(), 1); m.setVisible(false); eq(drawn(), 0); m.setVisible(true); m.setRelativeMode(true); eq(drawn(), 0); m.setRelativeMode(false)
            love.keypressed = function() end; events(R); events(RIGHT); events(0); eq(drawn(), 1); now = now + 4; eq(drawn(), 0); events(R); eq(drawn(), 1); events(0)
        end)
        game({}, function() eq(drawn(), 0) end)
    end) end
    it("the cursor leaves the drawing state as it was", function()
        local g = love.graphics
        game({ pointer = true }, function()
            g.setColor(0.25, 0.5, 0.75, 0.5); g.setBlendMode("add"); g.setScissor(1, 2, 3, 4); g.present()
            local r, gg, b, a = g.getColor(); eq(r .. " " .. gg .. " " .. b .. " " .. a, "0.25 0.5 0.75 0.5"); eq((g.getBlendMode()), "add"); eq(select(4, g.getScissor()), 4)
            g.reset()
        end)
    end)
    it("newCursor takes a picture and its hot spot", function()
        local cursor = m.newCursor(love.image.newImageData(4, 4), 1, 2); eq(cursor:type(), "Cursor"); eq(cursor:getType(), "image"); ok(m.isCursorSupported())
        ok(not pcall(m.newCursor, "no such file.png"))
    end)
    if not N.PICTURES then return end
    it("the cursor has its own size in every window, over everything else", function()
        local g = love.graphics
        local function pixels()
            g.setScissor(); g.present(); g.clear(0, 0, 1, 1); g.setScissor(0, 0, 5, 5); g.present()
            local px, pw = N.screen_rgba()
            return function(x, y) local i = (y * pw + x) * 4; local r, gg, b = px:byte(i + 1, i + 3); return (r > 200 and "r" or "") .. (gg > 200 and "g" or "") .. (b > 200 and "b" or "") end
        end
        game({ pointer = true }, function()
            m.setPosition(100, 50); local at = pixels()
            eq(at(100, 50), ""); eq(at(102, 55), "rgb"); eq(at(99, 50), "b"); eq(at(103, 50), "b"); eq(at(100, 60), "")
            local red = love.image.newImageData(4, 4); red:mapPixel(function() return 1, 0, 0, 1 end)
            m.setCursor(m.newCursor(red, 2, 2)); at = pixels(); eq(at(98, 48), "r"); eq(at(101, 51), "r"); eq(at(102, 52), "b"); eq(at(97, 48), "b"); g.setScissor()
        end)
        game({ pointer = true }, function()
            local red = love.image.newImageData(4, 4); red:mapPixel(function() return 1, 0, 0, 1 end)
            m.setPosition(100, 50); m.setCursor(m.newCursor(red)); local at = pixels(); eq(at(101, 51), "r"); eq(at(106, 56), "r"); eq(at(110, 60), "b"); g.setScissor()
        end, 960, 544)
    end)
end)

describe("window", function()
    local g, w = love.graphics, love.window
    local function events()
        local list = {}
        for name, a, b in love.event.poll() do if name == "resize" then list[#list + 1] = a .. "x" .. b end end
        return table.concat(list, " ")
    end
    local function with(conf, aw, ah, flags, fn)
        local before = lv1luaconf
        if conf ~= nil then lv1luaconf = { window = conf } end
        events(); w.setMode(aw, ah, flags)
        local fine, err = pcall(fn, g.getWidth() .. "x" .. g.getHeight(), events())
        g.present(); w.setMode(480, 272); events(); lv1luaconf = before
        if not fine then error(err, 0) end
    end
    local function size(want, resized, conf, aw, ah, flags)
        with(conf, aw, ah, flags, function(got, sent) eq(got, want); eq(sent, resized) end)
    end
    it("setMode gives the size asked for", function()
        size("1280x720", "", nil, 1280, 720); size("240x136", "", nil, 240, 136); size("480x272", "", nil, 480, 272)
        ok(not pcall(w.setMode)); ok(not pcall(w.setMode, 100, "x"))
    end)
    it("a window that can grow or fills the desktop is the screen, and love.resize says so", function()
        size("480x272", "480x272", nil, 800, 600, { resizable = true }); size("480x272", "480x272", nil, 800, 600, { fullscreen = true })
        size("480x272", "", nil, 0, 0); size("480x272", "", nil, 480, 272, { resizable = true })
        size("800x600", "", nil, 800, 600, { fullscreen = true, fullscreentype = "exclusive" })
        size("800x600", "", nil, 800, 600, { resizable = true, minwidth = 640, minheight = 480 })
    end)
    it("lv1luaconf.window comes first", function()
        size("480x272", "480x272", false, 1280, 720); size("960x544", "960x544", { 960, 544 }, 1280, 720)
        size("800x600", "", { 800, 600 }, 800, 600, { resizable = true })
    end)
    it("getMode, updateMode and setFullscreen", function()
        with(nil, 1280, 720, { vsync = 0, msaa = 4 }, function()
            local mw, mh, f = w.getMode(); eq(mw, 1280); eq(mh, 720); eq(f.fullscreen, false); eq(f.vsync, 0); eq(f.msaa, 4); eq(f.fullscreentype, "desktop")
            w.updateMode(640, 480); eq(g.getWidth(), 640); eq(select(3, w.getMode()).msaa, 4); eq(events(), "")
            ok(w.setFullscreen(true)); eq(g.getWidth(), 480); eq(w.getFullscreen(), true); eq(events(), "480x272")
            w.setFullscreen(false); eq(g.getWidth(), 640); eq(w.getFullscreen(), false); eq(events(), "640x480")
            w.setFullscreen(true, "exclusive"); eq(g.getHeight(), 480); eq(events(), "")
            w.updateMode({ resizable = true, fullscreen = false }); eq(g.getHeight(), 272); eq(events(), "480x272")
            ok(not pcall(w.setFullscreen, true, "other"))
        end)
        local dw, dh = w.getDesktopDimensions(); eq(dw, 480); eq(dh, 272)
    end)
    it("openWindow takes what love.conf left", function()
        for _, t in ipairs({ { {}, "480x272" }, { { width = 1280, height = 720 }, "1280x720" }, { { width = 1024 }, "1024x600" }, { { width = 800, height = 600, resizable = true }, "480x272" }, { { width = 0, height = 0 }, "480x272" } }) do
            w.setMode(480, 272); events(); lv1lua.openWindow(t[1]); eq(g.getWidth() .. "x" .. g.getHeight(), t[2])
        end
        local title = w.getTitle(); lv1lua.openWindow({ title = "Other" }); eq(w.getTitle(), "Other"); w.setTitle(title); lv1lua.openWindow(false)
        w.setMode(480, 272); events()
    end)
    it("transforms, the scissor and canvases are in units of the window", function()
        with(nil, 1280, 720, nil, function()
            local x, y = g.transformPoint(10, 20); eq(x, 10); eq(y, 20)
            g.setScissor(100, 50, 300, 200); local a, b, c, d = g.getScissor(); eq(a .. b .. c .. d, "10050300200"); g.setScissor()
            local whole = g.newCanvas(); eq(whole:getWidth(), 1280); eq(whole:getHeight(), 720); ok(not whole._null)
            local part = whole:newImageData(1, 1, 1270, 710, 10, 10); eq(part:getWidth(), 10)
            local small = g.newCanvas(320, 180); eq(small:getWidth(), 320)
            N.reset(); g.newCanvas(1280, 720); eq(N.last("canvas_new")[4], 0.375); g.newCanvas(320, 180); eq(N.last("canvas_new")[4], 1); g.newCanvas(640, 360); eq(N.last("canvas_new")[4], 0.75)
        end)
    end)
    it("a screenshot has the size of the window", function()
        with(nil, 960, 544, nil, function()
            local got; g.captureScreenshot(function(d) got = d end); g.present(); eq(got:getWidth(), 960); eq(got:getHeight(), 544)
        end)
    end)
    if not N.PICTURES then return end
    -- colours of places of the window in the finished frame, which holds a pixel for each unit
    local function frame(fn)
        g.present(); g.clear(0, 0, 0, 1); fn(); g.setColor(1, 1, 1, 1); g.present()
        local px, pw = N.screen_rgba()
        return function(x, y)
            local i = (y * pw + x) * 4
            local r, gg, b = px:byte(i + 1, i + 3)
            return (r > 200 and "r" or "") .. (gg > 200 and "g" or "") .. (b > 200 and "b" or "")
        end
    end
    it("a large window fits on the screen, with black beside it", function()
        with(nil, 1000, 1000, nil, function()
            local at = frame(function() g.clear(1, 0, 0, 1); g.setColor(0, 1, 0, 1); g.rectangle("fill", 500, 500, 500, 500); g.rectangle("fill", -900, 0, 850, 1000) end)
            eq(at(2, 2), "r"); eq(at(495, 495), "r"); eq(at(505, 505), "g"); eq(at(997, 997), "g"); eq(at(997, 495), "r")
            N.window(); local px = N.screen_rgba(); local function screen(x) local i = (136 * 480 + x) * 4; return px:byte(i + 1) + px:byte(i + 2) end
            eq(screen(103), 0); eq(screen(104), 255); eq(screen(375), 255); eq(screen(376), 0); eq(screen(20), 0)
        end)
    end)
    it("a canvas of the window's size drawn on it changes nothing", function()
        with(nil, 1280, 720, nil, function()
            local function scene() g.setColor(1, 0, 0, 1); g.rectangle("fill", 100, 100, 400, 300); g.setColor(0, 0, 1, 1); g.circle("fill", 900, 400, 200); g.setColor(1, 1, 1, 1); g.print("window", 600, 100, 0, 4) end
            local function pixels() return (N.screen_rgba()) end
            frame(scene); local direct = pixels()
            local canvas = g.newCanvas()
            frame(function() g.setCanvas(canvas); scene(); g.setCanvas(); g.setBlendMode("alpha", "premultiplied"); g.draw(canvas); g.setBlendMode("alpha") end)
            ok(pixels() == direct, "the pictures differ")
            local data = canvas:newImageData(); eq(data:getWidth(), 1280); local r = data:getPixel(300, 300); eq(r, 1); eq((data:getPixel(90, 90)), 0); eq((select(3, data:getPixel(900, 400))), 1)
            local quad = g.newQuad(640, 0, 640, 720, canvas:getDimensions())
            local at = frame(function() g.draw(canvas, quad, 0, 0) end); eq(at(260, 400), "b"); eq(at(700, 400), "")
        end)
    end)
    it("the scissor cuts at the window's places, on the screen and on a canvas", function()
        with(nil, 960, 544, nil, function()
            local function cut() g.setScissor(100, 100, 200, 50); g.rectangle("fill", 0, 0, 960, 544); g.setScissor() end
            local canvas = g.newCanvas()
            for _, fn in ipairs({ cut, function() g.setCanvas(canvas); g.clear(0, 0, 0, 1); cut(); g.setCanvas(); g.draw(canvas) end }) do
                local at = frame(fn)
                eq(at(102, 102), "rgb"); eq(at(297, 147), "rgb"); eq(at(97, 120), ""); eq(at(302, 120), ""); eq(at(200, 97), ""); eq(at(200, 152), "")
            end
        end)
    end)
    it("lines, points and thin rectangles are not lost between the pixels", function()
        with(nil, 1920, 1088, nil, function()
            local at = frame(function()
                for i = 0, 7 do
                    local x = 100 + i * 101
                    g.line(x, 100, x, 200); g.rectangle("fill", x, 300, 1, 100); g.points(x, 500); g.rectangle("line", x, 600, 40, 40); g.circle("line", x, 900, 40)
                end
            end)
            local function near(x, y) for dx = -4, 4, 4 do for dy = -4, 4, 4 do if at(x + dx, y + dy) == "rgb" then return true end end end end
            for i = 0, 7 do
                local x = 100 + i * 101
                ok(near(x, 150), "line " .. i); ok(near(x, 350), "rectangle " .. i); ok(near(x, 500), "point " .. i); ok(near(x, 620), "outline " .. i); ok(near(x - 40, 900), "circle " .. i)
            end
        end)
    end)
    it("an image and a rectangle of the same size end at the same pixel", function()
        with(nil, 1280, 720, nil, function()
            local data = love.image.newImageData(90, 57); data:mapPixel(function() return 1, 0, 0, 1 end)
            local img, rest = g.newImage(data), {}
            local at = frame(function()
                for i = 0, 9 do
                    local x, y, size = 20 + i * 124, 30 + i * 3, 80 + i * 3 + i / 3
                    g.setColor(1, 1, 1, 1); g.draw(img, x, y, 0, size / 90, size / 57); g.setColor(0, 0, 0, 1); g.rectangle("fill", x, y, size, size)
                end
            end)
            for y = 0, 719, 2 do for x = 0, 1279, 2 do if at(x, y) ~= "" then rest[#rest + 1] = x .. "," .. y end end end
            eq(table.concat(rest, " "), "")
        end)
    end)
    it("a small window has whole pixels", function()
        with(nil, 160, 90, nil, function()
            local data = love.image.newImageData(2, 1); data:setPixel(0, 0, 1, 0, 0, 1); data:setPixel(1, 0, 0, 0, 1, 1)
            local at = frame(function() g.draw(g.newImage(data), 10, 10) end)
            eq(at(9, 10), ""); eq(at(10, 10), "r"); eq(at(11, 10), "b"); eq(at(12, 10), "")
            N.window(); local px = N.screen_rgba(); local row = {}
            for x = 29, 36 do local i = (31 * 480 + x) * 4; row[#row + 1] = px:byte(i + 1) .. "/" .. px:byte(i + 3) end
            eq(table.concat(row, " "), "0/0 255/0 255/0 255/0 0/255 0/255 0/255 0/0")
        end)
    end)
end)
describe("the profiler", function()
    it("names the line of the game that takes the time", function()
        local spin = loadstring("local t, n = native.time(), 0 repeat n = n + 1 until native.time() - t > 0.1 or n > 1e5", "@game/main.lua")
        ok(N.profile_start()); spin()
        local d = N.profile_read()
        N.profile_stop()
        ok(d.all >= 1 and d.all < 400, d.all .. " looks")
        local line = d.lines[1]
        eq(line.file, "main.lua"); eq(line.line, 1); ok(line.self > d.all * 0.5, line.self .. " of " .. d.all)
        eq(d.functions[1].file, "main.lua"); eq(d.functions[1].total, d.functions[1].self)
        eq(N.profile_read(), nil)
    end)
    it("finds a thread, and the wait for the screen", function()
        ok(N.profile_start())
        local co = coroutine.create(assert(loadstring("local t, n = native.time(), 0 repeat n = n + 1 until native.time() - t > 0.05 or n > 1e5", "@game/main.lua")))
        coroutine.resume(co)
        for _ = 1, 4 do love.graphics.present() end
        local d = N.profile_read()
        N.profile_stop()
        eq(d.lines[1].file, "main.lua")
        ok(d.screen < d.all)
    end)
end)
