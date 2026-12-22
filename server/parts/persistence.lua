Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, Stats = Shepherd.Util, Shepherd.Stats

-- oxmysql features: playtime, the restart snapshot and saved stats.
function Shepherd.QueueParts.persistence(Q)
    local settings, logger, db = Q.settings, Q.logger, Q.db

    function Q.loadPlaytime(license)
        if Q.playtime[license] == nil and Q.dbReady then
            Q.playtime[license] = db:getPlaytime(license)
        end
        return Q.playtime[license] or 0
    end

    -- Moves whole minutes played since the last save out of the session; returns the minutes moved.
    local function takeMinutes(license, now)
        local session = Q.sessions[license]
        if not session then
            return 0
        end
        local minutes = (now - session.flushedAt) // 60000
        if minutes > 0 then
            session.flushedAt = session.flushedAt + minutes * 60000
            Q.playtime[license] = (Q.playtime[license] or 0) + minutes
        end
        return math.max(0, minutes)
    end

    -- Saves every online player's new minutes in one query.
    function Q.flushPlaytime(licenses, now)
        if not Q.dbReady or not settings.playtime.enabled then
            return
        end
        local rows = {}
        for _, license in ipairs(licenses) do
            local minutes = takeMinutes(license, now)
            if minutes > 0 then
                rows[#rows + 1] = { license, minutes }
            end
        end
        if #rows > 0 then
            CreateThread(function()
                db:addPlaytime(rows)
            end)
        end
    end

    function Q.flushAllPlaytime(now)
        local licenses = {}
        for license in pairs(Q.sessions) do
            licenses[#licenses + 1] = license
        end
        Q.flushPlaytime(licenses, now)
    end

    function Q.saveStats()
        if Q.dbReady and settings.adminBoard.saveStats then
            db:setState('stats', Q.stats:encode(json), os.time())
        end
    end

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

    function Q.saveSnapshot()
        if Q.dbReady and settings.restart.enabled then
            db:setState('online', onlineSnapshot(), os.time())
        end
    end

    -- Everything worth keeping, for shutdown (resource stop or txAdmin's shutdown warning).
    function Q.saveAll()
        if Q.dbReady then
            Q.flushAllPlaytime(GetGameTimer())
            Q.saveSnapshot()
            Q.saveStats()
        end
    end

    local function loadRestartGrace()
        local saved, savedAt = db:getState('online')
        local decoded = saved and select(2, pcall(json.decode, saved))
        if type(decoded) ~= 'table' or not savedAt or os.time() - savedAt > settings.restart.maxDowntimeSeconds then
            return
        end
        local expires = GetGameTimer() + settings.restart.windowMs
        for _, license in ipairs(decoded) do
            if type(license) == 'string' and not Q.inGame[license] then
                Q.restartGrace[license] = expires
            end
        end
        logger.info(('%d players from before the restart get restart priority'):format(#decoded))
    end

    function Q.startDatabase()
        if not Q.needsDatabase() then
            return
        end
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
            Q.dbReady = true

            if settings.restart.enabled then
                loadRestartGrace()
            end
            if settings.adminBoard.enabled and settings.adminBoard.saveStats then
                local saved = Stats.decode(json, (db:getState('stats')))
                if saved then
                    Q.stats = saved
                    Q.rollStatsDay()
                end
            end

            while true do
                Q.saveSnapshot()
                Q.flushAllPlaytime(GetGameTimer())
                Wait(60 * 1000)
            end
        end)
    end
end
