-- The stick as a mouse, for a game that needs one: love.mouse, love.mousemoved, love.mousepressed and love.mousereleased, and the cursor on
-- the screen. The buttons that click are in keys.lua. A game has a pointer when it defines a mouse callback, or asks where the mouse is or
-- whether a button of it is down, and does not use a gamepad. lv1luaconf.pointer, set in the game's conf.lua, changes that: false for
-- never, true for always, or { speed = <pixels of the screen a second with the stick all the way> }, which is also always.

local N, m, g = native, love.mouse, love.graphics
local floor, min, max, abs, sqrt = math.floor, math.min, math.max, math.abs, math.sqrt

local SPEED, SLOWEST = 340, 15
local REST = 0.25               -- the stick of a worn console does not come back to the middle
local MOST_STEP = 0.1           -- seconds of movement in one frame, after a frame that took long
local DOUBLE_CLICK = 0.5
local IDLE = 3                  -- seconds until the cursor leaves a game played with the d-pad

local pointer = { asked = false, clock = love.timer.getTime }
lv1lua.pointer = pointer

local x, y                      -- whole units of the window; nil until something needs them
local restx, resty = 0, 0       -- movement smaller than a unit, kept for the next frame
local last_move                 -- when the stick moved last; nil when it is at rest
local touched = 0               -- when the player last moved or clicked
local clicks = {}               -- button = its last press: at, x, y, and how many came one after the other

local function push(name, ...) love.event.push(name, ...) end
local function start()
    if not x then local w, h = g.getDimensions(); x, y = floor(w / 2), floor(h / 2) end
end
local function whole(v) return v < 0 and -floor(-v) or floor(v) end

function pointer.active()
    local conf = lv1luaconf and lv1luaconf.pointer
    if conf ~= nil then return conf and true or false end
    if lv1luaconf and lv1luaconf.keys == false or lv1lua.padkeys.gamepad() then return false end
    local defines = lv1lua.padkeys.defines
    return pointer.asked or defines("mousepressed") or defines("mousereleased") or defines("mousemoved") or false
end

-- to a place inside the window; returns how far that was
local function go(nx, ny)
    local w, h = g.getDimensions()
    nx, ny = max(0, min(w - 1, nx)), max(0, min(h - 1, ny))
    local dx, dy = nx - x, ny - y
    x, y = nx, ny
    return dx, dy
end

-- once per frame, with the stick: -1 to 1 each way
function pointer.move(sx, sy)
    local tilt = sqrt(sx * sx + sy * sy)
    if tilt < REST or not pointer.active() then last_move = nil return end
    local now = pointer.clock()
    local dt = last_move and min(now - last_move, MOST_STEP) or 1 / 60
    last_move, touched = now, now
    lv1lua.padkeys.clicking = true
    start()
    local conf, push_far = lv1luaconf and lv1luaconf.pointer, (min(tilt, 1) - REST) / (1 - REST)
    local speed = SLOWEST + (type(conf) == "table" and conf.speed or SPEED) * push_far * push_far
    local step = speed * dt / (tilt * lv1lua.windowScale)
    restx, resty = restx + sx * step, resty + sy * step
    local dx, dy = whole(restx), whole(resty)
    restx, resty = restx - dx, resty - dy
    local wentx, wenty = go(x + dx, y + dy)
    if not m.getRelativeMode() then dx, dy = wentx, wenty end   -- relative mode goes on at the edge of the window
    if dx ~= 0 or dy ~= 0 then push("mousemoved", x, y, dx, dy, false) end
end

function pointer.press(button, on)
    start()
    local now = pointer.clock()
    touched = now
    if on then
        local c = clicks[button]
        local again = c and now - c.at <= DOUBLE_CLICK and abs(x - c.x) <= 1 and abs(y - c.y) <= 1
        clicks[button] = { at = now, x = x, y = y, n = again and c.n + 1 or 1 }
    end
    push(on and "mousepressed" or "mousereleased", x, y, button, false, clicks[button].n)
end
function pointer.wheel(up) push("wheelmoved", 0, up and 1 or -1) end

function m.getPosition() pointer.asked = true; start(); return x, y end
function m.getX() pointer.asked = true; start(); return x end
function m.getY() pointer.asked = true; start(); return y end
local function number(v, n, name)
    return whole(tonumber(v) or error(("bad argument #%d to '%s' (number expected, got %s)"):format(n, name, v == nil and "no value" or type(v)), 3))
end
local function set(nx, ny)
    restx, resty = 0, 0
    if not pointer.active() then x, y = nx, ny return end
    local dx, dy = go(nx, ny)
    if dx ~= 0 or dy ~= 0 then push("mousemoved", x, y, 0, 0, false) end   -- only the player's movement has a distance, as in LÖVE
end
function m.setPosition(nx, ny) nx, ny = number(nx, 1, "setPosition"), number(ny, 2, "setPosition"); start(); set(nx, ny) end
function m.setX(nx) nx = number(nx, 1, "setX"); start(); set(nx, y) end
function m.setY(ny) ny = number(ny, 1, "setY"); start(); set(x, ny) end

local MOUSE = { "mouse1", "mouse2", "mouse3", "mouse4", "mouse5" }
function m.isDown(button, ...)
    pointer.asked = true
    if type(button) == "table" then return m.isDown(unpack(button)) end
    local down = lv1lua.padkeys.down
    if down[MOUSE[button]] then return true end
    for i = 1, select("#", ...) do if down[MOUSE[select(i, ...)]] then return true end end
    return false
end
function love.window.hasMouseFocus() return pointer.active() end

-- ── the cursor ───────────────────────────────────────────────────
-- newCursor(what newImageData takes, or an ImageData, hotx, hoty)
---@class lv1lua.PictureCursor: love.Cursor
---@field _data love.ImageData?
---@field _image love.Image?
---@field _hotx number?
---@field _hoty number?

local newCursor = m.newCursor
function m.newCursor(data, hotx, hoty)
    local picture = data ---@type any
    if type(data) ~= "table" or not picture.getPixel then picture = love.image.newImageData(picture) end
    local cursor = newCursor(picture) ---@cast cursor lv1lua.PictureCursor
    cursor._data, cursor._hotx, cursor._hoty = picture, hotx or 0, hoty or 0
    return cursor
end
function m.isCursorSupported() return true end

local ARROW = {
    "#           ", "##          ", "#.#         ", "#..#        ", "#...#       ", "#....#      ", "#.....#     ", "#......#    ",
    "#.......#   ", "#........#  ", "#.........# ", "#......#####", "#...#..#    ", "#..# #..#   ", "#.#  #..#   ", "##    #..#  ",
    "      #..#  ", "       ##   ",
}
local arrow
local function image_of(cursor)
    local owner = cursor and cursor._data and cursor or nil
    if owner and owner._image then return owner._image end
    if not owner and arrow then return arrow end
    local data = owner and owner._data
    if not data then
        data = love.image.newImageData(#ARROW[1], #ARROW)
        for row, line in ipairs(ARROW) do
            for column = 1, #line do
                local c = line:sub(column, column)
                local light = c == "." and 1 or 0
                data:setPixel(column - 1, row - 1, light, light, light, c == " " and 0 or 1)
            end
        end
    end
    local image = g.newImage(data)
    image:setFilter("nearest", "nearest")
    if owner then owner._image = image else arrow = image end
    return image
end

-- Called by present() at the end of a frame. The cursor has the size of its picture in pixels of the screen, whatever the window's size.
function pointer.draw()
    if not m.isVisible() or m.getRelativeMode() or not pointer.active() then return end
    if not lv1lua.padkeys.clicking and pointer.clock() - touched > IDLE then return end
    start()
    if g.getCanvas() then g.setCanvas() end
    local cursor = m.getCursor() ---@type any
    local image, scale = image_of(cursor), lv1lua.windowScale
    local hotx, hoty = cursor and cursor._hotx or 0, cursor and cursor._hoty or 0
    local r, gg, b, a = g.getColor()
    local blend, alpha = g.getBlendMode()
    local sx, sy, sw, sh = g.getScissor()
    local shader = g.getShader()
    local compare, value = g.getStencilTest()
    local mr, mg, mb, ma = g.getColorMask()
    N.reset_stack()
    g.setColor(1, 1, 1, 1); g.setBlendMode("alpha"); g.setScissor(); g.setShader(); g.setStencilTest(); g.setColorMask()
    g.draw(image, floor(x * scale + 0.5) / scale, floor(y * scale + 0.5) / scale, 0, 1 / scale, 1 / scale, hotx, hoty)
    g.setColor(r, gg, b, a); g.setBlendMode(blend, alpha); g.setShader(shader); g.setColorMask(mr, mg, mb, ma)
    if sx then g.setScissor(sx, sy, sw, sh) end
    if compare ~= "always" then g.setStencilTest(compare, value) end
end
