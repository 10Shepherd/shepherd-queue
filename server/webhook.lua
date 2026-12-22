Shepherd = Shepherd or {}

local Util = Shepherd.Util

local Webhook = {}
Webhook.__index = Webhook

local MAX_BACKLOG = 50
local SEND_INTERVAL_MS = 2000

local COLORS = { info = 3447003, success = 5763719, removed = 15548997 }

function Webhook.isValidUrl(url)
    return type(url) == 'string'
        and (
            url:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
            or url:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
        )
end

function Webhook.new(opts)
    local self = setmetatable({
        url = opts.url,
        username = opts.username,
        playerLine = opts.playerLine,
        logger = opts.logger,
        rt = opts.runtime,
        backlog = {},
        running = false,
    }, Webhook)
    return self
end

function Webhook:payload(kind, title, playerName, detail)
    return self.rt.json.encode({
        username = self.username,
        allowed_mentions = { parse = {} },
        embeds = {
            {
                title = title,
                description = Util.template(
                    self.playerLine,
                    { NAME = Util.escapeMarkdown(playerName or 'unknown'), DETAIL = detail }
                ),
                color = COLORS[kind] or COLORS.info,
            },
        },
    })
end

function Webhook:post(kind, title, playerName, detail)
    self:enqueue(self:payload(kind, title, playerName, detail))
end

-- A ready-made embed. Mentions in it render but never ping.
function Webhook:postEmbed(embed)
    self:enqueue(
        self.rt.json.encode({ username = self.username, allowed_mentions = { parse = {} }, embeds = { embed } })
    )
end

function Webhook:enqueue(body)
    if not self.url then
        return
    end
    if #self.backlog >= MAX_BACKLOG then
        table.remove(self.backlog, 1)
    end
    self.backlog[#self.backlog + 1] = body
    if not self.running then
        self.running = true
        self.rt.createThread(function()
            self:drain()
        end)
    end
end

function Webhook:drain()
    while #self.backlog > 0 do
        local body = table.remove(self.backlog, 1)
        self.rt.send(self.url, function(status)
            if status ~= 204 and status ~= 200 then
                self.logger.debug(('webhook returned HTTP %s'):format(tostring(status)))
            end
        end, 'POST', body, { ['Content-Type'] = 'application/json' })
        self.rt.sleep(SEND_INTERVAL_MS)
    end
    self.running = false
end

Shepherd.Webhook = Webhook
