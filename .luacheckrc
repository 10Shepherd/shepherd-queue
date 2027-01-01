std = 'lua54'
max_line_length = 160

local fivem = {
    'json', 'promise', 'Citizen', 'Wait', 'CreateThread', 'SetTimeout', 'exports', 'source',
    'GetCurrentResourceName', 'GetResourceMetadata', 'GetGameTimer', 'GetConvar', 'GetConvarInt', 'SetConvar',
    'GetPlayerIdentifiers', 'GetPlayerName', 'GetPlayers', 'GetNumPlayerIndices',
    'AddEventHandler', 'RegisterCommand', 'ExecuteCommand', 'TriggerEvent', 'TriggerClientEvent',
    'GetResourceState', 'StopResource', 'StartResource', 'PerformHttpRequest', 'SetHttpHandler',
    'GetResourceKvpString', 'SetResourceKvp', 'DeleteResourceKvp', 'StartFindKvp', 'FindKvp', 'EndFindKvp',
    'GetNumPlayerTokens', 'GetPlayerToken', 'LoadResourceFile', 'IsPrincipalAceAllowed', 'IsPlayerAceAllowed', 'GetInvokingResource', 'DropPlayer',
    'RegisterNetEvent',
}

files['config.lua'] = { globals = { 'Config' } }
files['server'] = { read_globals = fivem, globals = { 'Shepherd' } }
files['client'] = { read_globals = { 'lib', 'source', 'RegisterNetEvent', 'TriggerServerEvent' } }
files['locales'] = { globals = { 'Shepherd' }, max_line_length = false }
files['server/main.lua'] = { read_globals = { 'Config' } }
files['server/config_check.lua'] = { read_globals = { 'Config' } }

files['fxmanifest.lua'] = { allow_defined_top = true, ignore = { '1' } }

files['tests'] = { globals = { 'TEST_ROOT' }, ignore = { '212' } }

files['types'] = { ignore = { '212' } }
