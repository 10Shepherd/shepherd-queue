Shepherd = Shepherd or {}

local QueueCore = {}
QueueCore.__index = QueueCore

function QueueCore.new()
    return setmetatable({ entries = {}, order = {}, seq = 0, frontSeq = 0 }, QueueCore)
end

local function before(a, b)
    if a.priority ~= b.priority then
        return a.priority < b.priority
    end
    return a.seq < b.seq
end

function QueueCore:insertSorted(entry)
    local low, high = 1, #self.order
    while low <= high do
        local mid = (low + high) // 2
        if before(entry, self.order[mid]) then
            high = mid - 1
        else
            low = mid + 1
        end
    end
    table.insert(self.order, low, entry)
end

function QueueCore:removeFromOrder(entry)
    for i = 1, #self.order do
        if self.order[i] == entry then
            table.remove(self.order, i)
            return
        end
    end
end

function QueueCore:upsert(key, data)
    local entry = self.entries[key]
    if entry then
        local previousSource = entry.source
        entry.source = data.source
        entry.name = data.name
        entry.message = data.message
        if not entry.pinned and entry.base ~= data.priority then
            self:removeFromOrder(entry)
            entry.base = data.priority
            entry.priority = data.priority
            self:insertSorted(entry)
        end
        return entry, true, previousSource
    end

    self.seq = self.seq + 1
    entry = {
        key = key,
        seq = self.seq,
        source = data.source,
        base = data.priority, -- the rank priority
        priority = data.priority, -- what the queue sorts by (base minus any waiting bonus)
        message = data.message,
        name = data.name,
    }
    self.entries[key] = entry
    self:insertSorted(entry)
    return entry, false, nil
end

-- Staff override: put an entry ahead of everyone, including later reconnects.
function QueueCore:moveToFront(key)
    local entry = self.entries[key]
    if not entry then
        return false
    end
    self:removeFromOrder(entry)
    entry.priority = -math.huge
    self.frontSeq = self.frontSeq - 1
    entry.seq = self.frontSeq
    entry.pinned = true
    self:insertSorted(entry)
    return true
end

-- Recompute sort priorities (e.g. a waiting bonus); pinned entries stay at the front.
function QueueCore:reprioritize(effective)
    for _, entry in ipairs(self.order) do
        if not entry.pinned then
            entry.priority = effective(entry)
        end
    end
    -- Runs every second and rarely changes the order, so only sort when it did.
    for i = 2, #self.order do
        if before(self.order[i], self.order[i - 1]) then
            table.sort(self.order, before)
            return
        end
    end
end

function QueueCore:get(key)
    return self.entries[key]
end

function QueueCore:remove(key)
    local entry = self.entries[key]
    if entry then
        self.entries[key] = nil
        self:removeFromOrder(entry)
    end
    return entry
end

function QueueCore:position(key)
    local entry = self.entries[key]
    if not entry then
        return nil
    end
    for i = 1, #self.order do
        if self.order[i] == entry then
            return i
        end
    end
    return nil
end

function QueueCore:size()
    return #self.order
end

function QueueCore:at(index)
    return self.order[index]
end

function QueueCore:list()
    local out = {}
    for i = 1, #self.order do
        out[i] = self.order[i]
    end
    return out
end

function QueueCore.admissionCount(state)
    local freeSlots = state.maxClients - state.players - state.connecting
    local loadBudget = state.maxConnecting - state.connecting
    return math.max(0, math.min(freeSlots, loadBudget))
end

-- Slots a player needs free before joining: reserved slots are kept for priority <= maxPriority.
function QueueCore.slotsNeeded(priority, reserved)
    if reserved and reserved.count > 0 and priority > reserved.maxPriority then
        return reserved.count + 1
    end
    return 1
end

-- Entries to admit now, in queue order. A player who must leave reserved slots free
-- does not block a reserved-slot player behind them; disconnected players holding a place are skipped.
function QueueCore.pickAdmissions(state, entries, reserved)
    local free = state.maxClients - state.players - state.connecting
    local budget = state.maxConnecting - state.connecting
    local picked = {}
    for _, entry in ipairs(entries) do
        if free <= 0 or budget <= 0 then
            break
        end
        if not entry.goneAt and free >= QueueCore.slotsNeeded(entry.base or entry.priority, reserved) then
            picked[#picked + 1] = entry
            free = free - 1
            budget = budget - 1
        end
    end
    return picked
end

Shepherd.QueueCore = QueueCore
