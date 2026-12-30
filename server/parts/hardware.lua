Shepherd = Shepherd or {}
Shepherd.QueueParts = Shepherd.QueueParts or {}

local RateLimit, Util = Shepherd.RateLimit, Shepherd.Util

local TOKEN_KEY, PAIR_KEY = 'hw:', 'alt:' -- KVP: token -> { [license] = row }, and pairs staff were told about
local MAX_TOKENS = 40
local MAX_LICENSES = 10 -- per token
local DAY = 86400

-- Unrelated computers can share a token, so only several matching ones count.
function Shepherd.QueueParts.hardware(Q)
    local settings, logger = Q.settings, Q.logger

    Q.tokenAttempts = RateLimit.new(settings.rateLimit.maxAttempts, settings.rateLimit.windowMs)

    function Q.tokensOf(src)
        local tokens, seen = {}, {}
        if settings.hardware.enabled then
            for i = 0, math.min(GetNumPlayerTokens(src) or 0, MAX_TOKENS) - 1 do
                local token = GetPlayerToken(src, i)
                if type(token) == 'string' and token ~= '' and not seen[token] then
                    seen[token] = true
                    tokens[#tokens + 1] = token
                end
            end
        end
        return tokens
    end

    -- Returns the milliseconds to wait, or nil when allowed.
    function Q.computerTooFast(tokens, now)
        local waits = {}
        for _, token in ipairs(tokens) do
            local waitMs = Q.tokenAttempts:peek(token, now)
            if waitMs then
                waits[#waits + 1] = waitMs
            end
        end
        if #waits >= settings.hardware.minMatches then
            table.sort(waits, function(a, b)
                return a > b
            end)
            return waits[settings.hardware.minMatches]
        end
        for _, token in ipairs(tokens) do
            Q.tokenAttempts:hit(token, now)
        end
        return nil
    end

    local function readRow(token)
        local ok, row = pcall(json.decode, GetResourceKvpString(TOKEN_KEY .. token) or '')
        return ok and type(row) == 'table' and row or {}
    end

    local function remember(token, row, license, name, discordId, now)
        local own = row[license]
        if own and own.name == name and own.discord == discordId and now - (tonumber(own.seen) or 0) < DAY then
            return
        end
        row[license] = { name = name, discord = discordId, seen = now }
        local licenses = {}
        for key in pairs(row) do
            licenses[#licenses + 1] = key
        end
        table.sort(licenses, function(a, b)
            return (tonumber(row[a].seen) or 0) > (tonumber(row[b].seen) or 0)
        end)
        for i = MAX_LICENSES + 1, #licenses do
            row[licenses[i]] = nil
        end
        SetResourceKvp(TOKEN_KEY .. token, json.encode(row))
    end

    function Q.checkAlts(src, license, name, discordId, tokens)
        local now = os.time()
        local cutoff = now - settings.hardware.rememberDays * DAY
        local matches, others = {}, {}
        for _, token in ipairs(tokens) do
            local row = readRow(token)
            for other, account in pairs(row) do
                if type(account) ~= 'table' or (tonumber(account.seen) or 0) < cutoff then
                    row[other] = nil
                elseif other ~= license then
                    matches[other] = (matches[other] or 0) + 1
                    others[other] = account
                end
            end
            remember(token, row, license, name, discordId, now)
        end

        local found = {}
        for other, count in pairs(matches) do
            local pair = PAIR_KEY .. (license < other and license .. ':' .. other or other .. ':' .. license)
            if count >= settings.hardware.minMatches and (tonumber(GetResourceKvpString(pair)) or 0) < cutoff then
                SetResourceKvp(pair, tostring(now))
                found[#found + 1] = { license = other, name = tostring(others[other].name), discordId = others[other].discord }
            end
        end
        if #found == 0 then
            return
        end
        table.sort(found, function(a, b)
            return a.license < b.license
        end)
        local names = {}
        for i, account in ipairs(found) do
            names[i] = Util.safeName(account.name)
        end
        logger.info(('%s uses the same computer as %s: possible alt account'):format(name, table.concat(names, ', ')))
        Q.logAlt(src, found)
    end

    local function sweep(prefix, isOld)
        local handle = StartFindKvp(prefix)
        if handle == -1 then
            return
        end
        local old = {}
        local key = FindKvp(handle)
        while key do
            if isOld(GetResourceKvpString(key) or '') then
                old[#old + 1] = key
            end
            key = FindKvp(handle)
        end
        EndFindKvp(handle)
        for _, name in ipairs(old) do
            DeleteResourceKvp(name)
        end
    end

    CreateThread(function()
        Wait(1000)
        local cutoff = os.time() - settings.hardware.rememberDays * DAY
        sweep(PAIR_KEY, function(value)
            return (tonumber(value) or 0) < cutoff
        end)
        sweep(TOKEN_KEY, function(value)
            local ok, row = pcall(json.decode, value)
            for _, account in pairs(ok and type(row) == 'table' and row or {}) do
                if type(account) == 'table' and (tonumber(account.seen) or 0) >= cutoff then
                    return false
                end
            end
            return true
        end)
    end)
end
