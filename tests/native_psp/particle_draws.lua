-- see(ps) for particle_cases.lua where nothing is really drawn: the box and the colour of the draws a system replays through
-- love.graphics.draw.
return function(ps)
    local g, box = love.graphics, nil
    local real = g.draw
    g.draw = function(drawable, quad, x, y, r, sx, sy, ox, oy)
        local w, h, green
        if type(quad) == "table" then
            local qx, qy
            qx, qy, w, h = quad:getViewport()
            green = qx >= drawable:getWidth() / 2
        else
            x, y, r, sx, sy, ox, oy = quad, x, y, r, sx, sy, ox
            w, h = drawable:getWidth(), drawable:getHeight()
        end
        r, sx, ox, oy = r or 0, sx or 1, ox or 0, oy or 0
        sy = sy or sx
        local c, s = math.cos(r), math.sin(r)
        box = box or { math.huge, math.huge, -math.huge, -math.huge }
        for corner = 0, 3 do
            local lx, ly = (corner % 2 * w - ox) * sx, (math.floor(corner / 2) * h - oy) * sy
            local px, py = x + c * lx - s * ly, y + s * lx + c * ly
            box[1], box[2] = math.min(box[1], px), math.min(box[2], py)
            box[3], box[4] = math.max(box[3], px), math.max(box[4], py)
        end
        box[5], box[6], box[7] = g.getColor()
        if green then box[5], box[7] = 0, 0 end
    end
    local ok, err = pcall(ps._draw, ps, 0, 0)
    g.draw = real
    if not ok then error(err, 0) end
    return box
end
