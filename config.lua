-- Optional webhook goes in server.cfg, not here: set shepherd_queue_webhook "URL" (use set, not setr/sets)

Config = {
    Locale = 'en', -- en, de, fr, es; add your own in locales/ and list it in fxmanifest.lua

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

    -- Reject players who reconnect more than MaxAttempts times in WindowSeconds.
    ConnectRateLimit = {
        Enabled = true,
        MaxAttempts = 5,
        WindowSeconds = 60,
    },

    -- Each minute waited lowers a player's priority number by PointsPerMinute (MaxBonus 0 = no cap).
    TimePriority = {
        Enabled = false,
        PointsPerMinute = 10,
        MaxBonus = 0,
    },

    -- Read-only queue lookups for your own Discord bot. Key goes in server.cfg:
    -- set shepherd_queue_api_key "a long random string"
    HttpApi = {
        Enabled = false,
    },

    -- One Discord message edited every IntervalSeconds with players, queue and wait. Webhook in server.cfg:
    -- set shepherd_queue_status_webhook "URL"
    StatusBoard = {
        Enabled = false,
        IntervalSeconds = 60, -- minimum 30
        ServerName = '', -- '' = sv_hostname
        Username = 'Server status',
    },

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
        -- Override any text from locales/<Locale>.lua here, e.g.
        -- MSG_CONNECTED = 'Welcome! Loading you in...',
        Messages = {},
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
