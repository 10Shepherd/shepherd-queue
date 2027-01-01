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
        Steam = true, -- needs `set sv_enforceSteamAuth true` in server.cfg and FXServer build 38004+
    },

    WhitelistRequired = false,

    -- Players who aren't whitelisted see a card with these buttons instead of a plain message.
    WhitelistCard = {
        Enabled = false,
        ApplyLink = '', -- your application form, e.g. 'https://example.com/apply'
        DiscordLink = '',
        TimeoutSeconds = 60,
    },

    -- Players with one of these Discord roles can't join (suspensions, bans).
    -- role: ID, alias or exact role name. message: '' uses MSG_BLOCKED.
    BlockedRoles = {
        KickOnline = true, -- also remove players in game (needs AcePerms.AutoRefresh or RoleWatch in shepherd-discord)
        Roles = {
            -- { role = 'Suspended', message = 'You are suspended. Appeal in #appeals on our Discord.' },
        },
    },

    -- Who is on duty, for the status board and for priority.
    -- duty: job resource whose IsOnDuty(src) export is asked, or 'resource:ExportName'. Without it, everyone in game
    -- with one of the roles counts.
    -- To give members priority while fewer than minOnline are on duty, add their Discord roles, for example:
    --   { name = 'EMS', duty = 'shepherd-ambulancejob', roles = { 'EMS' }, minOnline = 2, priority = 50 },
    -- See "Department balancing" in README.md.
    Departments = {
        Enabled = true,
        ShowOnStatusBoard = true, -- "Police 4 · EMS 2" on the status board
        List = {
            { name = 'Police', duty = 'shepherd-policejob' },
            { name = 'EMS', duty = 'shepherd-ambulancejob' },
        },
    },

    -- queue pass <player> <priority> <hours> [note]
    PriorityPasses = {
        MaxHours = 720,
    },

    -- queue lock [max priority] [message]
    QueueLock = {
        DefaultMaxPriority = 100,
    },

    -- Reject Discord accounts younger than this many days (read from the Discord ID). 0 = off.
    MinAccountAgeDays = 0,

    -- A queued player who loses connection keeps their place this long.
    QueueGrace = {
        Enabled = true,
        Seconds = 180,
    },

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

    -- The reconnect limit also counts per computer, and staff are told when two accounts share one.
    HardwareTokens = {
        Enabled = true,
        MinMatches = 2, -- matching tokens needed to count as the same computer
        RememberDays = 90,
    },

    -- Each minute waited lowers a player's priority number by PointsPerMinute (MaxBonus 0 = no cap).
    TimePriority = {
        Enabled = false,
        PointsPerMinute = 10,
        MaxBonus = 0,
    },

    -- Read-only queue lookups for your own Discord bot. Key goes in server.cfg:
    -- set shepherd_queue_api_key "a long random string"
    -- Sent over plain HTTP: list your bot's or proxy's IP in AllowedIps.
    HttpApi = {
        Enabled = false,
        AllowedIps = {}, -- empty = any address
        MaxBadKeys = 5,
        LockoutSeconds = 600,
    },

    -- Warns the console and the staff log webhook (see AdminBoard) when Discord can't be reached.
    DiscordAlert = {
        Enabled = true,
        AfterSeconds = 120,
    },

    -- Show txAdmin's scheduled restarts to waiting players and on the status board.
    TxAdmin = {
        RestartWarning = true,
        -- Locks the queue before a scheduled restart and opens it again afterwards.
        AutoLock = {
            Enabled = false,
            MinutesBefore = 5, -- 1 to 30
            MaxPriority = 100, -- players with this priority or better can still join
        },
    },

    -- One Discord message, edited in place. Webhook in server.cfg:
    -- set shepherd_queue_status_webhook "URL"
    StatusBoard = {
        Enabled = false,
        IntervalSeconds = 60, -- minimum 30
        ServerName = '', -- '' = sv_hostname
        Username = 'Server status',
        ShowTodayStats = false, -- true = also show today's peak, different players, let in, longest queue, average wait
    },

    -- Staff-only stats. Webhook in server.cfg, not the public board's:
    -- set shepherd_queue_admin_webhook "URL"
    -- Staff actions (queue lock, kick, ...) and alerts are posted there too, unless they have their own webhook:
    -- set shepherd_queue_actions_webhook "URL"
    AdminBoard = {
        Enabled = false,
        IntervalSeconds = 300, -- minimum 60
        DailySummary = true,
        HistoryDays = 7, -- 0 to 14 (0 = off)
        SaveStats = true, -- needs oxmysql
        ServerName = '', -- '' = sv_hostname
        Username = 'Server stats',
    },

    -- Needs oxmysql. The bonus is subtracted from the rank priority.
    PlaytimePriority = {
        Enabled = false,
        Tiers = {
            { Hours = 10, Bonus = 25 },
            { Hours = 50, Bonus = 50 },
            { Hours = 200, Bonus = 100 },
        },
    },

    -- Needs oxmysql. Players online when the server stopped get this priority after a restart.
    RestartPriority = {
        Enabled = false,
        Priority = 20, -- only if better than their own rank
        WindowSeconds = 600,
        MaxDowntimeSeconds = 900, -- longer downtime = no priority
    },

    -- Cleared by a server restart.
    CrashPriority = {
        Enabled = true,
        WindowSeconds = 600,
        Priority = 10, -- only if better than their own rank
        Reasons = { 'crash', 'stopped working', 'timed out' }, -- case-insensitive
    },

    -- Staff-only join and leave log, never with IPs. Webhook in server.cfg:
    -- set shepherd_queue_joinlog_webhook "URL"
    JoinLog = {
        Enabled = false,
        Username = 'Join log',
    },

    -- Needs PlaytimePriority's database. Looking up others: add_ace group.admin shepherd.playtime.others allow
    PlaytimeCommand = {
        Enabled = true,
        Name = 'playtime',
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
        -- Overrides for locales/<Locale>.lua, e.g.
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
