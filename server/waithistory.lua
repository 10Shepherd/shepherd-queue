Shepherd = Shepherd or {}

local WaitHistory = {}
WaitHistory.__index = WaitHistory

local KEY = 'waithistory'
local KEEP_DAYS = 15 -- today and the 14 days the board can show

function WaitHistory.new(opts)
    local self = setmetatable({ rt = opts.runtime, days = {}, dirty = false }, WaitHistory)
    local ok, stored = pcall(self.rt.json.decode, self.rt.kvpGet(KEY) or '')
    for _, row in ipairs(ok and type(stored) == 'table' and stored or {}) do
        if type(row) == 'table' and type(row.day) == 'string' and tonumber(row.admitted) and tonumber(row.total) then
            self.days[#self.days + 1] = {
                day = row.day,
                admitted = math.floor(row.admitted),
                total = math.floor(row.total),
                max = math.floor(tonumber(row.max) or 0),
            }
        end
    end
    return self
end

function WaitHistory:record(day, seconds)
    local row = self.days[#self.days]
    if not row or row.day ~= day then
        row = { day = day, admitted = 0, total = 0, max = 0 }
        self.days[#self.days + 1] = row
        while #self.days > KEEP_DAYS do
            table.remove(self.days, 1)
        end
    end
    row.admitted = row.admitted + 1
    row.total = row.total + seconds
    row.max = math.max(row.max, seconds)
    self.dirty = true
end

function WaitHistory:before(day, count)
    local out = {}
    for i = #self.days, 1, -1 do
        if #out >= count then
            break
        end
        local row = self.days[i]
        if row.day < day then
            out[#out + 1] =
                { day = row.day, admitted = row.admitted, average = row.total // row.admitted, max = row.max }
        end
    end
    return out
end

function WaitHistory:save()
    if self.dirty then
        self.dirty = false
        self.rt.kvpSet(KEY, self.rt.json.encode(self.days))
    end
end

Shepherd.WaitHistory = WaitHistory
