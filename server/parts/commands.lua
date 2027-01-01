Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, Priority, Webhook, Eta, HttpApi, Locale =
    Shepherd.Util, Shepherd.Priority, Shepherd.Webhook, Shepherd.Eta, Shepherd.HttpApi, Shepherd.Locale

-- Read once at start; changing them needs a resource restart.
local RESTART_ONLY = {
    'webhook.enabled',
    'command',
    'hostname.enabled',
    'hostname.intervalMs',
    'manageHardcap',
    'httpApi',
    'statusBoard.enabled',
    'adminBoard.enabled',
    'adminBoard.saveStats',
    'playtime.enabled',
    'restart.enabled',
    'discordAlert.enabled',
    'joinLog',
    'playtimeCommand',
}

local function settingAt(root, path)
    local value = root
    for part in path:gmatch('[^.]+') do
        if type(value) ~= 'table' then
            return nil
        end
        value = value[part]
    end
    return value
end

function Shepherd.QueueParts.commands(Q)
    local settings, logger, t = Q.settings, Q.logger, Q.t
    local queue = Q.queue

    local function reloadConfig()
        local text = LoadResourceFile(Q.RESOURCE, 'config.lua')
        if not text then
            return { 'config.lua could not be read, nothing changed' }
        end
        local env = setmetatable({}, { __index = _G })
        local chunk, loadErr = load(text, '@config.lua', 't', env)
        local ok, runErr = false, loadErr
        if chunk then
            ok, runErr = pcall(chunk)
        end
        if not ok then
            return { 'config.lua has an error, nothing changed: ' .. tostring(runErr) }
        end
        local fresh, freshErrors, freshWarnings = Shepherd.ConfigCheck.normalize(env.Config)
        if #freshErrors > 0 then
            local lines = { 'config.lua has errors, nothing changed:' }
            for _, message in ipairs(freshErrors) do
                lines[#lines + 1] = '  ' .. message
            end
            return lines
        end
        local restart = {}
        for _, path in ipairs(RESTART_ONLY) do
            if not Util.deepEqual(settingAt(settings, path), settingAt(fresh, path)) then
                restart[#restart + 1] = path
            end
        end
        Util.replaceInto(settings, fresh)
        logger.debugEnabled = settings.debug
        for _, limit in ipairs({ Q.attempts, Q.tokenAttempts }) do
            limit.maxHits, limit.windowMs = settings.rateLimit.maxAttempts, settings.rateLimit.windowMs
        end
        Q.locale = Locale.new(settings.locale, settings.messages)

        local lines = { 'config.lua reloaded' }
        for _, message in ipairs(freshWarnings) do
            lines[#lines + 1] = 'warning: ' .. message
        end
        if #restart > 0 then
            lines[#lines + 1] = 'these changes apply after a restart: ' .. table.concat(restart, ', ')
        end
        for _, line in ipairs(lines) do
            logger.info(line)
        end
        return lines
    end

    exports('ReloadConfig', reloadConfig)

    local function httpStatus(url)
        local pending = promise.new()
        PerformHttpRequest(url, function(status)
            pending:resolve(tonumber(status) or 0)
        end, 'GET', '', {})
        SetTimeout(10000, function()
            pending:resolve(0)
        end)
        return Citizen.Await(pending)
    end

    exports('HealthCheck', function()
        local lines = {}
        local function add(level, text)
            lines[#lines + 1] = { level = level, text = 'queue: ' .. text }
        end

        for _, rank in ipairs(Priority.resolveRankings(Q.discord, settings.rankings)) do
            if not rank.roleId then
                add('warn', ('ranking role %q was not found in the guild'):format(rank.role))
            end
        end
        if #settings.rankings == 0 then
            add('warn', 'Rankings is empty, so everyone gets DefaultPriority')
        end
        if settings.requireSteam then
            for _, problem in ipairs(Util.steamProblems(GetConvar)) do
                add(problem.level, problem.text)
            end
        end
        if settings.manageHardcap and GetResourceState('hardcap') == 'started' then
            add('warn', 'hardcap is still running and will bypass the queue; remove `ensure hardcap` from server.cfg')
        end

        local actionsUrl = GetConvar('shepherd_queue_actions_webhook', '')
        local adminHook = settings.adminBoard.enabled
            or not Webhook.isValidUrl(actionsUrl) and (settings.discordAlert.enabled or settings.command.enabled)
        for _, hook in ipairs({
            { settings.webhook.enabled, 'queue webhook', 'shepherd_queue_webhook' },
            { settings.statusBoard.enabled, 'status board', 'shepherd_queue_status_webhook' },
            { adminHook, 'staff webhook', 'shepherd_queue_admin_webhook' },
            { actionsUrl ~= '', 'staff log', 'shepherd_queue_actions_webhook' },
            { settings.joinLog.enabled, 'join log', 'shepherd_queue_joinlog_webhook' },
        }) do
            if hook[1] then
                local url = GetConvar(hook[3], '')
                if url == '' and hook[3] == 'shepherd_queue_admin_webhook' and not settings.adminBoard.enabled then
                    add('ok', 'Discord outage alerts and staff actions go to the console only (no shepherd_queue_admin_webhook)')
                elseif not Webhook.isValidUrl(url) then
                    add('fail', ('%s: `set %s "..."` is missing or not a Discord webhook URL'):format(hook[2], hook[3]))
                else
                    local status = httpStatus(url)
                    if status == 200 then
                        add('ok', hook[2] .. ': webhook works')
                    elseif status == 401 or status == 404 then
                        add('fail', ('%s: Discord rejected the webhook (HTTP %d)'):format(hook[2], status))
                    else
                        add('warn', ('%s: could not verify the webhook (HTTP %s)'):format(hook[2], tostring(status)))
                    end
                end
            end
        end

        for _, department in ipairs(settings.departments.enabled and settings.departments.list or {}) do
            local duty = department.duty
            if duty and GetResourceState(duty.resource) ~= 'started' then
                add('warn', ('%s: %s is not running, so nobody counts as on duty'):format(department.name, duty.resource))
            end
        end

        if Q.needsDatabase() then
            if not Q.db:available() then
                add('fail', 'database features are on but oxmysql is not started')
            elseif Q.db:ping() then
                add('ok', 'database: oxmysql answers')
            else
                add('fail', 'database: oxmysql did not answer a test query; check mysql_connection_string')
            end
        end
        if settings.httpApi.enabled and #GetConvar('shepherd_queue_api_key', '') < 16 then
            add('fail', 'HttpApi is on but shepherd_queue_api_key is missing or shorter than 16 characters')
        end
        if settings.httpApi.enabled and #settings.httpApi.allowedIps == 0 then
            add('warn', "HttpApi answers any address and its key travels unencrypted; set AllowedIps to your bot's or HTTPS proxy's IP")
        end
        if
            settings.command.enabled and not IsPrincipalAceAllowed('group.admin', 'command.' .. settings.command.name)
        then
            add(
                'warn',
                ('group.admin cannot use `%s` (add_ace group.admin command.%s allow)'):format(
                    settings.command.name,
                    settings.command.name
                )
            )
        end
        if not Q.locale.known then
            add('warn', ('locale %q not found; using English'):format(settings.locale))
        end
        if #lines == 0 then
            add('ok', 'no problems found')
        end
        return lines
    end)

    local function findQueued(arg)
        local list = queue:list()
        local position = tostring(arg or ''):match('^#(%d+)$')
        if position then
            return list[tonumber(position)]
        end
        local id = tonumber(arg)
        for _, entry in ipairs(list) do
            if entry.source == id then
                return entry
            end
        end
        return nil
    end

    -- player: Discord ID, license:xxx or server ID. Returns the pass key and a label.
    local function passTarget(arg)
        arg = tostring(arg or '')
        if arg:match('^%d+$') and #arg >= 17 and #arg <= 20 then
            return arg, '<@' .. arg .. '>'
        end
        local license = arg:match('^license:(%w+)$')
        if license then
            return license, 'license:' .. license
        end
        local id = tonumber(arg)
        if id and GetPlayerName(id) then
            local identifiers = GetPlayerIdentifiers(id)
            local key = Util.findIdentifier(identifiers, 'discord') or Util.findIdentifier(identifiers, 'license')
            if key then
                return key, ('%s (#%d)'):format(Util.safeName(GetPlayerName(id)), id)
            end
        end
        return nil
    end

    local function hoursLeft(expires)
        return math.max(0, expires - os.time()) / 3600
    end

    local staffHook
    do
        local url, username = Webhook.staffLog(GetConvar, settings.adminBoard.username)
        if url then
            staffHook = Webhook.new({
                url = url,
                username = username,
                logger = logger,
                runtime = { send = PerformHttpRequest, json = json, sleep = Wait, createThread = CreateThread },
            })
        end
        local actionsUrl = GetConvar('shepherd_queue_actions_webhook', '')
        if actionsUrl ~= '' and not Webhook.isValidUrl(actionsUrl) then
            logger.warn('the shepherd_queue_actions_webhook convar is not a Discord webhook URL')
        end
    end

    local function playerField(name, discordId)
        return Util.escapeMarkdown(name) .. (discordId and (' <@%s>'):format(discordId) or '')
    end

    local function onlineField(src)
        return playerField(
            ('%s (#%d)'):format(Util.safeName(GetPlayerName(src) or '?'), src),
            Util.findIdentifier(GetPlayerIdentifiers(src), 'discord')
        )
    end

    -- A license identifies a player, so only its start is posted.
    local function passField(key, label)
        if label == 'license:' .. key then
            return ('`license:%s…`'):format(key:sub(1, 6))
        elseif label == '<@' .. key .. '>' then
            return label
        end
        return playerField(label, key:match('^%d+$') and #key >= 17 and #key <= 20 and key or nil)
    end

    -- src: staff member, 0 for the console, nil for the queue itself.
    -- fields: { <locale key STAFFLOG_*>, value } pairs, already escaped.
    local function logStaff(src, event, fields)
        if not staffHook then
            return
        end
        local list = {}
        if src then
            local staff = src == 0 and 'Console' or onlineField(src)
            list[1] = { name = t('STAFFLOG_STAFF'), value = staff, inline = true }
        end
        for _, field in ipairs(fields) do
            if field[2] and field[2] ~= '' then
                list[#list + 1] = { name = t('STAFFLOG_' .. field[1]), value = field[2], inline = true }
            end
        end
        staffHook:postEmbed({
            title = t('STAFFLOG_' .. event),
            color = 3447003,
            fields = list,
            timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ'),
        })
    end

    function Q.logBlocked(src, role)
        role = tostring(role)
        logStaff(nil, 'BLOCKED', {
            { 'PLAYER', onlineField(src) },
            { 'ROLE', role:match('^%d+$') and ('<@&%s>'):format(role) or Util.escapeMarkdown(role) },
        })
    end

    function Q.logAlt(src, accounts)
        local lines = {}
        for i = 1, math.min(#accounts, 5) do
            local account = accounts[i]
            lines[i] = playerField(account.name, account.discordId) .. ' ' .. passField(account.license, 'license:' .. account.license)
        end
        if #accounts > 5 then
            lines[6] = ('+%d'):format(#accounts - 5)
        end
        logStaff(nil, 'ALT', {
            { 'PLAYER', onlineField(src) },
            { 'ALT_ACCOUNTS', table.concat(lines, '\n') },
        })
    end

    function Q.logAutoLock(locked)
        logStaff(nil, locked and 'AUTO_LOCK' or 'AUTO_UNLOCK', {
            { 'PRIORITY', locked and tostring(Q.lock.maxPriority) },
        })
    end

    local function onQueueCommand(src, args, reply)
        local staff = src == 0 and 'console' or Util.safeName(GetPlayerName(src) or src)
        local name = settings.command.name
        local action = tostring(args[1] or 'list'):lower()

        if action == 'list' then
            local now = GetGameTimer()
            local list = queue:list()
            reply(('%d waiting, %d loading in'):format(#list, Q.connectingCount()))
            for position, entry in ipairs(list) do
                reply(
                    ('#%d  id %s  %s  priority %s  waiting %ds%s'):format(
                        position,
                        tostring(entry.source),
                        entry.name,
                        tostring(entry.base),
                        (now - (entry.since or now)) // 1000,
                        entry.goneAt and '  (disconnected, place held)' or ''
                    )
                )
            end
            return
        end

        if action == 'reload' then
            for _, line in ipairs(reloadConfig()) do
                reply(line)
            end
            return
        end

        if action == 'lock' then
            local maxPriority = tonumber(args[2])
            local message = Util.truncate(table.concat(args, ' ', maxPriority and 3 or 2), 200)
            maxPriority = maxPriority or settings.lock.defaultMaxPriority
            local removed = Q.setLock(maxPriority, message, staff)
            logger.info(('%s locked the queue to priority %s or better'):format(staff, tostring(maxPriority)))
            logStaff(src, 'LOCK', {
                { 'PRIORITY', tostring(maxPriority) },
                { 'MESSAGE', Util.escapeMarkdown(message, 200) },
                { 'REMOVED', removed > 0 and tostring(removed) },
            })
            reply(
                ('queue locked: only priority %s or better may join%s. `%s unlock` opens it again.'):format(
                    tostring(maxPriority),
                    removed > 0 and (' (%d waiting players were removed)'):format(removed) or '',
                    name
                )
            )
            Q.publishStatus()
            return
        end

        if action == 'unlock' then
            if Q.clearLock() then
                logger.info(('%s unlocked the queue'):format(staff))
                logStaff(src, 'UNLOCK', {})
                reply('queue unlocked')
                Q.publishStatus()
            else
                reply('the queue is not locked')
            end
            return
        end

        if action == 'pass' then
            if tostring(args[2]):lower() == 'remove' then
                local key, label = passTarget(args[3])
                if key and Q.passes:remove(key) then
                    logger.info(('%s removed the priority pass of %s'):format(staff, label))
                    logStaff(src, 'PASS_REMOVED', { { 'PLAYER', passField(key, label) } })
                    reply(('pass removed for %s'):format(label))
                else
                    reply('no pass found; use a Discord ID, license:xxx or a server ID')
                end
                return
            end
            local key, label = passTarget(args[2])
            local priority, hours = tonumber(args[3]), tonumber(args[4])
            if not key or not priority or not hours or hours <= 0 or hours > settings.passes.maxHours then
                reply(
                    ('usage: %s pass <discord id | license:xxx | server id> <priority> <hours, up to %d> [note]'):format(
                        name,
                        settings.passes.maxHours
                    )
                )
                return
            end
            local note = Util.truncate(table.concat(args, ' ', 5), 100)
            Q.passes:grant(key, priority, hours, staff, note)
            logger.info(
                ('%s gave %s priority %s for %s hours'):format(staff, label, tostring(priority), tostring(hours))
            )
            logStaff(src, 'PASS', {
                { 'PLAYER', passField(key, label) },
                { 'PRIORITY', tostring(priority) },
                { 'HOURS', tostring(hours) },
                { 'NOTE', Util.escapeMarkdown(note) },
            })
            reply(('%s has priority %s for %s hours'):format(label, tostring(priority), tostring(hours)))
            return
        end

        if action == 'passes' then
            local list = Q.passes:list()
            reply(('%d active priority passes'):format(#list))
            for _, pass in ipairs(list) do
                reply(
                    ('%s  priority %s  %.1fh left  by %s%s'):format(
                        pass.id,
                        tostring(pass.priority),
                        hoursLeft(pass.expires),
                        tostring(pass.by),
                        pass.note and ('  "%s"'):format(pass.note) or ''
                    )
                )
            end
            return
        end

        if action == 'front' or action == 'kick' then
            local entry = findQueued(args[2])
            if not entry then
                reply(
                    ('no queued player matches %q; use the id or #position from /%s list'):format(
                        tostring(args[2]),
                        name
                    )
                )
                return
            end
            if action == 'front' then
                queue:moveToFront(entry.key)
                logger.info(('%s moved %s to the front of the queue'):format(staff, entry.name))
                logStaff(src, 'FRONT', { { 'PLAYER', playerField(entry.name, entry.discordId) } })
                reply(('%s is now at the front of the queue'):format(entry.name))
            else
                local reason = Util.truncate(table.concat(args, ' ', 3), 200)
                queue:remove(entry.key)
                Q.settle(entry.key, 'kicked', reason ~= '' and reason or nil)
                Q.stats.kicks = Q.stats.kicks + 1
                logger.info(('%s removed %s from the queue'):format(staff, entry.name))
                logStaff(src, 'KICK', {
                    { 'PLAYER', playerField(entry.name, entry.discordId) },
                    { 'REASON', Util.escapeMarkdown(reason, 200) },
                })
                Q.notify('removed', 'KICKED', entry.name)
                Q.left(entry, 'kicked')
                reply(('%s was removed from the queue'):format(entry.name))
            end
            Q.updateDisplays()
            return
        end

        reply(('usage: %s list | front <id or #position> | kick <id or #position> [reason] | reload'):format(name))
        reply(
            ('       %s lock [max priority] [message] | unlock | pass <player> <priority> <hours> [note]'):format(name)
        )
        reply(('       %s pass remove <player> | passes'):format(name))
    end

    local MENU_ACTIONS = { list = true, front = true, kick = true, pass = true, lock = true, unlock = true }

    local function openMenu(src)
        local now = GetGameTimer()
        local entries = {}
        for position, entry in ipairs(queue:list()) do
            entries[position] = {
                id = entry.source,
                name = Util.safeName(entry.name),
                priority = entry.base,
                waited = (now - (entry.since or now)) // 1000,
                held = entry.goneAt ~= nil,
            }
        end
        TriggerClientEvent('shepherd-queue:openMenu', src, {
            entries = entries,
            loading = Q.connectingCount(),
            locked = Q.lock ~= nil,
            lockPriority = settings.lock.defaultMaxPriority,
            maxHours = settings.passes.maxHours,
        })
    end

    if settings.command.enabled then
        RegisterCommand(settings.command.name, function(src, args)
            if src ~= 0 and tostring(args[1] or 'list'):lower() == 'list' then
                return openMenu(src)
            end
            local reply, send = Util.replier(src, 'Queue')
            onQueueCommand(src, args, reply)
            send()
        end, true)

        -- Any client can send this, so check the command permission
        RegisterNetEvent('shepherd-queue:menuAction')
        AddEventHandler('shepherd-queue:menuAction', function(args)
            local src = tonumber(source)
            if not src or src <= 0 or not IsPlayerAceAllowed(src, 'command.' .. settings.command.name) then
                return
            end
            if type(args) ~= 'table' or #args > 5 or not MENU_ACTIONS[args[1]] then
                return
            end
            local clean = {}
            for i = 1, #args do
                if type(args[i]) ~= 'string' or #args[i] > 1000 then
                    return
                end
                clean[i] = args[i]
            end
            if clean[1] ~= 'list' then
                local reply, send = Util.replier(src, 'Queue')
                onQueueCommand(src, clean, reply)
                send()
            end
            openMenu(src)
        end)
    end

    exports('GetQueueList', function()
        local now = GetGameTimer()
        local out = {}
        for position, entry in ipairs(queue:list()) do
            out[position] = {
                position = position,
                source = entry.source,
                name = entry.name,
                priority = entry.base,
                waitingSeconds = (now - (entry.since or now)) // 1000,
                disconnected = entry.goneAt ~= nil,
            }
        end
        return out
    end)

    exports('GetQueueSize', function()
        return queue:size()
    end)

    exports('GetQueuePosition', function(src)
        local id = tonumber(src)
        local license = id and Util.findIdentifier(GetPlayerIdentifiers(id), 'license')
        return license and queue:position(license) or nil
    end)

    exports('GetConnectingCount', function()
        return Q.connectingCount()
    end)

    local function playtimeOf(src)
        local id = tonumber(src)
        local license = id and GetPlayerName(id) and Util.findIdentifier(GetPlayerIdentifiers(id), 'license')
        if not license or not Q.dbReady or not settings.playtime.enabled then
            return nil
        end
        local minutes = Q.loadPlaytime(license)
        local session = Q.sessions[license]
        if session then
            minutes = minutes + (GetGameTimer() - session.flushedAt) // 60000
        end
        return minutes
    end

    exports('GetPlaytimeMinutes', playtimeOf)

    if settings.playtimeCommand.enabled then
        RegisterCommand(settings.playtimeCommand.name, function(src, args)
            local function reply(message)
                if src == 0 then
                    print(message)
                else
                    Util.notify(src, t('CHAT_AUTHOR'), message)
                end
            end
            if not (settings.playtime.enabled and Q.dbReady) then
                return reply(t('PLAYTIME_OFF'))
            end
            local target = src
            if args[1] then
                if src ~= 0 and not IsPlayerAceAllowed(src, 'shepherd.playtime.others') then
                    return reply(t('PLAYTIME_NO_ACCESS'))
                end
                target = tonumber(args[1])
            elseif src == 0 then
                return reply(('usage: %s <server id>'):format(settings.playtimeCommand.name))
            end
            local minutes = playtimeOf(target)
            if not minutes then
                return reply(t('PLAYTIME_NOT_FOUND'))
            end
            reply(t(target == src and 'PLAYTIME_SELF' or 'PLAYTIME_OTHER', {
                NAME = Util.safeName(GetPlayerName(target) or '?'),
                HOURS = minutes // 60,
                MINUTES = minutes % 60,
            }))
        end, false)
    end

    exports('GrantPriorityPass', function(target, priority, hours, note)
        local key = passTarget(target)
        priority, hours = tonumber(priority), tonumber(hours)
        if not key or not priority or not hours or hours <= 0 or hours > settings.passes.maxHours then
            return false
        end
        Q.passes:grant(
            key,
            priority,
            hours,
            GetInvokingResource() or 'export',
            Util.truncate(tostring(note or ''), 100)
        )
        return true
    end)

    exports('RemovePriorityPass', function(target)
        local key = passTarget(target)
        return key ~= nil and Q.passes:remove(key)
    end)

    exports('GetPriorityPasses', function()
        return Q.passes:list()
    end)

    exports('IsQueueLocked', function()
        return Q.lock ~= nil, Q.lock and Q.lock.maxPriority or nil
    end)

    local key = GetConvar('shepherd_queue_api_key', '')
    if not settings.httpApi.enabled then
        return
    end
    if #key < 16 then
        logger.warn('HttpApi.Enabled is true but shepherd_queue_api_key is missing or shorter than 16 characters')
        return
    end
    SetHttpHandler(HttpApi.handler({
        key = key,
        json = json,
        clock = GetGameTimer,
        logger = logger,
        allowedIps = settings.httpApi.allowedIps,
        maxBadKeys = settings.httpApi.maxBadKeys,
        lockoutMs = settings.httpApi.lockoutMs,
        status = function()
            local state = Q.serverState()
            return {
                locked = Q.lock ~= nil,
                queued = queue:size(),
                loading = state.connecting,
                players = state.players,
                maxPlayers = state.maxClients,
            }
        end,
        position = function(discordId)
            local now = GetGameTimer()
            for position, entry in ipairs(queue:list()) do
                if entry.discordId == discordId then
                    local waitMs = Q.eta:estimateMs(position, now)
                    return {
                        queued = true,
                        position = position,
                        size = queue:size(),
                        eta = Eta.format(waitMs, t),
                        etaSeconds = waitMs and math.floor(waitMs / 1000) or nil,
                    }
                end
            end
            return { queued = false }
        end,
    }))
    logger.info(('HTTP API enabled at /%s/status and /%s/position/<discordId>'):format(Q.RESOURCE, Q.RESOURCE))
end
