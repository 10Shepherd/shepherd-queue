Shepherd = Shepherd or {}

-- Temporary priority passes, kept in resource KVP so they survive restarts.
-- Keyed by Discord ID, or by Rockstar license for players without Discord.
local Passes = {}
Passes.__index = Passes

local KVP_KEY = 'passes'

function Passes.new(opts)
    local self = setmetatable({ rt = opts.runtime, passes = {} }, Passes)
    local ok, stored = pcall(self.rt.json.decode, self.rt.kvpGet(KVP_KEY) or '')
    if ok and type(stored) == 'table' then
        for id, pass in pairs(stored) do
            if
                type(id) == 'string'
                and type(pass) == 'table'
                and tonumber(pass.priority)
                and tonumber(pass.expires)
            then
                self.passes[id] = pass
            end
        end
    end
    return self
end

function Passes:save()
    self.rt.kvpSet(KVP_KEY, self.rt.json.encode(self.passes))
end

function Passes:prune()
    local now, changed = self.rt.now(), false
    for id, pass in pairs(self.passes) do
        if pass.expires <= now then
            self.passes[id] = nil
            changed = true
        end
    end
    if changed then
        self:save()
    end
end

function Passes:grant(id, priority, hours, by, note)
    self.passes[id] = {
        priority = priority,
        expires = self.rt.now() + math.floor(hours * 3600),
        by = by,
        note = note ~= '' and note or nil,
    }
    self:save()
    return self.passes[id]
end

function Passes:remove(id)
    if not self.passes[id] then
        return false
    end
    self.passes[id] = nil
    self:save()
    return true
end

-- The pass for the first id that has one, or nil.
function Passes:find(...)
    self:prune()
    for i = 1, select('#', ...) do
        local id = select(i, ...)
        if id and self.passes[id] then
            return self.passes[id], id
        end
    end
    return nil
end

-- Sorted by expiry: { { id, priority, expires, by, note } }
function Passes:list()
    self:prune()
    local out = {}
    for id, pass in pairs(self.passes) do
        out[#out + 1] = { id = id, priority = pass.priority, expires = pass.expires, by = pass.by, note = pass.note }
    end
    table.sort(out, function(a, b)
        return a.expires < b.expires
    end)
    return out
end

Shepherd.Passes = Passes
