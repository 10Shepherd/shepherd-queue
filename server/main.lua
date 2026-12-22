-- Shared setup. The work is done by the parts in server/parts/, which all receive this context (Q):
--   persistence.lua  oxmysql: playtime, restart snapshot, saved stats
--   access.lua       blocked roles, department balancing, priority passes, queue lock
--   joinlog.lua      staff-only join/leave log with identifiers
--   boards.lua       public status board and staff stats board
--   admission.lua    connecting, queue order, admissions
--   integrations.lua Discord outage alerts and txAdmin restart warnings
--   commands.lua     staff command, config reload, health check, exports, HTTP API

local RESOURCE = GetCurrentResourceName()
local VERSION = GetResourceMetadata(RESOURCE, 'version', 0) or '0.0.0'
local REPOSITORY = GetResourceMetadata(RESOURCE, 'repository', 0) or ''

local Util, QueueCore, Webhook = Shepherd.Util, Shepherd.QueueCore, Shepherd.Webhook
local Eta, Version, RateLimit = Shepherd.Eta, Shepherd.Version, Shepherd.RateLimit
local Locale, Db, Stats, Parts = Shepherd.Locale, Shepherd.Db, Shepherd.Stats, Shepherd.QueueParts

local settings, errors, warnings = Shepherd.ConfigCheck.normalize(Config)
local logger = Util.newLogger(RESOURCE, settings.debug)
for _, message in ipairs(warnings) do
    logger.warn('config: ' .. message)
end
for _, message in ipairs(errors) do
    logger.error('config: ' .. message)
end

if settings.requireSteam then
    for _, problem in ipairs(Util.steamProblems(GetConvar)) do
        logger.warn(problem.text)
    end
end

local Q = {
    RESOURCE = RESOURCE,
    settings = settings,
    logger = logger,
    discord = exports['shepherd-discord'],
    queue = QueueCore.new(),
    waiters = {}, -- license -> { promise, source, deferrals, frame }
    connecting = {}, -- admitted but not yet joined
    inGame = {}, -- license -> server ID
    crashed = {}, -- license -> crash priority expiry
    restartGrace = {}, -- license -> restart priority expiry
    playtime = {}, -- license -> minutes (cache)
    sessions = {}, -- license -> { flushedAt } for players in game
    eta = Eta.new(),
    attempts = RateLimit.new(settings.rateLimit.maxAttempts, settings.rateLimit.windowMs),
    startedAt = GetGameTimer(),
    restartAt = nil, -- game time of a txAdmin restart that has been announced
    outageRejected = 0, -- players turned away because Discord was down, since the outage began
    baseHostname = GetConvar('sv_hostname', ''),
    dbReady = false,
}

Q.locale = Locale.new(settings.locale, settings.messages)
if not Q.locale.known then
    logger.warn(
        ('Locale %q not found (available: %s); using English'):format(
            settings.locale,
            table.concat(Locale.available(), ', ')
        )
    )
end
function Q.t(key, vars)
    return Q.locale:t(key, vars)
end
local t = Q.t
Q.messages = setmetatable({}, {
    __index = function(_, key)
        return t(key)
    end,
})

function Q.today()
    return os.date('%Y-%m-%d')
end
Q.stats = Stats.new(Q.today())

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

Q.db = Db.new({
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

function Q.needsDatabase()
    return settings.playtime.enabled
        or settings.restart.enabled
        or (settings.adminBoard.enabled and settings.adminBoard.saveStats)
end

---------------------------------------------------------------------------
-- Helpers shared by the parts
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
function Q.notify(kind, event, playerName)
    if webhook then
        webhook:post(kind, t('WEBHOOK_' .. event .. '_TITLE'), playerName, t('WEBHOOK_' .. event))
    end
end

function Q.prefixed(message)
    return settings.prefix .. ' ' .. message
end

function Q.connectingCount()
    local count = 0
    for _ in pairs(Q.connecting) do
        count = count + 1
    end
    return count
end

function Q.serverState()
    return {
        maxClients = GetConvarInt('sv_maxclients', 48),
        players = GetNumPlayerIndices(),
        connecting = Q.connectingCount(),
        maxConnecting = settings.maxConnecting,
    }
end

function Q.isPresent(src)
    return GetPlayerName(src) ~= nil
end

function Q.settle(license, outcome, message)
    local waiter = Q.waiters[license]
    if waiter then
        Q.waiters[license] = nil
        waiter.promise:resolve({ outcome = outcome, message = message })
    end
end

function Q.left(entry, why)
    TriggerEvent('shepherd-queue:playerLeft', entry.source, entry.name, why)
end

-- Minutes until an announced txAdmin restart, or nil.
function Q.restartMinutes(now)
    if Q.restartAt and Q.restartAt > now then
        return math.ceil((Q.restartAt - now) / 60000)
    end
    return nil
end

local function queueMessage(entry, position, size, now)
    local message = Util.template(entry.message or Q.messages.MSG_CONNECTING, {
        QUEUE_NUM = position,
        QUEUE_MAX = size,
        QUEUE_ETA = Eta.format(Q.eta:estimateMs(position, now), t),
    })
    local minutes = settings.txAdmin.restartWarning and Q.restartMinutes(now)
    if minutes then
        message = t('MSG_RESTART_SOON', { MINUTES = minutes }) .. ' ' .. message
    end
    return message
end

function Q.updateDisplays()
    local entries = Q.queue:list()
    local now = GetGameTimer()
    for position, entry in ipairs(entries) do
        local waiter = Q.waiters[entry.key]
        if waiter then
            waiter.frame = waiter.frame % #settings.frames + 1
            pcall(
                waiter.deferrals.update,
                Q.prefixed(queueMessage(entry, position, #entries, now) .. settings.frames[waiter.frame])
            )
        end
    end
end

---------------------------------------------------------------------------
-- Parts, then start-up and shutdown
---------------------------------------------------------------------------

Parts.persistence(Q)
Parts.access(Q)
Parts.boards(Q)
Parts.admission(Q)
Parts.joinlog(Q)
Parts.integrations(Q)
Parts.commands(Q)

for _, player in ipairs(GetPlayers()) do
    local src = tonumber(player)
    local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license')
    if license then
        Q.inGame[license] = src
        Q.sessions[license] = { flushedAt = GetGameTimer() }
    end
end

local stoppedHardcap = false
if settings.manageHardcap and GetResourceState('hardcap') == 'started' then
    StopResource('hardcap')
    stoppedHardcap = true
    logger.info('stopped the hardcap resource so the queue can hold players when the server is full')
end

Q.startDatabase()

AddEventHandler('onResourceStop', function(resource)
    if resource ~= RESOURCE then
        return
    end
    Q.publishRestarting()
    Q.saveAll()
    for license, waiter in pairs(Q.waiters) do
        Q.waiters[license] = nil
        pcall(waiter.deferrals.done, Q.prefixed(Q.messages.MSG_RESTARTING))
    end
    Q.restoreHostname()
    if stoppedHardcap and GetResourceState('hardcap') == 'stopped' then
        StartResource('hardcap')
    end
end)
