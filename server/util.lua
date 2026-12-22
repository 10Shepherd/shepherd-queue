Shepherd = Shepherd or {}

local Util = {}

function Util.findIdentifier(identifiers, kind)
    if type(identifiers) ~= 'table' then
        return nil
    end
    local prefix = kind .. ':'
    for _, identifier in ipairs(identifiers) do
        if type(identifier) == 'string' and identifier:sub(1, #prefix) == prefix and #identifier > #prefix then
            return identifier:sub(#prefix + 1)
        end
    end
    return nil
end

function Util.template(text, vars)
    return (
        tostring(text):gsub('{([%w_]+)}', function(key)
            local value = vars[key]
            if value == nil then
                return nil
            end
            return tostring(value)
        end)
    )
end

function Util.truncate(text, maxChars)
    text = tostring(text)
    if not utf8.len(text) then
        text = text:gsub('[\128-\255]', '?')
    end
    local cut = utf8.offset(text, maxChars + 1)
    return cut and text:sub(1, cut - 1) or text
end

-- Player names are user-controlled: strip colour codes and control characters before logging.
function Util.safeName(name)
    local text = tostring(name):gsub('%^%d', ''):gsub('%c', ' ')
    return Util.truncate(text, 64)
end

function Util.escapeMarkdown(text)
    text = Util.truncate((tostring(text):gsub('[\r\n]', ' ')), 100)
    text = text:gsub('([\\`*_~|>#%[%]%(%)])', '\\%1')
    return (text:gsub('@', '@\u{200B}'))
end

-- Discord IDs encode their creation time: milliseconds since 2015-01-01 in the top bits.
function Util.discordCreatedAt(discordId)
    local id = math.tointeger(tonumber(discordId))
    if not id or id <= 0 then
        return nil
    end
    return ((id >> 22) + 1420070400000) // 1000
end

function Util.isArray(value)
    return type(value) == 'table' and (#value > 0 or next(value) == nil)
end

function Util.deepEqual(a, b)
    if type(a) ~= 'table' or type(b) ~= 'table' then
        return a == b
    end
    for k, v in pairs(a) do
        if not Util.deepEqual(v, b[k]) then
            return false
        end
    end
    for k in pairs(b) do
        if a[k] == nil then
            return false
        end
    end
    return true
end

-- Replace dst's contents with src's while keeping dst's nested map tables, so code holding them sees the change.
function Util.replaceInto(dst, src)
    for key in pairs(dst) do
        if src[key] == nil then
            dst[key] = nil
        end
    end
    for key, value in pairs(src) do
        if type(value) == 'table' and type(dst[key]) == 'table' and not Util.isArray(value) then
            Util.replaceInto(dst[key], value)
        else
            dst[key] = value
        end
    end
end

-- Requirements.Steam problems since FiveM's Steam authentication update (steam_webApiKey is deprecated).
-- Returns a list of { level, text }.
function Util.steamProblems(getConvar)
    local problems = {}
    local enforced = tostring(getConvar('sv_enforceSteamAuth', 'false')):lower()
    if enforced ~= 'true' and enforced ~= '1' then
        problems[#problems + 1] = {
            level = 'fail',
            text = 'Requirements.Steam is on but `set sv_enforceSteamAuth true` is missing from server.cfg, '
                .. 'so players may have no steam: identifier and be rejected',
        }
    end
    local build = tonumber(tostring(getConvar('version', '')):match('v%d+%.%d+%.%d+%.(%d+)'))
    if build and build < 38004 then
        problems[#problems + 1] = {
            level = 'fail',
            text = ('FXServer build %d is older than 38004, which Steam authentication needs; update the server artifact'):format(
                build
            ),
        }
    end
    return problems
end

function Util.newLogger(prefix, debugEnabled)
    local logger = { debugEnabled = debugEnabled == true }
    local function emit(level, color, message)
        print(('^%s[%s] %s^7 %s'):format(color, prefix, level, tostring(message)))
    end
    function logger.info(message)
        emit('info', '5', message)
    end
    function logger.warn(message)
        emit('warn', '3', message)
    end
    function logger.error(message)
        emit('error', '1', message)
    end
    function logger.debug(message)
        if logger.debugEnabled then
            emit('debug', '6', message)
        end
    end
    return logger
end

Shepherd.Util = Util
