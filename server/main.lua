local RESOURCE = GetCurrentResourceName()

local Util, QueueCore, Priority, Webhook = Shepherd.Util, Shepherd.QueueCore, Shepherd.Priority, Shepherd.Webhook

local settings, errors, warnings = Shepherd.ConfigCheck.normalize(Config)
local logger = Util.newLogger(RESOURCE, settings.debug)
for _, message in ipairs(warnings) do
    logger.warn('config: ' .. message)
end
for _, message in ipairs(errors) do
    logger.error('config: ' .. message)
end

local messages = settings.messages
local discord = exports['shepherd-discord']

local queue = QueueCore.new()
local waiters = {} -- license -> { promise, source, deferrals, frame }
local connecting = {} -- admitted but not yet joined
local inGame = {}
local crashed = {}

local webhook
do
    local url = GetConvar('shepherd_queue_webhook', '')
    if settings.webhook.enabled then
        if Webhook.isValidUrl(url) then
            webhook = Webhook.new({
                url = url,
                username = settings.webhook.username,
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

local function notify(kind, title, playerName, detail)
    if webhook then
        webhook:post(kind, title, playerName, detail)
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

local function settle(license, outcome)
    local waiter = waiters[license]
    if waiter then
        waiters[license] = nil
        waiter.promise:resolve(outcome)
    end
end

local function queueMessage(entry, position, size)
    return Util.template(entry.message or messages.MSG_CONNECTING, { QUEUE_NUM = position, QUEUE_MAX = size })
end

local function updateDisplays()
    local entries = queue:list()
    for position, entry in ipairs(entries) do
        local waiter = waiters[entry.key]
        if waiter then
            waiter.frame = waiter.frame % #settings.frames + 1
            pcall(
                waiter.deferrals.update,
                prefixed(queueMessage(entry, position, #entries) .. settings.frames[waiter.frame])
            )
        end
    end
end

local function admit(entry, now)
    queue:remove(entry.key)
    connecting[entry.key] = { source = entry.source, since = now, name = entry.name }
    logger.info(('%s may join now'):format(entry.name))
    notify('success', 'Player admitted', entry.name, 'is allowed to join now.')
    settle(entry.key, 'admitted')
end

local function processQueue()
    local now = GetGameTimer()

    for _, entry in ipairs(queue:list()) do
        if not isPresent(entry.source) then
            queue:remove(entry.key)
            settle(entry.key, 'gone')
            logger.debug(('%s left the queue'):format(entry.name))
            notify('removed', 'Left queue', entry.name, 'has left the queue.')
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

    local slots = QueueCore.admissionCount(serverState())
    for _ = 1, slots do
        local entry = queue:at(1)
        if not entry then
            break
        end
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

local function serverHasRoom()
    local state = serverState()
    return queue:size() == 0 and state.players + state.connecting < state.maxClients
end

AddEventHandler('playerConnecting', function(playerName, _, deferrals)
    local src = tonumber(source)
    deferrals.defer()
    Wait(0)
    deferrals.update(prefixed('Checking your details...'))

    local identifiers = GetPlayerIdentifiers(src)
    local license = Util.findIdentifier(identifiers, 'license')
    if not license then
        deferrals.done(prefixed(messages.MSG_LICENSE_REQUIRED))
        return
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

    -- Admitted player retrying while loading keeps their slot.
    if connecting[license] then
        connecting[license] = { source = src, since = GetGameTimer(), name = name }
        deferrals.done()
        return
    end

    if settings.onlyActiveWhenFull and serverHasRoom() then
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
        previous.promise:resolve('superseded')
    end

    local pending = promise.new()
    waiters[license] = { promise = pending, source = src, deferrals = deferrals, frame = 0 }
    if not existed then
        logger.info(('%s queued with priority %s'):format(name, tostring(entry.priority)))
        notify('info', 'Player queued', name, 'has been added to the queue.')
    end

    processQueue()
    if waiters[license] and waiters[license].promise == pending then
        updateDisplays()
    end

    local outcome = Citizen.Await(pending)
    if outcome == 'admitted' then
        deferrals.update(prefixed(messages.MSG_CONNECTED))
        deferrals.done()
    elseif outcome == 'superseded' then
        deferrals.done(prefixed(messages.MSG_SUPERSEDED))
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
        notify('removed', 'Left queue', entry.name, 'has left the queue.')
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

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then
        return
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
