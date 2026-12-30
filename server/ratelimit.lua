Shepherd = Shepherd or {}

-- Rejected attempts don't count.
local RateLimit = {}
RateLimit.__index = RateLimit

function RateLimit.new(maxHits, windowMs)
    return setmetatable({ maxHits = maxHits, windowMs = windowMs, hits = {} }, RateLimit)
end

local function prune(list, cutoff)
    while #list > 0 and list[1] <= cutoff do
        table.remove(list, 1)
    end
end

-- Returns nil if allowed, otherwise the milliseconds to wait.
function RateLimit:hit(key, now)
    local list = self.hits[key] or {}
    prune(list, now - self.windowMs)
    if #list >= self.maxHits then
        self.hits[key] = list
        return list[1] + self.windowMs - now
    end
    list[#list + 1] = now
    self.hits[key] = list
    return nil
end

function RateLimit:peek(key, now)
    local list = self.hits[key]
    if not list then
        return nil
    end
    prune(list, now - self.windowMs)
    return #list >= self.maxHits and list[1] + self.windowMs - now or nil
end

function RateLimit:sweep(now)
    for key, list in pairs(self.hits) do
        prune(list, now - self.windowMs)
        if #list == 0 then
            self.hits[key] = nil
        end
    end
end

Shepherd.RateLimit = RateLimit
