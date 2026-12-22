Shepherd = Shepherd or {}

local QueueCore = {}
QueueCore.__index = QueueCore

function QueueCore.new()
    return setmetatable({ entries = {}, order = {}, seq = 0 }, QueueCore)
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
        if entry.priority ~= data.priority then
            self:removeFromOrder(entry)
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
        priority = data.priority,
        message = data.message,
        name = data.name,
    }
    self.entries[key] = entry
    self:insertSorted(entry)
    return entry, false, nil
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

Shepherd.QueueCore = QueueCore
