-- Pixel shaders that change colours, for a backend without programmable hardware. A shader that takes the pixel of the texture, the colour and
-- its uniforms, and nothing that depends on the position, is a function from one colour to another: the backend can run it once for
-- every colour of a palette.
--
-- lv1lua.core.compileShader(code) returns { uniforms = , program = , reason = }:
--   uniforms   by name: { slot =, size =, count =, columns = (matrices), image = (number of the image, from 0), used = }; nil when the
--              source could not be read
--   effect     the source has an effect()
--   program    nil when the shader needs more than colours; reason says why. Otherwise
--     scalars    the first values of the numbers that are the same for every pixel: [1] to [4] the colour, then uniforms and constants
--     registers  how many numbers differ from pixel to pixel; the first four are the pixel of the texture
--     once, each lists of operations, five numbers each: operation (OPS), result, a, b, c. `once` runs before `each`, on scalars only.
--                An operand below #scalars is a scalar, others are registers.
--     out        the operands of red, green, blue and alpha
--     follow     for red to alpha: "color" when the result is the vertex colour times something, "fixed" when the colour does not matter,
--                "mixed" otherwise
--     discards   some pixels are not drawn; their alpha is 0
--     images     how many other images are read
--     uniforms   how many of the scalars after the colour are uniforms
-- The pixel next to the one that is drawn is taken to be the same: a displaced picture is drawn in place, an outline is left out.

lv1lua.core = lv1lua.core or {}

local floor, abs, max, min = math.floor, math.abs, math.max, math.min
local concat = table.concat

local OPS = { "add", "sub", "mul", "div", "min", "max", "pow", "lt", "le", "eq", "sel", "floor", "abs", "sign", "sqrt", "exp", "log", "sin", "cos",
    "tan", "asin", "acos", "atan", "atan2", "tex", "ch" }
local OP = {}
for i, name in ipairs(OPS) do OP[name] = i - 1 end
lv1lua.core.shaderOps = OP

local MOST_REGISTERS, MOST_OPS, MOST_TURNS = 120, 1500, 128

---@return any
local function fail(...) error({ reason = string.format(...) }, 0) end

-- ── source to tokens ─────────────────────────────────────────────
local function number_value(text)
    local digits = text:gsub("[fFuUlL]+$", "")
    if text:match("^0[xX]") then digits = text:gsub("[uU]$", "") end
    return tonumber(digits)
end
-- a list of { kind, text }: "name", "number", "op"
local function tokens_of(line, out)
    local at = 1
    while true do
        at = line:match("^%s*()", at)
        if at > #line then return out end
        local text = line:match("^[%a_][%w_]*", at)
        local kind = "name"
        if not text then
            kind = "number"
            text = line:match("^0[xX]%x+[uU]?", at) or line:match("^%d+%.?%d*[eE][+-]?%d+[fF]?", at) or line:match("^%.%d+[eE][+-]?%d+[fF]?", at)
                or line:match("^%d+%.?%d*[fFuU]?", at) or line:match("^%.%d+[fF]?", at)
        end
        if not text then
            kind = "op"
            local two = line:sub(at, at + 1)
            text = line:match("^[%+%-%*/<>=!]=", at) or (two == "&&" or two == "||" or two == "^^" or two == "++" or two == "--") and two
                or line:match("^[%+%-%*/%%<>=!%(%){}%[%],;:%?%.]", at) or fail("'%s' is not understood", line:sub(at, at))
        end
        out[#out + 1] = { kind, text }
        at = at + #text
    end
end

local function expand(list, macros, hidden)
    local out, i = {}, 1
    while i <= #list do
        local token = list[i]
        local macro = token[1] == "name" and not (hidden and hidden[token[2]]) and macros[token[2]]
        if macro and macro.params and not (list[i + 1] and list[i + 1][2] == "(") then macro = nil end
        if not macro then out[#out + 1] = token
        else
            local body, args = macro.body, nil
            if macro.params then
                args = { {} }
                local depth = 0
                i = i + 1
                repeat
                    local t = list[i] or fail("')' is missing after %s", token[2])
                    if t[2] == "(" then depth = depth + 1 elseif t[2] == ")" then depth = depth - 1 end
                    if t[2] == "," and depth == 1 then args[#args + 1] = {}
                    elseif depth > 1 or depth == 1 and t[2] ~= "(" then table.insert(args[#args], t) end
                    i = i + 1
                until depth == 0
                i = i - 1
                body = {}
                for _, t in ipairs(macro.body) do
                    local index = t[1] == "name" and macro.params[t[2]]
                    if index then for _, a in ipairs(args[index] or {}) do body[#body + 1] = a end else body[#body + 1] = t end
                end
            end
            local inside = { [token[2]] = true }
            for name in pairs(hidden or {}) do inside[name] = true end
            for _, t in ipairs(expand(body, macros, inside)) do out[#out + 1] = t end
        end
        i = i + 1
    end
    return out
end

-- the value of an #if: numbers, defined(), and the operators of C
local function condition(text, macros)
    text = text:gsub("defined%s*%(%s*([%w_]+)%s*%)", function(name) return macros[name] and " 1 " or " 0 " end)
        :gsub("defined%s+([%w_]+)", function(name) return macros[name] and " 1 " or " 0 " end)
    local list = expand(tokens_of(text, {}), macros)
    local at = 1
    local LEVELS = { { "||" }, { "&&" }, { "==", "!=" }, { "<", ">", "<=", ">=" }, { "+", "-" }, { "*", "/" } }
    local binary
    local function unary()
        local t = list[at] or fail("#if without a condition")
        at = at + 1
        if t[2] == "!" then return unary() == 0 and 1 or 0 elseif t[2] == "-" then return -unary() end
        if t[2] == "(" then local v = binary(1); at = at + 1; return v end
        return t[1] == "number" and number_value(t[2]) or 0
    end
    function binary(level)
        if level > #LEVELS then return unary() end
        local a = binary(level + 1)
        while list[at] do
            local op
            for _, name in ipairs(LEVELS[level]) do if list[at][2] == name then op = name end end
            if not op then return a end
            at = at + 1
            local b = binary(level + 1)
            local truth
            if op == "+" then a = a + b elseif op == "-" then a = a - b elseif op == "*" then a = a * b elseif op == "/" then a = a / b
            elseif op == "||" then truth = a ~= 0 or b ~= 0 elseif op == "&&" then truth = a ~= 0 and b ~= 0
            elseif op == "==" then truth = a == b elseif op == "!=" then truth = a ~= b elseif op == "<" then truth = a < b
            elseif op == ">" then truth = a > b elseif op == "<=" then truth = a <= b else truth = a >= b end
            if truth ~= nil then a = truth and 1 or 0 end
        end
        return a
    end
    return binary(1) ~= 0
end

local function preprocess(code)
    code = code:gsub("\r\n?", "\n"):gsub("\\\n", " "):gsub("/%*.-%*/", " "):gsub("//[^\n]*", "")
    local one = { body = { { "number", "1" } } }
    local macros = { PIXEL = one, LOVE_HIGHP_OR_MEDIUMP = { body = {} }, __VERSION__ = { body = { { "number", "120" } } } }
    local out, stack, pending, on = {}, {}, {}, true
    -- a macro call may go on over several lines, so the lines between two directives are expanded together
    local function finish()
        for _, t in ipairs(expand(pending, macros)) do out[#out + 1] = t end
        pending = {}
    end
    for line in (code .. "\n"):gmatch("(.-)\n") do
        local word, rest = line:match("^%s*#%s*(%a*)%s*(.-)%s*$")
        if not word then if on then tokens_of(line, pending) end
        else
            finish()
            if word == "if" or word == "ifdef" or word == "ifndef" then
                local truth = false
                if on then
                    if word == "if" then truth = condition(rest, macros) else truth = (macros[rest:match("^[%w_]+")] ~= nil) == (word == "ifdef") end
                end
                stack[#stack + 1] = { outer = on, taken = truth }
                on = on and truth
            elseif word == "elif" or word == "else" then
                local top = stack[#stack] or fail("#%s without #if", word)
                on = top.outer and not top.taken and (word == "else" or condition(rest, macros))
                top.taken = top.taken or on
            elseif word == "endif" then
                on = (table.remove(stack) or fail("#endif without #if")).outer
            elseif on and word == "define" then
                local name, params, body = rest:match("^([%w_]+)%(([^)]*)%)(.*)$")
                if name then
                    local index, n = {}, 0
                    for param in params:gmatch("[%w_]+") do n = n + 1; index[param] = n end
                    params = index
                else name, body = rest:match("^([%w_]+)(.*)$") end
                macros[name or fail("#define without a name")] = { params = params, body = tokens_of(body, {}) }
            elseif on and word == "undef" then macros[rest] = nil
            elseif on and word == "error" then fail("#error %s", rest) end
        end
    end
    finish()
    return out
end

-- ── types ────────────────────────────────────────────────────────
-- base, how many numbers, and for a matrix the numbers of a column (all are square)
local TYPES = { void = { "void", 0 }, float = { "float", 1 }, int = { "int", 1 }, bool = { "bool", 1 }, sampler2D = { "image", 0 }, other_image = { "image", 0 } }
for n = 2, 4 do
    TYPES["vec" .. n], TYPES["ivec" .. n], TYPES["bvec" .. n] = { "float", n }, { "int", n }, { "bool", n }
    TYPES["mat" .. n] = { "float", n * n, n }
end
local ALIASES = { number = "float", Image = "sampler2D", uint = "int", uvec2 = "ivec2", uvec3 = "ivec3", uvec4 = "ivec4", double = "float",
    mat2x2 = "mat2", mat3x3 = "mat3", mat4x4 = "mat4", ArrayImage = "other_image", CubeImage = "other_image", VolumeImage = "other_image",
    sampler2DArray = "other_image", samplerCube = "other_image", sampler3D = "other_image" }
local PREFIX = { float = "vec", int = "ivec", bool = "bvec" }
local function type_of(base, n) return n == 1 and base or PREFIX[base] .. n end
local QUALIFIERS = { const = true, uniform = true, extern = true, varying = true, attribute = true, ["in"] = true, out = true, inout = true,
    highp = true, mediump = true, lowp = true, flat = true, smooth = true, precise = true, invariant = true, centroid = true }

-- ── tokens to a tree ─────────────────────────────────────────────
local BINARY = { ["||"] = 1, ["^^"] = 2, ["&&"] = 3, ["=="] = 4, ["!="] = 4, ["<"] = 5, [">"] = 5, ["<="] = 5, [">="] = 5, ["+"] = 6, ["-"] = 6,
    ["*"] = 7, ["/"] = 7, ["%"] = 7 }
local ASSIGN = { ["="] = true, ["+="] = "+", ["-="] = "-", ["*="] = "*", ["/="] = "/" }

local function parse(list)
    local at = 1
    local expression, assignment, statement
    local function peek(text) local t = list[at]; return t ~= nil and t[2] == text end
    local function accept(text) if peek(text) then at = at + 1; return true end return false end
    local function expect(text)
        if not accept(text) then fail("'%s' expected near '%s'", text, list[at] and list[at][2] or "the end") end
    end
    local function name()
        local t = list[at]
        if not t or t[1] ~= "name" then fail("a name expected near '%s'", t and t[2] or "the end") end
        at = at + 1
        return t[2]
    end
    local function type_name()
        local t = list[at]
        if not t or t[1] ~= "name" then return nil end
        local real = ALIASES[t[2]] or t[2]
        return TYPES[real] and real or nil
    end
    local function primary()
        local t = list[at] or fail("the source ends too early")
        at = at + 1
        if t[1] == "number" then
            local whole = not t[2]:find("[%.fF]") and not t[2]:find("[eE]") or t[2]:find("^0[xX]")
            return { "number", number_value(t[2]) or fail("'%s' is no number", t[2]), whole and "int" or "float" }
        end
        if t[2] == "(" then local e = expression(); expect(")"); return e end
        if t[1] ~= "name" then fail("'%s' is not expected", t[2]) end
        if t[2] == "true" or t[2] == "false" then return { "number", t[2] == "true" and 1 or 0, "bool" } end
        local word = ALIASES[t[2]] or t[2]
        local count
        if TYPES[word] and peek("[") then
            at = at + 1
            count = peek("]") and "any" or assignment()
            expect("]")
        end
        if accept("(") then
            local args = {}
            if list[at] and list[at][2] == "void" and list[at + 1][2] == ")" then at = at + 1 end
            while not accept(")") do args[#args + 1] = assignment(); if not peek(")") then expect(",") end end
            return { count and "array" or "call", word, args }
        end
        return { "name", t[2] }
    end
    local function postfix()
        local e = primary()
        while true do
            if accept(".") then
                e = { "field", e, name() }
                if e[3] == "length" and accept("(") then expect(")"); e = { "length", e[2] } end
            elseif accept("[") then e = { "index", e, expression() }; expect("]")
            elseif accept("++") then e = { "step", e, "+", true }
            elseif accept("--") then e = { "step", e, "-", true }
            else return e end
        end
    end
    local function unary()
        for _, op in ipairs({ "-", "+", "!" }) do if accept(op) then return { "unary", op, unary() } end end
        if accept("++") then return { "step", unary(), "+" } elseif accept("--") then return { "step", unary(), "-" } end
        return postfix()
    end
    local function binary(level)
        local a = unary()
        while true do
            local op = list[at] and list[at][1] == "op" and list[at][2]
            local own = BINARY[op]
            if not own or own < level then return a end
            at = at + 1
            a = { "binary", op, a, binary(own + 1) }
        end
    end
    function assignment()
        local a = binary(1)
        if accept("?") then
            local yes = assignment()
            expect(":")
            return { "choose", a, yes, assignment() }
        end
        local op = list[at] and ASSIGN[list[at][2]]
        if not op then return a end
        at = at + 1
        return { "assign", a, assignment(), op ~= true and op or nil }
    end
    function expression()
        local e = assignment()
        while accept(",") do e = { "comma", e, assignment() } end
        return e
    end
    local function qualifiers()
        local found = {}
        while list[at] do
            local word = list[at][2]
            if word == "layout" then
                at = at + 1
                expect("(")
                while not accept(")") do at = at + 1; if not list[at] then fail("')' is missing after layout") end end
            elseif QUALIFIERS[word] then found[word] = true; at = at + 1
            else break end
        end
        return found
    end
    -- float a = 1.0, b[3]; the type is read already
    local function declarators(kind, q, first)
        local out, shared = { "declare" }, nil
        if accept("[") then shared = assignment(); expect("]") end
        repeat
            local d = { name = first or name(), type = kind, q = q, count = shared }
            first = nil
            if accept("[") then d.count = peek("]") and "any" or assignment(); expect("]") end
            if accept("=") then d.value = assignment() end
            out[#out + 1] = d
        until not accept(",")
        expect(";")
        return out
    end
    local function block()
        local out = { "block" }
        while not accept("}") do
            if not list[at] then fail("'}' is missing") end
            out[#out + 1] = statement()
        end
        return out
    end
    function statement()
        if accept("{") then return block() end
        if accept(";") then return { "block" } end
        if accept("if") then
            expect("(")
            local s = { "if", expression() }
            expect(")")
            s[3] = statement()
            if accept("else") then s[4] = statement() end
            return s
        elseif accept("for") then
            expect("(")
            local s = { "for", statement() }
            s[3] = not peek(";") and expression() or { "number", 1, "bool" }
            expect(";")
            s[4] = not peek(")") and expression() or nil
            expect(")")
            s[5] = statement()
            return s
        elseif accept("while") then
            expect("(")
            local s = { "for", { "block" }, expression() }
            expect(")")
            s[5] = statement()
            return s
        elseif accept("do") then
            local body = statement()
            expect("while"); expect("(")
            local s = { "for", { "block" }, expression(), nil, body, true }
            expect(")"); expect(";")
            return s
        elseif accept("return") then
            local s = { "return", not peek(";") and expression() or nil }
            expect(";")
            return s
        end
        for _, word in ipairs({ "break", "continue", "discard" }) do if accept(word) then expect(";"); return { word } end end
        if peek("struct") then fail("structures are not supported") end
        local start = at
        local q = qualifiers()
        local kind = type_name()
        local after = list[at + 1]
        if kind and after and (after[1] == "name" or after[2] == "[" and list[at + 3] and list[at + 4] and list[at + 3][2] == "]" and list[at + 4][1] == "name") then
            at = at + 1
            return declarators(kind, q)
        end
        at = start
        local s = { "do", expression() }
        expect(";")
        return s
    end

    local globals, functions = {}, {}
    while list[at] do
        if accept(";") then -- nothing
        elseif accept("precision") then while not accept(";") do at = at + 1; if not list[at] then fail("';' is missing after precision") end end
        elseif peek("struct") then fail("structures are not supported")
        else
            local q = qualifiers()
            local kind = type_name() or fail("'%s' is no type", list[at] and list[at][2] or "")
            at = at + 1
            if peek("[") then globals[#globals + 1] = declarators(kind, q)
            else
                local word = name()
                if accept("(") then
                    local f = { name = word, type = kind, params = {} }
                    if peek("void") then at = at + 1 end
                    while not accept(")") do
                        local pq = qualifiers()
                        local p = { q = pq, type = type_name() or fail("'%s' is no type", list[at] and list[at][2] or "") }
                        at = at + 1
                        if list[at] and list[at][1] == "name" then p.name = name() end
                        if accept("[") then p.count = assignment(); expect("]") end
                        f.params[#f.params + 1] = p
                        if not peek(")") then expect(",") end
                    end
                    if not accept(";") then
                        expect("{")
                        f.body = block()
                        functions[word] = functions[word] or {}
                        table.insert(functions[word], f)
                    end
                else globals[#globals + 1] = declarators(kind, q, word) end
            end
        end
    end
    return globals, functions
end

-- ── the tree to operations ───────────────────────────────────────
-- Every number the shader works with is a node. Statements run here, on nodes: loops are unrolled, functions put in place, and both sides
-- of an `if` run, with a choice between their results. Node kinds: "const", "color", "uniform", "pixel", "place" (depends on the position)
-- and "op". `each`: it differs from pixel to pixel. `follows`: 0, the channel of the vertex colour it is a multiple of, or "mixed".
local FOLD = {
    add = function(a, b) return a + b end, sub = function(a, b) return a - b end, mul = function(a, b) return a * b end,
    div = function(a, b) if b == 0 then return 0 end return a / b end,
    min = function(a, b) return min(a, b) end, max = function(a, b) return max(a, b) end,
    pow = function(a, b) if a < 0 or a == 0 and b <= 0 then return 0 end return a ^ b end,
    lt = function(a, b) return a < b and 1 or 0 end, le = function(a, b) return a <= b and 1 or 0 end, eq = function(a, b) return a == b and 1 or 0 end,
    sel = function(c, a, b) if c ~= 0 then return a end return b end, floor = floor, abs = abs,
    sign = function(a) return a > 0 and 1 or a < 0 and -1 or 0 end, sqrt = function(a) return a > 0 and math.sqrt(a) or 0 end, exp = function(a) return math.exp(a) end,
    log = function(a) return a > 0 and math.log(a) or 0 end, sin = math.sin, cos = math.cos, tan = math.tan,
    asin = function(a) return math.asin(max(-1, min(1, a))) end, acos = function(a) return math.acos(max(-1, min(1, a))) end,
    atan = function(a) return math.atan(a) end, atan2 = function(a, b) return (math.atan2 or math.atan)(a, b) end,
}
lv1lua.core.shaderFold = FOLD

local function build(globals, functions, uniforms)
    local count, seen, consts = 0, {}, {}
    local function node(n) count = count + 1; n.id = count; return n end
    local function const(v)
        local n = consts[v]
        if not n then n = node({ kind = "const", value = v, follows = 0 }); consts[v] = n end
        return n
    end
    local ZERO, ONE = const(0), const(1)
    local PLACE, PLACE_UV = node({ kind = "place", follows = 0 }), node({ kind = "place", uv = true, follows = 0 })

    local function follows(op, a, b, c)
        if op == "sel" then
            if a.follows ~= 0 then return "mixed" end
            return (b == ZERO or b.follows == c.follows) and c.follows or c == ZERO and b.follows or "mixed"
        end
        local fa, fb = a.follows, b and b.follows or 0
        if fa == 0 and fb == 0 then return 0 end
        if op == "mul" and (fa == 0 or fb == 0) then return fa == 0 and fb or fa end
        if op == "div" and fb == 0 then return fa end
        if (op == "add" or op == "sub") and fa == fb then return fa end
        return "mixed"
    end
    local function make(op, a, b, c)
        if a.kind == "const" and (not b or b.kind == "const") and (not c or c.kind == "const") and FOLD[op] then
            local v = FOLD[op](a.value, b and b.value, c and c.value)
            if v ~= v or v == 1 / 0 or v == -1 / 0 then v = 0 end
            return const(v)
        end
        if op == "add" then if a == ZERO then return b elseif b == ZERO then return a end
        elseif op == "sub" and b == ZERO then return a
        elseif op == "mul" then
            if a == ZERO or b == ZERO then return ZERO elseif a == ONE then return b elseif b == ONE then return a end
        elseif op == "div" and b == ONE then return a
        elseif op == "sel" then
            if a.kind == "const" then return a ~= ZERO and b or c end
            if b == c then return b end
        elseif (op == "min" or op == "max") and a == b then return a end
        if a.kind == "place" or b and b.kind == "place" or c and c.kind == "place" then
            return (a.uv or b and b.uv or c and c.uv) and PLACE_UV or PLACE
        end
        local key = op .. " " .. a.id .. " " .. (b and b.id or "") .. " " .. (c and c.id or "")
        local n = seen[key]
        if n then return n end
        n = node({ kind = "op", op = op, a = a, b = b, c = c, each = a.each or b and b.each or c and c.each or false, follows = follows(op, a, b, c) })
        seen[key] = n
        return n
    end
    local function negate(a) return make("sub", ZERO, a) end
    local function no(a) return make("sub", ONE, a) end
    local function both(a, b) return make("mul", a, b) end
    local function either(a, b) return make("max", a, b) end
    local function whole(a) return make("mul", make("sign", a), make("floor", make("abs", a))) end

    local PIXEL, COLOR = { type = "vec4" }, { type = "vec4" }
    for i = 1, 4 do
        PIXEL[i] = node({ kind = "pixel", index = i - 1, each = true, follows = 0 })
        COLOR[i] = node({ kind = "color", index = i - 1, follows = i })
    end

    -- A value is { type =, count = (arrays), nodes... }. A variable holds one, and assigning makes a new one, so that a snapshot is cheap.
    local variables, scope, turns = {}, {}, 0
    local function size_of(kind) return TYPES[kind][2] end
    local function zero(kind, n)
        local v = { type = kind, count = n }
        for i = 1, size_of(kind) * (n or 1) do v[i] = ZERO end
        return v
    end
    local function declare(word, value)
        local var = { value = value }
        variables[#variables + 1] = var
        if word then scope[word] = var end
        return var
    end
    local function within(fn)
        local outer, kept = scope, #variables
        scope = setmetatable({}, { __index = outer })
        fn()
        scope = outer
        for i = #variables, kept + 1, -1 do variables[i] = nil end
    end
    local function pick(cond, a, b)
        if a == b then return a end
        local out = { type = a.type, count = a.count, image = a.image }
        for i = 1, #a do out[i] = make("sel", cond, a[i], b[i]) end
        return out
    end
    local function branch(cond, yes, other)
        if cond.kind == "const" then
            if cond ~= ZERO then within(yes) elseif other then within(other) end
            return
        end
        local before, n = {}, #variables
        for i = 1, n do before[i] = variables[i].value end
        within(yes)
        local after = {}
        for i = 1, n do after[i] = variables[i].value; variables[i].value = before[i] end
        if other then within(other) end
        for i = 1, n do variables[i].value = pick(cond, after[i], variables[i].value) end
    end

    local function convert(v, kind)
        if v.type == kind then return v end
        local from, to = TYPES[v.type], TYPES[kind]
        if from[2] ~= to[2] or from[3] ~= to[3] then fail("a %s is used as a %s", v.type, kind) end
        local out = { type = kind, count = v.count }
        for i = 1, #v do
            if to[1] == "bool" and from[1] ~= "bool" then out[i] = no(make("eq", v[i], ZERO))
            elseif to[1] == "int" and from[1] == "float" then out[i] = whole(v[i])
            else out[i] = v[i] end
        end
        return out
    end
    local function map(kind, op, a, b, c)
        local n = size_of(kind)
        local out = { type = kind }
        for i = 1, n do out[i] = make(op, a[#a == 1 and 1 or i], b and b[#b == 1 and 1 or i], c and c[#c == 1 and 1 or i]) end
        return out
    end
    local function larger(a, b)
        local kind = #b > #a and b.type or a.type
        local base = (TYPES[a.type][1] == "float" or TYPES[b.type][1] == "float") and "float" or TYPES[kind][1]
        if #a ~= #b and #a ~= 1 and #b ~= 1 then fail("a %s and a %s do not go together", a.type, b.type) end
        return TYPES[kind][3] and kind or type_of(base, size_of(kind))
    end
    local function dot(a, b)
        local sum = ZERO
        for i = 1, #a do sum = make("add", sum, make("mul", a[i], b[i])) end
        return sum
    end
    local function multiply(a, b)
        local ca, cb = TYPES[a.type][3], TYPES[b.type][3]
        if #a == 1 or #b == 1 or not ca and not cb then return map(larger(a, b), "mul", a, b) end
        local n = ca or cb
        local out = { type = ca and cb and a.type or "vec" .. n }
        local rows, columns = ca and n or 1, cb and n or 1
        if (ca or #a) ~= (cb or #b) then fail("a %s and a %s do not go together", a.type, b.type) end
        for column = 1, columns do
            for row = 1, rows do
                local sum = ZERO
                for k = 1, n do
                    local left = ca and a[(k - 1) * n + row] or a[k]
                    sum = make("add", sum, make("mul", left, b[(column - 1) * n + k]))
                end
                out[#out + 1] = sum
            end
        end
        return out
    end
    local function arithmetic(op, a, b)
        if op == "*" then return multiply(a, b) end
        local kind = larger(a, b)
        if op == "+" then return map(kind, "add", a, b) elseif op == "-" then return map(kind, "sub", a, b) end
        local divided = map(kind, "div", a, b)
        if TYPES[kind][1] == "int" then for i = 1, #divided do divided[i] = whole(divided[i]) end end
        if op == "/" then return divided end
        return map(kind, "sub", a, map(kind, "mul", b, divided))   -- %
    end
    local function scalar(v) return { type = "float", v } end
    local function truth(v) if #v ~= 1 then fail("a condition cannot be a %s", v.type) end return v[1] end

    local evaluate, assign, call

    local SWIZZLE = { x = 1, y = 2, z = 3, w = 4, r = 1, g = 2, b = 3, a = 4, s = 1, t = 2, p = 3, q = 4 }
    local function swizzle(kind, word)
        local base, n, columns = TYPES[kind][1], TYPES[kind][2], TYPES[kind][3]
        local out = {}
        for letter in word:gmatch(".") do
            local i = SWIZZLE[letter]
            if not i or i > n or columns or #out == 4 then fail("a %s has no .%s", kind, word) end
            out[#out + 1] = i
        end
        return out, type_of(base, #out)
    end
    -- what one index into a value gives: its type and how many numbers it has
    local function element(v)
        if v.count then return v.type, size_of(v.type), v.count end
        local base, n, columns = TYPES[v.type][1], TYPES[v.type][2], TYPES[v.type][3]
        if columns then return "vec" .. columns, columns, columns end
        if n < 2 then fail("a %s has no elements", v.type) end
        return base, 1, n
    end
    local function index_value(v, i)
        local kind, n, most = element(v)
        local out = { type = kind }
        if i.kind == "const" then
            local at = max(0, min(most - 1, floor(i.value)))
            for k = 1, n do out[k] = v[at * n + k] end
            return out
        end
        for k = 1, n do
            local found = v[(most - 1) * n + k]
            for at = most - 2, 0, -1 do found = make("sel", make("eq", i, const(at)), v[at * n + k], found) end
            out[k] = found
        end
        return out
    end
    -- the variable an expression names, which of its numbers, and their type
    local function place(e)
        if e[1] == "name" then
            local var = scope[e[2]] or fail("'%s' is not declared", e[2])
            if var.fixed then fail("'%s' cannot be written to", e[2]) end
            local all = {}
            for i = 1, #var.value do all[i] = i end
            return var, all, var.value.type, var.value.count
        elseif e[1] == "field" or e[1] == "index" then
            local var, numbers, kind, n = place(e[2])
            local picked, result = {}, nil
            if e[1] == "field" then
                local letters
                letters, result = swizzle(kind, e[3])
                for i, k in ipairs(letters) do picked[i] = numbers[k] end
            else
                local i = evaluate(e[3])[1]
                if i.kind ~= "const" then fail("writing to an element that is not known beforehand") end
                local step, most
                result, step, most = element({ type = kind, count = n })
                local at = max(0, min(most - 1, floor(i.value)))
                for k = 1, step do picked[k] = numbers[at * step + k] end
            end
            return var, picked, result
        end
        fail("this cannot be written to")
    end
    function assign(e, value)
        local var, numbers, kind, n = place(e)
        value = convert(value, kind)
        if #value ~= #numbers or value.count ~= n then fail("an assignment of the wrong size") end
        local new = { type = var.value.type, count = var.value.count }
        for i = 1, #var.value do new[i] = var.value[i] end
        for i, k in ipairs(numbers) do new[k] = value[i] end
        var.value = new
        return value
    end

    -- ── functions of GLSL
    local B = {}
    local function each(op) return function(a) return map(a.type, op, a) end end
    for _, op in ipairs({ "floor", "abs", "sign", "sqrt", "exp", "log", "sin", "cos", "tan", "asin", "acos" }) do B[op] = each(op) end
    function B.atan(a, b) return map(a.type, b and "atan2" or "atan", a, b) end
    function B.ceil(a) return map(a.type, "sub", { ZERO }, map(a.type, "floor", map(a.type, "sub", { ZERO }, a))) end
    function B.trunc(a) return map(a.type, "mul", B.sign(a), B.floor(B.abs(a))) end
    function B.round(a) return B.floor(map(a.type, "add", a, { const(0.5) })) end
    B.roundEven = B.round
    function B.fract(a) return map(a.type, "sub", a, B.floor(a)) end
    function B.mod(a, b) return map(a.type, "sub", a, map(a.type, "mul", b, B.floor(map(a.type, "div", a, b)))) end
    function B.min(a, b) return map(larger(a, b), "min", a, b) end
    function B.max(a, b) return map(larger(a, b), "max", a, b) end
    function B.clamp(a, low, high) return map(a.type, "min", map(a.type, "max", a, low), high) end
    function B.mix(a, b, t)
        if TYPES[t.type][1] == "bool" then return map(a.type, "sel", t, b, a) end
        return map(a.type, "add", map(a.type, "mul", a, map(t.type, "sub", { ONE }, t)), map(a.type, "mul", b, t))
    end
    function B.step(edge, a) return map(a.type, "le", edge, a) end
    function B.smoothstep(low, high, a)
        local t = B.clamp(map(a.type, "div", map(a.type, "sub", a, low), map(larger(high, low), "sub", high, low)), { type = "float", ZERO }, { type = "float", ONE })
        return map(a.type, "mul", map(a.type, "mul", t, t), map(a.type, "sub", { const(3) }, map(a.type, "mul", { const(2) }, t)))
    end
    function B.pow(a, b) return map(a.type, "pow", a, b) end
    function B.exp2(a) return map(a.type, "pow", { const(2) }, a) end
    function B.log2(a) return map(a.type, "div", B.log(a), { const(math.log(2)) }) end
    function B.inversesqrt(a) return map(a.type, "div", { ONE }, B.sqrt(a)) end
    function B.radians(a) return map(a.type, "mul", a, { const(math.pi / 180) }) end
    function B.degrees(a) return map(a.type, "mul", a, { const(180 / math.pi) }) end
    function B.dot(a, b) return scalar(dot(a, b)) end
    function B.length(a) return scalar(make("sqrt", dot(a, a))) end
    function B.distance(a, b) return B.length(map(a.type, "sub", a, b)) end
    function B.normalize(a) return map(a.type, "div", a, B.length(a)) end
    function B.cross(a, b)
        local out = { type = "vec3" }
        for i = 1, 3 do
            local j, k = i % 3 + 1, (i + 1) % 3 + 1
            out[i] = make("sub", make("mul", a[j], b[k]), make("mul", a[k], b[j]))
        end
        return out
    end
    function B.reflect(a, n) return map(a.type, "sub", a, map(a.type, "mul", n, { make("mul", const(2), dot(a, n)) })) end
    function B.transpose(a)
        local out, n = { type = a.type }, TYPES[a.type][3]
        for column = 1, n do for row = 1, n do out[(column - 1) * n + row] = a[(row - 1) * n + column] end end
        return out
    end
    function B.matrixCompMult(a, b) return map(a.type, "mul", a, b) end
    local function compare(op, swap, inverse)
        return function(a, b)
            if swap then a, b = b, a end
            local out = map(type_of("bool", #a), op, a, b)
            if inverse then for i = 1, #out do out[i] = no(out[i]) end end
            return out
        end
    end
    B.lessThan, B.lessThanEqual = compare("lt"), compare("le")
    B.greaterThan, B.greaterThanEqual = compare("lt", true), compare("le", true)
    B.equal, B.notEqual = compare("eq"), compare("eq", false, true)
    function B.any(a) local r = ZERO; for i = 1, #a do r = either(r, a[i]) end return { type = "bool", r } end
    function B.all(a) local r = ONE; for i = 1, #a do r = both(r, a[i]) end return { type = "bool", r } end
    B["not"] = function(a) return map(a.type, "sub", { ONE }, a) end
    -- colours are not corrected for gamma here
    for _, word in ipairs({ "gammaToLinear", "gammaToLinearPrecise", "gammaToLinearFast", "linearToGamma", "linearToGammaPrecise", "linearToGammaFast",
        "gammaCorrectColor", "unGammaCorrectColor" }) do B[word] = function(a) return a end end
    for _, word in ipairs({ "dFdx", "dFdy", "fwidth" }) do B[word] = function(a) local v = zero(a.type); for i = 1, #v do v[i] = PLACE end return v end end

    local function same_place(v) local uv = false; for i = 1, #v do uv = uv or v[i].uv end return uv end
    local function sample(image, coords)
        if not image or TYPES[image.type][1] ~= "image" then fail("Texel without an image") end
        if #coords < 2 then fail("Texel needs a vec2") end
        if image.image == "main" then
            if not same_place(coords) then fail("the pixel is read from a computed place") end
            return PIXEL
        end
        local out = { type = "vec4" }
        local u, v = coords[1], coords[2]
        if image.type ~= "sampler2D" or u.kind == "place" or v.kind == "place" then
            for i = 1, 4 do out[i] = PLACE end
            return out
        end
        local packed = make("tex", u, v, const(image.image))
        for i = 1, 4 do out[i] = make("ch", packed, const(i - 1)) end
        return out
    end
    B.Texel, B.texture2D, B.texture, B.textureLod, B.texture2DLod = sample, sample, sample, sample, sample
    B.VideoTexel = function() fail("videos are not supported") end

    local function construct(kind, args)
        local base, n, columns = TYPES[kind][1], TYPES[kind][2], TYPES[kind][3]
        local flat = {}
        if base == "image" or base == "void" then fail("a %s cannot be made", kind) end
        if columns and #args == 1 and #args[1] == 1 then
            local out = zero(kind)
            for i = 1, columns do out[(i - 1) * columns + i] = args[1][1] end
            return out
        elseif columns and #args == 1 and TYPES[args[1].type][3] then
            local out, from, k = zero(kind), args[1], TYPES[args[1].type][3]
            for c = 1, columns do for r = 1, columns do
                out[(c - 1) * columns + r] = c <= k and r <= k and from[(c - 1) * k + r] or c == r and ONE or ZERO
            end end
            return out
        end
        for _, a in ipairs(args) do
            if TYPES[a.type][1] == "image" then fail("an image is no number") end
            local v = convert(a, TYPES[a.type][3] and a.type or type_of(base, #a))
            for i = 1, #v do flat[#flat + 1] = v[i] end
        end
        if #flat == 1 then for i = 2, n do flat[i] = flat[1] end end
        if #flat < n then fail("not enough numbers for a %s", kind) end
        local out = { type = kind }
        for i = 1, n do out[i] = flat[i] end
        return out
    end

    -- ── expressions
    function evaluate(e)
        local kind = e[1]
        if kind == "number" then return { type = e[3], const(e[2]) }
        elseif kind == "name" then
            local var = scope[e[2]] or fail("'%s' is not declared", e[2])
            if var.uniform then var.uniform.used = true end
            return var.value
        elseif kind == "field" then
            local v = evaluate(e[2])
            local letters, result = swizzle(v.type, e[3])
            local out = { type = result }
            for i, k in ipairs(letters) do out[i] = v[k] end
            return out
        elseif kind == "index" then return index_value(evaluate(e[2]), evaluate(e[3])[1])
        elseif kind == "length" then return { type = "int", const(evaluate(e[2]).count or fail("length() of something that is no array")) }
        elseif kind == "unary" then
            local v = evaluate(e[3])
            if e[2] == "+" then return v elseif e[2] == "-" then return map(v.type, "sub", { ZERO }, v) end
            return { type = "bool", no(truth(v)) }
        elseif kind == "binary" then
            local op, a, b = e[2], evaluate(e[3]), evaluate(e[4])
            if op == "&&" then return { type = "bool", both(truth(a), truth(b)) }
            elseif op == "||" then return { type = "bool", either(truth(a), truth(b)) }
            elseif op == "^^" then return { type = "bool", no(make("eq", truth(a), truth(b))) }
            elseif op == "==" or op == "!=" then
                if #a ~= #b then fail("a %s and a %s do not go together", a.type, b.type) end
                local r = ONE
                for i = 1, #a do r = both(r, make("eq", a[i], b[i])) end
                return { type = "bool", op == "==" and r or no(r) }
            elseif op == "<" then return { type = "bool", make("lt", truth(a), truth(b)) }
            elseif op == ">" then return { type = "bool", make("lt", truth(b), truth(a)) }
            elseif op == "<=" then return { type = "bool", make("le", truth(a), truth(b)) }
            elseif op == ">=" then return { type = "bool", make("le", truth(b), truth(a)) } end
            return arithmetic(op, a, b)
        elseif kind == "choose" then
            local cond = truth(evaluate(e[2]))
            local a, b = evaluate(e[3]), evaluate(e[4])
            if a.type ~= b.type then local both_kind = larger(a, b); a, b = convert(a, both_kind), convert(b, both_kind) end
            return pick(cond, a, b)
        elseif kind == "assign" then
            local value = evaluate(e[3])
            if e[4] then value = arithmetic(e[4], evaluate(e[2]), value) end
            return assign(e[2], value)
        elseif kind == "step" then
            local old = evaluate(e[2])
            local new = arithmetic(e[3], old, { type = "int", ONE })
            assign(e[2], new)
            return e[4] and old or new
        elseif kind == "comma" then evaluate(e[2]); return evaluate(e[3])
        elseif kind == "array" then
            local out = { count = #e[3] }
            for _, a in ipairs(e[3]) do
                local v = convert(evaluate(a), e[2])
                for i = 1, #v do out[#out + 1] = v[i] end
            end
            out.type = e[2]
            return out
        elseif kind == "call" then return call(e[2], e[3]) end
        fail("an expression that is not supported")
    end

    -- ── statements
    local frame   -- of the function that runs: returned, result, and of its loop: left, skipped (variables of one number)
    local discarded = declare(nil, { type = "bool", ZERO })
    local function flag(node_or_nil) return { type = "bool", node_or_nil or ZERO } end
    local function stopped()
        local s = frame.returned.value[1]
        if frame.left then s = either(s, either(frame.left.value[1], frame.skipped.value[1])) end
        return s
    end
    local run
    local function run_list(list, first)
        for i = first, #list do
            run(list[i])
            local s = stopped()
            if s.kind == "const" then if s ~= ZERO then return end
            elseif i < #list then branch(no(s), function() run_list(list, i + 1) end); return end
        end
    end
    local function array_size(e, value)
        if e == nil then return value and value.count end
        if e == "any" then return value and value.count or fail("an array without a size") end
        local n = evaluate(e)[1]
        if n.kind ~= "const" then fail("an array whose size is not known") end
        return floor(n.value)
    end
    local function declaration(s)
        for i = 2, #s do
            local d = s[i]
            if TYPES[d.type][1] == "image" then fail("an image that is no uniform") end
            local value = d.value and evaluate(d.value)
            local n = array_size(d.count, value)
            if value then
                value = convert(value, d.type)
                if value.count ~= n then fail("'%s' and its value are not of one size", d.name) end
            end
            declare(d.name, value or zero(d.type, n))
        end
    end
    function run(s)
        local kind = s[1]
        if kind == "do" then evaluate(s[2])
        elseif kind == "declare" then declaration(s)
        elseif kind == "block" then within(function() run_list(s, 2) end)
        elseif kind == "if" then
            branch(truth(evaluate(s[2])), function() run(s[3]) end, s[4] and function() run(s[4]) end)
        elseif kind == "return" then
            if s[2] then frame.result.value = convert(evaluate(s[2]), frame.type) end
            frame.returned.value = flag(ONE)
        elseif kind == "discard" then discarded.value = flag(ONE); frame.returned.value = flag(ONE)
        elseif kind == "break" then (frame.left or fail("break outside a loop")).value = flag(ONE)
        elseif kind == "continue" then (frame.skipped or fail("continue outside a loop")).value = flag(ONE)
        elseif kind == "for" then
            within(function()
                run(s[2])
                local left, skipped = frame.left, frame.skipped
                frame.left, frame.skipped = declare(nil, flag()), declare(nil, flag())
                local function turn(checked)
                    turns = turns + 1
                    if turns > MOST_TURNS * 8 then fail("the loops are too long") end
                    if not checked then
                        local cond = truth(evaluate(s[3]))
                        if cond.kind ~= "const" then fail("a loop whose length is not known") end
                        if cond == ZERO then return false end
                    end
                    run(s[5])
                    frame.skipped.value = flag()
                    local over = stopped()
                    if over.kind == "const" then
                        if over ~= ZERO then return false end
                        if s[4] then evaluate(s[4]) end
                        return true
                    end
                    branch(no(over), function()
                        if s[4] then evaluate(s[4]) end
                        while turn() do end
                    end)
                    return false
                end
                local more = turn(s[6])
                while more do more = turn() end
                frame.left, frame.skipped = left, skipped
            end)
        end
    end

    local outside = scope   -- a function sees the globals, not the variables of the one that calls it
    local depth = 0
    local function call_function(f, args, places)
        depth = depth + 1
        if depth > 32 then fail("functions that call themselves") end
        local caller, outer, kept = frame, scope, #variables
        scope = setmetatable({}, { __index = outside })
        frame = { type = f.type }
        frame.returned, frame.result = declare(nil, flag()), declare(nil, f.type ~= "void" and zero(f.type) or { type = "void" })
        local params = {}
        for i, p in ipairs(f.params) do
            local value = args[i]
            if TYPES[p.type][1] ~= "image" then value = p.q.out and zero(p.type, args[i].count) or convert(value, p.type) end
            params[i] = declare(p.name, value)
        end
        run_list(f.body, 2)
        local result, changed = frame.result.value, {}
        for i, p in ipairs(f.params) do if p.q.out or p.q.inout then changed[i] = params[i].value end end
        frame, scope = caller, outer
        for i = #variables, kept + 1, -1 do variables[i] = nil end
        for i in ipairs(f.params) do if changed[i] and places then assign(places[i], changed[i]) end end
        depth = depth - 1
        return result
    end
    function call(word, list)
        local args = {}
        for i, e in ipairs(list) do args[i] = evaluate(e) end
        if functions[word] then
            local best
            for _, f in ipairs(functions[word]) do
                if #f.params == #args then
                    local fits, exact = true, true
                    for i, p in ipairs(f.params) do
                        local a, b = TYPES[args[i].type], TYPES[p.type]
                        fits = fits and a[2] == b[2] and a[3] == b[3] and (a[1] == "image") == (b[1] == "image")
                        exact = exact and args[i].type == p.type
                    end
                    if exact then best = f break end
                    if fits then best = best or f end
                end
            end
            return call_function(best or fail("no %s() takes these arguments", word), args, list)
        end
        if TYPES[word] then return construct(word, args) end
        local fn = B[word] or fail("%s() is not supported", word)
        if #args == 0 then fail("%s() without arguments", word) end
        return fn(args[1], args[2], args[3])
    end

    -- ── the globals and effect()
    local function placed(kind, node_kind) local v = { type = kind }; for i = 1, size_of(kind) do v[i] = node_kind end return v end
    local function fixed(word, value) declare(word, value).fixed = true end
    fixed("VaryingTexCoord", placed("vec4", PLACE_UV))
    fixed("VaryingColor", COLOR)
    fixed("love_PixelCoord", placed("vec2", PLACE))
    fixed("gl_FragCoord", placed("vec4", PLACE))
    fixed("love_ScreenSize", placed("vec4", PLACE))
    fixed("MainTex", { type = "sampler2D", image = "main" })
    local output = declare("love_PixelColor", placed("vec4", ONE))
    scope.gl_FragColor = output
    declare("love_Canvases", zero("vec4", 1))
    frame = { type = "void", returned = declare(nil, flag()) }

    local scalars, images = 4, 0
    for _, s in ipairs(globals) do
        for i = 2, #s do
            local d = s[i]
            if d.q.uniform or d.q.extern then
                local base, n, columns = TYPES[d.type][1], TYPES[d.type][2], TYPES[d.type][3]
                local u = uniforms[d.name] or { type = d.type }
                uniforms[d.name] = u
                if base == "image" then
                    if d.count then fail("arrays of images are not supported") end
                    if d.name ~= "MainTex" then
                        u.image = images
                        images = images + 1
                        local var = declare(d.name, { type = d.type, image = u.image })
                        var.fixed, var.uniform = true, u
                    end
                else
                    local many = array_size(d.count)
                    u.slot, u.size, u.count, u.columns = scalars, n, many, columns
                    local value = { type = d.type, count = many }
                    for k = 1, n * (many or 1) do value[k] = node({ kind = "uniform", index = scalars + k - 1, follows = 0 }) end
                    scalars = scalars + #value
                    if d.value then
                        u.default = {}
                        for k, v in ipairs(convert(evaluate(d.value), d.type)) do u.default[k] = v.value or 0 end
                    end
                    local var = declare(d.name, value)
                    var.fixed, var.uniform = true, u
                end
            elseif d.q.varying or d.q["in"] then
                if TYPES[d.type][1] == "image" then fail("an image that is no uniform") end
                local value = zero(d.type, array_size(d.count))
                for k = 1, #value do value[k] = PLACE end
                fixed(d.name, value)
            elseif d.q.out then scope[d.name] = output
            else declaration({ "declare", d }) end
        end
    end

    local effect = functions.effect and functions.effect[1] or fail("there is no effect()")
    if not effect.body then fail("effect() has no body") end
    local result
    if #effect.params == 0 then
        call_function(effect, {})
        result = output.value
    elseif #effect.params == 4 then
        result = call_function(effect, { COLOR, scope.MainTex.value, placed("vec2", PLACE_UV), placed("vec2", PLACE) })
        if effect.type ~= "vec4" then result = output.value end
    else fail("effect() with %d arguments", #effect.params) end

    -- ── what the results need, in order
    local gone = discarded.value[1]
    local program = { scalars = {}, once = {}, each = {}, out = {}, follow = {}, discards = gone ~= ZERO, images = images, uniforms = scalars - 4 }
    local values = program.scalars
    for i = 1, scalars do values[i] = 0 end
    for _, u in pairs(uniforms) do for i, v in ipairs(u.default or {}) do values[u.slot + i] = v end end
    local place_of, once, varying = {}, {}, {}
    local function need(n)
        if place_of[n] then return end
        if n.kind == "place" then fail("the result depends on the position of the pixel") end
        if n.kind == "const" then values[#values + 1] = n.value; place_of[n] = #values - 1
        elseif n.kind == "color" or n.kind == "uniform" then place_of[n] = n.index
        elseif n.kind == "pixel" then place_of[n] = true
        else
            need(n.a)
            if n.b then need(n.b) end
            if n.c then need(n.c) end
            local list = n.each and varying or once
            list[#list + 1] = n
            place_of[n] = true
        end
    end
    local out = {}
    for i = 1, 4 do
        out[i] = make("sel", gone, ZERO, result[i])
        need(out[i])
        local f = out[i].follows
        program.follow[i] = (f == 0 and out[i] ~= ZERO) and "fixed" or (f == i or f == 0) and "color" or "mixed"
    end
    if #once + #varying > MOST_OPS then fail("the shader is too long") end
    for _, n in ipairs(once) do values[#values + 1] = 0; place_of[n] = #values - 1 end
    -- a register is used again once nothing needs what it holds
    local last, free, registers, base = {}, {}, 4, #values
    for i, n in ipairs(varying) do last[n.a] = i; if n.b then last[n.b] = i end if n.c then last[n.c] = i end end
    for i = 1, 4 do last[out[i]] = #varying + 1 end
    for i = 1, 4 do place_of[PIXEL[i]] = base + i - 1 end
    for i, n in ipairs(varying) do
        local a, b, c = place_of[n.a], n.b and place_of[n.b] or 0, n.c and place_of[n.c] or 0
        for _, from in ipairs({ n.a, n.b or n.a, n.c or n.a }) do
            if from.kind == "op" and from.each and last[from] == i then free[#free + 1] = place_of[from]; last[from] = nil end
        end
        local to = table.remove(free)
        if not to then to = base + registers; registers = registers + 1 end
        place_of[n] = to
        local list = program.each
        list[#list + 1] = OP[n.op]; list[#list + 1] = to; list[#list + 1] = a; list[#list + 1] = b; list[#list + 1] = c
    end
    if registers > MOST_REGISTERS then fail("the shader keeps too many numbers at once") end
    for _, n in ipairs(once) do
        local list = program.once
        list[#list + 1] = OP[n.op]; list[#list + 1] = place_of[n]; list[#list + 1] = place_of[n.a]
        list[#list + 1] = n.b and place_of[n.b] or 0; list[#list + 1] = n.c and place_of[n.c] or 0
    end
    for i = 1, 4 do program.out[i] = place_of[out[i]] end
    program.registers = registers
    return program
end

local function guarded(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    if type(a) == "table" and a.reason then return nil, a.reason end
    return nil, tostring(a)
end

---@param code string
function lv1lua.core.compileShader(code)
    local shader = {}
    local globals, functions = guarded(function() return parse(preprocess(code)) end)
    if not globals then shader.reason = functions return shader end
    shader.uniforms, shader.effect = {}, functions.effect ~= nil
    shader.program, shader.reason = guarded(build, globals, functions, shader.uniforms)
    if not shader.program then
        -- what stopped the shader may have come before some of its uniforms
        for _, s in ipairs(globals) do
            for i = 2, #s do
                local d = s[i]
                if d.q.uniform or d.q.extern then
                    shader.uniforms[d.name] = shader.uniforms[d.name] or { type = d.type }
                    shader.uniforms[d.name].used = true
                end
            end
        end
    end
    return shader
end
