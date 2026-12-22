Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, QueueCore, Priority = Shepherd.Util, Shepherd.QueueCore, Shepherd.Priority

-- Connecting players: checks, ranking, queue order and admissions.
function Shepherd.QueueParts.admission(Q)
    local settings, logger, t, messages = Q.settings, Q.logger, Q.t, Q.messages
    local queue, waiters, connecting = Q.queue, Q.waiters, Q.connecting
    local discord = Q.discord

    local function reject(deferrals, reason, message)
        Q.stats:reject(reason)
        if reason == 'unavailable' then
            Q.outageRejected = Q.outageRejected + 1
        end
        deferrals.done(Q.prefixed(message))
    end

    local function playtimeBonus(minutes)
        for _, tier in ipairs(settings.playtime.tiers) do
            if minutes >= tier.minutes then
                return tier.bonus
            end
        end
        return 0
    end

    -- Scheduler ----------------------------------------------------------------

    local function admit(entry, now)
        queue:remove(entry.key)
        connecting[entry.key] = { source = entry.source, since = now, name = entry.name }
        Q.eta:record(now)
        local waited = (now - (entry.since or now)) // 1000
        Q.stats:admittedAfter(waited)
        logger.info(('%s may join now'):format(entry.name))
        Q.notify('success', 'ADMITTED', entry.name)
        TriggerEvent('shepherd-queue:playerAdmitted', entry.source, entry.name, waited)
        Q.settle(entry.key, 'admitted')
    end

    local function dropFromQueue(entry)
        queue:remove(entry.key)
        logger.debug(('%s left the queue'):format(entry.name))
        Q.notify('removed', 'LEFT', entry.name)
        Q.left(entry, 'left')
    end

    -- A queued player who disconnects keeps their place for the grace period.
    local function markGone(entry, now)
        Q.settle(entry.key, 'gone')
        if settings.grace.enabled then
            if not entry.goneAt then
                entry.goneAt = now
                logger.debug(('%s disconnected from the queue; holding their place'):format(entry.name))
            end
        else
            dropFromQueue(entry)
        end
    end

    function Q.processQueue()
        local now = GetGameTimer()

        for _, entry in ipairs(queue:list()) do
            if entry.goneAt then
                if now - entry.goneAt >= settings.grace.ms then
                    dropFromQueue(entry)
                end
            elseif not Q.isPresent(entry.source) then
                markGone(entry, now)
            end
        end

        for _, expiries in ipairs({ Q.crashed, Q.restartGrace }) do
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
            elseif not Q.isPresent(loading.source) then
                connecting[license] = nil
                logger.debug(('%s cancelled while loading; slot released'):format(loading.name))
            end
        end

        Q.attempts:sweep(now)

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

        local state = Q.serverState()
        Q.stats:sample(state.players, queue:size(), os.time())
        for _, entry in ipairs(QueueCore.pickAdmissions(state, queue:list(), settings.reserved)) do
            admit(entry, now)
        end
    end

    -- Ranking ------------------------------------------------------------------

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
                    rank = {
                        priority = settings.booster.priority,
                        message = messages.MSG_BOOSTER,
                        ranked = rank.ranked,
                    }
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
        local state = Q.serverState()
        local free = state.maxClients - state.players - state.connecting
        return queue:size() == 0 and free >= QueueCore.slotsNeeded(priority, settings.reserved)
    end

    -- Other resources can veto a connection:
    -- AddEventHandler('shepherd-queue:checkPlayer', function(src, info, reject) ... end)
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
        if Q.crashed[license] and Q.crashed[license] > now and settings.crash.priority < rank.priority then
            logger.info(('%s is reconnecting after a crash and gets crash priority'):format(name))
            rank = { priority = settings.crash.priority, message = messages.MSG_CRASH_PRIORITY, ranked = rank.ranked }
        end
        if Q.restartGrace[license] and Q.restartGrace[license] > now and settings.restart.priority < rank.priority then
            logger.info(('%s was online before the restart and gets restart priority'):format(name))
            rank = {
                priority = settings.restart.priority,
                message = messages.MSG_RESTART_PRIORITY,
                ranked = rank.ranked,
            }
        end
        return rank
    end

    -- Events -------------------------------------------------------------------

    AddEventHandler('playerConnecting', function(playerName, _, deferrals)
        local src = tonumber(source)
        deferrals.defer()
        Wait(0)
        deferrals.update(Q.prefixed(messages.MSG_CHECKING))

        local identifiers = GetPlayerIdentifiers(src)
        local license = Util.findIdentifier(identifiers, 'license')
        if not license then
            return reject(deferrals, 'license', messages.MSG_LICENSE_REQUIRED)
        end
        if settings.rateLimit.enabled then
            local waitMs = Q.attempts:hit(license, GetGameTimer())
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
        if not Q.isPresent(src) then
            return
        end

        local name = Util.safeName(playerName or GetPlayerName(src) or license)

        if settings.playtime.enabled then
            local bonus = playtimeBonus(Q.loadPlaytime(license))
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
            Q.stats:queued(tonumber(os.date('%H')))
            logger.info(('%s queued with priority %s'):format(name, tostring(entry.priority)))
            Q.notify('info', 'QUEUED', name)
            TriggerEvent('shepherd-queue:playerQueued', src, name, entry.priority, queue:position(license))
        end

        Q.processQueue()
        if waiters[license] and waiters[license].promise == pending then
            Q.updateDisplays()
        end

        local result = Citizen.Await(pending)
        if result.outcome == 'admitted' then
            deferrals.update(Q.prefixed(messages.MSG_CONNECTED))
            deferrals.done()
        elseif result.outcome == 'superseded' then
            deferrals.done(Q.prefixed(messages.MSG_SUPERSEDED))
        elseif result.outcome == 'kicked' then
            deferrals.done(Q.prefixed(result.message or messages.MSG_KICKED))
        end
    end)

    AddEventHandler('playerJoining', function()
        local src = tonumber(source)
        local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license')
        if not license then
            return
        end
        connecting[license] = nil
        Q.inGame[license] = src
        Q.crashed[license] = nil
        Q.restartGrace[license] = nil
        Q.sessions[license] = { flushedAt = GetGameTimer() }
        Q.stats:joined(license)
        if queue:remove(license) then
            Q.settle(license, 'gone')
        end
    end)

    AddEventHandler('playerDropped', function(reason)
        local src = tonumber(source)
        local license = Util.findIdentifier(GetPlayerIdentifiers(src), 'license')
        if not license then
            return
        end
        if Q.inGame[license] == src then
            Q.inGame[license] = nil
            Q.flushPlaytime({ license }, GetGameTimer())
            Q.sessions[license] = nil
            local name = Util.safeName(GetPlayerName(src) or license)
            logger.debug(('%s dropped: %s'):format(name, tostring(reason)))
            if settings.crash.enabled and Priority.isCrash(reason, settings.crash.reasons) then
                Q.crashed[license] = GetGameTimer() + settings.crash.windowMs
                Q.stats.crashes = Q.stats.crashes + 1
                logger.info(
                    ('%s crashed; crash priority for %d minutes'):format(name, settings.crash.windowMs // 60000)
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
            Q.processQueue()
            local now = GetGameTimer()
            if now >= nextDisplay then
                nextDisplay = now + settings.updateIntervalMs
                Q.updateDisplays()
            end
        end
    end)
end
