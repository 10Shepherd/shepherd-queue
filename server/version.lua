Shepherd = Shepherd or {}

local Version = {}

function Version.parse(text)
    local major, minor, patch = tostring(text or ''):match('^v?(%d+)%.(%d+)%.?(%d*)')
    if not major then
        return nil
    end
    return { tonumber(major), tonumber(minor), tonumber(patch) or 0 }
end

function Version.isNewer(candidate, current)
    local a, b = Version.parse(candidate), Version.parse(current)
    if not a or not b then
        return false
    end
    for i = 1, 3 do
        if a[i] ~= b[i] then
            return a[i] > b[i]
        end
    end
    return false
end

function Version.releasesUrl(repository)
    local owner, repo = tostring(repository or ''):match('^https://github%.com/([%w%-_.]+)/([%w%-_.]+)/?$')
    if not owner then
        return nil
    end
    return ('https://api.github.com/repos/%s/%s/releases/latest'):format(owner, repo)
end

-- Asks GitHub for the latest release once and logs if it is newer than the running version.
function Version.check(opts)
    local url = Version.releasesUrl(opts.repository)
    if not url then
        return
    end
    opts.send(url, function(status, body)
        if tonumber(status) ~= 200 then
            opts.logger.debug(('update check: GitHub returned HTTP %s'):format(tostring(status)))
            return
        end
        local ok, data = pcall(opts.json.decode, body or '')
        local latest = ok and type(data) == 'table' and data.tag_name
        if latest and Version.isNewer(latest, opts.current) then
            opts.logger.warn(
                ('update available: %s (you have %s). Download: %s/releases/latest'):format(
                    tostring(latest),
                    tostring(opts.current),
                    opts.repository
                )
            )
        end
    end, 'GET', '', { ['User-Agent'] = opts.userAgent, ['Accept'] = 'application/vnd.github+json' })
end

Shepherd.Version = Version
