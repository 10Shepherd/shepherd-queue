Shepherd = Shepherd or {}
Shepherd.Locales = Shepherd.Locales or {}

-- Text lookup: config override, then the chosen language, then English, then the key itself.
local Locale = {}
Locale.__index = Locale

function Locale.new(code, overrides)
    local strings = Shepherd.Locales[code]
    return setmetatable({
        code = code,
        known = strings ~= nil,
        strings = strings or {},
        fallback = Shepherd.Locales.en or {},
        overrides = overrides or {},
    }, Locale)
end

function Locale.available()
    local codes = {}
    for code in pairs(Shepherd.Locales) do
        codes[#codes + 1] = code
    end
    table.sort(codes)
    return codes
end

function Locale:t(key, vars)
    local text = self.overrides[key] or self.strings[key] or self.fallback[key] or key
    if vars then
        text = text:gsub('{([%w_]+)}', function(name)
            local value = vars[name]
            return value ~= nil and tostring(value) or nil
        end)
    end
    return text
end

Shepherd.Locale = Locale
