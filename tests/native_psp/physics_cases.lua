-- love.physics, as cases that hold in LÖVE 11.5 and on the native engine. Returns function(it), where it(name, fn) runs a case.
return function(it)
    local P = love.physics
    local SKIN = 0.3   -- Box2D puts a skin of a hundredth of a meter (30 units here) around a polygon
    local function fail(level, ...) error(string.format(...), level + 1) end
    local function eq(got, want) if got ~= want then fail(2, "want %s, got %s", tostring(want), tostring(got)) end end
    local function all(want, ...)
        local got, n = { ... }, select("#", ...)
        if n ~= #want then fail(2, "want %d values, got %d", #want, n) end
        for i = 1, #want do
            if type(want[i]) == "number" and type(got[i]) == "number" then
                if math.abs(got[i] - want[i]) > 0.01 then fail(2, "value %d: want %g, got %g", i, want[i], got[i]) end
            elseif want[i] ~= got[i] then fail(2, "value %d: want %s, got %s", i, tostring(want[i]), tostring(got[i])) end
        end
    end
    local function refuses(message, fn, ...)
        local ok, err = pcall(fn, ...)
        if ok then fail(2, "no error, want: %s", message) end
        if not tostring(err):find(message, 1, true) then fail(2, "want the error '%s', got '%s'", message, tostring(err)) end
    end
    local function steps(world, n) for _ = 1, n do world:update(1 / 60) end end
    local function block(world, x, y, kind, w, h)
        local body = P.newBody(world, x, y, kind)
        return body, P.newFixture(body, P.newRectangleShape(w or 20, h or 20), 1)
    end
    -- a floor whose top is at y = 100
    local function room(gravity)
        local world = P.newWorld(0, gravity or 600, true)
        local floor, fixture = block(world, 0, 110, "static", 400, 20)
        return world, floor, fixture
    end

    it("World: a body falls, lands and sleeps", function()
        P.setMeter(30); eq(P.getMeter(), 30)
        local world, floor = room()
        local body = block(world, 0, 50, "dynamic")
        all({ 0, 600 }, world:getGravity()); eq(world:isSleepingAllowed(), true); eq(world:getBodyCount(), 2)
        steps(world, 6); all({ 0, 53.5 }, body:getPosition()); all({ 0, 60 }, body:getLinearVelocity())
        steps(world, 120); eq(math.abs(body:getY() - 90) < 0.5, true); eq(body:isAwake(), false); eq(floor:getY(), 110)
        eq(world:getContactCount(), 1); eq(#world:getBodies(), 2); eq(#world:getContacts(), 1); eq(#world:getJoints(), 0)
        world:setGravity(0, -600); body:setAwake(true); steps(world, 30); eq(body:getY() < 60, true)
        world:translateOrigin(10, 20); eq(floor:getX(), -10); eq(floor:getY(), 90)
        P.setMeter(60); world = P.newWorld(); all({ 0, 0 }, world:getGravity()); P.setMeter(30)
    end)
    it("Body: position, mass, points and forces", function()
        local world = P.newWorld()
        local body, fixture = block(world, 10, 20, "dynamic", 30, 60)
        eq(body:getType(), "dynamic"); eq(body:getMass(), 2); eq(body:getWorld(), world); eq(body:getFixtures()[1], fixture)
        local x, y, mass, inertia = body:getMassData(); all({ 0, 0, 2 }, x, y, mass); eq(math.abs(inertia - 750) < 1, true)
        body:setAngle(math.pi / 2)
        all({ 10, 25 }, body:getWorldPoint(5, 0)); all({ 0, 5 }, body:getWorldVector(5, 0)); all({ 5, 0 }, body:getLocalPoint(10, 25))
        all({ 10, 25, 5, 20 }, body:getWorldPoints(5, 0, 0, 5)); all({ 10, 20 }, body:getWorldCenter())
        body:applyLinearImpulse(60, 0); all({ 30, 0 }, body:getLinearVelocity())
        body:setLinearVelocity(0, 0); body:applyForce(0, 120); steps(world, 1); all({ 0, 1 }, body:getLinearVelocity())
        body:setAngularVelocity(2); eq(body:getAngularVelocity(), 2); all({ -40, 1 }, body:getLinearVelocityFromWorldPoint(10, 40.0167))
        for _, name in ipairs({ "Bullet", "FixedRotation", "SleepingAllowed", "Awake", "Active" }) do
            for _, value in ipairs({ true, false }) do body["set" .. name](body, value); eq(body["is" .. name](body), value) end
        end
        body:setLinearDamping(0.5); eq(body:getLinearDamping(), 0.5); body:setGravityScale(2); eq(body:getGravityScale(), 2)
        body:setType("kinematic"); eq(body:getType(), "kinematic"); eq(body:getMass(), 0)
        body:setUserData({ 7 }); eq(body:getUserData()[1], 7); body:setUserData(nil); eq(body:getUserData(), nil)
        refuses("Invalid Body type 'soft', expected one of: 'static', 'dynamic', 'kinematic'", P.newBody, world, 0, 0, "soft")
    end)
    it("Shapes: points, boxes, rays and mass", function()
        local circle, box = P.newCircleShape(3, 4, 10), P.newRectangleShape(10, 0, 20, 40)
        eq(circle:getType(), "circle"); eq(circle:getRadius(), 10); all({ 3, 4 }, circle:getPoint()); circle:setRadius(5); eq(circle:getRadius(), 5)
        eq(box:getType(), "polygon"); all({ 0, -20, 20, -20, 20, 20, 0, 20 }, box:getPoints())
        eq(box:testPoint(100, 0, 0, 105, 5), true); eq(box:testPoint(100, 0, 0, 95, 5), false)
        all({ -1, 0, 0.5 }, box:rayCast(-50, 0, 50, 0, 1, 0, 0, 0)); eq(box:rayCast(-50, 50, 50, 50, 1, 0, 0, 0), nil)
        all({ 80 - SKIN, 0 - SKIN, 120 + SKIN, 20 + SKIN }, box:computeAABB(100, 0, math.pi / 2))
        local x, y, mass = box:computeMass(2); all({ 10, 0, 1.778 }, x, y, mass)
        local edge = P.newEdgeShape(0, 0, 10, 5); eq(edge:getType(), "edge"); all({ 0, 0, 10, 5 }, edge:getPoints())
        edge:setNextVertex(20, 5); all({ 20, 5 }, edge:getNextVertex())
        local chain, loop = P.newChainShape(false, 0, 0, 10, 0, 10, 10), P.newChainShape(true, { 0, 0, 10, 0, 10, 10 })
        eq(chain:getType(), "chain"); eq(chain:getVertexCount(), 3); eq(chain:getChildCount(), 2); eq(loop:getVertexCount(), 4)
        all({ 10, 0 }, chain:getPoint(2)); all({ 10, 0, 10, 10 }, chain:getChildEdge(2):getPoints())
        all({ 10, 0, 0, 10, 0, 0 }, P.newPolygonShape({ 0, 0, 10, 0, 0, 10 }):getPoints())
        eq(P.newPolygonShape(0, 0, 10, 0, 10, 10, 0, 10):validate(), true)
        for name, shape in pairs({ CircleShape = circle, PolygonShape = box, EdgeShape = edge, ChainShape = chain }) do
            eq(shape:type(), name); eq(shape:typeOf(name), true); eq(shape:typeOf("Shape"), true); eq(shape:typeOf("Object"), true); eq(shape:typeOf("Body"), false)
        end
    end)
    it("Shapes: the vertices they refuse", function()
        refuses("Expected a minimum of 3 vertices, got 2.", P.newPolygonShape, 0, 0, 1, 1)
        refuses("Expected a maximum of 8 vertices, got 9.", P.newPolygonShape, 0, 0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0, 7, 0, 8, 9)
        refuses("Number of vertex components must be a multiple of two.", P.newPolygonShape, 0, 0, 1, 1, 2)
        refuses("Box2D assertion failed", P.newPolygonShape, 0, 0, 0, 0, 0, 0)
        refuses("Box2D assertion failed", P.newChainShape, true, 0, 0, 0, 0, 1, 1)
        eq((pcall(P.newChainShape(false, 0, 0, 10, 0).computeAABB, P.newChainShape(false, 0, 0, 10, 0), 0, 0, 0, 5)), false)
    end)
    it("Fixture: material, filter, sensor and user data", function()
        local world = P.newWorld()
        local body, f = block(world, 0, 0, "dynamic")
        for _, name in ipairs({ "Friction", "Restitution", "Density" }) do f["set" .. name](f, 0.5); eq(f["get" .. name](f), 0.5) end
        f:setFilterData(3, 5, -2); all({ 3, 5, -2 }, f:getFilterData()); f:setCategory(1, 3); all({ 1, 3 }, f:getCategory())
        f:setMask(2); all({ 2 }, f:getMask()); f:setGroupIndex(4); eq(f:getGroupIndex(), 4)
        f:setSensor(true); eq(f:isSensor(), true); f:setUserData("me"); eq(f:getUserData(), "me")
        eq(f:getBody(), body); eq(f:getShape():type(), "PolygonShape"); eq(f:testPoint(9, 9), true); eq(f:testPoint(11, 9), false)
        all({ -10 - SKIN, -10 - SKIN, 10 + SKIN, 10 + SKIN }, f:getBoundingBox()); all({ -1, 0, 0.4 }, f:rayCast(-50, 0, 50, 0, 1))
        f:destroy(); eq(f:isDestroyed(), true); eq(#body:getFixtures(), 0); refuses("Attempt to use destroyed fixture.", f.getBody, f)
    end)
    it("Joints: every kind says what it is", function()
        local world = P.newWorld()
        local a, b = block(world, 0, 0, "dynamic"), block(world, 40, 0, "dynamic")
        local ground = block(world, 0, 100)
        local list = {
            distance = P.newDistanceJoint(a, b, 0, 0, 40, 0), friction = P.newFrictionJoint(a, b, 0, 0), motor = P.newMotorJoint(a, b, 0.5),
            mouse = P.newMouseJoint(a, 0, 0), prismatic = P.newPrismaticJoint(ground, a, 0, 0, 1, 0), pulley = P.newPulleyJoint(a, b, 0, -50, 40, -50, 0, 0, 40, 0, 2),
            revolute = P.newRevoluteJoint(ground, b, 40, 0), rope = P.newRopeJoint(a, b, 0, 0, 40, 0, 60), weld = P.newWeldJoint(a, b, 20, 0),
            wheel = P.newWheelJoint(a, b, 40, 0, 0, 1),
        }
        list.gear = P.newGearJoint(list.prismatic, list.revolute, 2)
        eq(world:getJointCount(), 11); eq(#a:getJoints() > 5, true)
        for kind, joint in pairs(list) do
            eq(joint:getType(), kind); eq(joint:type(), kind:gsub("^%l", string.upper) .. "Joint"); eq(joint:typeOf("Joint"), true); eq(joint:isDestroyed(), false)
        end
        eq(list.distance:getLength(), 40); eq(list.rope:getMaxLength(), 60); eq(list.pulley:getRatio(), 2); eq(list.gear:getRatio(), 2); eq(list.motor:getCorrectionFactor(), 0.5)
        all({ a, b }, list.weld:getBodies()); all({ 20, 0, 20, 0 }, list.weld:getAnchors()); list.mouse:setTarget(5, 6); all({ 5, 6 }, list.mouse:getTarget())
        list.revolute:setLimits(-1, 1); list.revolute:setLimitsEnabled(true); all({ -1, 1 }, list.revolute:getLimits()); eq(list.revolute:areLimitsEnabled(), true)
        list.prismatic:setMotorEnabled(true); list.prismatic:setMotorSpeed(30); list.prismatic:setMaxMotorForce(9); eq(list.prismatic:getMotorSpeed(), 30); eq(list.prismatic:getMaxMotorForce(), 9)
        list.weld:setUserData("glue"); eq(list.weld:getUserData(), "glue")
        list.gear:destroy(); eq(list.gear:isDestroyed(), true); refuses("Attempt to use destroyed joint.", list.gear.getRatio, list.gear)
        b:destroy(); eq(list.rope:isDestroyed(), true); eq(list.mouse:isDestroyed(), false)
    end)
    it("Joints: a distance joint holds and a motor turns", function()
        local world = P.newWorld(0, 600)
        local ceiling = P.newBody(world, 0, 0)
        local weight = block(world, 50, 0, "dynamic")
        P.newDistanceJoint(ceiling, weight, 0, 0, 50, 0)
        local wheel = block(world, 200, 0, "dynamic")
        local motor = P.newRevoluteJoint(ceiling, wheel, 200, 0); motor:setMotorEnabled(true); motor:setMotorSpeed(3); motor:setMaxMotorTorque(1e5)
        for _ = 1, 50 do steps(world, 1); local x, y = weight:getPosition(); eq(math.abs(math.sqrt(x * x + y * y) - 50) < 1, true) end
        eq(weight:getY() > 10, true); all({ 3 }, wheel:getAngularVelocity()); eq(math.abs(motor:getJointAngle() - 2.5) < 0.01, true)
    end)
    it("Callbacks: contacts begin, are solved and end", function()
        local world, _, ground = room()
        local body, fixture = block(world, 0, 85, "dynamic")
        local seen, kept, normal = { 0, 0, 0, 0 }, nil, nil
        ground:setUserData("ground"); fixture:setUserData("box")
        local function count(i) return function(a, b, contact, ...)
            seen[i] = seen[i] + 1
            local names = { [a:getUserData()] = true, [b:getUserData()] = true }
            eq(names.ground and names.box, true); eq(contact:type(), "Contact"); eq(world:isLocked(), true)
            if i == 1 then kept, normal = contact, { contact:getNormal() } end
            if i == 4 then eq(select("#", ...) >= 2, true); eq(type((...)), "number") end
        end end
        local callbacks = { count(1), count(2), count(3), count(4) }
        world:setCallbacks(unpack(callbacks)); all(callbacks, world:getCallbacks())
        steps(world, 30)
        eq(seen[1], 1); eq(seen[2], 0); eq(seen[3] > 5, true); eq(seen[4] > 5, true); eq(kept:isTouching(), true); all({ 0, 1 }, math.abs(normal[1]), math.abs(normal[2]))
        eq(kept:isDestroyed(), false); eq(#{ kept:getPositions() }, 4); eq(select("#", kept:getFixtures()), 2)
        body:setPosition(0, 0); steps(world, 2); eq(seen[2], 1); eq(kept:isDestroyed(), true)
        world:setCallbacks(); eq((world:getCallbacks()), nil); steps(world, 60); eq(seen[1], 1)
    end)
    it("Callbacks: a contact turned off, a filter and a changed world", function()
        local world, floor = room()
        local body, fixture = block(world, 0, 80, "dynamic")
        world:setCallbacks(nil, nil, function(_, _, contact) contact:setEnabled(false) end)
        steps(world, 40); eq(body:getY() > 120, true)
        world:setCallbacks(); body:setPosition(0, 80); body:setLinearVelocity(0, 0)
        local asked = 0
        world:setContactFilter(function(a, b) asked = asked + 1; eq(a == fixture or b == fixture, true); return false end)
        steps(world, 40); eq(body:getY() > 120, true); eq(asked > 0, true); world:setContactFilter()
        body:setPosition(0, 80); body:setLinearVelocity(0, 0)
        world:setCallbacks(function() body:destroy(); eq(body:isDestroyed(), false); eq(world:getBodyCount(), 2) end)
        steps(world, 40); eq(body:isDestroyed(), true); eq(world:getBodyCount(), 1); eq(floor:isDestroyed(), false)
        refuses("Attempt to use destroyed body.", body.getX, body)
    end)
    it("Callbacks: an error reaches the caller and leaves the world locked", function()
        local world = room()
        local body = block(world, 0, 85, "dynamic")
        world:setCallbacks(nil, nil, function() error("from the callback") end)
        for _ = 1, 60 do pcall(world.update, world, 1 / 60) end
        refuses("from the callback", world.update, world, 1 / 60)
        eq(world:isLocked(), true); eq((pcall(body.setPosition, body, 0, 50)), false)
    end)
    it("Callbacks: from a coroutine, and many filter calls in one step", function()
        local world, n = P.newWorld(0, 0), 0
        for i = 1, 30 do block(world, i / 10, 0, "dynamic") end
        world:setContactFilter(function() n = n + 1; return false end)
        local co = coroutine.create(function() steps(world, 2); coroutine.yield(1); steps(world, 1) end)
        eq(select(2, coroutine.resume(co)), 1); eq(coroutine.resume(co), true); eq(n >= 435, true)
    end)
    it("Queries: a ray, a box and the distance", function()
        local world = P.newWorld()
        local _, near = block(world, 50, 0); local _, far = block(world, 90, 0); local _, off = block(world, 50, 80)
        local hits = {}
        world:rayCast(0, 0, 200, 0, function(fixture, x, y, nx, ny, fraction) hits[fixture] = { x, y, nx, ny, fraction }; return 1 end)
        all({ 40, 0, -1, 0, 0.2 }, unpack(hits[near])); all({ 80, 0, -1, 0, 0.4 }, unpack(hits[far])); eq(hits[off], nil)
        local closest
        world:rayCast(0, 0, 200, 0, function(fixture, _, _, _, _, fraction) closest = fixture; return fraction end); eq(closest, near)
        refuses("Raycast callback didn't return a number!", world.rayCast, world, 0, 0, 200, 0, function() end)
        local found = {}
        world:queryBoundingBox(45, -5, 85, 5, function(fixture) found[#found + 1] = fixture; return true end); eq(#found, 2)
        found = {}; world:queryBoundingBox(45, -5, 85, 5, function(fixture) found[#found + 1] = fixture; return false end); eq(#found, 1)
        all({ 20 - 2 * SKIN, 60 + SKIN, 80 - SKIN }, (P.getDistance(near, far)), select(2, P.getDistance(near, far)), (select(4, P.getDistance(near, far))))
    end)
    it("Objects: identity, collection and release", function()
        local world = P.newWorld()
        block(world, 1, 2, "dynamic"); block(world, 3, 4, "dynamic")
        for _ = 1, 3 do collectgarbage() end
        local bodies = world:getBodies(); eq(#bodies, 2); eq(bodies[1], world:getBodies()[1]); eq(bodies[1] == bodies[2], false)
        local set = { [bodies[1]] = "kept" }; eq(set[bodies[1]:getFixtures()[1]:getBody()], "kept"); eq(tostring(bodies[1]):find("^Body: ") ~= nil, true)
        local held = bodies[2]; eq(held:release(), true); eq(held:release(), false); eq(world:getBodyCount(), 2)
        refuses("Cannot use object after it has been released.", held.getX, held)
        world:destroy(); eq(world:isDestroyed(), true); eq(bodies[1]:isDestroyed(), true)
        refuses("Attempt to use destroyed world.", world.update, world, 1)
        for i = 1, 40 do local w = P.newWorld(0, 100); for j = 1, 5 do block(w, j * 3, i, "dynamic"):setUserData({ w }) end; steps(w, 2); if i % 2 == 0 then w:destroy() end end
        collectgarbage(); collectgarbage()
    end)
    it("Wrong arguments are Lua errors", function()
        local world = P.newWorld()
        local body = P.newBody(world, 0, 0, "dynamic")
        refuses("World expected, got Body", P.newBody, body); refuses("World expected, got number", P.newBody, 3); refuses("Shape expected, got no value", P.newFixture, body)
        refuses("Physics error: invalid meter", P.setMeter, 0); refuses("number expected, got string", body.setX, body, "left"); refuses("Body expected, got table", body.getX, {})
        P.setMeter(30)
    end)
end
