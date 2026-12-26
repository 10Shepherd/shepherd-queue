Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, Passes = Shepherd.Util, Shepherd.Passes

-- Who may join and with what boost: blocked roles, department balancing, priority passes and the queue lock.
function Shepherd.QueueParts.access(Q)
    local settings, logger, t = Q.settings, Q.logger, Q.t
    local discord = Q.discord

    Q.roles = {} -- license -> { [roleId] = true }, read when the player connected and kept current by rolesChanged

    local function roleId(ref)
        local ok, id = pcall(discord.FetchRoleID, discord, ref)
        return ok and id or nil
    end

    -- Role IDs for a list of IDs, aliases or names (unknown ones are skipped).
    local function resolve(refs)
        local ids = {}
        for _, ref in ipairs(refs) do
            ids[#ids + 1] = roleId(ref)
        end
        return ids
    end

    local function hasAny(roles, ids)
        if not roles then
            return false
        end
        for _, id in ipairs(ids) do
            if roles[id] then
                return true
            end
        end
        return false
    end

    function Q.roleSet(list)
        local set = {}
        for _, id in ipairs(type(list) == 'table' and list or {}) do
            set[tostring(id)] = true
        end
        return set
    end

    -- Whether connecting needs the player's Discord roles.
    function Q.needsRoles()
        return #settings.rankings > 0 or #settings.blocked.roles > 0 or settings.departments.enabled
    end

    -- Blocked roles ---------------------------------------------------------------------

    -- Returns the message for the player and the role from the config, or nil.
    function Q.blockedMessage(roles)
        for _, rule in ipairs(settings.blocked.roles) do
            if hasAny(roles, resolve({ rule.role })) then
                return rule.message ~= '' and rule.message or t('MSG_BLOCKED'), rule.role
            end
        end
        return nil
    end

    -- Departments -----------------------------------------------------------------------

    function Q.departmentCounts()
        local counts = {}
        for index, department in ipairs(settings.departments.list) do
            local ids, count = resolve(department.roles), 0
            for license in pairs(Q.inGame) do
                if hasAny(Q.roles[license], ids) then
                    count = count + 1
                end
            end
            counts[index] = { name = department.name, count = count, department = department, ids = ids }
        end
        return counts
    end

    -- The department boost for a connecting player whose department is short-handed, or nil.
    function Q.departmentBoost(roles)
        if not settings.departments.enabled then
            return nil
        end
        local best
        for _, entry in ipairs(Q.departmentCounts()) do
            local department = entry.department
            if entry.count < department.minOnline and hasAny(roles, entry.ids) then
                if not best or department.priority < best.priority then
                    best = {
                        priority = department.priority,
                        message = t('MSG_DEPARTMENT', { DEPARTMENT = department.name }),
                        name = department.name,
                    }
                end
            end
        end
        return best
    end

    -- Roles of players already online when the resource starts, and live role changes.
    if Q.needsRoles() then
        CreateThread(function()
            Wait(5000)
            for _, player in ipairs(GetPlayers()) do
                local license = Util.findIdentifier(GetPlayerIdentifiers(player), 'license')
                if license and not Q.roles[license] then
                    local ok, roles = pcall(discord.GetDiscordRoles, discord, tonumber(player))
                    if ok and type(roles) == 'table' then
                        Q.roles[license] = Q.roleSet(roles)
                    end
                end
            end
        end)
    end

    AddEventHandler('shepherd-discord:rolesChanged', function(src, change)
        local id = tonumber(src)
        if not id or type(change) ~= 'table' then
            return
        end
        local license = Util.findIdentifier(GetPlayerIdentifiers(id), 'license')
        if not license then
            return
        end
        Q.roles[license] = Q.roleSet(change.roles)
        if settings.blocked.kickOnline and Q.inGame[license] == id then
            local message, role = Q.blockedMessage(Q.roles[license])
            if message then
                logger.info(
                    ('%s was given a blocked Discord role; removing them'):format(
                        Util.safeName(GetPlayerName(id) or license)
                    )
                )
                Q.logBlocked(id, role) -- first, while their identifiers can still be read
                DropPlayer(id, Q.prefixed(message))
            end
        end
    end)

    -- Priority passes ---------------------------------------------------------------------

    Q.passes = Passes.new({
        runtime = { kvpGet = GetResourceKvpString, kvpSet = SetResourceKvp, json = json, now = os.time },
    })

    -- A connecting player's pass, by Discord ID first, then license.
    function Q.passFor(discordId, license)
        return Q.passes:find(discordId, license)
    end

    -- Queue lock --------------------------------------------------------------------------

    local LOCK_KEY = 'queuelock'
    do
        local ok, stored = pcall(json.decode, GetResourceKvpString(LOCK_KEY) or '')
        if ok and type(stored) == 'table' and tonumber(stored.maxPriority) then
            Q.lock = stored
            logger.warn(
                ('the queue is locked (only priority %s or better may join); use `%s unlock` to open it'):format(
                    tostring(stored.maxPriority),
                    settings.command.name
                )
            )
        end
    end

    function Q.setLock(maxPriority, message, by)
        Q.lock = { maxPriority = maxPriority, message = message ~= '' and message or nil, by = by }
        SetResourceKvp(LOCK_KEY, json.encode(Q.lock))
        -- Players already waiting who may not join now are told and removed.
        local removed = 0
        for _, entry in ipairs(Q.queue:list()) do
            if (entry.base or entry.priority) > maxPriority then
                Q.queue:remove(entry.key)
                Q.settle(entry.key, 'kicked', Q.lockMessage())
                removed = removed + 1
            end
        end
        return removed
    end

    function Q.clearLock()
        local was = Q.lock ~= nil
        Q.lock = nil
        SetResourceKvp(LOCK_KEY, '')
        return was
    end

    function Q.lockMessage()
        return Q.lock and (Q.lock.message or t('MSG_LOCKED')) or nil
    end
end
