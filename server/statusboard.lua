Shepherd = Shepherd or {}

-- One Discord message, posted once through a webhook and then edited in place.
-- opts.render(state) returns the embed; opts.kind keeps different boards apart.
-- The message ID is kept in resource KVP so restarts keep editing the same message.
local StatusBoard = {}
StatusBoard.__index = StatusBoard

function StatusBoard.webhookId(url)
    return tostring(url):match('/webhooks/(%d+)/')
end

function StatusBoard.new(opts)
    local self = setmetatable({
        url = opts.url,
        username = opts.username,
        render = opts.render,
        rt = opts.runtime,
        logger = opts.logger,
        kvpKey = (opts.kind or 'statusboard') .. ':' .. tostring(StatusBoard.webhookId(opts.url)),
        busy = false,
    }, StatusBoard)
    local stored = self.rt.kvpGet(self.kvpKey)
    self.messageId = stored ~= nil and stored ~= '' and stored or nil
    return self
end

function StatusBoard:payload(state)
    return {
        username = self.username,
        allowed_mentions = { parse = {} },
        embeds = { self.render(state) },
    }
end

-- A separate, one-off message (used for the daily summary).
function StatusBoard:post(embed)
    local body =
        self.rt.json.encode({ username = self.username, allowed_mentions = { parse = {} }, embeds = { embed } })
    self.rt.send(self.url, function(status)
        if status ~= 204 and status ~= 200 then
            self.logger.warn(('board post returned HTTP %s'):format(tostring(status)))
        end
    end, 'POST', body, { ['Content-Type'] = 'application/json' })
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
                self.logger.info('board message was deleted; posting a new one')
                self.messageId = nil
                self.rt.kvpSet(self.kvpKey, '')
            elseif status ~= 200 then
                self.logger.debug(('board edit returned HTTP %s'):format(tostring(status)))
            end
        end, 'PATCH', body, headers)
        return
    end

    self.rt.send(self.url .. '?wait=true', function(status, responseBody)
        self.busy = false
        if status ~= 200 then
            self.logger.warn(('board post returned HTTP %s'):format(tostring(status)))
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
