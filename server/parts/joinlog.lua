Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local Util, Webhook = Shepherd.Util, Shepherd.Webhook

local GREEN, GREY = 5763719, 9807270

-- Staff-only log of who joined and left, with their identifiers, for ban-evasion and alt checks.
-- IP addresses are never posted.
function Shepherd.QueueParts.joinlog(Q)
    local settings, logger, t = Q.settings, Q.logger, Q.t
    if not settings.joinLog.enabled then
        return
    end
    local url = GetConvar('shepherd_queue_joinlog_webhook', '')
    if not Webhook.isValidUrl(url) then
        logger.warn(
            'JoinLog.Enabled is true but the shepherd_queue_joinlog_webhook convar is missing or not a Discord webhook URL'
        )
        return
    end
    local log = Webhook.new({
        url = url,
        username = settings.joinLog.username,
        logger = logger,
        runtime = { send = PerformHttpRequest, json = json, sleep = Wait, createThread = CreateThread },
    })
    local joinedAt = {} -- server ID -> game time

    local function code(value)
        return value and ('`%s`'):format(value) or t('ADMIN_NONE')
    end

    local function identityFields(src)
        local identifiers = GetPlayerIdentifiers(src)
        local discordId = Util.findIdentifier(identifiers, 'discord')
        return {
            {
                name = t('JOINLOG_DISCORD'),
                value = discordId and ('<@%s> `%s`'):format(discordId, discordId) or t('ADMIN_NONE'),
                inline = true,
            },
            { name = t('JOINLOG_LICENSE'), value = code(Util.findIdentifier(identifiers, 'license')), inline = false },
            { name = t('JOINLOG_STEAM'), value = code(Util.findIdentifier(identifiers, 'steam')), inline = true },
            { name = t('JOINLOG_FIVEM'), value = code(Util.findIdentifier(identifiers, 'fivem')), inline = true },
        }
    end

    local function playerLine(src)
        return t('JOINLOG_PLAYER', {
            NAME = Util.escapeMarkdown(Util.safeName(GetPlayerName(src) or '?')),
            ID = src,
        })
    end

    AddEventHandler('playerJoining', function()
        local src = tonumber(source)
        joinedAt[src] = GetGameTimer()
        log:postEmbed({
            title = t('JOINLOG_JOINED'),
            description = playerLine(src),
            color = GREEN,
            fields = identityFields(src),
            timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ'),
        })
    end)

    AddEventHandler('playerDropped', function(reason)
        local src = tonumber(source)
        local since = joinedAt[src]
        if not since then
            return -- left while still connecting
        end
        joinedAt[src] = nil
        local seconds = (GetGameTimer() - since) // 1000
        local fields = identityFields(src)
        table.insert(fields, 1, {
            name = t('JOINLOG_SESSION'),
            value = t('STATUS_UPTIME_VALUE', { HOURS = seconds // 3600, MINUTES = (seconds % 3600) // 60 }),
            inline = true,
        })
        table.insert(fields, 1, {
            name = t('JOINLOG_REASON'),
            value = Util.escapeMarkdown(Util.truncate((tostring(reason or ''):gsub('[\r\n]', ' ')), 200)),
            inline = false,
        })
        log:postEmbed({
            title = t('JOINLOG_LEFT'),
            description = playerLine(src),
            color = GREY,
            fields = fields,
            timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ'),
        })
    end)
end
