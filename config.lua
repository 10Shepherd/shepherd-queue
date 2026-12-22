-- Optional webhook goes in server.cfg, not here: set shepherd_queue_webhook "URL" (use set, not setr/sets)

Config = {
    DefaultPriority = 500000, -- lower = served first
    MaxConnecting = 1,
    ConnectingTimeoutSeconds = 180,
    UpdateIntervalSeconds = 3,
    OnlyActiveWhenFull = false,

    Requirements = {
        Discord = true,
        Steam = true, -- needs steam_webApiKey in server.cfg
    },

    WhitelistRequired = false,

    Hostname = {
        Enabled = true,
        Format = '[{QUEUE_SIZE} in queue] {HOSTNAME}',
        IntervalSeconds = 30,
    },

    ManageHardcap = true,

    -- Cleared by a server restart.
    CrashPriority = {
        Enabled = true,
        WindowSeconds = 600,
        Priority = 10, -- only if better than their own rank
        Reasons = { 'crash', 'stopped working', 'timed out' }, -- case-insensitive
    },

    Webhook = {
        Enabled = false,
        Username = 'Queue',
    },

    Debug = false,

    Displays = {
        Prefix = '[Queue]',
        ConnectingLoop = {
            '🐑🌿🐑🌿🐑🌿',
            '🌿🐑🌿🐑🌿🐑',
        },
        Messages = {
            MSG_CONNECTING = 'You are in queue [{QUEUE_NUM}/{QUEUE_MAX}]: ',
            MSG_CONNECTED = 'You are up! Connecting now...',
            MSG_DISCORD_REQUIRED = 'Your Discord was not detected. Discord is required to play on this server.',
            MSG_STEAM_REQUIRED = 'Your Steam was not detected. Steam is required to play on this server.',
            MSG_LICENSE_REQUIRED = 'Your Rockstar license was not detected. Please restart FiveM.',
            MSG_NOT_WHITELISTED = 'You do not have a Discord role that is whitelisted for this server.',
            MSG_DISCORD_UNAVAILABLE = 'We could not verify your Discord roles right now. Please try again in a minute.',
            MSG_SUPERSEDED = 'You connected again from another session; this attempt was cancelled.',
            MSG_RESTARTING = 'The queue is restarting. Please reconnect.',
            MSG_CRASH_PRIORITY = 'Welcome back! You have crash priority [{QUEUE_NUM}/{QUEUE_MAX}]: ',
        },
    },

    -- role: role ID, RoleAliases key, or exact Discord role name
    Rankings = {
        { role = 'Member', priority = 500, message = 'You are in the member queue [{QUEUE_NUM}/{QUEUE_MAX}]: ' },
        { role = 'Staff', priority = 100, message = 'You are in the staff queue [{QUEUE_NUM}/{QUEUE_MAX}]: ' },
        { role = 'Admin', priority = 50 },
        { role = 'Founder', priority = 1 },
    },
}
