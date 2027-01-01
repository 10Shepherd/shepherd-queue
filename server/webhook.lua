Shepherd = Shepherd or {}

local Util = Shepherd.Util

local Webhook = {}
Webhook.__index = Webhook

local MAX_BACKLOG = 200
local SEND_INTERVAL_MS = 2000
local MAX_EMBEDS = 10 -- Discord's limit per message
local MAX_MESSAGE = 5500 -- Discord allows 6000 over all embeds
local MAX_TRIES = 3
local ANSWER_TIMEOUT_MS = 15000

local COLORS = { info = 3447003, success = 5763719, removed = 15548997 }

function Webhook.isValidUrl(url)
    return type(url) == 'string'
        and (
            url:match('^https://discord%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
            or url:match('^https://discordapp%.com/api/webhooks/%d+/[%w_%-]+$') ~= nil
        )
end

-- Where staff actions and alerts go: their own webhook, or the stats board's when that isn't set.
-- Returns nil when neither is a webhook URL.
function Webhook.staffLog(getConvar, adminUsername)
    local url = getConvar('shepherd_queue_actions_webhook', '')
    if Webhook.isValidUrl(url) then
        return url, 'Queue staff log'
    end
    url = getConvar('shepherd_queue_admin_webhook', '')
    if Webhook.isValidUrl(url) then
        return url, adminUsername
    end
    return nil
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

function Webhook:post(kind, title, playerName, detail)
    self:postEmbed({
        title = title,
        description = Util.template(
            self.playerLine,
            { NAME = Util.escapeMarkdown(playerName or 'unknown'), DETAIL = detail }
        ),
        color = COLORS[kind] or COLORS.info,
    })
end

function Webhook:postEmbed(embed)
    if not self.url then
        return
    end
    if #self.backlog >= MAX_BACKLOG then
        table.remove(self.backlog, 1)
    end
    self.backlog[#self.backlog + 1] = self.rt.json.encode(embed)
    if not self.running then
        self.running = true
        self.rt.createThread(function()
            self:drain()
        end)
    end
end

-- Returns the HTTP status (0: none) and the seconds Discord asks to wait.
function Webhook:send(embeds)
    local status, wait
    local body = ('{"username":%s,"allowed_mentions":{"parse":[]},"embeds":[%s]}'):format(
        self.rt.json.encode(self.username),
        table.concat(embeds, ',')
    )
    self.rt.send(self.url, function(code, _, headers)
        for name, value in pairs(type(headers) == 'table' and headers or {}) do
            if tostring(name):lower() == 'retry-after' then
                wait = tonumber(value)
            end
        end
        status = tonumber(code) or 0
    end, 'POST', body, { ['Content-Type'] = 'application/json' })

    local waited = 0
    while not status and waited < ANSWER_TIMEOUT_MS do
        self.rt.sleep(100)
        waited = waited + 100
    end
    return status or 0, math.min(wait or 0, 60)
end

function Webhook:drain()
    while #self.backlog > 0 do
        local embeds, size = {}, 0
        while self.backlog[1] and #embeds < MAX_EMBEDS and (#embeds == 0 or size + #self.backlog[1] <= MAX_MESSAGE) do
            size = size + #self.backlog[1]
            embeds[#embeds + 1] = table.remove(self.backlog, 1)
        end

        for try = 1, MAX_TRIES do
            local status, wait = self:send(embeds)
            if status >= 200 and status < 300 then
                break
            end
            local retry = status == 429 or status == 0 or status >= 500
            if not retry or try == MAX_TRIES then
                self.logger.warn(('a log message could not be posted to Discord (HTTP %d)'):format(status))
                break
            end
            self.rt.sleep(math.ceil(math.max(wait, 2 * try) * 1000))
        end
        self.rt.sleep(SEND_INTERVAL_MS)
    end
    self.running = false
end

Shepherd.Webhook = Webhook
