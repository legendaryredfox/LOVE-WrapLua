-- Pixel shaders that change colours, as cases that hold in LÖVE 11.5 and on the native engine.
-- Returns function(it, run), where it(name, fn) runs a case and run(shader, texel, color) -> r, g, b, a stands for drawing where nothing can be
-- drawn (the mock).
return function(it, run)
    local g = love.graphics
    local unpack = table.unpack or unpack
    local min, max, abs, floor = math.min, math.max, math.abs, math.floor
    local WHITE = { 1, 1, 1, 1 }
    local TEXELS = { { 0, 0, 0, 1 }, { 1, 1, 1, 1 }, { 1, 0, 0, 1 }, { 0, 1, 0, 1 }, { 0, 0, 1, 1 }, { 1, 1, 0, 1 }, { 0.8, 0.4, 0.2, 1 }, { 0.2, 0.6, 0.4, 1 },
        { 0.6, 0.6, 0.6, 1 }, { 0.4, 0.2, 0.8, 0.6 }, { 1, 0.6, 0.2, 0.2 }, { 0, 0, 0, 0 } }
    local TINT = { 0.6, 1, 0.4, 0.8 }
    local function clamp(v) return max(0, min(1, v)) end
    local function show(c) return ("%.3f %.3f %.3f %.3f"):format(unpack(c)) end

    -- a row of pixels in those colours, with more colours below it than a palette holds when asked
    local function image_of(texels, many)
        local data = love.image.newImageData(#texels, many and 64 or 1)
        for i, t in ipairs(texels) do data:setPixel(i - 1, 0, unpack(t)) end
        if many then
            for y = 1, 63 do for x = 0, #texels - 1 do data:setPixel(x, y, texels[x + 1][1], (y * 3 % 64) / 255, x / 255, 1) end end
        end
        local image = g.newImage(data)
        image:setFilter("nearest", "nearest")
        return image
    end
    -- what draw() leaves on a canvas in that colour, read back at n pixels of the first row
    local function painted(n, back, mode, alpha, draw)
        local canvas = g.newCanvas(n, 1)
        g.push("all"); g.reset(); g.setCanvas(canvas); g.clear(back, back, back, 1); g.setBlendMode(mode, alpha)
        local ok, err = pcall(draw)
        g.pop()
        if not ok then error(err, 0) end
        local data, out = canvas:newImageData(), {}
        for i = 1, n do out[i] = { data:getPixel(i - 1, 0) } end
        canvas:release()
        return out
    end
    -- the shader over every texel and colour against want(texel, color) -> r, g, b, a
    local function check(code, uniforms, want, options)
        options = options or {}
        local shader = g.newShader(code)
        for name, values in pairs(uniforms or {}) do shader:send(name, unpack(values)) end
        local texels, near = options.texels or TEXELS, options.near or 2.01 / 255
        for _, color in ipairs(options.colors or { WHITE, TINT }) do
            local wanted = {}
            for i, t in ipairs(texels) do
                wanted[i] = { want(t, color) }
                for k = 1, 4 do wanted[i][k] = clamp(wanted[i][k]) end
            end
            if run then
                for i, t in ipairs(texels) do
                    local got = { run(shader, t, color) }
                    for k = 1, 4 do
                        if abs(clamp(got[k]) - wanted[i][k]) > near then error(("texel %s, color %s: want %s, got %s"):format(show(t), show(color), show(wanted[i]), show(got)), 2) end
                    end
                end
            else
                for _, many in ipairs({ false, not options.exact }) do
                    local image = image_of(texels, many)
                    local function draw() g.setShader(shader); g.setColor(color); g.draw(image) end
                    -- its colour, and what comes through it in front of black and of white
                    for _, look in ipairs({ { 0, "replace", "premultiplied" }, { 0, "alpha", "alphamultiply" }, { 1, "alpha", "alphamultiply" } }) do
                        local got = painted(#texels, look[1], look[2], look[3], draw)
                        for i, w in ipairs(wanted) do
                            for k = 1, 3 do
                                local v = look[2] == "replace" and w[k] or w[k] * w[4] + look[1] * (1 - w[4])
                                if abs(got[i][k] - v) > near then
                                    error(("texel %s, color %s, %s on %d%s: want %.3f in channel %d, got %s"):format(show(texels[i]), show(color), look[2], look[1],
                                        many and ", many colours" or "", v, k, show(got[i])), 2)
                                end
                            end
                        end
                    end
                end
            end
        end
        return shader
    end
    local function effect(body) return "vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {\n" .. body .. "\n}\n" end

    it("the texture times the colour", function()
        check(effect("return Texel(tex, uv) * color;"), nil, function(t, c) return t[1] * c[1], t[2] * c[2], t[3] * c[3], t[4] * c[4] end)
    end)
    it("greyscale", function()
        check(effect("vec4 p = Texel(tex, uv); number v = dot(p.rgb, vec3(0.299, 0.587, 0.114)); return vec4(vec3(v), p.a);"), nil, function(t)
            local v = 0.299 * t[1] + 0.587 * t[2] + 0.114 * t[3]
            return v, v, v, t[4]
        end)
    end)
    it("a flash towards white, whose uniform changes", function()
        local code = "extern number amount;\n" .. effect("vec4 p = Texel(tex, uv) * color;\nreturn vec4(mix(p.rgb, vec3(1.0), amount), p.a);")
        for _, amount in ipairs({ 0, 0.25, 1 }) do
            check(code, { amount = { amount } }, function(t, c)
                local function v(k) return t[k] * c[k] * (1 - amount) + amount end
                return v(1), v(2), v(3), t[4] * c[4]
            end)
        end
    end)
    it("adding and taking away light", function()
        check("extern vec3 light;\n" .. effect("vec4 p = Texel(tex, uv) * color; p.rgb += light; return p;"), { light = { { 0.5, -0.25, 0 } } }, function(t, c)
            return t[1] * c[1] + 0.5, t[2] * c[2] - 0.25, t[3] * c[3], t[4] * c[4]
        end)
    end)
    it("inverted colours", function()
        check(effect("vec4 p = Texel(tex, uv); return vec4(1.0 - p.rgb, p.a) * color;"), nil, function(t, c)
            return (1 - t[1]) * c[1], (1 - t[2]) * c[2], (1 - t[3]) * c[3], t[4] * c[4]
        end)
    end)
    it("a silhouette in one colour", function()
        check("uniform vec4 fill;\n" .. effect("return vec4(fill.rgb, Texel(tex, uv).a * fill.a * color.a);"), { fill = { { 0.2, 0.4, 0.6, 0.5 } } }, function(t, c)
            return 0.2, 0.4, 0.6, t[4] * 0.5 * c[4]
        end)
    end)
    it("one palette for another, through arrays, a loop and return", function()
        check([[
            #define COLORS 3
            uniform vec3 from[COLORS];
            uniform vec3 to[COLORS];
            bool same(vec3 a, vec3 b) { return distance(a, b) < 0.02; }
            vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
                vec4 p = Texel(tex, uv);
                for (int i = 0; i < COLORS; i++) {
                    if (same(p.rgb, from[i])) return vec4(to[i], p.a) * color;
                }
                return p * color;
            }
        ]], { from = { { 1, 0, 0 }, { 0, 1, 0 }, { 0.8, 0.4, 0.2 } }, to = { { 0, 0.4, 1 }, { 1, 0, 1 }, { 0.2, 0.2, 0 } } }, function(t, c)
            local r, gg, b = t[1], t[2], t[3]
            if r == 1 and gg == 0 and b == 0 then r, gg, b = 0, 0.4, 1 elseif r == 0 and gg == 1 and b == 0 then r, gg, b = 1, 0, 1 elseif r == 0.8 then r, gg, b = 0.2, 0.2, 0 end
            return r * c[1], gg * c[2], b * c[3], t[4] * c[4]
        end, { exact = true })
    end)
    it("a palette in another image, whose rows are palettes", function()
        local data = love.image.newImageData(4, 2)
        for x = 0, 3 do data:setPixel(x, 0, x / 3, 0, 0, 1); data:setPixel(x, 1, 0, 1 - x / 3, 1, 1) end
        local palette = g.newImage(data)
        palette:setFilter("nearest", "nearest")
        for row = 0, 1 do
            check("uniform Image palette;\nuniform float row;\n" .. effect("vec4 p = Texel(tex, uv);\nreturn vec4(Texel(palette, vec2(p.r * 0.99, (row + 0.5) / 2.0)).rgb, p.a) * color;"),
                { palette = { palette }, row = { row } }, function(t, c)
                    local x = floor(t[1] * 0.99 * 4)
                    if row == 0 then return x / 3 * c[1], 0, 0, t[4] * c[4] end
                    return 0, (1 - x / 3) * c[2], c[3], t[4] * c[4]
                end, { exact = true })
        end
    end)
    it("a turned hue", function()
        check([[
            extern number shift;
            vec3 rgb2hsv(vec3 c) {
                vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
                vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
                vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
                float d = q.x - min(q.w, q.y);
                float e = 1.0e-10;
                return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
            }
            vec3 hsv2rgb(vec3 c) {
                vec4 K = vec4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
                vec3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
                return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
            }
            vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
                vec4 p = Texel(tex, uv);
                vec3 hsv = rgb2hsv(p.rgb);
                hsv.x = fract(hsv.x + shift);
                return vec4(hsv2rgb(hsv), p.a);
            }
        ]], { shift = { 1 / 3 } }, function(t) return t[3], t[1], t[2], t[4] end)
    end)
    it("a matrix of colours, by rows, by columns and flat", function()
        local code = "extern mat4 m;\n" .. effect("return m * Texel(tex, uv);")
        local rows = { { 0.5, 0.25, 0, 0 }, { 0, 1, 0, 0 }, { 0.1, 0, 0.8, 0 }, { 0, 0, 0, 1 } }
        local function want(t) return 0.5 * t[1] + 0.25 * t[2], t[2], 0.1 * t[1] + 0.8 * t[3], t[4] end
        check(code, { m = { rows } }, want)
        check(code, { m = { "column", { { 0.5, 0, 0.1, 0 }, { 0.25, 1, 0, 0 }, { 0, 0, 0.8, 0 }, { 0, 0, 0, 1 } } } }, want)
        check(code, { m = { { 0.5, 0.25, 0, 0, 0, 1, 0, 0, 0.1, 0, 0.8, 0, 0, 0, 0, 1 } } }, want)
    end)
    it("comparisons, choices, integers and a loop that ends early", function()
        check([[
            uniform bool warm;
            uniform int steps;
            vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
                vec4 p = Texel(tex, uv);
                float sum = 0.0;
                for (int i = 0; i < 8; ++i) {
                    if (i == steps) break;
                    if (i == 1) continue;
                    sum += 0.1;
                }
                p.r = warm && p.r > 0.5 ? 1.0 : sum;
                p.g = any(lessThan(p.rgb, vec3(0.1))) ? 0.0 : p.g;
                p.b = float(7 / 2) / 10.0 + mod(5.5, 2.0) / 10.0;
                return p;
            }
        ]], { warm = { true }, steps = { 4 } }, function(t)
            local r = t[1] > 0.5 and 1 or 0.3
            return r, (r < 0.1 or t[2] < 0.1 or t[3] < 0.1) and 0 or t[2], 0.45, t[4]
        end)
    end)
    it("functions that write to their arguments, and macros", function()
        check([[
            #define HALF(x) ((x) * 0.5)
            #ifdef PIXEL
            void turn(inout vec3 c, out float light) { light = max(c.r, max(c.g, c.b)); c = c.gbr; }
            #else
            this is for the other shader
            #endif
            vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) {
                vec4 p = Texel(tex, uv);
                float light;
                vec3 c = p.rgb;
                turn(c, light); /* c is
                turned */
                p.rgb = c;
                p.b = HALF(light); // half of it
                return p;
            }
        ]], nil, function(t) return t[2], t[3], max(t[1], t[2], t[3]) / 2, t[4] end)
    end)
    it("the functions of GLSL", function()
        local function body(expression) return effect("vec4 p = Texel(tex, uv); float x = p.r, y = p.g; return vec4(" .. expression .. ", 0.0, 0.0, 1.0);") end
        local function smooth(a, b, x) local t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t) end
        for expression, want in pairs({
            ["pow(x, 2.0)"] = function(x) return x * x end, ["sqrt(x)"] = function(x) return math.sqrt(x) end,
            ["sin(x * 3.0)"] = function(x) return math.sin(x * 3) end, ["cos(x)"] = function(x) return math.cos(x) end,
            ["exp(x) / 3.0"] = function(x) return math.exp(x) / 3 end, ["log(x + 1.0)"] = function(x) return math.log(x + 1) end,
            ["exp2(x) - 1.0"] = function(x) return 2 ^ x - 1 end, ["log2(x + 1.0)"] = function(x) return math.log(x + 1) / math.log(2) end,
            ["smoothstep(0.2, 0.9, x)"] = function(x) return smooth(0.2, 0.9, x) end, ["step(0.5, x)"] = function(x) return x >= 0.5 and 1 or 0 end,
            ["clamp(x, 0.3, 0.7)"] = function(x) return max(0.3, min(0.7, x)) end, ["mix(x, y, 0.25)"] = function(x, y) return x * 0.75 + y * 0.25 end,
            ["fract(x * 2.0 + 0.1)"] = function(x) return (x * 2 + 0.1) % 1 end, ["ceil(x * 4.0) / 5.0"] = function(x) return -floor(-(floor(x * 255 + 0.5) / 255 * 4)) / 5 end,
            ["length(vec2(x, y)) / 2.0"] = function(x, y) return math.sqrt(x * x + y * y) / 2 end, ["normalize(vec2(x + 0.1, y)).y"] = function(x, y) return y / math.sqrt((x + 0.1) ^ 2 + y * y) end,
            ["asin(x) / 2.0"] = function(x) return math.asin(x) / 2 end, ["acos(x) / 2.0"] = function(x) return math.acos(x) / 2 end,
            ["atan(y, x + 0.1) / 2.0"] = function(x, y) return math.atan(y / (x + 0.1)) / 2 end, ["abs(x - y)"] = function(x, y) return abs(x - y) end,
            ["sign(x - 0.5) * 0.5 + 0.5"] = function(x) return x > 0.5 and 1 or 0 end, ["cross(vec3(x, y, 0.0), vec3(0.0, 1.0, 0.0)).z"] = function(x) return x end,
            ["reflect(vec2(x, -y), vec2(0.0, 1.0)).y"] = function(_, y) return y end, ["inversesqrt(x + 1.0)"] = function(x) return 1 / math.sqrt(x + 1) end,
            ["(mat2(0.5, 0.25, 0.0, 1.0) * vec2(x, y)).y"] = function(x, y) return 0.25 * x + y end, ["vec4(x, y, 0.0, 1.0).grab.x"] = function(_, y) return y end,
        }) do
            local ok, err = pcall(check, body(expression), nil, function(t) return want(t[1], t[2]), 0, 0, 1 end, { colors = { WHITE }, exact = true })
            if not ok then error(expression .. ": " .. tostring(err), 0) end
        end
    end)
    it("a shader knows its uniforms", function()
        local shader = g.newShader("uniform vec3 tone;\nuniform float unused;\n" .. effect("return vec4(tone, Texel(tex, uv).a);"))
        if not shader:hasUniform("tone") or shader:hasUniform("other") or shader:hasUniform("unused") then error("hasUniform", 0) end
        local ok, err = pcall(shader.send, shader, "other", 1)
        if ok or not tostring(err):find("Shader uniform 'other' does not exist.\nA common error is to define but not use the variable.", 1, true) then error("no error: " .. tostring(err), 0) end
        shader:sendColor("tone", { 1, 0.5, 0 })
        if shader:type() ~= "Shader" or not shader:typeOf("Object") then error("type", 0) end
        g.setShader(shader)
        if g.getShader() ~= shader then error("getShader", 0) end
        g.push("all"); g.setShader(); g.pop()
        if g.getShader() ~= shader then error("getShader after pop", 0) end
        g.setShader()
        if g.getShader() ~= nil then error("getShader without one", 0) end
    end)
    if run then return end

    local function row(n, draw, back)
        local out = {}
        for i, c in ipairs(painted(n, back or 0, "alpha", "alphamultiply", draw)) do out[i] = ("%d%d%d"):format(floor(c[1] * 9 + 0.5), floor(c[2] * 9 + 0.5), floor(c[3] * 9 + 0.5)) end
        return table.concat(out, " ")
    end
    local function eq(got, want) if got ~= want then error(("want %s, got %s"):format(tostring(want), tostring(got)), 2) end end
    local SWAP = effect("return (Texel(tex, uv) * color).gbra;")

    it("shapes go through the shader", function()
        local shader = g.newShader(SWAP)
        eq(row(4, function()
            g.setShader(shader)
            g.setColor(1, 0, 0); g.rectangle("fill", 0, 0, 1, 1)
            g.setColor(0, 1, 0); g.rectangle("fill", 1, 0, 1, 1)
            g.setShader(); g.rectangle("fill", 2, 0, 1, 1)
        end), "009 900 090 000")
    end)
    it("the colours of a SpriteBatch and of a Mesh go through the shader", function()
        local shader, image = g.newShader(SWAP), image_of({ { 1, 1, 1, 1 } })
        local batch = g.newSpriteBatch(image)
        batch:setColor(1, 0, 0); batch:add(0, 0); batch:setColor(0, 0, 1); batch:add(1, 0)
        local mesh = g.newMesh({ { 2, 0, 0, 0, 0, 1, 0, 1 }, { 4, 0, 1, 0, 0, 1, 0, 1 }, { 4, 1, 1, 1, 0, 1, 0, 1 }, { 2, 1, 0, 1, 0, 1, 0, 1 } }, "fan", "static")
        eq(row(4, function() g.setShader(shader); g.draw(batch); g.draw(mesh) end), "009 090 900 900")
    end)
    it("letters go through the shader", function()
        local shader = g.newShader(SWAP)
        local font = g.newFont(12)
        local function letter(set)
            local canvas = g.newCanvas(12, 16)
            g.push("all"); g.reset(); g.setCanvas(canvas); g.clear(0, 0, 0, 1); g.setFont(font); g.setShader(set); g.setColor(1, 0, 0); g.print("M", 0, 0); g.pop()
            local data, sum = canvas:newImageData(), { 0, 0, 0 }
            data:mapPixel(function(_, _, r, gg, b, a) sum[1], sum[2], sum[3] = sum[1] + r, sum[2] + gg, sum[3] + b; return r, gg, b, a end)
            return sum
        end
        local plain, turned = letter(), letter(shader)
        if plain[1] < 5 or abs(plain[1] - turned[3]) > 0.1 or turned[1] > 0 or turned[2] > 0 then error(("%.2f, %.2f %.2f %.2f"):format(plain[1], unpack(turned)), 0) end
    end)
    it("a uniform sent between two draws changes only the second", function()
        local shader, image = g.newShader("extern vec3 c;\n" .. effect("return vec4(c, 1.0);")), image_of({ { 1, 1, 1, 1 } })
        eq(row(4, function()
            g.setShader(shader)
            for i, c in ipairs({ { 1, 0, 0 }, { 0, 1, 0 }, { 1, 0, 0 }, { 0, 0, 1 } }) do shader:send("c", c); g.draw(image, i - 1, 0) end
        end), "900 090 900 009")
    end)
    it("many palettes in one frame", function()
        local shader, image = g.newShader("extern number v;\n" .. effect("return vec4(vec3(v), 1.0) * Texel(tex, uv);")), image_of({ { 1, 1, 1, 1 } })
        local got = painted(200, 0, "alpha", "alphamultiply", function()
            g.setShader(shader)
            for i = 0, 199 do shader:send("v", i / 255); g.draw(image, i, 0) end
        end)
        for i = 0, 199 do if abs(got[i + 1][1] - i / 255) > 0.001 then error(i .. ": " .. got[i + 1][1] * 255, 0) end end
    end)
    it("discard keeps a pixel out of the picture and out of the stencil", function()
        local shader = g.newShader(effect("if (Texel(tex, uv).rgb == vec3(0.0)) discard;\nreturn vec4(1.0);"))
        local image = image_of({ { 0, 0, 0, 1 }, { 1, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0, 1, 0, 1 } })
        eq(row(4, function() g.clear(0, 0, 1); g.setShader(shader); g.draw(image) end), "009 999 009 999")
        local canvas = g.newCanvas(4, 1)
        g.push("all"); g.reset(); g.setCanvas({ canvas, stencil = true }); g.clear(0, 0, 0, 1)
        g.stencil(function() g.setShader(shader); g.draw(image); g.setShader() end)
        g.setStencilTest("greater", 0); g.setColor(0, 1, 0); g.rectangle("fill", 0, 0, 4, 1); g.pop()
        local data, out = canvas:newImageData(), {}
        for x = 0, 3 do out[x + 1] = select(2, data:getPixel(x, 0)) end
        eq(table.concat(out, " "), "0 1 0 1")
    end)
    it("a palette image that changes is read again", function()
        local shader = g.newShader("uniform Image palette;\n" .. effect("return Texel(palette, vec2(0.5));"))
        local data = love.image.newImageData(1, 1)
        data:setPixel(0, 0, 1, 0, 0, 1)
        local palette, image = g.newImage(data), image_of({ { 1, 1, 1, 1 } })
        shader:send("palette", palette)
        local function draw() g.setShader(shader); g.draw(image) end
        eq(row(1, draw), "900")
        for _, c in ipairs({ { 0, 1, 0, "090" }, { 0, 0, 1, "009" } }) do
            data:setPixel(0, 0, c[1], c[2], c[3], 1); palette:replacePixels(data); collectgarbage(); collectgarbage(); eq(row(1, draw), c[4])
        end
    end)
    it("a changed image is not drawn with its old palette", function()
        local shader = g.newShader(SWAP)
        local data = love.image.newImageData(1, 1)
        data:setPixel(0, 0, 1, 0, 0, 1)
        local image = g.newImage(data)
        local function draw() g.setShader(shader); g.draw(image) end
        eq(row(1, draw), "009")
        data:setPixel(0, 0, 0, 1, 0, 1); image:replacePixels(data); eq(row(1, draw), "900")
        data:setPixel(0, 0, 0, 0, 1, 1); image:replacePixels(data); eq(row(1, draw), "090")
    end)
    -- a canvas whose pixels are given by shapes, drawn with a shader
    local function through(code, uniforms, want)
        local shader = g.newShader(code)
        for name, v in pairs(uniforms or {}) do shader:send(name, unpack(v)) end
        local canvas = g.newCanvas(8, 1)
        canvas:setFilter("nearest", "nearest")
        g.push("all"); g.reset(); g.setCanvas(canvas); g.clear(0, 0, 0, 0)
        for i = 1, 8 do g.setColor(TEXELS[i][1], TEXELS[i][2], TEXELS[i][3]); if i ~= 5 then g.rectangle("fill", i - 1, 0, 1, 1) end end
        g.pop()
        for _, color in ipairs({ WHITE, TINT }) do
            for _, alpha in ipairs({ "alphamultiply", "premultiplied" }) do
                local got = painted(8, 0.4, "alpha", alpha, function() g.setShader(shader); g.setColor(color); g.draw(canvas) end)
                for i = 1, 8 do
                    local t = i == 5 and { 0, 0, 0, 0 } or TEXELS[i]
                    local w = { want(t, color) }
                    for k = 1, 3 do
                        local a = clamp(w[4])
                        local v = clamp(clamp(w[k]) * (alpha == "premultiplied" and 1 or a) + 0.4 * (1 - a))
                        if abs(got[i][k] - v) > 4.01 / 255 then error(("texel %s, color %s, %s: want %.3f in channel %d, got %s"):format(show(t), show(color), alpha, v, k, show(got[i])), 2) end
                    end
                end
            end
        end
    end
    it("a canvas in greyscale", function()
        through(effect("vec4 p = Texel(tex, uv) * color; return vec4(vec3(dot(p.rgb, vec3(0.3, 0.6, 0.1))), p.a);"), nil, function(t, c)
            local v = 0.3 * t[1] * c[1] + 0.6 * t[2] * c[2] + 0.1 * t[3] * c[3]
            return v, v, v, t[4] * c[4]
        end)
    end)
    it("a canvas with more colour than it had, which takes some away", function()
        through("extern number s;\n" .. effect("vec4 p = Texel(tex, uv); float v = dot(p.rgb, vec3(0.3, 0.6, 0.1)); return vec4(clamp(mix(vec3(v), p.rgb, s), 0.0, 1.0), p.a);"), { s = { 0.5 } }, function(t)
            local v = 0.3 * t[1] + 0.6 * t[2] + 0.1 * t[3]
            return (t[1] + v) / 2, (t[2] + v) / 2, (t[3] + v) / 2, t[4]
        end)
        through(effect("vec4 p = Texel(tex, uv); return vec4(p.r - 0.25 * p.g, p.g, 0.0, p.a);"), nil, function(t) return t[1] - 0.25 * t[2], t[2], 0, t[4] end)
    end)
    it("a canvas inverted and faded", function()
        through("extern number f;\n" .. effect("vec4 p = Texel(tex, uv); return vec4((p.a - p.rgb) * f, p.a);"), { f = { 0.5 } }, function(t)
            return (t[4] - t[1]) / 2, (t[4] - t[2]) / 2, (t[4] - t[3]) / 2, t[4]
        end)
    end)
end
