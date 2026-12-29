-- core/glsl.lua: GLSL to the operations a backend runs on a palette. What the shaders compute is checked against LÖVE by
-- tests/native_psp/shader_cases.lua; here is what a program tells the backend, on every Lua version.
local T = dofile("tests/runner.lua")
lv1lua = { core = {} }
dofile("LOVE-WrapLua/core/glsl.lua")
local compile, OPS, FOLD = lv1lua.core.compileShader, lv1lua.core.shaderOps, lv1lua.core.shaderFold

local NAMES = {}
for name, code in pairs(OPS) do NAMES[code] = name end
local function run(program, texel, color)
    local memory, base = {}, #program.scalars
    for i, v in ipairs(program.scalars) do memory[i] = v end
    for i = 1, 4 do memory[i] = color[i]; memory[base + i] = texel[i] end
    for _, list in ipairs({ program.once, program.each }) do
        for i = 1, #list, 5 do
            memory[list[i + 1] + 1] = FOLD[NAMES[list[i]]](memory[list[i + 2] + 1], memory[list[i + 3] + 1], memory[list[i + 4] + 1])
        end
    end
    local out = {}
    for i = 1, 4 do out[i] = memory[program.out[i] + 1] end
    return out
end
local function effect(body) return "vec4 effect(vec4 color, Image tex, vec2 uv, vec2 screen) { " .. body .. " }" end

T.describe("GLSL to colour operations", function()
    T.it("runs a shader", function()
        local shader = compile("uniform vec3 tone = vec3(0.5, 1.0, 0.0);\n" .. effect("vec4 p = Texel(tex, uv); if (p.r > 0.5) p.rgb = tone; return p * color;"))
        T.eq(shader.reason, nil)
        local got = run(shader.program, { 1, 0.2, 0.2, 1 }, { 0.5, 1, 1, 1 })
        T.near(got[1], 0.25); T.near(got[2], 1); T.near(got[3], 0)
        got = run(shader.program, { 0.25, 0.2, 0.75, 1 }, { 1, 1, 1, 0.5 })
        T.near(got[1], 0.25); T.near(got[2], 0.2); T.near(got[3], 0.75); T.near(got[4], 0.5)
    end)
    T.it("tells what the vertex colour does to each channel", function()
        local function follow(body) return table.concat(compile(effect(body)).program.follow, " ") end
        T.eq(follow("return Texel(tex, uv) * color;"), "color color color color")
        T.eq(follow("return Texel(tex, uv);"), "fixed fixed fixed fixed")
        T.eq(follow("vec4 p = Texel(tex, uv) * color; return vec4(p.rgb + 0.5, p.a);"), "mixed mixed mixed color")
        T.eq(follow("return (Texel(tex, uv) * color).grba;"), "mixed mixed color color")
        T.eq(follow("vec4 p = Texel(tex, uv); return p.a > 0.5 ? p * color : vec4(0.0);"), "color color color color")
    end)
    T.it("computes beforehand what is the same for every pixel", function()
        local program = compile("uniform float a;\n" .. effect("float b = sin(a) * 2.0; return Texel(tex, uv) * (b + cos(0.0));")).program
        T.eq(#program.once / 5, 3); T.eq(#program.each / 5, 4)
    end)
    T.it("marks discard, and gives what is discarded no alpha", function()
        local program = compile(effect("vec4 p = Texel(tex, uv); if (p.a < 0.5) discard; return p;")).program
        T.eq(program.discards, true)
        T.eq(run(program, { 1, 1, 1, 0.25 }, { 1, 1, 1, 1 })[4], 0); T.eq(run(program, { 1, 1, 1, 0.75 }, { 1, 1, 1, 1 })[4], 0.75)
        T.eq(compile(effect("return color;")).program.discards, false)
    end)
    T.it("lists uniforms and whether they are used", function()
        local uniforms = compile("extern mat3 m; uniform vec2 list[4]; uniform Image other; extern number idle;\n"
            .. effect("return vec4(m * vec3(list[2], 1.0), Texel(other, color.rg).a);")).uniforms
        T.eq(uniforms.m.slot, 4); T.eq(uniforms.m.size, 9); T.eq(uniforms.m.columns, 3)
        T.eq(uniforms.list.slot, 13); T.eq(uniforms.list.count, 4); T.eq(uniforms.other.image, 0)
        T.eq(uniforms.idle.used, nil); T.eq(uniforms.list.used, true)
    end)
    T.it("says why a shader cannot run, instead of raising", function()
        for code, why in pairs({
            [effect("return vec4(uv, 0.0, 1.0);")] = "position", [effect("return Texel(tex, screen);")] = "computed place", [effect("return colour;")] = "'colour' is not declared",
            [effect("return vec3(1.0) + vec2(1.0);")] = "do not go together", ["#if 1\nvoid"] = "a name expected", [""] = "there is no effect()",
            ["float f(float x) { return f(x); }" .. effect("return color * f(1.0);")] = "call themselves", [effect("while (true) color.r += 0.1; return color;")] = "too long",
            ["\"\1"] = "is not understood",
        }) do
            local shader = compile(code)
            T.eq(shader.program, nil); T.ok(tostring(shader.reason):find(why, 1, true), tostring(shader.reason))
        end
    end)
    T.it("a branch that depends on the position does not matter where its result is not used", function()
        T.ok(compile(effect("float wave = sin(screen.y); vec4 p = Texel(tex, uv + vec2(wave, 0.0)); return p;")).program)
    end)
end)
io.write("\n=== GLSL ===\n")
return T.summary()
