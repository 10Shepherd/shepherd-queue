fx_version 'cerulean'
game 'gta5'

name 'shepherd-queue'
description 'Discord-role priority connection queue for FiveM servers'
version '1.5.0'
author '10Shepherd'
repository 'https://github.com/10Shepherd/shepherd-queue'

lua54 'yes'

dependency 'shepherd-discord'

-- Only these two reach players. config.lua and everything else stays on the server.
client_scripts {
    '@ox_lib/init.lua',
    'client/menu.lua',
}

server_scripts {
    'config.lua',
    'locales/en.lua',
    'locales/de.lua',
    'locales/fr.lua',
    'locales/es.lua',
    'server/locale.lua',
    'server/util.lua',
    'server/version.lua',
    'server/config_check.lua',
    'server/queue_core.lua',
    'server/eta.lua',
    'server/ratelimit.lua',
    'server/priority.lua',
    'server/webhook.lua',
    'server/db.lua',
    'server/stats.lua',
    'server/httpapi.lua',
    'server/statusboard.lua',
    'server/passes.lua',
    'server/cards.lua',
    'server/parts/persistence.lua',
    'server/parts/access.lua',
    'server/parts/boards.lua',
    'server/parts/admission.lua',
    'server/parts/joinlog.lua',
    'server/parts/integrations.lua',
    'server/parts/commands.lua',
    'server/main.lua',
}
