local RESOURCE = GetCurrentResourceName()
local VERSION = GetResourceMetadata(RESOURCE, 'version', 0) or '0.0.0'
local REPOSITORY = GetResourceMetadata(RESOURCE, 'repository', 0) or ''

local Util, QueueCore, Priority, Webhook = Shepherd.Util, Shepherd.QueueCore, Shepherd.Priority, Shepherd.Webhook
local Eta, Version, RateLimit, HttpApi = Shepherd.Eta, Shepherd.Version, Shepherd.RateLimit, Shepherd.HttpApi
local Locale, StatusBoard = Shepherd.Locale, Shepherd.StatusBoard

local settings, errors, warnings = Shepherd.ConfigCheck.normalize(Config)
local logger = Util.newLogger(RESOURCE, settings.debug)
for _, message in ipairs(warnings) do
    logger.warn('config: ' .. message)
end
for _, message in ipairs(errors) do
    logger.error('config: ' .. message)
end

local locale = Locale.new(settings.locale, settings.messages)
if not locale.known then
    logger.warn(
        ('Locale %q not found (available: %s); using English'):format(
            settings.locale,
            table.concat(Locale.available(), ', ')
        )
    )
end
local function t(key, vars)
    return locale:t(key, vars)
end
local messages = setmetatable({}, {
    __index = function(_, key)
        return t(key)
    end,
})
local discord = exports['shepherd-discord']

local queue = QueueCore.new()
local waiters = {} -- license -> { promise, source, deferrals, frame }
local connecting = {} -- admitted but not yet joined
local inGame = {}
local crashed = {}
local eta = Eta.new()
local attempts = RateLimit.new(settings.rateLimit.maxAttempts, settings.rateLimit.windowMs)

if settings.updateCheck then
    Version.check({
        repository = REPOSITORY,
        current = VERSION,
        userAgent = ('%s/%s'):format(RESOURCE, VERSION),
        send = PerformHttpRequest,
        json = json,
        logger = logger,
    })
end

local webhook
do
    local url = GetConvar('shepherd_queue_webhook', '')
    if settings.webhook.enabled then
        if Webhook.isValidUrl(url) then
            webhook = Webhook.new({
                url = url,
                username = settings.webhook.username,
                playerLine = t('WEBHOOK_PLAYER'),
                logger = logger,
                runtime = { send = PerformHttpRequest, json = json, sleep = Wait, createThread = CreateThread },
            })
        else
            logger.warn(
                'Webhook.Enabled is true but the shepherd_queue_webhook convar is missing or not a Discord webhook URL'
            )
        end
    end
end

-- event: QUEUED, ADMITTED, LEFT or KICKED (locale keys WEBHOOK_<event>_TITLE and WEBHOOK_<event>)
local function notify(kind, event, playerName)
    if webhook then
        webhook:post(kind, t('WEBHOOK_' .. event .. '_TITLE'), playerName, t('WEBHOOK_' .. event))
    end
end

local function prefixed(message)
    return settings.prefix .. ' ' .. message
end

local function connectingCount()
    local count = 0
    for _ in pairs(connecting) do
        count = count + 1
    end
    return count
end

local function serverState()
    return {
        maxClients = GetConvarInt('sv_maxclients', 48),
        players = GetNumPlayerIndices(),
        connecting = connectingCount(),
        maxConnecting = settings.maxConnecting,
    }
end

local function isPresent(src)
    return GetPlayerName(src) ~= nil
end

local function settle(license, outcome, message)
    local waiter = waiters[license]
    if waiter then
        waiters[license] = nil
        waiter.promise:resolve({ outcome = outcome, message = message })
    end
end

local function left(entry, why)
    TriggerEvent('shepherd-queue:playerLeft', entry.source, entry.name, why)
end

local function queueMessage(entry, position, size, now)
    return Util.template(entry.message or messages.MSG_CONNECTING, {
        QUEUE_NUM = position,
        QUEUE_MAX = size,
        QUEUE_ETA = Eta.format(eta:estimateMs(position, now), t),
    })
end

local function updateDisplays()
    local entries = queue:list()
    local now = GetGameTimer()
    for position, entry in ipairs(entries) do
        local waiter = waiters[entry.key]
        if waiter then
            waiter.frame = waiter.frame % #settings.frames + 1
            pcall(
                waiter.deferrals.update,
                prefixed(queueMessage(entry, position, #entries, now) .. settings.frames[waiter.frame])
            )
        end
    end
end

local function admit(entry, now)
    queue:remove(entry.key)
    connecting[entry.key] = { source = entry.source, since = now, name = entry.name }
    eta:record(now)
    logger.info(('%s may join now'):format(entry.name))
    notify('success', 'ADMITTED', entry.name)
    TriggerEvent('shepherd-queue:playerAdmitted', entry.source, entry.name, (now - (entry.since or now)) // 1000)
    settle(entry.key, 'admitted')
end

local function processQueue()
    local now = GetGameTimer()

    for _, entry in ipairs(queue:list()) do
        if not isPresent(entry.source) then
            queue:remove(entry.key)
            settle(entry.key, 'gone')
            logger.debug(('%s left the queue'):format(entry.name))
            notify('removed', 'LEFT', entry.name)
            left(entry, 'left')
        end
    end

    for license, expiresAt in pairs(crashed) do
        if now >= expiresAt then
            crashed[license] = nil
        end
    end

    for license, loading in pairs(connecting) do
        if now - loading.since >= settings.connectingTimeoutMs then
            connecting[license] = nil
            logger.debug(('%s did not finish joining in time; slot released'):format(loading.name))
        elseif not isPresent(loading.source) then
            connecting[license] = nil
            logger.debug(('%s cancelled while loading; slot released'):format(loading.name))
        end
    end

    attempts:sweep(now)

    local aging = settings.timePriority
    if aging.enabled then
        queue:reprioritize(function(entry)
            local bonus = ((now - (entry.since or now)) // 60000) * aging.pointsPerMinute
            if aging.maxBonus > 0 then
                bonus = math.min(bonus, aging.maxBonus)
            end
            return entry.base - bonus
        end)
    end

    for _, entry in ipairs(QueueCore.pickAdmissions(serverState(), queue:list(), settings.reserved)) do
        admit(entry, now)
    end
end

local function rankPlayer(src, hasDiscord)
    if #settings.rankings == 0 then
        return { priority = settings.defaultPriority }
    end
    if not hasDiscord then
        if settings.whitelistRequired then
            return nil, messages.MSG_NOT_WHITELISTED
        end
        return { priority = settings.defaultPriority }
    end

    local ok, result = pcall(discord.GetDiscordRolesResult, discord, src)
    if not ok or type(result) ~= 'table' then
        logger.warn('shepherd-discord is not responding: ' .. tostring(result))
        result = { ok = false, reason = 'unavailable' }
    end

    if result.ok then
        local rankings = Priority.resolveRankings(discord, settings.rankings)
        local rank = Priority.pick(result.roles, rankings, settings.defaultPriority)
        if settings.whitelistRequired and not rank.ranked then
            return nil, messages.MSG_NOT_WHITELISTED
        end
        if settings.booster.enabled and settings.booster.priority < rank.priority then
            local okMember, member = pcall(discord.GetDiscordMember, discord, src)
            if okMember and type(member) == 'table' and member.boostingSince then
                rank = { priority = settings.booster.priority, message = messages.MSG_BOOSTER, ranked = rank.ranked }
            end
        end
        return rank
    end

    if result.reason == 'not_member' or result.reason == 'no_discord' then
        if settings.whitelistRequired then
            return nil, messages.MSG_NOT_WHITELISTED
        end
    elseif settings.whitelistRequired then
        -- Fail closed on whitelisted servers.
        return nil, messages.MSG_DISCORD_UNAVAILABLE
    else
        logger.warn(('could not read Discord roles (%s); using default priority'):format(tostring(result.reason)))
    end
    return { priority = settings.defaultPriority }
end

local function serverHasRoom(priority)
    local state = serverState()
    local free = state.maxClients - state.players - state.connecting
    return queue:size() == 0 and free >= QueueCore.slotsNeeded(priority, settings.reserved)
end

-- Other resources can veto a connection: AddEventHandler('shepherd-queue:checkPlayer', function(src, info, reject) ... end)
-- Handlers must decide immediately (no Wait).
local function externalRejection(src, info)
    local rejection
    TriggerEvent('shepherd-queue:checkPlayer', src, info, function(message)
        rejection = rejection or tostring(message or messages.MSG_REJECTED)
    end)
    return rejection
end

AddEventHandler('playerConnecting', function(playerName, _, deferrals)
    local src = tonumber(source)
    deferrals.defer()
    Wait(0)
    deferrals.update(prefixed(messages.MSG_CHECKING))

    local identifiers = GetPlayerIdentifiers(src)
    local license = Util.findIdentifier(identifiers, 'license')
    if not license then
        deferrals.done(prefixed(messages.MSG_LICENSE_REQUIRED))
        return
    end
    if settings.rateLimit.enabled then
        local waitMs = attempts:hit(license, GetGameTimer())
        if waitMs then
            logger.debug(('%s is reconnecting too quickly'):format(license))
            deferrals.done(prefixed(t('MSG_TOO_FAST', { SECONDS = math.ceil(waitMs / 1000) })))
            return
        end
    end
    if settings.requireSteam and not Util.findIdentifier(identifiers, 'steam') then
        deferrals.done(prefixed(messages.MSG_STEAM_REQUIRED))
        return
    end
    local hasDiscord = Util.findIdentifier(identifiers, 'discord') ~= nil
    if settings.requireDiscord and not hasDiscord then
        deferrals.done(prefixed(messages.MSG_DISCORD_REQUIRED))
        return
    end

    local rank, rejection = rankPlayer(src, hasDiscord)
    if not rank then
        deferrals.done(prefixed(rejection))
        return
    end
    if not isPresent(src) then
        return
    end

    local name = Util.safeName(playerName or GetPlayerName(src) or license)

    local crashExpires = crashed[license]
    if crashExpires and crashExpires > GetGameTimer() and settings.crash.priority < rank.priority then
        rank = { priority = settings.crash.priority, message = messages.MSG_CRASH_PRIORITY, ranked = rank.ranked }
        logger.info(('%s is reconnecting after a crash and gets crash priority'):format(name))
    end

    local veto = externalRejection(src, {
        name = name,
        license = license,
        discordId = Util.findIdentifier(identifiers, 'discord'),
        priority = rank.priority,
    })
    if veto then
        logger.info(('%s was rejected by another resource: %s'):format(name, Util.safeName(veto)))
        deferrals.done(prefixed(veto))
        return
    end

    -- Admitted player retrying while loading keeps their slot.
    if connecting[license] then
        connecting[license] = { source = src, since = GetGameTimer(), name = name }
        deferrals.done()
        return
    end

    if settings.onlyActiveWhenFull and serverHasRoom(rank.priority) then
        connecting[license] = { source = src, since = GetGameTimer(), name = name }
        deferrals.done()
        return
    end

    local entry, existed = queue:upsert(license, {
        source = src,
        priority = rank.priority,
        message = rank.message,
        name = name,
    })
    local previous = waiters[license]
    if previous and previous.source ~= src then
        waiters[license] = nil
        previous.promise:resolve({ outcome = 'superseded' })
    end

    local pending = promise.new()
    waiters[license] = { promise = pending, source = src, deferrals = deferrals, frame = 0 }
    entry.discordId = Util.findIdentifier(identifiers, 'discord')
    if not existed then
        entry.since = GetGameTimer()
        logger.info(('%s queued with priority %s'):format(name, tostring(entry.priority)))
        notify('info', 'QUEUED', name)
        TriggerEvent('shepherd-queue:playerQueued', src, name, entry.priority, queue:position(license))
    end

    processQueue()
    if waiters[license] and waiters[license].promise == pending then
        updateDisplays()
    end

    local result = Citizen.Await(pending)
    if result.outcome == 'admitted' then
        deferrals.update(prefixed(messages.MSG_CONNECTED))
        deferrals.done()
    elseif result.outcome == 'superseded' then
        deferrals.done(prefixed(messages.MSG_SUPERSEDED))
    elseif result.outcome == 'kicked' then
        deferrals.done(prefixed(result.message or messages.MSG_KICKED))
    end
end)

AddEventHandler('playerJoining', function()
    local src = tonumber(source)
    local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license')
    if not license then
        return
    end
    connecting[license] = nil
    inGame[license] = src
    crashed[license] = nil
    if queue:remove(license) then
        settle(license, 'gone')
    end
end)

AddEventHandler('playerDropped', function(reason)
    local src = tonumber(source)
    local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license')
    if not license then
        return
    end
    if inGame[license] == src then
        inGame[license] = nil
        logger.debug(('%s dropped: %s'):format(Util.safeName(GetPlayerName(src) or license), tostring(reason)))
        if settings.crash.enabled and Priority.isCrash(reason, settings.crash.reasons) then
            crashed[license] = GetGameTimer() + settings.crash.windowMs
            logger.info(
                ('%s crashed; crash priority for %d minutes'):format(
                    Util.safeName(GetPlayerName(src) or license),
                    settings.crash.windowMs // 60000
                )
            )
        end
    end
    -- Ignore drops from an older session of the same player.
    local entry = queue:get(license)
    if entry and entry.source == src then
        queue:remove(license)
        settle(license, 'gone')
        notify('removed', 'LEFT', entry.name)
        left(entry, 'left')
    end
    local loading = connecting[license]
    if loading and loading.source == src then
        connecting[license] = nil
    end
end)

CreateThread(function()
    local nextDisplay = 0
    while true do
        Wait(1000)
        processQueue()
        local now = GetGameTimer()
        if now >= nextDisplay then
            nextDisplay = now + settings.updateIntervalMs
            updateDisplays()
        end
    end
end)

local baseHostname = GetConvar('sv_hostname', '')
local appliedHostname = baseHostname

local function applyHostname(value)
    if value ~= appliedHostname then
        appliedHostname = value
        SetConvar('sv_hostname', value)
    end
end

if settings.hostname.enabled then
    CreateThread(function()
        while true do
            Wait(settings.hostname.intervalMs)
            local size = queue:size()
            if size > 0 then
                applyHostname(Util.template(settings.hostname.format, { QUEUE_SIZE = size, HOSTNAME = baseHostname }))
            else
                applyHostname(baseHostname)
            end
        end
    end)
end

for _, player in ipairs(GetPlayers()) do
    local src = tonumber(player)
    local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license')
    if license then
        inGame[license] = src
    end
end

local stoppedHardcap = false
if settings.manageHardcap and GetResourceState('hardcap') == 'started' then
    StopResource('hardcap')
    stoppedHardcap = true
    logger.info('stopped the hardcap resource so the queue can hold players when the server is full')
end

local startedAt = GetGameTimer()
local board
do
    local url = GetConvar('shepherd_queue_status_webhook', '')
    if settings.statusBoard.enabled then
        if Webhook.isValidUrl(url) then
            board = StatusBoard.new({
                url = url,
                username = settings.statusBoard.username,
                intervalSeconds = settings.statusBoard.intervalSeconds,
                t = t,
                logger = logger,
                runtime = {
                    send = PerformHttpRequest,
                    json = json,
                    kvpGet = GetResourceKvpString,
                    kvpSet = SetResourceKvp,
                },
            })
        else
            logger.warn(
                'StatusBoard.Enabled is true but the shepherd_queue_status_webhook convar is missing or not a Discord webhook URL'
            )
        end
    end
end

local function boardState(restarting)
    local state = serverState()
    local size = queue:size()
    local name = settings.statusBoard.serverName
    if name == '' then
        name = Util.truncate((baseHostname:gsub('%^%d', '')), 200)
    end
    return {
        serverName = name,
        restarting = restarting,
        players = state.players,
        maxPlayers = state.maxClients,
        queued = size,
        loading = state.connecting,
        wait = size == 0 and t('ETA_NONE') or Eta.format(eta:estimateMs(size + 1, GetGameTimer()), t),
        uptimeSeconds = (GetGameTimer() - startedAt) // 1000,
        unixTime = os.time(),
    }
end

if board then
    CreateThread(function()
        Wait(2000)
        while true do
            board:publish(boardState(false))
            Wait(settings.statusBoard.intervalSeconds * 1000)
        end
    end)
end

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then
        return
    end
    if board then
        board.busy = false
        board:publish(boardState(true))
    end
    for license, waiter in pairs(waiters) do
        waiters[license] = nil
        pcall(waiter.deferrals.done, prefixed(messages.MSG_RESTARTING))
    end
    if appliedHostname ~= baseHostname then
        SetConvar('sv_hostname', baseHostname)
    end
    if stoppedHardcap and GetResourceState('hardcap') == 'stopped' then
        StartResource('hardcap')
    end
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

local function onQueueCommand(src, args)
    local function reply(message)
        if src == 0 then
            print(message)
        else
            TriggerClientEvent('chat:addMessage', src, { args = { 'Queue', message } })
        end
    end
    local staff = src == 0 and 'console' or Util.safeName(GetPlayerName(src) or src)
    local name = settings.command.name
    local action = tostring(args[1] or 'list'):lower()

    if action == 'list' then
        local now = GetGameTimer()
        local list = queue:list()
        reply(('%d waiting, %d loading in'):format(#list, connectingCount()))
        for position, entry in ipairs(list) do
            reply(
                ('#%d  id %s  %s  priority %s  waiting %ds'):format(
                    position,
                    tostring(entry.source),
                    entry.name,
                    tostring(entry.base),
                    (now - (entry.since or now)) // 1000
                )
            )
        end
        return
    end

    if action == 'front' or action == 'kick' then
        local entry = findQueued(args[2])
        if not entry then
            reply(
                ('no queued player matches %q; use the id or #position from /%s list'):format(tostring(args[2]), name)
            )
            return
        end
        if action == 'front' then
            queue:moveToFront(entry.key)
            logger.info(('%s moved %s to the front of the queue'):format(staff, entry.name))
            reply(('%s is now at the front of the queue'):format(entry.name))
        else
            local reason = Util.truncate(table.concat(args, ' ', 3), 200)
            queue:remove(entry.key)
            settle(entry.key, 'kicked', reason ~= '' and reason or nil)
            logger.info(('%s removed %s from the queue'):format(staff, entry.name))
            notify('removed', 'KICKED', entry.name)
            left(entry, 'kicked')
            reply(('%s was removed from the queue'):format(entry.name))
        end
        updateDisplays()
        return
    end

    reply(('usage: %s list | %s front <id or #position> | %s kick <id or #position> [reason]'):format(name, name, name))
end

if settings.command.enabled then
    RegisterCommand(settings.command.name, onQueueCommand, true)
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
    return connectingCount()
end)

do
    local key = GetConvar('shepherd_queue_api_key', '')
    if settings.httpApi.enabled then
        if #key < 16 then
            logger.warn('HttpApi.Enabled is true but shepherd_queue_api_key is missing or shorter than 16 characters')
        else
            SetHttpHandler(HttpApi.handler({
                key = key,
                json = json,
                status = function()
                    local state = serverState()
                    return {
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
                            local waitMs = eta:estimateMs(position, now)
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
            logger.info(('HTTP API enabled at /%s/status and /%s/position/<discordId>'):format(RESOURCE, RESOURCE))
        end
    end
end
