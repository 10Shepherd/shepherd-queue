Shepherd = Shepherd or {}

-- Estimates queue wait from the spacing of recent admissions.
local Eta = {}
Eta.__index = Eta

local SAMPLES = 10
local MAX_AGE_MS = 15 * 60 * 1000

function Eta.new()
    return setmetatable({ admissions = {} }, Eta)
end

function Eta:record(now)
    local list = self.admissions
    list[#list + 1] = now
    if #list > SAMPLES then
        table.remove(list, 1)
    end
end

function Eta:estimateMs(position, now)
    local list = self.admissions
    while #list > 0 and now - list[1] > MAX_AGE_MS do
        table.remove(list, 1)
    end
    if #list < 2 then
        return nil
    end
    local spacing = (list[#list] - list[1]) / (#list - 1)
    return math.max(0, position * spacing - (now - list[#list]))
end

function Eta.format(ms, t)
    if ms == nil then
        return t('ETA_ESTIMATING')
    end
    local minutes = math.ceil(ms / 60000)
    if minutes <= 1 then
        return t('ETA_UNDER_MINUTE')
    end
    return t('ETA_MINUTES', { MINUTES = minutes })
end

Shepherd.Eta = Eta
