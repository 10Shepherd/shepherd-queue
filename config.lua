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
        TimeoutSeconds = 60, -- the card closes by itself after this
    },

    -- Players with one of these Discord roles can't join (suspensions, bans).
    -- role: ID, alias or exact role name. message: '' uses MSG_BLOCKED.
    BlockedRoles = {
        KickOnline = true, -- also remove players in game when they get the role (needs AcePerms.AutoRefresh or RoleWatch in shepherd-discord)
        Roles = {
            -- { role = 'Suspended', message = 'You are suspended. Appeal in #appeals on our Discord.' },
        },
    },

    -- While fewer than MinOnline players of a department are in game, its members get Priority.
    Departments = {
        Enabled = false,
        ShowOnStatusBoard = true, -- "Police 4 · EMS 2" on the status board
        List = {
            -- { name = 'Police', roles = { 'Police' }, minOnline = 4, priority = 50 },
            -- { name = 'EMS', roles = { 'EMS', 'Fire' }, minOnline = 2, priority = 50 },
        },
    },

    -- queue pass <player> <priority> <hours> [note]: timed priority, kept across restarts.
    PriorityPasses = {
        MaxHours = 720,
    },

    -- queue lock [max priority] [message]: only players with that priority or better may join. Kept across restarts.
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
        MaxBadKeys = 5, -- wrong keys from one address before it is refused
        LockoutSeconds = 600,
    },

    -- Console warning, and a post to shepherd_queue_admin_webhook if set, when Discord can't be reached
    -- (bot token reset, Discord outage). A second post follows when it works again.
    DiscordAlert = {
        Enabled = true,
        AfterSeconds = 120,
    },

    -- Show txAdmin's scheduled restarts to waiting players and on the status board.
    TxAdmin = {
        RestartWarning = true,
    },

    -- One Discord message edited every IntervalSeconds with players, queue and wait. Webhook in server.cfg:
    -- set shepherd_queue_status_webhook "URL"
    StatusBoard = {
        Enabled = false,
        IntervalSeconds = 60, -- minimum 30
        ServerName = '', -- '' = sv_hostname
        Username = 'Server status',
    },

    -- Same layout, a separate webhook for a staff-only channel. Webhook in server.cfg:
    -- set shepherd_queue_admin_webhook "URL"
    -- The same webhook gets the staff actions (queue front, kick, lock, unlock, pass) and blocked-role removals, also with Enabled = false.
    -- Shows today's peak players, unique players, average and longest wait, busiest queue hour,
    -- crashes, kicks and rejections. At midnight (server time) the day is posted as its own message.
    AdminBoard = {
        Enabled = false,
        IntervalSeconds = 300, -- minimum 60
        DailySummary = true,
        SaveStats = true, -- keep today's numbers across restarts (needs oxmysql)
        ServerName = '', -- '' = sv_hostname
        Username = 'Server stats',
    },

    -- Needs oxmysql. Regulars get their bonus subtracted from their rank priority (lower = sooner).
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
        WindowSeconds = 600, -- how long after the restart it lasts
        MaxDowntimeSeconds = 900, -- longer downtime = not a restart, no priority
    },

    -- Cleared by a server restart.
    CrashPriority = {
        Enabled = true,
        WindowSeconds = 600,
        Priority = 10, -- only if better than their own rank
        Reasons = { 'crash', 'stopped working', 'timed out' }, -- case-insensitive
    },

    -- Staff-only log of joins and leaves with Discord, license, Steam and FiveM IDs (never IPs). Webhook in server.cfg:
    -- set shepherd_queue_joinlog_webhook "URL"
    JoinLog = {
        Enabled = false,
        Username = 'Join log',
    },

    -- /playtime shows a player their hours (needs PlaytimePriority's database). Staff with
    -- add_ace group.admin shepherd.playtime.others allow   can use /playtime <server id>.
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
