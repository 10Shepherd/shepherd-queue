Shepherd = Shepherd or {}

-- Daily counters for the staff board. Hours use the server's local time.
local Stats = {}
Stats.__index = Stats

function Stats.new(day)
    local hours = {}
    for i = 1, 24 do
        hours[i] = 0
    end
    return setmetatable({
        day = day,
        peakPlayers = 0,
        peakPlayersAt = nil,
        peakQueue = 0,
        peakQueueAt = nil,
        unique = {},
        uniqueCount = 0,
        admitted = 0,
        waitTotal = 0,
        waitMax = 0,
        queuedByHour = hours,
        rejected = {},
        crashes = 0,
        kicks = 0,
    }, Stats)
end

function Stats:sample(players, queued, unixTime)
    if players > self.peakPlayers then
        self.peakPlayers, self.peakPlayersAt = players, unixTime
    end
    if queued > self.peakQueue then
        self.peakQueue, self.peakQueueAt = queued, unixTime
    end
end

function Stats:joined(license)
    if not self.unique[license] then
        self.unique[license] = true
        self.uniqueCount = self.uniqueCount + 1
    end
end

function Stats:queued(hour)
    local index = (tonumber(hour) or 0) % 24 + 1
    self.queuedByHour[index] = self.queuedByHour[index] + 1
end

function Stats:admittedAfter(waitSeconds)
    self.admitted = self.admitted + 1
    self.waitTotal = self.waitTotal + waitSeconds
    self.waitMax = math.max(self.waitMax, waitSeconds)
end

function Stats:reject(reason)
    self.rejected[reason] = (self.rejected[reason] or 0) + 1
end

function Stats:averageWait()
    if self.admitted == 0 then
        return nil
    end
    return self.waitTotal // self.admitted
end

-- Hour (0-23) with the most players joining the queue, or nil if nobody queued.
function Stats:busiestHour()
    local best, count = nil, 0
    for i = 1, 24 do
        if self.queuedByHour[i] > count then
            best, count = i - 1, self.queuedByHour[i]
        end
    end
    return best, count
end

function Stats:encode(json)
    local data = {}
    for key, value in pairs(self) do
        data[key] = value
    end
    local unique = {}
    for license in pairs(self.unique) do
        unique[#unique + 1] = license
    end
    data.unique = unique
    return json.encode(data)
end

function Stats.decode(json, text)
    local ok, data = pcall(json.decode, text or '')
    if not ok or type(data) ~= 'table' or type(data.day) ~= 'string' then
        return nil
    end
    local stats = Stats.new(data.day)
    for key, value in pairs(data) do
        if key ~= 'unique' and stats[key] ~= nil and type(value) == type(stats[key]) then
            stats[key] = value
        end
    end
    stats.peakPlayersAt, stats.peakQueueAt = tonumber(data.peakPlayersAt), tonumber(data.peakQueueAt)
    for _, license in ipairs(type(data.unique) == 'table' and data.unique or {}) do
        stats.unique[license] = true
    end
    if type(data.queuedByHour) ~= 'table' or #data.queuedByHour ~= 24 then
        stats.queuedByHour = Stats.new(data.day).queuedByHour
    end
    return stats
end

Shepherd.Stats = Stats
