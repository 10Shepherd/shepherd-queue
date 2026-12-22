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

function Util.newLogger(prefix, debugEnabled)
    local logger = {}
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
        if debugEnabled then
            emit('debug', '6', message)
        end
    end
    return logger
end

Shepherd.Util = Util
