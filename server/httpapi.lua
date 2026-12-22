Shepherd = Shepherd or {}

-- Read-only HTTP endpoints for your own Discord bot or website:
--   GET http://<server>:30120/<resource>/status
--   GET http://<server>:30120/<resource>/position/<discordId>
-- Every request needs the header  Authorization: Bearer <shepherd_queue_api_key>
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

function HttpApi.handler(opts)
    local expected = 'Bearer ' .. opts.key
    return function(request, response)
        local function reply(status, body)
            response.writeHead(status, { ['Content-Type'] = 'application/json' })
            response.send(opts.json.encode(body))
        end
        if request.method ~= 'GET' then
            return reply(405, { error = 'method_not_allowed' })
        end
        if not sameSecret(header(request.headers, 'authorization') or '', expected) then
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
