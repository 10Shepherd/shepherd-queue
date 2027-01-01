Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, Passes = Shepherd.Util, Shepherd.Passes

function Shepherd.QueueParts.access(Q)
    local settings, logger, t = Q.settings, Q.logger, Q.t
    local discord = Q.discord

    Q.roles = {} -- license -> { [roleId] = true }

    local function roleId(ref)
        local ok, id = pcall(discord.FetchRoleID, discord, ref)
        return ok and id or nil
    end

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

    function Q.needsRoles()
        if #settings.rankings > 0 or #settings.blocked.roles > 0 then
            return true
        end
        for _, department in ipairs(settings.departments.enabled and settings.departments.list or {}) do
            if #department.roles > 0 then
                return true
            end
        end
        return false
    end

    function Q.blockedMessage(roles)
        for _, rule in ipairs(settings.blocked.roles) do
            if hasAny(roles, resolve({ rule.role })) then
                return rule.message ~= '' and rule.message or t('MSG_BLOCKED'), rule.role
            end
        end
        return nil
    end

    local dutyWarned = {} -- so a broken export is reported once

    local function dutyKey(department)
        return department.duty and department.duty.resource .. ':' .. department.duty.export
    end

    local function isOnDuty(department, src)
        local duty = department.duty
        local key = dutyKey(department)
        local ok, result = false, 'the resource is not running'
        if GetResourceState(duty.resource) == 'started' then
            ok, result = pcall(function()
                return exports[duty.resource][duty.export](nil, src)
            end)
        end
        if ok then
            dutyWarned[key] = nil
        elseif not dutyWarned[key] then
            dutyWarned[key] = true
            logger.warn(('%s: duty could not be read from %s, so nobody counts as on duty: %s'):format(
                department.name,
                key,
                tostring(result)
            ))
        end
        return ok and result == true
    end

    -- The role only matters when several departments share one duty export.
    local function isWorking(department, src, roles, ids, shared)
        if not department.duty then
            return hasAny(roles, ids)
        end
        return (not shared or hasAny(roles, ids)) and isOnDuty(department, src)
    end

    function Q.departmentCounts()
        local counts, users = {}, {}
        for _, department in ipairs(settings.departments.list) do
            local key = dutyKey(department)
            if key then
                users[key] = (users[key] or 0) + 1
            end
        end
        for index, department in ipairs(settings.departments.list) do
            local ids, count = resolve(department.roles), 0
            local shared = department.duty and users[dutyKey(department)] > 1
            for license, src in pairs(Q.inGame) do
                if isWorking(department, src, Q.roles[license], ids, shared) then
                    count = count + 1
                end
            end
            counts[index] = { name = department.name, count = count, department = department, ids = ids }
        end
        return counts
    end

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
                Q.logBlocked(id, role) -- before the drop, while their identifiers can still be read
                DropPlayer(id, Q.prefixed(message))
            end
        end
    end)

    Q.passes = Passes.new({
        runtime = { kvpGet = GetResourceKvpString, kvpSet = SetResourceKvp, json = json, now = os.time },
    })

    function Q.passFor(discordId, license)
        return Q.passes:find(discordId, license)
    end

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

    local keepOpen = false

    function Q.setLock(maxPriority, message, by)
        Q.lock = { maxPriority = maxPriority, message = message ~= '' and message or nil, by = by }
        SetResourceKvp(LOCK_KEY, json.encode(Q.lock))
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
        if was and Q.restartAt and Q.restartAt - GetGameTimer() <= settings.txAdmin.autoLock.beforeMs then
            keepOpen = true -- opened by staff, so it stays open for this restart
        end
        Q.lock = nil
        SetResourceKvp(LOCK_KEY, '')
        return was
    end

    function Q.lockMessage()
        if not Q.lock then
            return nil
        end
        if Q.lock.auto then
            return t('MSG_RESTART_LOCK', { MINUTES = Q.restartMinutes(GetGameTimer()) or 1 })
        end
        return Q.lock.message or t('MSG_LOCKED')
    end

    -- Never replaces a staff lock and isn't saved, so the server comes back open.

    local OVERDUE_MS = 5 * 60000 -- a restart this late isn't coming

    function Q.updateAutoLock(now)
        local rule = settings.txAdmin.autoLock
        local untilRestart = Q.restartAt and Q.restartAt - now
        if untilRestart and untilRestart < -OVERDUE_MS then
            untilRestart = nil
        end
        if not untilRestart then
            keepOpen = false
        end
        local wanted = rule.enabled and untilRestart ~= nil and untilRestart <= rule.beforeMs

        if wanted and not Q.lock and not keepOpen then
            Q.lock = { maxPriority = rule.maxPriority, auto = true }
            logger.info(('queue locked for the restart; priority %s or better may still join'):format(tostring(rule.maxPriority)))
            Q.logAutoLock(true)
        elseif not wanted and Q.lock and Q.lock.auto then
            Q.lock = nil
            logger.info('the restart is off; queue unlocked')
            Q.logAutoLock(false)
        else
            return
        end
        CreateThread(Q.publishStatus)
    end

    -- Waiting players keep their place, in case the restart is skipped.
    function Q.mayAdmit(entry)
        return not (Q.lock and Q.lock.auto) or (entry.base or entry.priority) <= Q.lock.maxPriority
    end
end
