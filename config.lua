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

    -- Keep the last Count slots for players with priority <= MaxPriority (0 = off).
    ReservedSlots = {
        Count = 0,
        MaxPriority = 100,
    },

    -- Discord server boosters get this priority if it beats their own rank.
    BoosterPriority = {
        Enabled = false,
        Priority = 300,
    },

    -- Restricted: add_ace group.admin command.queue allow
    AdminCommand = {
        Enabled = true,
        Name = 'queue',
    },

    UpdateCheck = true, -- log when a newer GitHub release exists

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
            MSG_CONNECTING = 'You are in queue [{QUEUE_NUM}/{QUEUE_MAX}] (wait: {QUEUE_ETA}): ',
            MSG_CONNECTED = 'You are up! Connecting now...',
            MSG_DISCORD_REQUIRED = 'Your Discord was not detected. Discord is required to play on this server.',
            MSG_STEAM_REQUIRED = 'Your Steam was not detected. Steam is required to play on this server.',
            MSG_LICENSE_REQUIRED = 'Your Rockstar license was not detected. Please restart FiveM.',
            MSG_NOT_WHITELISTED = 'You do not have a Discord role that is whitelisted for this server.',
            MSG_DISCORD_UNAVAILABLE = 'We could not verify your Discord roles right now. Please try again in a minute.',
            MSG_SUPERSEDED = 'You connected again from another session; this attempt was cancelled.',
            MSG_RESTARTING = 'The queue is restarting. Please reconnect.',
            MSG_CRASH_PRIORITY = 'Welcome back! You have crash priority [{QUEUE_NUM}/{QUEUE_MAX}]: ',
            MSG_BOOSTER = 'Thanks for boosting! You are in queue [{QUEUE_NUM}/{QUEUE_MAX}] (wait: {QUEUE_ETA}): ',
            MSG_KICKED = 'You were removed from the queue by staff.',
        },
    },

    -- role: role ID, RoleAliases key, or exact Discord role name
    Rankings = {
        {
            role = 'Member',
            priority = 500,
            message = 'You are in the member queue [{QUEUE_NUM}/{QUEUE_MAX}] (wait: {QUEUE_ETA}): ',
        },
        {
            role = 'Staff',
            priority = 100,
            message = 'You are in the staff queue [{QUEUE_NUM}/{QUEUE_MAX}] (wait: {QUEUE_ETA}): ',
        },
        { role = 'Admin', priority = 50 },
        { role = 'Founder', priority = 1 },
    },
}
