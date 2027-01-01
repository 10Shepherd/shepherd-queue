Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, Eta, StatusBoard, Webhook, Stats =
    Shepherd.Util, Shepherd.Eta, Shepherd.StatusBoard, Shepherd.Webhook, Shepherd.Stats

local GREEN, ORANGE, BLUE = 5763719, 15105570, 3447003

local REASON_KEYS = {
    whitelist = 'REASON_WHITELIST',
    discord = 'REASON_DISCORD',
    steam = 'REASON_STEAM',
    license = 'REASON_LICENSE',
    too_fast = 'REASON_TOO_FAST',
    account_age = 'REASON_ACCOUNT_AGE',
    vetoed = 'REASON_VETOED',
    unavailable = 'REASON_UNAVAILABLE',
    blocked = 'REASON_BLOCKED',
    locked = 'REASON_LOCKED',
}

function Shepherd.QueueParts.boards(Q)
    local settings, logger, t = Q.settings, Q.logger, Q.t

    local appliedHostname = Q.baseHostname

    local function applyHostname(value)
        if value ~= appliedHostname then
            appliedHostname = value
            SetConvar('sv_hostname', value)
        end
    end

    function Q.restoreHostname()
        applyHostname(Q.baseHostname)
    end

    if settings.hostname.enabled then
        CreateThread(function()
            while true do
                Wait(settings.hostname.intervalMs)
                local size = Q.queue:size()
                if size > 0 then
                    applyHostname(
                        Util.template(settings.hostname.format, { QUEUE_SIZE = size, HOSTNAME = Q.baseHostname })
                    )
                else
                    applyHostname(Q.baseHostname)
                end
            end
        end)
    end

    local function serverName(configured)
        if configured ~= '' then
            return configured
        end
        return Util.truncate((Q.baseHostname:gsub('%^%d', '')), 200)
    end

    local function duration(seconds)
        if not seconds then
            return t('ADMIN_NONE')
        end
        return t('DURATION_VALUE', { MINUTES = seconds // 60, SECONDS = seconds % 60 })
    end

    local function at(count, unixTime)
        if not unixTime then
            return tostring(count)
        end
        return t('ADMIN_PEAK_AT', { COUNT = count, TIME = ('<t:%d:t>'):format(unixTime) })
    end

    -- One field for departments counted by duty and one for those counted by role.
    local function addDepartments(fields, departments)
        local onDuty, online = {}, {}
        for _, entry in ipairs(departments or {}) do
            local list = entry.department.duty and onDuty or online
            list[#list + 1] = ('%s %d'):format(entry.name, entry.count)
        end
        for _, group in ipairs({ { 'STATUS_ON_DUTY', onDuty }, { 'STATUS_DEPARTMENTS', online } }) do
            if #group[2] > 0 then
                fields[#fields + 1] = {
                    name = t(group[1]),
                    value = Util.truncate(table.concat(group[2], ' · '), 1024),
                    inline = false,
                }
            end
        end
    end

    local function access(locked)
        if locked then
            return t('STATUS_ACCESS_LOCKED')
        end
        return settings.whitelistRequired and t('STATUS_ACCESS_WHITELIST') or t('STATUS_ACCESS_OPEN')
    end

    local function renderStatus(state)
        local today = state.today
        local hours = state.uptimeSeconds // 3600
        local minutes = (state.uptimeSeconds % 3600) // 60
        local status = state.restarting and t('STATUS_RESTARTING') or t('STATUS_ONLINE')
        local description = status
        if state.locked and not state.restarting then
            description = description .. '\n' .. t('STATUS_LOCKED')
        end
        if state.restartAt and not state.restarting then
            description = description
                .. '\n'
                .. t('STATUS_RESTART_SOON', { TIME = ('<t:%d:R>'):format(state.restartAt) })
        end
        description = description
            .. '\n'
            .. t('STATUS_UPDATED', {
                TIME = ('<t:%d:R>'):format(state.unixTime),
                SECONDS = settings.statusBoard.intervalSeconds,
            })
        local fields = {
            {
                name = t('STATUS_PLAYERS'),
                value = ('%d / %d'):format(state.players, state.maxPlayers),
                inline = true,
            },
            { name = t('STATUS_QUEUE'), value = tostring(state.queued), inline = true },
            { name = t('STATUS_LOADING'), value = tostring(state.loading), inline = true },
            { name = t('STATUS_WAIT'), value = state.wait, inline = true },
            {
                name = t('STATUS_UPTIME'),
                value = t('STATUS_UPTIME_VALUE', { HOURS = hours, MINUTES = minutes }),
                inline = true,
            },
            {
                name = t('STATUS_FREE'),
                value = tostring(math.max(0, state.maxPlayers - state.players - state.loading)),
                inline = true,
            },
            { name = t('STATUS_ACCESS'), value = access(state.locked), inline = true },
        }
        if settings.statusBoard.showTodayStats then
            for _, field in ipairs({
                { name = t('STATUS_PEAK'), value = at(today.peakPlayers, today.peakPlayersAt), inline = true },
                { name = t('STATUS_UNIQUE'), value = tostring(today.uniqueCount), inline = true },
                { name = t('STATUS_ADMITTED'), value = tostring(today.admitted), inline = true },
                { name = t('STATUS_PEAK_QUEUE'), value = at(today.peakQueue, today.peakQueueAt), inline = true },
                { name = t('STATUS_AVG_WAIT'), value = duration(today:averageWait()), inline = true },
            }) do
                fields[#fields + 1] = field
            end
        end
        addDepartments(fields, state.departments)
        return {
            title = serverName(settings.statusBoard.serverName),
            description = description,
            color = (state.restarting or state.restartAt or state.locked) and ORANGE or GREEN,
            fields = fields,
        }
    end

    local function renderStats(day, summary)
        local s = day.stats
        local hour, hourCount = s:busiestHour()
        local rejected = {}
        for reason, count in pairs(s.rejected) do
            rejected[#rejected + 1] = ('%s %d'):format(t(REASON_KEYS[reason] or reason), count)
        end
        table.sort(rejected)
        local name = serverName(settings.adminBoard.serverName)
        local history = {}
        for _, past in ipairs(Q.waits:before(s.day, settings.adminBoard.historyDays)) do
            history[#history + 1] = t('ADMIN_HISTORY_LINE', {
                DAY = past.day,
                AVERAGE = duration(past.average),
                MAX = duration(past.max),
                COUNT = past.admitted,
            })
        end
        local embed = {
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
        if #history > 0 then
            embed.fields[#embed.fields + 1] = {
                name = t('ADMIN_HISTORY'),
                value = Util.truncate(table.concat(history, '\n'), 1024),
                inline = false,
            }
        end
        return embed
    end

    local function newBoard(boardSettings, convar, kind, render)
        if not boardSettings.enabled then
            return nil
        end
        local url = GetConvar(convar, '')
        if not Webhook.isValidUrl(url) then
            logger.warn(
                ('%s is enabled but the %s convar is missing or not a Discord webhook URL'):format(kind, convar)
            )
            return nil
        end
        return StatusBoard.new({
            url = url,
            username = boardSettings.username,
            kind = kind,
            render = render,
            logger = logger,
            runtime = {
                send = PerformHttpRequest,
                json = json,
                kvpGet = GetResourceKvpString,
                kvpSet = SetResourceKvp,
            },
        })
    end

    local board = newBoard(settings.statusBoard, 'shepherd_queue_status_webhook', 'statusboard', renderStatus)
    local adminBoard = newBoard(settings.adminBoard, 'shepherd_queue_admin_webhook', 'adminboard', function(day)
        return renderStats(day, false)
    end)

    local function boardState(restarting)
        local state = Q.serverState()
        local size = Q.queue:size()
        local now = GetGameTimer()
        local minutes = Q.restartMinutes(now)
        local departments
        if settings.departments.enabled and settings.departments.showOnBoard then
            departments = Q.departmentCounts()
        end
        return {
            restarting = restarting,
            locked = Q.lock ~= nil,
            departments = departments,
            today = Q.stats,
            restartAt = minutes and os.time() + (Q.restartAt - now) // 1000 or nil,
            players = state.players,
            maxPlayers = state.maxClients,
            queued = size,
            loading = state.connecting,
            wait = size == 0 and t('ETA_NONE') or Eta.format(Q.eta:estimateMs(size + 1, now), t),
            uptimeSeconds = (now - Q.startedAt) // 1000,
            unixTime = os.time(),
        }
    end

    function Q.publishStatus()
        if board then
            board:publish(boardState(false))
        end
    end

    function Q.publishRestarting()
        if board then
            board.busy = false
            board:publish(boardState(true))
        end
    end

    if board then
        CreateThread(function()
            Wait(2000)
            while true do
                Q.rollStatsDay() -- the board shows today's numbers
                board:publish(boardState(false))
                Wait(settings.statusBoard.intervalSeconds * 1000)
            end
        end)
    end

    function Q.rollStatsDay()
        if Q.stats.day == Q.today() then
            return
        end
        if adminBoard and settings.adminBoard.dailySummary then
            adminBoard:post(renderStats({ stats = Q.stats, unixTime = os.time() }, true))
        end
        Q.stats = Stats.new(Q.today())
        Q.saveStats()
    end

    if adminBoard then
        CreateThread(function()
            Wait(3000)
            local nextSave = 0
            while true do
                Q.rollStatsDay()
                adminBoard:publish({ stats = Q.stats, unixTime = os.time() })
                Q.waits:save()
                if GetGameTimer() >= nextSave then
                    nextSave = GetGameTimer() + 5 * 60 * 1000
                    Q.saveStats()
                end
                Wait(settings.adminBoard.intervalSeconds * 1000)
            end
        end)
    end
end
