-- The staff menu behind `/queue list`. It only shows what the server sent and asks for actions:
-- the server checks permission and every value again.

local LIST = 'shepherd-queue:list'
local PLAYER = 'shepherd-queue:player'

local function act(...)
    TriggerServerEvent('shepherd-queue:menuAction', { ... })
end

-- ox_lib renders titles and descriptions as markdown, and player names can hold anything
local function escape(text)
    return (tostring(text):gsub('[\\`*_~<>%[%]!#|&]', '\\%0'))
end

local function waited(seconds)
    if seconds < 60 then
        return ('%ds'):format(seconds)
    end
    return ('%dm %02ds'):format(seconds // 60, seconds % 60)
end

local function openPlayer(entry, data)
    local id = tostring(entry.id)

    lib.registerContext({
        id = PLAYER,
        title = escape(entry.name),
        menu = LIST,
        options = {
            {
                title = 'Move to front',
                description = 'They stay first, even if they reconnect',
                icon = 'arrow-up',
                onSelect = function()
                    act('front', id)
                end,
            },
            {
                title = 'Kick from queue',
                icon = 'user-xmark',
                iconColor = '#e03131',
                onSelect = function()
                    local input = lib.inputDialog('Kick ' .. entry.name, {
                        { type = 'input', label = 'Reason', description = 'Shown to the player. Optional', max = 200 },
                    })
                    if not input then
                        return lib.showContext(PLAYER)
                    end
                    act('kick', id, tostring(input[1] or ''))
                end,
            },
            {
                title = 'Give priority pass',
                description = entry.held and 'Not possible while they are disconnected' or 'Counts from the next time they connect',
                icon = 'ticket',
                disabled = entry.held,
                onSelect = function()
                    local input = lib.inputDialog('Priority pass for ' .. entry.name, {
                        { type = 'number', label = 'Priority', description = 'Lower is better', required = true },
                        { type = 'number', label = 'Hours', required = true, min = 1, max = data.maxHours, default = 24 },
                        { type = 'input', label = 'Note', max = 100 },
                    })
                    if not input then
                        return lib.showContext(PLAYER)
                    end
                    act('pass', id, tostring(input[1]), tostring(input[2]), tostring(input[3] or ''))
                end,
            },
        },
    })
    lib.showContext(PLAYER)
end

local function lockQueue(data)
    local input = lib.inputDialog('Lock the queue', {
        {
            type = 'number',
            label = 'Max priority',
            description = 'Only this priority or better may join. Waiting players who do not qualify are removed',
            required = true,
            default = data.lockPriority,
        },
        { type = 'input', label = 'Message', description = 'Shown to players who are turned away. Optional', max = 200 },
    })
    if not input then
        return lib.showContext(LIST)
    end
    act('lock', tostring(input[1]), tostring(input[2] or ''))
end

RegisterNetEvent('shepherd-queue:openMenu', function(data)
    if source == '' then
        return -- only the server can open it
    end

    local options = {
        {
            title = 'Refresh',
            description = ('%d waiting, %d loading in'):format(#data.entries, data.loading),
            icon = 'rotate',
            onSelect = function()
                act('list')
            end,
        },
        data.locked
                and {
                    title = 'Unlock queue',
                    icon = 'lock-open',
                    onSelect = function()
                        act('unlock')
                    end,
                }
            or {
                title = 'Lock queue',
                icon = 'lock',
                onSelect = function()
                    lockQueue(data)
                end,
            },
    }

    if #data.entries == 0 then
        options[#options + 1] = { title = 'Nobody is waiting', readOnly = true }
    end
    for position, entry in ipairs(data.entries) do
        options[#options + 1] = {
            title = escape(('#%d %s'):format(position, entry.name)),
            description = ('ID %s, priority %s, waiting %s%s'):format(
                entry.id,
                entry.priority,
                waited(entry.waited),
                entry.held and ' (disconnected, place held)' or ''
            ),
            icon = entry.held and 'plug-circle-xmark' or 'user',
            arrow = true,
            onSelect = function()
                openPlayer(entry, data)
            end,
        }
    end

    lib.registerContext({ id = LIST, title = 'Queue', options = options })
    lib.showContext(LIST)
end)
