-- The parts of a Source no backend can play: its place in space, cone, filter and effects. The settings are kept, so a game reads back
-- what it set, with LÖVE's defaults.
--
-- lv1lua.core.placeSources(Source) adds the methods to a class of sources.

lv1lua.core = lv1lua.core or {}

local unpack = table.unpack or unpack

-- set<Name>(...) keeps up to #default values, a missing one is its default; get<Name>() returns them
local function setting(Source, name, ...)
    local default, field = { ... }, "_" .. name
    Source["set" .. name] = function(self, ...)
        local given, kept = { ... }, {}
        for i = 1, #default do
            kept[i] = default[i]
            if given[i] ~= nil then kept[i] = given[i] end
        end
        self[field] = kept
    end
    Source["get" .. name] = function(self) return unpack(self[field] or default, 1, #default) end
end

function lv1lua.core.placeSources(Source)
    setting(Source, "Position", 0, 0, 0)
    setting(Source, "Velocity", 0, 0, 0)
    setting(Source, "Direction", 0, 0, 0)
    setting(Source, "Cone", 2 * math.pi, 2 * math.pi, 0, 1)
    setting(Source, "AttenuationDistances", 1, 3.4028234663852886e+38)
    setting(Source, "Rolloff", 1)
    setting(Source, "AirAbsorption", 0)
    setting(Source, "Relative", false)
    Source.isRelative, Source.getRelative = Source.getRelative, nil
    setting(Source, "VolumeLimits", 0, 1)
    local setLimits = Source.setVolumeLimits
    function Source:setVolumeLimits(low, high)
        if low < 0 or low > 1 or high < 0 or high > 1 then
            error(("Invalid volume limits: [%g:%g]. Must be in [0:1]"):format(low, high), 2)
        end
        setLimits(self, low, high)
    end
    function Source:setFilter() return false end
    function Source:getFilter() return nil end
    function Source:setEffect() return false end
    function Source:getEffect() return false end
    function Source:getActiveEffects() return {} end
    function Source:getFreeBufferCount() return 0 end
    function Source:queue() error("Only queueable Sources can be queued with sound data.", 2) end
    function Source:getChannels() return self:getChannelCount() end
end
