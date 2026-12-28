-- The settings of a Source for its place in space, its limits and its filter, with LÖVE's defaults and errors. They are kept, so a
-- game reads back what it set. A class whose voices are played with them has _place(self, name, ...), called with the values after
-- each change; the native PSP backend has one. A source with more than one channel has no place.
--
-- lv1lua.core.placeSources(Source) adds the methods to a class of sources.

lv1lua.core = lv1lua.core or {}

local unpack = table.unpack or unpack

local SPATIAL = "This spatial audio functionality is only available for mono Sources. Ensure the Source is not multi-channel before calling this function."
local function mono(self) if self:getChannelCount() > 1 then error(SPATIAL, 3) end end

-- set<Name>(...) keeps up to #default values, a missing one is its default; get<Name>() returns them. check(...) returns the text of
-- an error, or nil.
local function setting(Source, name, everywhere, check, ...)
    local default, field = { ... }, "_" .. name
    Source["set" .. name] = function(self, ...)
        if not everywhere then mono(self) end
        local given, kept = { ... }, {}
        for i = 1, #default do
            kept[i] = given[i]
            if kept[i] == nil then kept[i] = default[i] end
            if type(kept[i]) ~= type(default[i]) then
                error(("bad argument #%d to 'set%s' (%s expected, got %s)"):format(i, name, type(default[i]), type(kept[i])), 2)
            end
        end
        local wrong = check and check(unpack(kept))
        if wrong then error(wrong, 2) end
        self[field] = kept
        if self._place then self:_place(name, unpack(kept, 1, #default)) end
    end
    Source["get" .. name] = function(self)
        if not everywhere then mono(self) end
        return unpack(self[field] or default, 1, #default)
    end
end

local FILTERS = { lowpass = { highgain = true }, highpass = { lowgain = true }, bandpass = { lowgain = true, highgain = true } }

local function readFilter(settings)
    if type(settings) ~= "table" then error(("bad argument #1 to 'setFilter' (table expected, got %s)"):format(type(settings)), 3) end
    local kind, kept = settings.type, {}
    if kind == nil then error("Filter type not specificed.", 3) end
    if not FILTERS[kind] then error(("Invalid filter type '%s', expected one of: 'lowpass', 'highpass', 'bandpass'"):format(tostring(kind)), 3) end
    for key, value in pairs(settings) do
        if key ~= "type" then
            if key ~= "volume" and not FILTERS[kind][key] then error(("Invalid '%s' Effect parameter: %s"):format(kind, tostring(key)), 3) end
            if type(value) ~= "number" then error(("Bad parameter type for %s %s: number expected, got %s"):format(kind, key, type(value)), 3) end
        end
        kept[key] = value
    end
    return kept
end

function lv1lua.core.placeSources(Source)
    setting(Source, "Position", false, nil, 0, 0, 0)
    setting(Source, "Velocity", false, nil, 0, 0, 0)
    setting(Source, "Direction", false, nil, 0, 0, 0)
    setting(Source, "Cone", false, nil, 2 * math.pi, 2 * math.pi, 0, 1)
    setting(Source, "AttenuationDistances", false, function(ref, max)
        if ref < 0 or max < 0 then return ("Invalid distances: %g, %g. Must be > 0"):format(ref, max) end
    end, 1, 3.4028234663852886e+38)
    setting(Source, "Rolloff", false, function(v) if v < 0 then return ("Invalid rolloff: %g. Must be > 0."):format(v) end end, 1)
    setting(Source, "AirAbsorption", false, function(v) if v < 0 then return ("Invalid air absorption factor: %g. Must be > 0."):format(v) end end, 0)
    setting(Source, "Relative", false, nil, false)
    Source.isRelative, Source.getRelative = Source.getRelative, nil
    setting(Source, "VolumeLimits", true, function(low, high)
        if low < 0 or low > 1 or high < 0 or high > 1 then return ("Invalid volume limits: [%g:%g]. Must be in [0:1]"):format(low, high) end
    end, 0, 1)
    -- setFilter({ type, volume, lowgain, highgain }), or without a table to have none
    function Source:setFilter(settings)
        self._Filter = settings ~= nil and readFilter(settings) or nil
        if not self._place then return settings == nil end
        local f = self._Filter or {}
        self:_place("Filter", f.volume or 1, f.lowgain or 1, f.highgain or 1)
        return true
    end
    -- getFilter([table to fill])
    function Source:getFilter(into)
        if not self._Filter then return nil end
        into = type(into) == "table" and into or {}
        for key, value in pairs(self._Filter) do into[key] = value end
        return into
    end
    function Source:setEffect() return false end
    function Source:getEffect() return false end
    function Source:getActiveEffects() return {} end
    function Source:getFreeBufferCount() return 0 end
    function Source:queue() error("Only queueable Sources can be queued with sound data.", 2) end
    function Source:getChannels() return self:getChannelCount() end
end

-- The settings a clone takes over from the source it is made of.
function lv1lua.core.copyPlace(from, to)
    for _, name in ipairs({ "Position", "Velocity", "Direction", "Cone", "AttenuationDistances", "Rolloff", "Relative", "VolumeLimits", "Filter" }) do
        to["_" .. name] = from["_" .. name]
    end
end

-- The unit argument of seek, tell and getDuration.
function lv1lua.core.timeUnit(unit)
    if unit == nil or unit == "seconds" then return false end
    if unit == "samples" then return true end
    error(("Invalid time unit '%s', expected one of: 'seconds', 'samples'"):format(tostring(unit)), 3)
end
function lv1lua.core.checkFormat(bits, channels)
    if channels < 1 or channels > 2 or bits ~= 8 and bits ~= 16 then
        error(("%d-channel Sources with %d bits per sample are not supported."):format(channels, bits), 3)
    end
end
function lv1lua.core.checkPitch(p)
    if type(p) ~= "number" then error("bad argument #1 to 'setPitch' (number expected, got " .. (p == nil and "no value" or type(p)) .. ")", 3) end
    if p ~= p then error("Pitch cannot be NaN.", 3) end
    if p <= 0 or p == math.huge then error("Pitch has to be non-zero, positive, finite number.", 3) end
end
