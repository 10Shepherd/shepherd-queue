local RESOURCE = GetCurrentResourceName()
local VERSION = GetResourceMetadata(RESOURCE, 'version', 0) or '0.0.0'
local REPOSITORY = GetResourceMetadata(RESOURCE, 'repository', 0) or ''

local Util, QueueCore, Priority, Webhook = Shepherd.Util, Shepherd.QueueCore, Shepherd.Priority, Shepherd.Webhook
local Eta, Version, RateLimit, HttpApi = Shepherd.Eta, Shepherd.Version, Shepherd.RateLimit, Shepherd.HttpApi
local Locale, StatusBoard, Db, Stats = Shepherd.Locale, Shepherd.StatusBoard, Shepherd.Db, Shepherd.Stats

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
local crashed = {} -- license -> crash priority expiry
local restartGrace = {} -- license -> restart priority expiry
local playtime = {} -- license -> minutes (cache)
local sessions = {} -- license -> { flushedAt } for players in game
local eta = Eta.new()
local attempts = RateLimit.new(settings.rateLimit.maxAttempts, settings.rateLimit.windowMs)
local startedAt = GetGameTimer()

local function today()
    return os.date('%Y-%m-%d')
end
local stats = Stats.new(today())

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

---------------------------------------------------------------------------
-- Database (oxmysql), only for the features that need it
---------------------------------------------------------------------------

local db = Db.new({
    resource = RESOURCE,
    logger = logger,
    runtime = {
        oxmysql = function()
            return exports.oxmysql
        end,
        resourceState = GetResourceState,
        newPromise = function()
            return promise.new()
        end,
        await = Citizen.Await,
        setTimeout = SetTimeout,
    },
})
local dbReady = false

local function needsDatabase()
    return settings.playtime.enabled
        or settings.restart.enabled
        or (settings.adminBoard.enabled and settings.adminBoard.saveStats)
end

---------------------------------------------------------------------------
-- Webhooks and helpers
---------------------------------------------------------------------------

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

local function reject(deferrals, reason, message)
    stats:reject(reason)
    deferrals.done(prefixed(message))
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

---------------------------------------------------------------------------
-- Playtime
---------------------------------------------------------------------------

local function playtimeBonus(minutes)
    for _, tier in ipairs(settings.playtime.tiers) do
        if minutes >= tier.minutes then
            return tier.bonus
        end
    end
    return 0
end

local function loadPlaytime(license)
    if playtime[license] == nil and dbReady then
        playtime[license] = db:getPlaytime(license)
    end
    return playtime[license] or 0
end

local function flushPlaytime(license, now)
    local session = sessions[license]
    if not session or not dbReady then
        return
    end
    local minutes = (now - session.flushedAt) // 60000
    if minutes <= 0 then
        return
    end
    session.flushedAt = session.flushedAt + minutes * 60000
    playtime[license] = (playtime[license] or 0) + minutes
    CreateThread(function()
        db:addPlaytime(license, minutes)
    end)
end

---------------------------------------------------------------------------
-- Admission
---------------------------------------------------------------------------

local function admit(entry, now)
    queue:remove(entry.key)
    connecting[entry.key] = { source = entry.source, since = now, name = entry.name }
    eta:record(now)
    local waited = (now - (entry.since or now)) // 1000
    stats:admittedAfter(waited)
    logger.info(('%s may join now'):format(entry.name))
    notify('success', 'ADMITTED', entry.name)
    TriggerEvent('shepherd-queue:playerAdmitted', entry.source, entry.name, waited)
    settle(entry.key, 'admitted')
end

local function dropFromQueue(entry)
    queue:remove(entry.key)
    logger.debug(('%s left the queue'):format(entry.name))
    notify('removed', 'LEFT', entry.name)
    left(entry, 'left')
end

-- A queued player who disconnects keeps their place for the grace period.
local function markGone(entry, now)
    settle(entry.key, 'gone')
    if settings.grace.enabled then
        if not entry.goneAt then
            entry.goneAt = now
            logger.debug(('%s disconnected from the queue; holding their place'):format(entry.name))
        end
    else
        dropFromQueue(entry)
    end
end

local function processQueue()
    local now = GetGameTimer()

    for _, entry in ipairs(queue:list()) do
        if entry.goneAt then
            if now - entry.goneAt >= settings.grace.ms then
                dropFromQueue(entry)
            end
        elseif not isPresent(entry.source) then
            markGone(entry, now)
        end
    end

    for _, expiries in ipairs({ crashed, restartGrace }) do
        for license, expiresAt in pairs(expiries) do
            if now >= expiresAt then
                expiries[license] = nil
            end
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

    local state = serverState()
    stats:sample(state.players, queue:size(), os.time())
    for _, entry in ipairs(QueueCore.pickAdmissions(state, queue:list(), settings.reserved)) do
        admit(entry, now)
    end
end

local function rankPlayer(src, hasDiscord)
    if #settings.rankings == 0 then
        return { priority = settings.defaultPriority }
    end
    if not hasDiscord then
        if settings.whitelistRequired then
            return nil, messages.MSG_NOT_WHITELISTED, 'whitelist'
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
            return nil, messages.MSG_NOT_WHITELISTED, 'whitelist'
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
            return nil, messages.MSG_NOT_WHITELISTED, 'whitelist'
        end
    elseif settings.whitelistRequired then
        -- Fail closed on whitelisted servers.
        return nil, messages.MSG_DISCORD_UNAVAILABLE, 'unavailable'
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

-- Crash and restart priority: one-time boosts, used if better than the player's own rank.
local function applyBoosts(rank, license, name)
    local now = GetGameTimer()
    if crashed[license] and crashed[license] > now and settings.crash.priority < rank.priority then
        logger.info(('%s is reconnecting after a crash and gets crash priority'):format(name))
        rank = { priority = settings.crash.priority, message = messages.MSG_CRASH_PRIORITY, ranked = rank.ranked }
    end
    if restartGrace[license] and restartGrace[license] > now and settings.restart.priority < rank.priority then
        logger.info(('%s was online before the restart and gets restart priority'):format(name))
        rank = { priority = settings.restart.priority, message = messages.MSG_RESTART_PRIORITY, ranked = rank.ranked }
    end
    return rank
end

AddEventHandler('playerConnecting', function(playerName, _, deferrals)
    local src = tonumber(source)
    deferrals.defer()
    Wait(0)
    deferrals.update(prefixed(messages.MSG_CHECKING))

    local identifiers = GetPlayerIdentifiers(src)
    local license = Util.findIdentifier(identifiers, 'license')
    if not license then
        return reject(deferrals, 'license', messages.MSG_LICENSE_REQUIRED)
    end
    if settings.rateLimit.enabled then
        local waitMs = attempts:hit(license, GetGameTimer())
        if waitMs then
            logger.debug(('%s is reconnecting too quickly'):format(license))
            return reject(deferrals, 'too_fast', t('MSG_TOO_FAST', { SECONDS = math.ceil(waitMs / 1000) }))
        end
    end
    if settings.requireSteam and not Util.findIdentifier(identifiers, 'steam') then
        return reject(deferrals, 'steam', messages.MSG_STEAM_REQUIRED)
    end
    local discordId = Util.findIdentifier(identifiers, 'discord')
    if settings.requireDiscord and not discordId then
        return reject(deferrals, 'discord', messages.MSG_DISCORD_REQUIRED)
    end
    if settings.minAccountAgeDays > 0 and discordId then
        local created = Util.discordCreatedAt(discordId)
        local ageDays = created and (os.time() - created) / 86400
        if ageDays and ageDays < settings.minAccountAgeDays then
            local days = math.ceil(settings.minAccountAgeDays - ageDays)
            return reject(deferrals, 'account_age', t('MSG_ACCOUNT_TOO_NEW', { DAYS = days }))
        end
    end

    local rank, rejection, reason = rankPlayer(src, discordId ~= nil)
    if not rank then
        return reject(deferrals, reason or 'whitelist', rejection)
    end
    if not isPresent(src) then
        return
    end

    local name = Util.safeName(playerName or GetPlayerName(src) or license)

    if settings.playtime.enabled then
        local bonus = playtimeBonus(loadPlaytime(license))
        if bonus > 0 then
            rank = { priority = rank.priority - bonus, message = rank.message, ranked = rank.ranked }
        end
    end
    rank = applyBoosts(rank, license, name)

    local veto = externalRejection(src, {
        name = name,
        license = license,
        discordId = discordId,
        priority = rank.priority,
    })
    if veto then
        logger.info(('%s was rejected by another resource: %s'):format(name, Util.safeName(veto)))
        return reject(deferrals, 'vetoed', veto)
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
    entry.discordId = discordId
    if entry.goneAt then
        entry.goneAt = nil
        logger.info(('%s reconnected and kept their place in the queue'):format(name))
    end
    if not existed then
        entry.since = GetGameTimer()
        stats:queued(tonumber(os.date('%H')))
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
    restartGrace[license] = nil
    sessions[license] = { flushedAt = GetGameTimer() }
    stats:joined(license)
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
        flushPlaytime(license, GetGameTimer())
        sessions[license] = nil
        logger.debug(('%s dropped: %s'):format(Util.safeName(GetPlayerName(src) or license), tostring(reason)))
        if settings.crash.enabled and Priority.isCrash(reason, settings.crash.reasons) then
            crashed[license] = GetGameTimer() + settings.crash.windowMs
            stats.crashes = stats.crashes + 1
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
        markGone(entry, GetGameTimer())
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

---------------------------------------------------------------------------
-- Hostname and hardcap
---------------------------------------------------------------------------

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
        sessions[license] = { flushedAt = GetGameTimer() }
    end
end

local stoppedHardcap = false
if settings.manageHardcap and GetResourceState('hardcap') == 'started' then
    StopResource('hardcap')
    stoppedHardcap = true
    logger.info('stopped the hardcap resource so the queue can hold players when the server is full')
end

---------------------------------------------------------------------------
-- Boards
---------------------------------------------------------------------------

local GREEN, ORANGE, BLUE = 5763719, 15105570, 3447003

local function serverName(configured)
    if configured ~= '' then
        return configured
    end
    return Util.truncate((baseHostname:gsub('%^%d', '')), 200)
end

local function duration(seconds)
    if not seconds then
        return t('ADMIN_NONE')
    end
    return t('DURATION_VALUE', { MINUTES = seconds // 60, SECONDS = seconds % 60 })
end

local function renderStatus(state)
    local hours = state.uptimeSeconds // 3600
    local minutes = (state.uptimeSeconds % 3600) // 60
    local status = state.restarting and t('STATUS_RESTARTING') or t('STATUS_ONLINE')
    return {
        title = serverName(settings.statusBoard.serverName),
        description = status .. '\n' .. t('STATUS_UPDATED', {
            TIME = ('<t:%d:R>'):format(state.unixTime),
            SECONDS = settings.statusBoard.intervalSeconds,
        }),
        color = state.restarting and ORANGE or GREEN,
        fields = {
            { name = t('STATUS_PLAYERS'), value = ('%d / %d'):format(state.players, state.maxPlayers), inline = true },
            { name = t('STATUS_QUEUE'), value = tostring(state.queued), inline = true },
            { name = t('STATUS_LOADING'), value = tostring(state.loading), inline = true },
            { name = t('STATUS_WAIT'), value = state.wait, inline = true },
            {
                name = t('STATUS_UPTIME'),
                value = t('STATUS_UPTIME_VALUE', { HOURS = hours, MINUTES = minutes }),
                inline = true,
            },
        },
    }
end

local REASON_KEYS = {
    whitelist = 'REASON_WHITELIST',
    discord = 'REASON_DISCORD',
    steam = 'REASON_STEAM',
    license = 'REASON_LICENSE',
    too_fast = 'REASON_TOO_FAST',
    account_age = 'REASON_ACCOUNT_AGE',
    vetoed = 'REASON_VETOED',
    unavailable = 'REASON_UNAVAILABLE',
}

local function renderStats(day, summary)
    local s = day.stats
    local hour, hourCount = s:busiestHour()
    local rejected = {}
    for reason, count in pairs(s.rejected) do
        rejected[#rejected + 1] = ('%s %d'):format(t(REASON_KEYS[reason] or reason), count)
    end
    table.sort(rejected)
    local function at(count, unixTime)
        if not unixTime then
            return tostring(count)
        end
        return t('ADMIN_PEAK_AT', { COUNT = count, TIME = ('<t:%d:t>'):format(unixTime) })
    end
    local name = serverName(settings.adminBoard.serverName)
    return {
        title = summary and t('ADMIN_SUMMARY_TITLE', { SERVER = name, DAY = s.day })
            or t('ADMIN_TITLE', { SERVER = name }),
        description = summary and nil or t('ADMIN_DAY', { DAY = s.day, TIME = ('<t:%d:R>'):format(day.unixTime) }),
        color = BLUE,
        fields = {
            { name = t('ADMIN_PEAK_PLAYERS'), value = at(s.peakPlayers, s.peakPlayersAt), inline = true },
            { name = t('ADMIN_UNIQUE'), value = tostring(s.uniqueCount), inline = true },
            { name = t('ADMIN_ADMITTED'), value = tostring(s.admitted), inline = true },
            { name = t('ADMIN_AVG_WAIT'), value = duration(s:averageWait()), inline = true },
            {
                name = t('ADMIN_MAX_WAIT'),
                value = s.admitted > 0 and duration(s.waitMax) or t('ADMIN_NONE'),
                inline = true,
            },
            { name = t('ADMIN_PEAK_QUEUE'), value = at(s.peakQueue, s.peakQueueAt), inline = true },
            {
                name = t('ADMIN_BUSIEST_HOUR'),
                value = hour and t('ADMIN_HOUR_VALUE', {
                    FROM = ('%02d'):format(hour),
                    TO = ('%02d'):format((hour + 1) % 24),
                    COUNT = hourCount,
                }) or t('ADMIN_NONE'),
                inline = true,
            },
            { name = t('ADMIN_CRASHES'), value = tostring(s.crashes), inline = true },
            { name = t('ADMIN_KICKS'), value = tostring(s.kicks), inline = true },
            {
                name = t('ADMIN_REJECTED'),
                value = #rejected > 0 and table.concat(rejected, ', ') or t('ADMIN_NONE'),
                inline = false,
            },
        },
    }
end

local function newBoard(boardSettings, convar, kind, render)
    if not boardSettings.enabled then
        return nil
    end
    local url = GetConvar(convar, '')
    if not Webhook.isValidUrl(url) then
        logger.warn(('%s is enabled but the %s convar is missing or not a Discord webhook URL'):format(kind, convar))
        return nil
    end
    return StatusBoard.new({
        url = url,
        username = boardSettings.username,
        kind = kind,
        render = render,
        logger = logger,
        runtime = { send = PerformHttpRequest, json = json, kvpGet = GetResourceKvpString, kvpSet = SetResourceKvp },
    })
end

local board = newBoard(settings.statusBoard, 'shepherd_queue_status_webhook', 'statusboard', renderStatus)
local adminBoard = newBoard(settings.adminBoard, 'shepherd_queue_admin_webhook', 'adminboard', function(day)
    return renderStats(day, false)
end)

local function boardState(restarting)
    local state = serverState()
    local size = queue:size()
    return {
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

local function saveStats()
    if dbReady and settings.adminBoard.saveStats then
        db:setState('stats', stats:encode(json), os.time())
    end
end

-- At midnight (server time) post the finished day as its own message and start a new day.
local function rollStatsDay()
    if stats.day == today() then
        return
    end
    if adminBoard and settings.adminBoard.dailySummary then
        adminBoard:post(renderStats({ stats = stats, unixTime = os.time() }, true))
    end
    stats = Stats.new(today())
    saveStats()
end

if adminBoard then
    CreateThread(function()
        Wait(3000)
        local nextSave = 0
        while true do
            rollStatsDay()
            adminBoard:publish({ stats = stats, unixTime = os.time() })
            if GetGameTimer() >= nextSave then
                nextSave = GetGameTimer() + 5 * 60 * 1000
                saveStats()
            end
            Wait(settings.adminBoard.intervalSeconds * 1000)
        end
    end)
end

---------------------------------------------------------------------------
-- Database start-up: tables, restart snapshot, saved stats, playtime flushes
---------------------------------------------------------------------------

local function onlineSnapshot()
    local licenses = {}
    for _, player in ipairs(GetPlayers()) do
        local license = Util.findIdentifier(GetPlayerIdentifiers(player), 'license')
        if license then
            licenses[#licenses + 1] = license
        end
    end
    table.sort(licenses)
    return json.encode(licenses)
end

if needsDatabase() then
    CreateThread(function()
        if not db:available() then
            logger.warn(
                'PlaytimePriority, RestartPriority or AdminBoard.SaveStats need oxmysql: start oxmysql before this resource'
            )
            return
        end
        local ok, err = db:init()
        if not ok then
            logger.error('database setup failed: ' .. tostring(err))
            return
        end
        dbReady = true

        if settings.restart.enabled then
            local saved, savedAt = db:getState('online')
            local decoded = saved and select(2, pcall(json.decode, saved))
            if type(decoded) == 'table' and savedAt and os.time() - savedAt <= settings.restart.maxDowntimeSeconds then
                local expires = GetGameTimer() + settings.restart.windowMs
                for _, license in ipairs(decoded) do
                    if type(license) == 'string' and not inGame[license] then
                        restartGrace[license] = expires
                    end
                end
                logger.info(('%d players from before the restart get restart priority'):format(#decoded))
            end
        end

        if settings.adminBoard.enabled and settings.adminBoard.saveStats then
            local saved = Stats.decode(json, (db:getState('stats')))
            if saved then
                stats = saved
                rollStatsDay()
            end
        end

        while true do
            if settings.restart.enabled then
                db:setState('online', onlineSnapshot(), os.time())
            end
            local now = GetGameTimer()
            for license in pairs(sessions) do
                flushPlaytime(license, now)
            end
            Wait(60 * 1000)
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
    if dbReady then
        local now = GetGameTimer()
        for license in pairs(sessions) do
            flushPlaytime(license, now)
        end
        saveStats()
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

---------------------------------------------------------------------------
-- Config reload
---------------------------------------------------------------------------

-- Settings read once at start; changing them needs a resource restart.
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

local function reloadConfig()
    local text = LoadResourceFile(RESOURCE, 'config.lua')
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
    attempts.maxHits, attempts.windowMs = settings.rateLimit.maxAttempts, settings.rateLimit.windowMs
    locale = Locale.new(settings.locale, settings.messages)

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

---------------------------------------------------------------------------
-- Health check (called by `shepherd check` in shepherd-discord)
---------------------------------------------------------------------------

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

    for _, rank in ipairs(Priority.resolveRankings(discord, settings.rankings)) do
        if not rank.roleId then
            add('warn', ('ranking role %q was not found in the guild'):format(rank.role))
        end
    end
    if #settings.rankings == 0 then
        add('warn', 'Rankings is empty, so everyone gets DefaultPriority')
    end
    if settings.requireSteam and GetConvar('steam_webApiKey', '') == '' then
        add('fail', 'Requirements.Steam is on but steam_webApiKey is not set, so nobody can join')
    end
    if settings.manageHardcap and GetResourceState('hardcap') == 'started' then
        add('warn', 'hardcap is still running and will bypass the queue; remove `ensure hardcap` from server.cfg')
    end

    for _, hook in ipairs({
        { settings.webhook.enabled, 'queue webhook', 'shepherd_queue_webhook' },
        { settings.statusBoard.enabled, 'status board', 'shepherd_queue_status_webhook' },
        { settings.adminBoard.enabled, 'staff stats board', 'shepherd_queue_admin_webhook' },
    }) do
        if hook[1] then
            local url = GetConvar(hook[3], '')
            if not Webhook.isValidUrl(url) then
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

    if needsDatabase() then
        if not db:available() then
            add('fail', 'database features are on but oxmysql is not started')
        elseif db:ping() then
            add('ok', 'database: oxmysql answers')
        else
            add('fail', 'database: oxmysql did not answer a test query; check mysql_connection_string')
        end
    end
    if settings.httpApi.enabled and #GetConvar('shepherd_queue_api_key', '') < 16 then
        add('fail', 'HttpApi is on but shepherd_queue_api_key is missing or shorter than 16 characters')
    end
    if settings.command.enabled and not IsPrincipalAceAllowed('group.admin', 'command.' .. settings.command.name) then
        add(
            'warn',
            ('group.admin cannot use `%s` (add_ace group.admin command.%s allow)'):format(
                settings.command.name,
                settings.command.name
            )
        )
    end
    if not locale.known then
        add('warn', ('locale %q not found; using English'):format(settings.locale))
    end
    if #lines == 0 then
        add('ok', 'no problems found')
    end
    return lines
end)

---------------------------------------------------------------------------
-- Staff command and exports
---------------------------------------------------------------------------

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
            stats.kicks = stats.kicks + 1
            logger.info(('%s removed %s from the queue'):format(staff, entry.name))
            notify('removed', 'KICKED', entry.name)
            left(entry, 'kicked')
            reply(('%s was removed from the queue'):format(entry.name))
        end
        updateDisplays()
        return
    end

    reply(
        ('usage: %s list | %s front <id or #position> | %s kick <id or #position> [reason] | %s reload'):format(
            name,
            name,
            name,
            name
        )
    )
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
    return connectingCount()
end)

exports('GetPlaytimeMinutes', function(src)
    local id = tonumber(src)
    local license = id and Util.findIdentifier(GetPlayerIdentifiers(id), 'license')
    if not license or not dbReady then
        return nil
    end
    local minutes = loadPlaytime(license)
    local session = sessions[license]
    if session then
        minutes = minutes + (GetGameTimer() - session.flushedAt) // 60000
    end
    return minutes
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
