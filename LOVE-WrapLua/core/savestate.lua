-- The love.graphics state push("all") saves and the pop that ends it restores: everything but the transform, which the
-- backend's own stack holds. It goes through the public getters and setters, so each backend saves what it has.

lv1lua.core = lv1lua.core or {}

local pack = table.pack or function(...) return { n = select("#", ...), ... } end
local unpack = table.unpack or unpack

-- The canvas comes before the scissor, which a backend may have to set again for the new target.
local STATE = {
    "Canvas", "Scissor", "Color", "BackgroundColor", "BlendMode", "LineWidth", "LineStyle", "LineJoin", "PointSize", "Font",
    "Shader", "DefaultFilter", "ColorMask", "DepthMode", "MeshCullMode", "FrontFaceWinding", "StencilTest",
}

function lv1lua.core.saveGraphics()
    local lg, saved = love.graphics, {}
    for _, name in ipairs(STATE) do
        local get = name == "Canvas" and lg._canvasTarget or lg["get" .. name]
        if get and lg["set" .. name] then saved[name] = pack(get()) end
    end
    if lg.isWireframe and lg.setWireframe then saved.wireframe = lg.isWireframe() end
    return saved
end

function lv1lua.core.restoreGraphics(saved)
    local lg = love.graphics
    for _, name in ipairs(STATE) do
        local values = saved[name]
        if values then lg["set" .. name](unpack(values, 1, values.n)) end
    end
    if saved.wireframe ~= nil then lg.setWireframe(saved.wireframe) end
end
