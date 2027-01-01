Shepherd = Shepherd or {}

local ConfigCheck = {}

local COMMAND_PATTERN = '^[A-Za-z0-9_%-]+$'

local function number(value, default, min, max)
    local n = tonumber(value)
    if n == nil then
        return default
    end
    if min and n < min then
        n = min
    end
    if max and n > max then
        n = max
    end
    return n
end

local function bool(value, default)
    if value == nil then
        return default
    end
    return value == true
end

local function isIp(value)
    if type(value) ~= 'string' then
        return false
    end
    local parts = { value:match('^(%d+)%.(%d+)%.(%d+)%.(%d+)$') }
    if #parts == 4 then
        for _, part in ipairs(parts) do
            if tonumber(part) > 255 then
                return false
            end
        end
        return true
    end
    return value:match('^[%x:]+$') ~= nil and select(2, value:gsub(':', '')) >= 2
end

-- Kept when invalid, so a typo never opens the API to everyone.
local function normalizeIps(raw, errors)
    local out = {}
    for index, value in ipairs(type(raw) == 'table' and raw or { raw }) do
        if not isIp(value) then
            errors[#errors + 1] = ('HttpApi.AllowedIps[%d] must be one IP address, without port or range'):format(index)
        end
        out[#out + 1] = tostring(value):lower()
    end
    return out
end

local function roleRef(value)
    if type(value) == 'string' and value ~= '' then
        return value
    end
    if math.type(value) == 'integer' and value > 0 then
        return string.format('%d', value)
    end
    return nil
end

local function str(value, default)
    return type(value) == 'string' and value or default
end

local function normalizeBlocked(raw, errors)
    local out = {}
    for index, entry in ipairs(type(raw) == 'table' and raw or {}) do
        local ref = type(entry) == 'table' and roleRef(entry.role) or roleRef(entry)
        if ref then
            out[#out + 1] = { role = ref, message = type(entry) == 'table' and str(entry.message, '') or '' }
        else
            errors[#errors + 1] = ('BlockedRoles.Roles[%d] needs a role'):format(index)
        end
    end
    return out
end

-- Returns { resource, export }, or nil
local function dutySource(value)
    if type(value) ~= 'string' then
        return nil
    end
    local resource, export = value:match('^([^:%s]+):([%a_][%w_]*)$')
    resource = resource or value:match('^[^:%s]+$')
    return resource and { resource = resource, export = export or 'IsOnDuty' } or nil
end

local function normalizeDepartments(raw, errors)
    local out, byDuty = {}, {}
    for index, entry in ipairs(type(raw) == 'table' and raw or {}) do
        local label = ('Departments.List[%d]'):format(index)
        if type(entry) ~= 'table' then
            errors[#errors + 1] = label .. ' must be a table'
        else
            local roles = {}
            for _, role in ipairs(type(entry.roles) == 'table' and entry.roles or { entry.roles }) do
                roles[#roles + 1] = roleRef(role)
            end
            local name = str(entry.name, '')
            local duty = dutySource(entry.duty)
            local minOnline = math.max(0, math.floor(tonumber(entry.minOnline) or 0))
            if entry.duty ~= nil and not duty then
                errors[#errors + 1] = label .. ".duty must be 'resource' or 'resource:ExportName'"
            elseif name == '' then
                errors[#errors + 1] = label .. ' needs a name'
            elseif (not duty or minOnline > 0) and (#roles == 0 or not tonumber(entry.priority)) then
                -- With a duty resource and no minOnline it is only counted
                errors[#errors + 1] = label .. ' needs at least one role and a numeric priority'
            else
                if duty then
                    local key = duty.resource .. ':' .. duty.export
                    byDuty[key] = byDuty[key] or {}
                    table.insert(byDuty[key], { label = label, hasRoles = #roles > 0 })
                end
                out[#out + 1] = {
                    name = name,
                    roles = roles,
                    duty = duty,
                    minOnline = minOnline,
                    priority = tonumber(entry.priority) or 0,
                }
            end
        end
    end
    for _, sharing in pairs(byDuty) do
        for _, entry in ipairs(#sharing > 1 and sharing or {}) do
            if not entry.hasRoles then
                errors[#errors + 1] = entry.label .. ' needs roles, because another department uses the same duty export'
            end
        end
    end
    return out
end

local function normalizeRankings(raw, errors)
    local rankings = {}
    if type(raw) ~= 'table' then
        return rankings
    end
    local function add(label, role, priority, message)
        local ref, prio = roleRef(role), tonumber(priority)
        if not ref or not prio then
            errors[#errors + 1] = ('Rankings %s: needs a role and a numeric priority'):format(label)
            return
        end
        rankings[#rankings + 1] = {
            role = ref,
            priority = prio,
            message = type(message) == 'string' and message ~= '' and message or nil,
        }
    end

    if #raw > 0 then
        for index, entry in ipairs(raw) do
            if type(entry) == 'table' then
                add('[' .. index .. ']', entry.role, entry.priority, entry.message)
            else
                errors[#errors + 1] = ('Rankings[%d] must be a table'):format(index)
            end
        end
    else
        for key, entry in pairs(raw) do
            if type(entry) == 'table' then
                add('[' .. tostring(key) .. ']', key, entry[1] or entry.priority, entry[2] or entry.message)
            else
                add('[' .. tostring(key) .. ']', key, entry, nil)
            end
        end
    end

    table.sort(rankings, function(a, b)
        if a.priority ~= b.priority then
            return a.priority < b.priority
        end
        return a.role < b.role
    end)
    return rankings
end

ConfigCheck.RENAMED = {
    Default_Prio = 'use DefaultPriority',
    AllowedPerTick = 'use MaxConnecting',
    onlyActiveWhenFull = 'use OnlyActiveWhenFull',
    HostDisplayQueue = 'use Hostname.Enabled',
    CheckForGhostUsers = 'departed players are now removed every second',
}

function ConfigCheck.normalize(raw)
    local errors, warnings = {}, {}
    raw = type(raw) == 'table' and raw or {}
    local requirements = type(raw.Requirements) == 'table' and raw.Requirements or {}
    local hostname = type(raw.Hostname) == 'table' and raw.Hostname or {}
    local webhook = type(raw.Webhook) == 'table' and raw.Webhook or {}
    local crash = type(raw.CrashPriority) == 'table' and raw.CrashPriority or {}
    local booster = type(raw.BoosterPriority) == 'table' and raw.BoosterPriority or {}
    local reserved = type(raw.ReservedSlots) == 'table' and raw.ReservedSlots or {}
    local command = type(raw.AdminCommand) == 'table' and raw.AdminCommand or {}
    local rate = type(raw.ConnectRateLimit) == 'table' and raw.ConnectRateLimit or {}
    local timePriority = type(raw.TimePriority) == 'table' and raw.TimePriority or {}
    local httpApi = type(raw.HttpApi) == 'table' and raw.HttpApi or {}
    local board = type(raw.StatusBoard) == 'table' and raw.StatusBoard or {}
    local blocked = type(raw.BlockedRoles) == 'table' and raw.BlockedRoles or {}
    local departments = type(raw.Departments) == 'table' and raw.Departments or {}
    local card = type(raw.WhitelistCard) == 'table' and raw.WhitelistCard or {}
    local joinLog = type(raw.JoinLog) == 'table' and raw.JoinLog or {}
    local playtimeCommand = type(raw.PlaytimeCommand) == 'table' and raw.PlaytimeCommand or {}
    local passes = type(raw.PriorityPasses) == 'table' and raw.PriorityPasses or {}
    local lock = type(raw.QueueLock) == 'table' and raw.QueueLock or {}
    local discordAlert = type(raw.DiscordAlert) == 'table' and raw.DiscordAlert or {}
    local txAdmin = type(raw.TxAdmin) == 'table' and raw.TxAdmin or {}
    local autoLock = type(txAdmin.AutoLock) == 'table' and txAdmin.AutoLock or {}
    local hardware = type(raw.HardwareTokens) == 'table' and raw.HardwareTokens or {}
    local grace = type(raw.QueueGrace) == 'table' and raw.QueueGrace or {}
    local playtime = type(raw.PlaytimePriority) == 'table' and raw.PlaytimePriority or {}
    local restart = type(raw.RestartPriority) == 'table' and raw.RestartPriority or {}
    local adminBoard = type(raw.AdminBoard) == 'table' and raw.AdminBoard or {}
    local displays = type(raw.Displays) == 'table' and raw.Displays or {}
    local messages = type(displays.Messages) == 'table' and displays.Messages or {}

    local settings = {
        defaultPriority = number(raw.DefaultPriority, 500000),
        maxConnecting = math.floor(number(raw.MaxConnecting, 1, 1, 64)),
        connectingTimeoutMs = number(raw.ConnectingTimeoutSeconds, 180, 30, 1800) * 1000,
        updateIntervalMs = number(raw.UpdateIntervalSeconds, 3, 1, 30) * 1000,
        onlyActiveWhenFull = bool(raw.OnlyActiveWhenFull, false),
        requireDiscord = bool(requirements.Discord, true),
        requireSteam = bool(requirements.Steam, true),
        whitelistRequired = bool(raw.WhitelistRequired, false),
        hostname = {
            enabled = bool(hostname.Enabled, true),
            format = type(hostname.Format) == 'string' and hostname.Format or '[{QUEUE_SIZE} in queue] {HOSTNAME}',
            intervalMs = number(hostname.IntervalSeconds, 30, 5, 600) * 1000,
        },
        manageHardcap = bool(raw.ManageHardcap, true),
        crash = {
            enabled = bool(crash.Enabled, true),
            windowMs = number(crash.WindowSeconds, 600, 30, 3600) * 1000,
            priority = number(crash.Priority, 10),
            reasons = {},
        },
        booster = {
            enabled = bool(booster.Enabled, false),
            priority = number(booster.Priority, 300),
        },
        reserved = {
            count = math.floor(number(reserved.Count, 0, 0, 64)),
            maxPriority = number(reserved.MaxPriority, 100),
        },
        command = {
            enabled = bool(command.Enabled, true),
            name = type(command.Name) == 'string' and command.Name:match(COMMAND_PATTERN) and command.Name or 'queue',
        },
        updateCheck = bool(raw.UpdateCheck, true),
        rateLimit = {
            enabled = bool(rate.Enabled, true),
            maxAttempts = math.floor(number(rate.MaxAttempts, 5, 1, 100)),
            windowMs = number(rate.WindowSeconds, 60, 5, 3600) * 1000,
        },
        hardware = {
            enabled = bool(hardware.Enabled, true),
            minMatches = math.floor(number(hardware.MinMatches, 2, 1, 20)),
            rememberDays = number(hardware.RememberDays, 90, 1, 3650),
        },
        timePriority = {
            enabled = bool(timePriority.Enabled, false),
            pointsPerMinute = number(timePriority.PointsPerMinute, 10, 0),
            maxBonus = number(timePriority.MaxBonus, 0, 0),
        },
        httpApi = {
            enabled = bool(httpApi.Enabled, false),
            allowedIps = normalizeIps(httpApi.AllowedIps, errors),
            maxBadKeys = math.floor(number(httpApi.MaxBadKeys, 5, 1, 100)),
            lockoutMs = number(httpApi.LockoutSeconds, 600, 60, 86400) * 1000,
        },
        discordAlert = {
            enabled = bool(discordAlert.Enabled, true),
            afterMs = number(discordAlert.AfterSeconds, 120, 30, 3600) * 1000,
        },
        txAdmin = {
            restartWarning = bool(txAdmin.RestartWarning, true),
            autoLock = {
                enabled = bool(autoLock.Enabled, false),
                beforeMs = number(autoLock.MinutesBefore, 5, 1, 30) * 60000,
                maxPriority = number(autoLock.MaxPriority, 100),
            },
        },
        blocked = {
            kickOnline = bool(blocked.KickOnline, true),
            roles = normalizeBlocked(blocked.Roles, errors),
        },
        departments = {
            enabled = bool(departments.Enabled, false),
            showOnBoard = bool(departments.ShowOnStatusBoard, true),
            list = normalizeDepartments(departments.List, errors),
        },
        whitelistCard = {
            enabled = bool(card.Enabled, false),
            applyLink = str(card.ApplyLink, ''),
            discordLink = str(card.DiscordLink, ''),
            timeoutMs = number(card.TimeoutSeconds, 60, 5, 600) * 1000,
        },
        joinLog = {
            enabled = bool(joinLog.Enabled, false),
            username = str(joinLog.Username, 'Join log'),
        },
        playtimeCommand = {
            enabled = bool(playtimeCommand.Enabled, true),
            name = type(playtimeCommand.Name) == 'string'
                    and playtimeCommand.Name:match(COMMAND_PATTERN)
                    and playtimeCommand.Name
                or 'playtime',
        },
        passes = {
            maxHours = number(passes.MaxHours, 720, 1, 8760),
        },
        lock = {
            defaultMaxPriority = number(lock.DefaultMaxPriority, 100),
        },
        statusBoard = {
            enabled = bool(board.Enabled, false),
            intervalSeconds = math.floor(number(board.IntervalSeconds, 60, 30, 3600)),
            serverName = type(board.ServerName) == 'string' and board.ServerName or '',
            username = type(board.Username) == 'string' and board.Username or 'Server status',
            showTodayStats = bool(board.ShowTodayStats, false),
        },
        minAccountAgeDays = number(raw.MinAccountAgeDays, 0, 0, 3650),
        grace = {
            enabled = bool(grace.Enabled, true),
            ms = number(grace.Seconds, 180, 10, 900) * 1000,
        },
        playtime = {
            enabled = bool(playtime.Enabled, false),
            tiers = {},
        },
        restart = {
            enabled = bool(restart.Enabled, false),
            priority = number(restart.Priority, 20),
            windowMs = number(restart.WindowSeconds, 600, 60, 3600) * 1000,
            maxDowntimeSeconds = number(restart.MaxDowntimeSeconds, 900, 60, 86400),
        },
        adminBoard = {
            enabled = bool(adminBoard.Enabled, false),
            intervalSeconds = math.floor(number(adminBoard.IntervalSeconds, 300, 60, 3600)),
            dailySummary = bool(adminBoard.DailySummary, true),
            historyDays = math.floor(number(adminBoard.HistoryDays, 7, 0, 14)),
            saveStats = bool(adminBoard.SaveStats, true),
            serverName = type(adminBoard.ServerName) == 'string' and adminBoard.ServerName or '',
            username = type(adminBoard.Username) == 'string' and adminBoard.Username or 'Server stats',
        },
        locale = type(raw.Locale) == 'string' and raw.Locale ~= '' and raw.Locale or 'en',
        webhook = {
            enabled = bool(webhook.Enabled, false),
            username = type(webhook.Username) == 'string' and webhook.Username or 'Queue',
        },
        debug = bool(raw.Debug, false),
        prefix = type(displays.Prefix) == 'string' and displays.Prefix or '[Queue]',
        frames = {},
        messages = {},
        rankings = normalizeRankings(raw.Rankings, errors),
    }

    if type(displays.ConnectingLoop) == 'table' then
        for _, frame in ipairs(displays.ConnectingLoop) do
            if type(frame) == 'string' then
                settings.frames[#settings.frames + 1] = frame
            end
        end
    end
    if #settings.frames == 0 then
        settings.frames[1] = ''
    end

    local reasons = type(crash.Reasons) == 'table' and crash.Reasons or { 'crash', 'stopped working', 'timed out' }
    for _, pattern in ipairs(reasons) do
        if type(pattern) == 'string' and pattern ~= '' then
            settings.crash.reasons[#settings.crash.reasons + 1] = pattern:lower()
        end
    end
    if settings.crash.enabled and #settings.crash.reasons == 0 then
        warnings[#warnings + 1] = 'CrashPriority.Reasons is empty, so nobody will get crash priority'
    end

    local tiers = type(playtime.Tiers) == 'table' and playtime.Tiers
        or { { Hours = 10, Bonus = 25 }, { Hours = 50, Bonus = 50 }, { Hours = 200, Bonus = 100 } }
    for index, tier in ipairs(tiers) do
        local hours = type(tier) == 'table' and tonumber(tier.Hours)
        local bonus = type(tier) == 'table' and tonumber(tier.Bonus)
        if hours and bonus and hours >= 0 and bonus >= 0 then
            settings.playtime.tiers[#settings.playtime.tiers + 1] = { minutes = math.floor(hours * 60), bonus = bonus }
        else
            warnings[#warnings + 1] = ('PlaytimePriority.Tiers[%d] needs Hours and Bonus numbers; ignored'):format(
                index
            )
        end
    end
    table.sort(settings.playtime.tiers, function(a, b)
        return a.minutes > b.minutes
    end)

    for key, text in pairs(messages) do
        if type(key) == 'string' and type(text) == 'string' then
            settings.messages[key] = text
        end
    end

    if settings.whitelistCard.enabled then
        for _, key in ipairs({ 'applyLink', 'discordLink' }) do
            local link = settings.whitelistCard[key]
            if link ~= '' and not link:match('^https?://[%w%-%.]+') then
                warnings[#warnings + 1] = ('WhitelistCard.%s must start with http:// or https://; ignored'):format(
                    key:gsub('^%l', string.upper)
                )
            end
        end
        if not settings.whitelistRequired then
            warnings[#warnings + 1] = 'WhitelistCard is enabled but WhitelistRequired is off, so it is never shown'
        end
    end
    if settings.departments.enabled and #settings.departments.list == 0 then
        warnings[#warnings + 1] = 'Departments is enabled but Departments.List is empty'
    end

    if type(command.Name) == 'string' and not command.Name:match(COMMAND_PATTERN) then
        warnings[#warnings + 1] = ('AdminCommand.Name %q is not a valid command name; using "queue"'):format(
            command.Name
        )
    end

    if settings.whitelistRequired and #settings.rankings == 0 then
        errors[#errors + 1] = 'WhitelistRequired is true but Rankings is empty: nobody could join'
    end
    if raw.Webhook ~= nil and type(raw.Webhook) == 'string' and raw.Webhook ~= '' then
        warnings[#warnings + 1] =
            'A webhook URL in config.lua is ignored. Use `set shepherd_queue_webhook "..."` in server.cfg'
    end
    for oldKey, advice in pairs(ConfigCheck.RENAMED) do
        if raw[oldKey] ~= nil then
            warnings[#warnings + 1] = ('%s is no longer read: %s'):format(oldKey, advice)
        end
    end

    return settings, errors, warnings
end

Shepherd.ConfigCheck = ConfigCheck
