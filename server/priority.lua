Shepherd = Shepherd or {}

local Priority = {}

function Priority.pick(roleIds, rankings, defaultPriority)
    local has = {}
    for _, id in ipairs(roleIds or {}) do
        has[tostring(id)] = true
    end
    local best
    for _, rank in ipairs(rankings) do
        if rank.roleId and has[rank.roleId] and (best == nil or rank.priority < best.priority) then
            best = rank
        end
    end
    if best then
        return { priority = best.priority, message = best.message, ranked = true }
    end
    return { priority = defaultPriority, message = nil, ranked = false }
end

function Priority.resolveRankings(discord, rankings)
    local resolved = {}
    for _, rank in ipairs(rankings) do
        local ok, roleId = pcall(discord.FetchRoleID, discord, rank.role)
        resolved[#resolved + 1] = {
            role = rank.role,
            roleId = ok and type(roleId) == 'string' and roleId or nil,
            priority = rank.priority,
            message = rank.message,
        }
    end
    return resolved
end

function Priority.isCrash(reason, patterns)
    local text = tostring(reason or ''):lower()
    for _, pattern in ipairs(patterns) do
        if text:find(pattern, 1, true) then
            return true
        end
    end
    return false
end

Shepherd.Priority = Priority
