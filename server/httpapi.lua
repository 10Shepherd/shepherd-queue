Shepherd = Shepherd or {}

local Util = Shepherd.Util

-- GET /<resource>/status
-- GET /<resource>/position/<discordId>
-- Header: Authorization: Bearer <shepherd_queue_api_key>
local HttpApi = {}

local function header(headers, name)
    for key, value in pairs(type(headers) == 'table' and headers or {}) do
        if tostring(key):lower() == name then
            return tostring(value)
        end
    end
    return nil
end

local function sameSecret(a, b)
    if #a ~= #b then
        return false
    end
    local diff = 0
    for i = 1, #a do
        diff = diff | (a:byte(i) ~ b:byte(i))
    end
    return diff == 0
end

-- '1.2.3.4:5678' -> '1.2.3.4', '[::1]:5678' -> '::1', '[::ffff:1.2.3.4]:5678' -> '1.2.3.4'
function HttpApi.addressOf(request)
    local address = tostring(request.address or ''):lower()
    address = address:match('^%[(.*)%]:%d+$') or address:match('^([^:]+):%d+$') or address
    return address:match('^::ffff:(%d+%.%d+%.%d+%.%d+)$') or address
end

function HttpApi.handler(opts)
    local expected = 'Bearer ' .. opts.key
    local maxBadKeys = opts.maxBadKeys or 5
    local lockoutMs = opts.lockoutMs or 600000
    local failures = {} -- address -> { times = { clock... }, lockedUntil }
    local lastSweep = 0
    local allowed -- nil: any address
    for _, address in ipairs(opts.allowedIps or {}) do
        allowed = allowed or {}
        allowed[address] = true
    end
    local lastRefusal

    local function sweep(now)
        if now - lastSweep < 60000 then
            return
        end
        lastSweep = now
        for address, record in pairs(failures) do
            local recent = (record.times[#record.times] or 0) > now - lockoutMs
            if not recent and (record.lockedUntil or 0) <= now then
                failures[address] = nil
            end
        end
    end

    local function noteFailure(address, now)
        local record = failures[address] or { times = {} }
        failures[address] = record
        local times = {}
        for _, at in ipairs(record.times) do
            if at > now - lockoutMs then
                times[#times + 1] = at
            end
        end
        times[#times + 1] = now
        record.times = times
        if #times >= maxBadKeys then
            record.lockedUntil = now + lockoutMs
            record.times = {}
            if opts.logger then
                opts.logger.warn(
                    ('HTTP API: %s sent %d wrong keys; refusing it for %d minutes'):format(
                        Util.safeName(address),
                        maxBadKeys,
                        lockoutMs // 60000
                    )
                )
            end
        end
    end

    return function(request, response)
        local function reply(status, body)
            response.writeHead(status, { ['Content-Type'] = 'application/json' })
            response.send(opts.json.encode(body))
        end
        local now = opts.clock()
        sweep(now)
        local address = HttpApi.addressOf(request)
        if allowed and not allowed[address] then
            if opts.logger and (not lastRefusal or now - lastRefusal >= 60000) then
                lastRefusal = now
                opts.logger.warn(('HTTP API: refused %s, which is not in AllowedIps'):format(Util.safeName(address)))
            end
            return reply(403, { error = 'forbidden' })
        end
        local record = failures[address]
        if record and record.lockedUntil and record.lockedUntil > now then
            return reply(429, { error = 'too_many_attempts' })
        end
        if request.method ~= 'GET' then
            return reply(405, { error = 'method_not_allowed' })
        end
        if not sameSecret(header(request.headers, 'authorization') or '', expected) then
            noteFailure(address, now)
            return reply(401, { error = 'unauthorized' })
        end
        local path = tostring(request.path or ''):gsub('%?.*$', '')
        if path == '/status' then
            return reply(200, opts.status())
        end
        local discordId = path:match('^/position/(%d+)$')
        if discordId then
            return reply(200, opts.position(discordId))
        end
        return reply(404, { error = 'not_found' })
    end
end

Shepherd.HttpApi = HttpApi
