fx_version 'cerulean'
game 'gta5'

name 'shepherd-queue'
description 'Discord-role priority connection queue for FiveM servers'
version '1.0.0'
author '10Shepherd'
repository 'https://github.com/10Shepherd/shepherd-queue'

server_only 'yes'

dependency 'shepherd-discord'

server_scripts {
    'config.lua',
    'server/util.lua',
    'server/version.lua',
    'server/config_check.lua',
    'server/queue_core.lua',
    'server/eta.lua',
    'server/priority.lua',
    'server/webhook.lua',
    'server/main.lua',
}
