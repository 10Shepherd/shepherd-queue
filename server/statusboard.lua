Shepherd = Shepherd or {}

-- One Discord message, posted once through a webhook and then edited in place.
-- The message ID is kept in resource KVP so restarts keep editing the same message.
local StatusBoard = {}
StatusBoard.__index = StatusBoard

local GREEN, ORANGE = 5763719, 15105570

function StatusBoard.webhookId(url)
    return tostring(url):match('/webhooks/(%d+)/')
end

function StatusBoard.new(opts)
    local self = setmetatable({
        url = opts.url,
        username = opts.username,
        intervalSeconds = opts.intervalSeconds,
        t = opts.t,
        rt = opts.runtime,
        logger = opts.logger,
        kvpKey = 'statusboard:' .. tostring(StatusBoard.webhookId(opts.url)),
        busy = false,
    }, StatusBoard)
    local stored = self.rt.kvpGet(self.kvpKey)
    self.messageId = stored ~= nil and stored ~= '' and stored or nil
    return self
end

function StatusBoard:payload(state)
    local t = self.t
    local hours = state.uptimeSeconds // 3600
    local minutes = (state.uptimeSeconds % 3600) // 60
    local fields = {
        { name = t('STATUS_PLAYERS'), value = ('%d / %d'):format(state.players, state.maxPlayers), inline = true },
        { name = t('STATUS_QUEUE'), value = tostring(state.queued), inline = true },
        { name = t('STATUS_LOADING'), value = tostring(state.loading), inline = true },
        { name = t('STATUS_WAIT'), value = state.wait, inline = true },
        {
            name = t('STATUS_UPTIME'),
            value = t('STATUS_UPTIME_VALUE', { HOURS = hours, MINUTES = minutes }),
            inline = true,
        },
    }
    local status = state.restarting and t('STATUS_RESTARTING') or t('STATUS_ONLINE')
    return {
        username = self.username,
        allowed_mentions = { parse = {} },
        embeds = {
            {
                title = state.serverName,
                description = status .. '\n' .. t(
                    'STATUS_UPDATED',
                    { TIME = ('<t:%d:R>'):format(state.unixTime), SECONDS = self.intervalSeconds }
                ),
                color = state.restarting and ORANGE or GREEN,
                fields = fields,
            },
        },
    }
end

function StatusBoard:publish(state)
    if self.busy then
        return
    end
    self.busy = true
    local body = self.rt.json.encode(self:payload(state))
    local headers = { ['Content-Type'] = 'application/json' }

    if self.messageId then
        self.rt.send(self.url .. '/messages/' .. self.messageId, function(status)
            self.busy = false
            if status == 404 then
                self.logger.info('status board message was deleted; posting a new one')
                self.messageId = nil
                self.rt.kvpSet(self.kvpKey, '')
            elseif status ~= 200 then
                self.logger.debug(('status board edit returned HTTP %s'):format(tostring(status)))
            end
        end, 'PATCH', body, headers)
        return
    end

    self.rt.send(self.url .. '?wait=true', function(status, responseBody)
        self.busy = false
        if status ~= 200 then
            self.logger.warn(('status board post returned HTTP %s'):format(tostring(status)))
            return
        end
        local ok, data = pcall(self.rt.json.decode, responseBody or '')
        local id = ok and type(data) == 'table' and tostring(data.id or '')
        if id and id:match('^%d+$') then
            self.messageId = id
            self.rt.kvpSet(self.kvpKey, id)
        end
    end, 'POST', body, headers)
end

Shepherd.StatusBoard = StatusBoard
