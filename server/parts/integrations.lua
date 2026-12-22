Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Webhook = Shepherd.Webhook

local RED, GREEN = 15548997, 5763719

-- Staff alert when Discord can't be reached, and txAdmin's restart announcements.
function Shepherd.QueueParts.integrations(Q)
    local settings, logger, t = Q.settings, Q.logger, Q.t

    -- Discord outage alert -------------------------------------------------------

    local alertUrl = GetConvar('shepherd_queue_admin_webhook', '')

    local function postAlert(title, description, color)
        if not Webhook.isValidUrl(alertUrl) then
            return
        end
        local body = json.encode({
            username = settings.adminBoard.username,
            allowed_mentions = { parse = {} },
            embeds = { { title = title, description = description, color = color } },
        })
        PerformHttpRequest(alertUrl, function(status)
            if status ~= 204 and status ~= 200 then
                logger.warn(('Discord alert post returned HTTP %s'):format(tostring(status)))
            end
        end, 'POST', body, { ['Content-Type'] = 'application/json' })
    end

    local function reasonText(reason)
        local key = 'ALERT_REASON_' .. tostring(reason):upper()
        local text = t(key)
        return text ~= key and text or tostring(reason)
    end

    if settings.discordAlert.enabled then
        CreateThread(function()
            local downAt, alerted = nil, false
            while true do
                Wait(15000)
                local ok, status = pcall(Q.discord.GetDiscordStatus, Q.discord)
                if not ok or type(status) ~= 'table' then
                    status = { ok = false, reason = 'stopped', downSeconds = 0 }
                end
                local now = GetGameTimer()
                if status.ok then
                    if alerted then
                        local minutes = math.max(1, (now - downAt) // 60000)
                        logger.info(('Discord is reachable again after %d minutes'):format(minutes))
                        postAlert(
                            t('ALERT_UP_TITLE'),
                            t('ALERT_UP', { MINUTES = minutes, COUNT = Q.outageRejected }),
                            GREEN
                        )
                    end
                    downAt, alerted, Q.outageRejected = nil, false, 0
                else
                    downAt = downAt or (now - (tonumber(status.downSeconds) or 0) * 1000)
                    if not alerted and now - downAt >= settings.discordAlert.afterMs then
                        alerted = true
                        local minutes = math.max(1, (now - downAt) // 60000)
                        local effect = settings.whitelistRequired and t('ALERT_DOWN_WHITELIST') or t('ALERT_DOWN_OPEN')
                        logger.warn(
                            ('Discord has been unreachable for %d minutes (%s). %s'):format(
                                minutes,
                                tostring(status.reason),
                                settings.whitelistRequired and 'The whitelist is rejecting players.'
                                    or 'Players get the default priority.'
                            )
                        )
                        postAlert(
                            t('ALERT_DOWN_TITLE'),
                            t('ALERT_DOWN', { MINUTES = minutes, REASON = reasonText(status.reason) }) .. '\n' .. effect,
                            RED
                        )
                    end
                end
            end
        end)
    end

    -- txAdmin ----------------------------------------------------------------------
    -- Local server events, see txAdmin's docs/events.md. Clients can't send them.

    AddEventHandler('txAdmin:events:scheduledRestart', function(eventData)
        local seconds = type(eventData) == 'table' and tonumber(eventData.secondsRemaining)
        if not seconds or seconds <= 0 then
            return
        end
        Q.restartAt = GetGameTimer() + seconds * 1000
        logger.info(('txAdmin restart in %d minutes'):format(math.ceil(seconds / 60)))
        CreateThread(function()
            if settings.txAdmin.restartWarning then
                Q.updateDisplays()
                Q.publishStatus()
            end
            if seconds <= 60 then
                Q.saveAll() -- in case the process is killed before onResourceStop runs
            end
        end)
    end)

    AddEventHandler('txAdmin:events:scheduledRestartSkipped', function()
        if Q.restartAt then
            Q.restartAt = nil
            logger.info('txAdmin restart skipped')
            CreateThread(Q.publishStatus)
        end
    end)

    AddEventHandler('txAdmin:events:serverShuttingDown', function(eventData)
        local delayMs = type(eventData) == 'table' and tonumber(eventData.delay) or 0
        Q.restartAt = GetGameTimer() + delayMs
        CreateThread(function()
            Q.saveAll()
            Q.publishRestarting()
        end)
    end)
end
