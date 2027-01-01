# shepherd-queue

[![Lint](https://github.com/10Shepherd/shepherd-queue/actions/workflows/lint.yml/badge.svg)](https://github.com/10Shepherd/shepherd-queue/actions/workflows/lint.yml)

A connection queue for FiveM. Players wait in a deterministic line, ordered by the priority of their Discord roles, and are admitted as slots free up.

This is a remake of [Bad-DiscordQueue](https://github.com/JaredScar/Bad-DiscordQueue) by JaredScar. It is an independent rewrite. It is **not** official, and it is not endorsed by or affiliated with the original author. See [Credits and license](#credits-and-license).

## Features

**Queue**

- Priority by Discord role, then arrival. One entry per Rockstar license, and a reconnect keeps its place.
- `MaxConnecting` limits how many players load in at once, and `OnlyActiveWhenFull` skips the queue while there is room.
- Players who lose connection keep their place for 3 minutes (`QueueGrace`).
- Reserved slots for staff, and a wait estimate in the queue message.

**Priority**

- [Crash priority](#crash-priority), on by default.
- Optional: server boosters, playtime, time waited, [short-handed departments](#department-balancing) and players who were online before a restart.
- [Temporary priority passes](#priority-passes-and-the-queue-lock) without a Discord role.

**Access**

- Required Discord or Steam identifiers, a minimum Discord account age, and a role whitelist with an optional [Apply card](#whitelist-card).
- [Blocked roles](#blocked-roles), which also remove players already in game.
- [Queue lock](#priority-passes-and-the-queue-lock) for events and maintenance, by hand or before a [txAdmin restart](#txadmin-restarts).
- Reconnect rate limit per account and [per computer](#hardware-tokens).

**Staff and monitoring**

- `/queue` command with an in-game menu, and `/playtime`.
- Discord channels for a public [status board](#status-board), [staff stats](#staff-stats-board), [joins and leaves](#staff-join-log), [staff actions](#staff-action-log) and queue events.
- [Discord outage alerts](#discord-outage-alert) and txAdmin restart warnings.
- Health check through `shepherd check`, and config reload without a restart.

**For other resources**

- Exports, events and a connection veto. See [Public interface](#public-interface).
- A read-only [HTTP API](#http-api-for-a-discord-bot) for your Discord bot.

Text comes in English, German, French and Spanish.

## Requirements and supported versions

- **FXServer**: a current FiveM server artifact, with Lua 5.4 and `fx_version 'cerulean'`. The resource uses deferrals and the server events `playerConnecting`, `playerJoining`, `playerDropped` and `onResourceStop`. It has been tested on a live FXServer. See [Testing](#testing) to check your own setup.
- **[shepherd-discord](https://github.com/10Shepherd/shepherd-discord)**: required, and declared as a `dependency` in the manifest. It provides role lookups. Configure it first.
- **[ox_lib](https://github.com/overextended/ox_lib)**: shows the staff menu and in-game messages. Start it before the queue.
- **[oxmysql](https://github.com/communityox/oxmysql)**: optional. Only `PlaytimePriority`, `RestartPriority`, `/playtime` and saving the staff stats across restarts use it. Without those, the resource needs no database.
- **Steam requirement**: if `Requirements.Steam = true`, the server needs FXServer build **38004 or newer** and `set sv_enforceSteamAuth true` in `server.cfg`. Since FiveM's Steam authentication update (November 2026), `steam_webApiKey` is deprecated and no longer needed. Players may be asked to link their Steam account to their FiveM account the first time they connect. The queue warns at start, and `shepherd check` reports it, if either is missing.

## Installation

1. Install and configure [`shepherd-discord`](https://github.com/10Shepherd/shepherd-discord).
2. Clone or download this repository into `resources`:

   ```sh
   git clone https://github.com/10Shepherd/shepherd-queue.git
   ```
3. Add the following to `server.cfg`:

   ```cfg
   ensure ox_lib             # shows this resource's in-game messages
   ensure shepherd-discord
   ensure shepherd-queue
   # optional, keep secret:
   # set shepherd_queue_webhook "https://discord.com/api/webhooks/<id>/<token>"
   ```
4. With `ManageHardcap = true` (the default), the queue stops `hardcap` at start, because `hardcap` would reject players when the server is full and bypass the queue. Removing `ensure hardcap` from `server.cfg` is the simplest setup. If the console still shows `hardcap` running, your server does not allow resources to stop other resources: remove it from `server.cfg`.
5. Edit `config.lua`, especially `Rankings` and `Requirements`.
6. Let your staff use the queue command:

   ```cfg
   add_ace group.admin command.queue allow
   ```
7. Optional, for the status board: create a webhook in the channel where the board should appear (Channel settings > Integrations > Webhooks), set `StatusBoard.Enabled = true`, and add the URL:

   ```cfg
   set shepherd_queue_status_webhook "https://discord.com/api/webhooks/<id>/<token>"
   ```
8. Optional, for the staff stats board: make a channel only staff can see (channel settings > Permissions: turn off **View Channel** for `@everyone` and turn it on for your admin roles). Create a webhook in that channel, set `AdminBoard.Enabled = true`, and add the URL:

   ```cfg
   set shepherd_queue_admin_webhook "https://discord.com/api/webhooks/<id>/<token>"
   ```

   Use a different channel from the public status board. Who can see the board is decided only by the Discord channel's permissions. Unless you set the webhook below, this one also gets the [staff actions](#staff-action-log) and the [Discord outage alerts](#discord-outage-alert).

   To keep staff actions such as `queue lock` and all alerts out of the stats channel, create a webhook in another staff-only channel and add:

   ```cfg
   set shepherd_queue_actions_webhook "https://discord.com/api/webhooks/<id>/<token>"
   ```
9. Optional, for `PlaytimePriority`, `RestartPriority` or saved stats: install [oxmysql](https://github.com/communityox/oxmysql), set its `mysql_connection_string`, and start it before the queue:

   ```cfg
   ensure oxmysql
   ensure shepherd-discord
   ensure shepherd-queue
   ```

   The queue creates its two tables itself (see [Database](#database)).
10. Optional, for the staff join log: create a webhook in a staff-only channel, set `JoinLog.Enabled = true`, and add the URL:

   ```cfg
   set shepherd_queue_joinlog_webhook "https://discord.com/api/webhooks/<id>/<token>"
   ```
11. Optional, to let staff look up other players' playtime:

   ```cfg
   add_ace group.admin shepherd.playtime.others allow
   ```
12. Optional, for the HTTP API: set `HttpApi.Enabled = true` and a long random key (at least 16 characters, kept secret):

   ```cfg
   set shepherd_queue_api_key "change-me-to-a-long-random-string"
   ```

## Configuration

| Key | Default | Meaning |
| --- | --- | --- |
| `Locale` | `'en'` | Language for all messages: `en`, `de`, `fr`, `es`, or one you add. See [Languages](#languages). |
| `DefaultPriority` | `500000` | Priority for players without a ranked role. Lower numbers go first. |
| `MaxConnecting` | `1` | How many admitted players may be loading in at the same time. |
| `ConnectingTimeoutSeconds` | `180` | An admitted player who hasn't joined by then frees their slot. |
| `UpdateIntervalSeconds` | `3` | How often the waiting message refreshes. |
| `OnlyActiveWhenFull` | `false` | Skip the queue while there is room. `MaxConnecting` is not applied in that case. |
| `Requirements.Discord` / `.Steam` | `true` / `true` | Required identifiers. Same defaults as the original. |
| `WhitelistRequired` | `false` | Require at least one role from `Rankings`. |
| `WhitelistCard.Enabled` / `.ApplyLink` / `.DiscordLink` / `.TimeoutSeconds` | `false`, `''`, `''`, `60` | Show players who aren't whitelisted a card with Apply and Discord buttons. Links must start with `http://` or `https://`. Only used with `WhitelistRequired`. |
| `BlockedRoles.KickOnline` / `.Roles` | `true`, `{}` | `Roles = { { role = 'Suspended', message = '...' } }`. Players with any of these roles can't join; `message = ''` uses `MSG_BLOCKED`. With `KickOnline`, players in game who get the role are removed. |
| `Departments.Enabled` / `.ShowOnStatusBoard` / `.List` | `true`, `true`, police and EMS on duty | `List = { { name = 'Police', roles = { 'Police' }, duty = 'shepherd-policejob', minOnline = 4, priority = 50 } }`. See [Department balancing](#department-balancing). |
| `PriorityPasses.MaxHours` | `720` | Longest pass `queue pass` may give (30 days). |
| `QueueLock.DefaultMaxPriority` | `100` | Priority allowed in when `queue lock` is given no number. |
| `MinAccountAgeDays` | `0` | Reject Discord accounts younger than this many days, with `MSG_ACCOUNT_TOO_NEW`. `0` turns it off. Players without a Discord ID are handled by `Requirements.Discord`, not by this. |
| `QueueGrace.Enabled` / `.Seconds` | `true`, `180` | How long a disconnected player keeps their place (10 to 900 seconds). |
| `Hostname.Enabled` / `.Format` / `.IntervalSeconds` | `true`, `'[{QUEUE_SIZE} in queue] {HOSTNAME}'`, `30` | Server-name prefix while people are waiting. |
| `ManageHardcap` | `true` | Stop `hardcap` on start and restart it on stop. |
| `ReservedSlots.Count` / `.MaxPriority` | `0`, `100` | Keep the last `Count` slots for players whose priority is `MaxPriority` or better. `0` turns it off. |
| `BoosterPriority.Enabled` / `.Priority` | `false`, `300` | Priority for Discord server boosters, used if it beats their own rank. They see `MSG_BOOSTER`. |
| `AdminCommand.Enabled` / `.Name` | `true`, `'queue'` | Staff command. It is restricted: grant `command.<Name>` with `add_ace`. |
| `UpdateCheck` | `true` | At start, ask GitHub once for the latest release and log if it is newer. |
| `ConnectRateLimit.Enabled` / `.MaxAttempts` / `.WindowSeconds` | `true`, `5`, `60` | Connection attempts allowed per Rockstar license per window. Extra attempts see `MSG_TOO_FAST`. |
| `HardwareTokens.Enabled` / `.MinMatches` / `.RememberDays` | `true`, `2`, `90` | Count the reconnect limit per computer too, and tell staff about accounts that share one. See [Hardware tokens](#hardware-tokens). |
| `TimePriority.Enabled` / `.PointsPerMinute` / `.MaxBonus` | `false`, `10`, `0` | Each full minute waited lowers the player's priority number by `PointsPerMinute`, up to `MaxBonus` (`0` = no cap). Staff moves (`queue front`) always stay first. |
| `HttpApi.Enabled` / `.MaxBadKeys` / `.LockoutSeconds` | `false`, `5`, `600` | Turn on the bot endpoints. Needs the `shepherd_queue_api_key` convar. An address that sends `MaxBadKeys` wrong keys within `LockoutSeconds` is refused for `LockoutSeconds`. |
| `HttpApi.AllowedIps` | `{}` | The only addresses the endpoints answer, one IP per entry, no ranges. Others get `403`. Empty allows any address. |
| `TxAdmin.AutoLock` | off, `5`, `100` | `Enabled`, `MinutesBefore` (1 to 30), `MaxPriority`. Locks the queue before a scheduled restart. See [txAdmin restarts](#txadmin-restarts). |
| `AdminBoard.HistoryDays` | `7` | Earlier days whose average and longest wait the staff board shows, 0 to 14. Kept in KVP, so it works without a database. |
| `DiscordAlert.Enabled` / `.AfterSeconds` | `true`, `120` | Warn when Discord has been unreachable this long (see below). Posts to `shepherd_queue_actions_webhook`, or `shepherd_queue_admin_webhook` if that isn't set; without either, the console only. |
| `TxAdmin.RestartWarning` | `true` | Show txAdmin's scheduled restarts to waiting players and on the status board. |
| `AdminBoard.Enabled` / `.IntervalSeconds` / `.DailySummary` / `.SaveStats` / `.ServerName` / `.Username` | `false`, `300`, `true`, `true`, `''`, `'Server stats'` | The staff stats board (see below). `IntervalSeconds` is at least 60. `SaveStats` keeps today's numbers across restarts when oxmysql runs. |
| `PlaytimePriority.Enabled` / `.Tiers` | `false`, 10 h: 25, 50 h: 50, 200 h: 100 | The best tier a player reaches is subtracted from their rank priority. Needs oxmysql. |
| `RestartPriority.Enabled` / `.Priority` / `.WindowSeconds` / `.MaxDowntimeSeconds` | `false`, `20`, `600`, `900` | Priority for players who were online before a restart, used if it beats their own rank. It lasts `WindowSeconds` after start. If the server was down longer than `MaxDowntimeSeconds`, it counts as a fresh start and nobody gets it. Needs oxmysql. |
| `CrashPriority.Enabled` / `.WindowSeconds` / `.Priority` / `.Reasons` | `true`, `600`, `10`, `{ 'crash', 'stopped working', 'timed out' }` | Boost for players who crashed (see below). |
| `Webhook.Enabled` / `.Username` | `false`, `'Queue'` | Post events to the `shepherd_queue_webhook` convar URL. |
| `JoinLog.Enabled` / `.Username` | `false`, `'Join log'` | Staff join log to the `shepherd_queue_joinlog_webhook` convar URL. |
| `PlaytimeCommand.Enabled` / `.Name` | `true`, `'playtime'` | Player command. Needs `PlaytimePriority.Enabled` and oxmysql, since that's where playtime is kept (use `Tiers = {}` to track hours without a bonus). |
| `Debug` | `false` | Extra logging. |
| `Displays.Prefix` | `'[Queue]'` | Prefix for every message. |
| `Displays.ConnectingLoop` | sheep frames | Animation appended to the waiting message. |
| `Displays.Messages` | `{}` | Overrides any text from the chosen locale, by key, for example `MSG_CONNECTED = 'Loading you in...'`. The keys are in `locales/en.lua`. |
| `StatusBoard.Enabled` / `.IntervalSeconds` / `.ServerName` / `.Username` / `.ShowTodayStats` | `false`, `60`, `''`, `'Server status'`, `false` | The Discord status board (see below). `ShowTodayStats` adds today's numbers, which are otherwise only on the staff stats board. `IntervalSeconds` is at least 30. An empty `ServerName` uses `sv_hostname` without colour codes. |
| `Rankings` | example | `{ role = 'ID, alias or role name', priority = n, message = 'optional' }`. |

The messages themselves are in `locales/<Locale>.lua`. Messages support `{QUEUE_NUM}` (the player's position), `{QUEUE_MAX}` (the queue length) and `{QUEUE_ETA}` (the estimated wait: `estimating`, `under a minute` or `about N min`). The estimate uses the spacing of the last 10 admissions from the past 15 minutes, so it shows `estimating` until two players have been let in.

The original map form `Rankings = { ['roleId'] = { priority, message } }` is still accepted. A renamed key from the original config produces a warning that names its replacement.

```lua
Config.Rankings = {
    { role = '333333333333333333', priority = 500 },                               -- by role ID
    { role = 'Staff', priority = 100, message = 'Staff queue [{QUEUE_NUM}/{QUEUE_MAX}]: ' }, -- by name/alias
    { role = 'Founder', priority = 1 },
}
```

## Public interface

Exports (server-side):

| Export | Returns |
| --- | --- |
| `GetQueueSize()` | Number of players waiting. |
| `GetQueuePosition(src)` | 1-based position of a connecting player (by server ID), or `nil`. |
| `GetConnectingCount()` | Admitted players who are still loading in. |
| `GetQueueList()` | Array, in queue order, of `{ position, source, name, priority, waitingSeconds, disconnected }`. `disconnected` is `true` while a player's place is held by `QueueGrace`. |
| `GetPlaytimeMinutes(src)` | Total minutes played by an in-game player, including the current session, or `nil` without `PlaytimePriority`'s database. |
| `ReloadConfig()` | Reloads `config.lua`; returns the lines it printed. |
| `HealthCheck()` | Used by `shepherd check`. Array of `{ level, text }`. |
| `GrantPriorityPass(target, priority, hours, note?)` | `true` if given. `target` is a Discord ID, `'license:xxx'` or the server ID of a connected player. `hours` is at most `PriorityPasses.MaxHours`. |
| `RemovePriorityPass(target)` | `true` if a pass was removed. |
| `GetPriorityPasses()` | Array of `{ id, priority, expires, by, note }`, soonest expiry first. `expires` is a Unix time. |
| `IsQueueLocked()` | `locked, maxPriority`. |

Staff command (restricted; grant `command.queue` with `add_ace`):

| Command | Does |
| --- | --- |
| `queue` or `queue list` | In game, opens a menu of waiting players: pick one to move them to the front, kick them or give them a priority pass. It can also lock and unlock the queue. In the server console it prints the list. |
| `queue front <id or #position>` | Moves a player to the front. They stay there if they reconnect. |
| `queue kick <id or #position> [reason]` | Removes a player from the queue and shows them the reason, or `MSG_KICKED`. |
| `queue lock [max priority] [message]` | Only players with that priority or better (default `QueueLock.DefaultMaxPriority`) may join; everyone else sees your message, or `MSG_LOCKED`. Waiting players who no longer qualify are removed with the message. The lock survives restarts. |
| `queue unlock` | Opens the queue again. |
| `queue pass <player> <priority> <hours> [note]` | Gives a timed priority pass. `<player>` is a Discord ID, `license:xxx` or a connected player's server ID. |
| `queue pass remove <player>` | Takes a pass away. |
| `queue passes` | Lists active passes with time left, who gave them and the note. |
| `queue reload` | Reloads `config.lua`. Changes that need a restart (turning a feature on or off, the command name, the hostname interval, `ManageHardcap`) are listed. Everything else, including rankings, priorities, requirements and messages, applies at once. A file with an error changes nothing. |

Players are picked by the ID shown in `queue list` (their temporary connecting ID) or by position, for example `queue kick #3 Whitelist only tonight`.

Player command: `/playtime` shows the player their own hours, for example "You have played 41 h 12 min on this server." Staff with `shepherd.playtime.others`, and the server console, can use `/playtime <server id>`.

Local server events it triggers:

| Event | Arguments |
| --- | --- |
| `shepherd-queue:playerQueued` | `src, name, priority, position` |
| `shepherd-queue:playerAdmitted` | `src, name, waitedSeconds` |
| `shepherd-queue:playerLeft` | `src, name, why` (`'left'` or `'kicked'`) |
| `shepherd-queue:checkPlayer` | `src, info, reject`. See below. |

`src` is the player's temporary connecting ID.

**Vetoing a connection.** Before a player is queued, the queue triggers `shepherd-queue:checkPlayer` with `info = { name, license, discordId, priority }` and a `reject(message)` function. Call `reject` to turn the player away with that message. The handler must decide immediately: `Wait` and other yielding calls aren't supported there. Do slow lookups earlier, for example by caching your ban list.

```lua
local banned = {} -- license -> reason, loaded from your database at start

AddEventHandler('shepherd-queue:checkPlayer', function(src, info, reject)
    if banned[info.license] then
        reject('You are banned: ' .. banned[info.license])
    end
end)

AddEventHandler('shepherd-queue:playerAdmitted', function(src, name, waited)
    print(('%s waited %d seconds'):format(name, waited))
end)
```

The resource registers **no net events**. It listens to the standard server events `playerConnecting`, `playerJoining`, `playerDropped` and `onResourceStop`, to `shepherd-discord:rolesChanged` (for blocked roles and departments), and to txAdmin's restart events.

## Status board

With `StatusBoard.Enabled = true` and the `shepherd_queue_status_webhook` convar set, the queue posts one message to that channel and then edits it every `IntervalSeconds`:

```
Flock RP
🟢 Online
Last updated 1 minute ago · refreshes every 60s

Players 48 / 48    In queue 6    Loading in 1
Estimated wait about 4 min    Uptime 3h 12m    Free slots 0
Access Whitelist
On duty  Police 4 · EMS 2
Departments online  Mechanics 1
```

- **Departments** appear only with `Departments.Enabled` and `ShowOnStatusBoard`. Those with `duty` set are under "On duty" and count who is on duty. The others are under "Departments online" and count players in game with a department role.
- **Today's numbers** (peak, different players, let in from queue, longest queue and average wait) are hidden by default, and stay on the [staff stats board](#staff-stats-board). Set `ShowTodayStats = true` to show them here too. They use the server's local time and start again at midnight. After a restart they start from zero, unless `AdminBoard` is on with `SaveStats`.
- **Queue lock.** While the queue is locked the board shows "🔒 Locked: staff only for now", and **Access** shows "🔒 Locked: staff only" instead of "Whitelist" or "Open to everyone".
- **One message, edited in place.** The message ID is stored with FiveM's resource KVP, so restarts keep editing the same message. If someone deletes it, a new one is posted on the next update.
- **Restarts.** On a normal resource stop the board switches to "🟠 Restarting". With txAdmin, a scheduled restart shows as "🟠 Restart in 5 minutes" as soon as txAdmin announces it (see [txAdmin restarts](#txadmin-restarts)).
- **Crashes and outages.** If the server crashes or loses its connection, nothing can update the board. The "Last updated" time is a Discord timestamp that keeps counting up ("5 minutes ago"), so anyone can see it's stale.
- **Estimated wait** is the wait for someone joining now, using the same estimate as the queue message. It shows "no wait" when the queue is empty.
- **No player names** are shown, because the channel may be public.

One edit a minute is far below Discord's webhook rate limits.

## Staff stats board

The same kind of edited message as the status board, posted through a separate webhook (`shepherd_queue_admin_webhook`) to a staff-only channel. It updates every `IntervalSeconds` (5 minutes by default):

```
Flock RP · staff stats
Today (2026-12-22) · updated 2 minutes ago

Peak players 48 at 21:14    Unique players 131    Let in from queue 96
Average wait 3m 40s         Longest wait 14m 2s   Longest queue 11 at 21:10
Busiest queue hour 20:00-21:00 (38 queued)        Crashes 7    Queue kicks 1
Rejected  account too new 2, reconnect spam 1, whitelist 4
```

Rejections are counted by reason: not whitelisted, no Discord, no Steam, no license, reconnect spam, account too new, vetoed by another resource, Discord unavailable, blocked role and queue locked.

- **Day boundaries** use the server's local time. At midnight, with `DailySummary = true`, the finished day is posted as a separate message, and the board starts again from zero.
- **Restarts.** With oxmysql and `SaveStats = true`, today's numbers are saved every 5 minutes and on stop, and loaded at start. Without the database they start from zero after a restart.
- **Waits** count players let in from the queue, from joining the queue to being let in. "Busiest queue hour" counts players joining the queue in each hour.
- **Unique players** counts Rockstar licenses that finished joining today. No names or identifiers are shown.
- **Privacy.** Only Discord channel permissions decide who sees the board. Use a channel where `@everyone` can't view it, and never reuse the public status board's webhook.

## Database

`PlaytimePriority`, `RestartPriority` and `AdminBoard.SaveStats` use oxmysql. The queue creates two small tables at start, if they don't exist:

| Table | Holds |
| --- | --- |
| `shepherd_queue_playtime` | `license`, `minutes`, `last_seen`: one row per player. |
| `shepherd_queue_state` | `name`, `value`, `updated_at`: the list of licenses online at the last snapshot (`online`) and today's stats (`stats`). |

- Playtime is counted from `playerJoining` to `playerDropped`, saved every minute and when a player leaves or the resource stops. Everyone's minutes go into one `INSERT ... ON DUPLICATE KEY UPDATE` per minute (up to 200 players per query), and minutes are added rather than overwritten, so two servers can share the table.
- The online snapshot is saved every minute and on stop. "Down for longer than `MaxDowntimeSeconds`" is measured from the last snapshot.
- All queries use parameters (`?`), and are listed in `server/db.lua`.
- If oxmysql isn't started, these features are switched off with a warning. The queue itself keeps working. If the database stops answering, a lookup gives up after 10 seconds and the player is queued without the bonus.

## HTTP API for a Discord bot

FiveM can't receive Discord slash commands itself, so your own bot asks the server instead. With `HttpApi.Enabled = true` and the `shepherd_queue_api_key` convar set, the resource answers read-only `GET` requests on the server's normal port:

| Request | Answer |
| --- | --- |
| `GET /shepherd-queue/status` | `{ "locked": false, "queued": 3, "loading": 1, "players": 48, "maxPlayers": 48 }` |
| `GET /shepherd-queue/position/<discordId>` | `{ "queued": true, "position": 2, "size": 3, "eta": "about 4 min", "etaSeconds": 230 }`, or `{ "queued": false }` |

Every request needs `Authorization: Bearer <key>`. Anything else gets `401`, and other methods or paths get `405` or `404`. An address that sends 5 wrong keys within 10 minutes gets `429` for the next 10 minutes, even with the right key (`MaxBadKeys`, `LockoutSeconds`), and the console logs it once.

```sh
curl -H "Authorization: Bearer $KEY" http://your-server:30120/shepherd-queue/position/111111111111111111
```

A discord.js slash command could reply like this:

```js
const res = await fetch(`http://your-server:30120/shepherd-queue/position/${interaction.user.id}`, {
  headers: { Authorization: `Bearer ${process.env.QUEUE_API_KEY}` },
});
const q = await res.json();
await interaction.reply({
  content: q.queued ? `You are #${q.position} of ${q.size} (wait: ${q.eta}).` : 'You are not in the queue.',
  ephemeral: true,
});
```

## Blocked roles

```lua
Config.BlockedRoles = {
    KickOnline = true,
    Roles = {
        { role = 'Suspended', message = 'You are suspended. Appeal in #appeals on our Discord.' },
        { role = '444444444444444444' }, -- message = '' uses MSG_BLOCKED
    },
}
```

- A player with any of these roles is turned away when connecting, even if they are whitelisted or staff. Rejections count as "blocked role" on the staff stats board.
- With `KickOnline = true`, a player in game who is given the role is removed with the same message. This happens when shepherd-discord next reads their roles, so turn on `AcePerms.AutoRefresh` or `RoleWatch` there (every 5 minutes by default).
- If Discord can't be read, blocked roles can't be checked. On whitelisted servers the player is turned away anyway (fail closed); otherwise they get in.

## Department balancing

```lua
Config.Departments = {
    Enabled = true,
    ShowOnStatusBoard = true,
    List = {
        { name = 'Police', roles = { 'Police', 'Sheriff' }, duty = 'shepherd-policejob', minOnline = 4, priority = 50 },
        { name = 'EMS', roles = { 'EMS' }, duty = 'shepherd-ambulancejob', minOnline = 2, priority = 50 },
        { name = 'Mechanics', roles = { 'Mechanic' }, minOnline = 0, priority = 0 }, -- board only
    },
}
```

- `duty` names the job resource that knows who is on duty. Its server export `IsOnDuty(src)` is asked; write `'resource:ExportName'` for another export that takes a server ID and returns `true` or `false`. Everyone on duty there then counts, whatever their Discord roles, so an officer playing a civilian character doesn't. When several departments use the same export, a player also needs a role of the department to count for it. If that resource isn't running, nobody counts and the console says so once.
- With `duty`, a department that is only counted needs nothing else: `{ name = 'EMS', duty = 'shepherd-ambulancejob' }`. `roles` and `priority` are needed for `minOnline`, and `roles` when departments share a duty export.
- Without `duty`, everyone in game with the role counts, whichever character they play.
- While fewer than `minOnline` members of a department count, a connecting member gets `priority`, if that beats their own rank. They see `MSG_DEPARTMENT` ("Police is short-handed, so you have priority").
- `minOnline = 0` never boosts; use it to show a department on the status board only.
- A player in several departments gets the best boost that applies.
- The boost itself goes by Discord role: someone still connecting has no character or duty yet.
- Roles are the Discord roles read when each player connected, kept current by `shepherd-discord:rolesChanged`. After a resource restart, players already online are counted after a few seconds.

## Priority passes and the queue lock

```
queue pass 111111111111111111 10 48 Streamer weekend   # priority 10 for 48 hours
queue pass 12 50 2 Compensation for the crash           # by server ID
queue passes
queue pass remove 111111111111111111
queue lock 100 Event tonight, staff only from 20:00
queue unlock
```

- Passes are stored by Discord ID (or license for players without Discord) in the resource's KVP, so they survive restarts and also work for players who are offline when you give them. A pass is used only if it beats the player's own rank, and they see `MSG_PRIORITY_PASS`.
- The lock is also kept in KVP. While it is active, the console reminds you at every start.
- Other resources can use `GrantPriorityPass`, `RemovePriorityPass`, `GetPriorityPasses` and `IsQueueLocked`, for example from a store or event script.

The best of these wins for each player: their rank, minus any playtime bonus, then department, pass, crash and restart priority, whichever number is lowest. The queue lock is checked last, against that final priority.

## Whitelist card

With `WhitelistRequired = true` and `WhitelistCard.Enabled = true`, a player who isn't whitelisted sees a card instead of a plain message:

```
You are not whitelisted yet
<the MSG_NOT_WHITELISTED text>
Use the buttons below to apply. Once you are accepted, reconnect.
[ Apply ]  [ Join our Discord ]  [ Close ]
```

Close, or `TimeoutSeconds` without a click, ends the connection with the normal message. The card is not shown when Discord can't be read; those players get `MSG_DISCORD_UNAVAILABLE` as before.

## Staff join log

With `JoinLog.Enabled = true` and the `shepherd_queue_joinlog_webhook` convar set, every player who finishes joining is posted to that channel, and again when they leave:

```
Player joined                         Player left
**Shep** (server ID 12)               **Shep** (server ID 12)
Discord  @Shep `111111111111111111`   Reason   Exiting: Disconnected.
License  `abc123...`                  Session  1h 24m
Steam    `steam:110000100000000`      Discord / License / Steam / FiveM ...
FiveM    `fivem:1234567`
```

- The Discord field is a mention, so staff can click through to the account, but it never pings anyone.
- **IP addresses are never posted.**
- Players who give up while still connecting aren't logged; the queue webhook covers those.
- Make the channel staff-only, as for the stats board.

## Staff action log

With the `shepherd_queue_actions_webhook` convar set, these staff actions are posted to that channel. Without it they go to `shepherd_queue_admin_webhook`, the staff stats channel. They are posted from the command and from the menu: `front`, `kick`, `lock`, `unlock`, `pass` and `pass remove`. Posts name the staff member and the player, with the kick reason, priority, hours, note or lock message. Nobody is pinged, and only the first characters of a license are shown. `AdminBoard.Enabled` isn't needed.

What the queue does by itself is posted there too: [Discord outages](#discord-outage-alert), players removed from the game because they were given a [blocked role](#blocked-roles), possible alt accounts, and automatic restart locks.

Passes given through the exports aren't posted. A `kick` is also posted to the queue webhook when that is on, without the staff member or the reason.

## Hardware tokens

FiveM gives the server a list of hardware tokens per player. Two accounts count as the same computer when at least `HardwareTokens.MinMatches` tokens match, because unrelated computers can share one.

- **Reconnect limit.** `ConnectRateLimit` also counts per computer, so switching accounts doesn't get around it.
- **Possible alt accounts.** The first time two Rockstar accounts use the same computer, it is logged in the console and posted to the [staff log](#staff-action-log), with both names and Discord accounts.

Nobody is turned away for sharing a computer: it can be a sibling. Spoofing tools can change the tokens, so no message doesn't prove there is no alt.

## Discord outage alert

shepherd-discord keeps track of whether Discord answers (`GetDiscordStatus`). When it has failed for `DiscordAlert.AfterSeconds` (2 minutes by default), the queue:

- prints a console warning, and
- posts to the [staff log](#staff-action-log) (`shepherd_queue_actions_webhook`, or `shepherd_queue_admin_webhook` if that isn't set), for example: *"Discord unreachable: shepherd-discord has not reached Discord for 2 min (the bot token is wrong or was reset). The whitelist is on, so players are being rejected until it works again."*

When Discord works again it posts *"Discord works again after 7 min. Players rejected meanwhile: 12."* There is one alert per outage. The causes it reports are a network or Discord failure, a wrong or reset bot token, shepherd-discord not being configured, or shepherd-discord not running.

The webhook doesn't need `AdminBoard.Enabled`: with only the convar set, you get the alerts without the stats board.

## txAdmin restarts

With txAdmin, the queue listens to its server events (documented in txAdmin's `docs/events.md`):

- `txAdmin:events:scheduledRestart` (30, 15, 10, 5, 4, 3, 2 and 1 minutes before): waiting players see `MSG_RESTART_SOON` ("Server restarts in 5 min.") before their queue message, and the status board shows "Restart in 5 minutes". From 1 minute before, the queue also saves its data.
- `txAdmin:events:scheduledRestartSkipped`: the warning goes away.
- `txAdmin:events:serverShuttingDown`: playtime, stats and the restart snapshot are saved at once, and the status board switches to "Restarting". This covers restarts where txAdmin kills the process before `onResourceStop` can run.

Without txAdmin nothing changes. Turn the warning off with `TxAdmin.RestartWarning = false`; the saving still happens.

With `TxAdmin.AutoLock.Enabled = true` the queue also locks itself `MinutesBefore` minutes before a scheduled restart:

- New players are told how long until the restart, unless their priority is `MaxPriority` or better.
- Waiting players keep their place but are not let in.
- It opens by itself after the restart, when the restart is skipped, or when the restart is 5 minutes overdue.
- A lock set by staff is never replaced, and `queue unlock` keeps the queue open for that restart.

## How admission works

When a player connects, the queue checks, in this order:

1. The Rockstar license.
2. The reconnect rate limit.
3. The Steam and Discord requirements, then `MinAccountAgeDays`.
4. Their Discord roles: a `BlockedRoles` role turns them away, then `WhitelistRequired` (with the card, if on), then their rank and booster priority.
5. Bonuses: playtime, then department, priority pass, crash and restart priority. The lowest number wins.
6. The queue lock, against that final priority.
7. `shepherd-queue:checkPlayer` handlers from other resources.

Then they join the queue, or take over their old place if they were already in it.

Once per second the scheduler does five things:

1. It marks queued players who have disconnected as away (their place is held for `QueueGrace.Seconds`), and removes those whose grace period has run out. With `QueueGrace` off, they are removed at once.
2. It releases loading slots for players who left or timed out.
3. It works out the free slots (`maxClients - joinedPlayers - loading`) and the load-in budget (`MaxConnecting - loading`).
4. With `TimePriority`, it first re-sorts the queue using each player's rank priority minus their waiting bonus.
5. It admits players from the front of the queue until either runs out, skipping players who are away. With `ReservedSlots`, a player whose priority is worse than `MaxPriority` is only admitted while more than `Count` slots are free; they keep their place, and staff behind them can still use the reserved slots.

An admitted player stays "loading" until `playerJoining` fires for their license. A new arrival is considered immediately, so there is no one-second delay when a slot is free.

## Crash priority

When a player who was **in the game** disconnects, the queue checks FiveM's drop reason. If it contains one of `CrashPriority.Reasons` (default: `crash`, `stopped working` and `timed out`, case-insensitive), the player gets `CrashPriority.Priority` for `WindowSeconds`.

- The boost is used only if it's better than their own rank, so a Founder at priority 1 keeps priority 1.
- It's used up once they're back in game, and it expires after the window.
- They see `MSG_CRASH_PRIORITY` while waiting.
- Requirements and the whitelist still apply.
- Players who quit normally, get kicked or banned, or were only waiting in the queue get nothing.
- Timeouts count by default, so a player whose connection drops long enough to time out also gets the boost. Remove `'timed out'` from `Reasons` if you only want real crashes.
- **Server restarts don't carry it over.** The crash list lives in memory, so restarting the server (or the queue resource) clears it. For restarts, use `RestartPriority` instead.

The console logs `<name> crashed; crash priority for 10 minutes` when a crash is detected. To check your server's exact drop-reason wording, set `Debug = true`: every in-game drop is then logged as `<name> dropped: <reason>`. Add any extra wording you see to `Reasons`.

## Languages

All player-facing text lives in `locales/`: English (`en`), German (`de`), French (`fr`) and Spanish (`es`). Pick one with `Locale` in `config.lua`. An unknown code falls back to English, with a warning in the console. Webhook posts, the status board and the staff stats board are translated too; console logs and staff command output stay in English.

The German, French and Spanish files were written without a native speaker's review. Corrections are welcome.

To add a language:

1. Copy `locales/en.lua` to `locales/<code>.lua`, for example `locales/pt.lua`.
2. Change `Shepherd.Locales.en` to `Shepherd.Locales.pt` and translate the text. Keep every `{PLACEHOLDER}` and `^` colour code as it is.
3. Add `'locales/pt.lua',` to `server_scripts` in `fxmanifest.lua`, next to the other locales.
4. Set `Locale = 'pt'`.

Any key you leave out falls back to English.

## Security notes

- The webhook URL is a secret. It is read only from the `shepherd_queue_webhook` convar (set with `set`, not `setr` or `sets`), and it must be a `discord.com` webhook URL.
- Player names in webhook posts are escaped, and `allowed_mentions` is empty, so a player called `@everyone` pings nobody.
- The client script only draws the staff menu. Its one server event, `shepherd-queue:menuAction`, needs the same `command.queue` permission as the command and is checked on the server. The original client-sent `DiscordQueue:Activated` event, which any client could fire, is replaced by the server's own `playerJoining` event.
- The staff command is registered as restricted, so only principals you grant `command.queue` can use it.
- The HTTP API is off by default. It only reads, needs the secret key on every request (compared in constant time), and reveals nothing but queue counts and the position for a Discord ID. It's served on the public game port, so use a long random key, and don't paste it into client-side code.
- The reconnect rate limit counts per Rockstar license and, with `HardwareTokens`, per computer, so one player can't use it to lock out another.
- `HardwareTokens` stores FiveM's hardware tokens with the account's license, name and Discord ID in the server's own KVP, for `RememberDays` after the last visit. Mention it in your privacy notice if you have one. Tokens are never posted to Discord.
- The HTTP API key travels over plain HTTP. Set `HttpApi.AllowedIps` to your bot's IP. For encryption, put an HTTPS proxy in front and list the proxy's IP instead (`127.0.0.1` on the same machine).
- The status board webhook URL is a secret like the others. It is read only from the `shepherd_queue_status_webhook` convar, must be a `discord.com` webhook URL, and the board never mentions or pings anyone.
- The update check (`UpdateCheck`) sends one anonymous `GET` to `api.github.com` at start. It sends no server or player data, and it can be turned off.
- Identifiers come only from FiveM, matched by exact prefix: `license:` never matches `license2:`.
- The staff stats board uses its own `shepherd_queue_admin_webhook` convar, kept apart from the public board. The board shows counts only: no names, licenses or Discord IDs. Staff actions and alerts do name players, and go to the same channel unless `shepherd_queue_actions_webhook` is set.
- A place held by `QueueGrace` is tied to the Rockstar license, so only the same player can take it back.
- The account age is read from the Discord ID FiveM verified for that player, so a client can't fake it.
- The database stores Rockstar license identifiers and minutes played, nothing else about players. Queries are parameterized.
- The HTTP API refuses an address for 10 minutes after 5 wrong keys, so scanners can't keep guessing, and each lockout is logged once. The address is the one FiveM reports for the request; behind a reverse proxy that is the proxy's address, so one bad client can lock out others using the same proxy.
- Outage alerts contain only the duration, the cause and a count of rejected players. The txAdmin events are local server events, so clients can't send them.
- The join log posts Rockstar licenses and Steam, FiveM and Discord IDs, which identify players. Keep its webhook secret and the channel staff-only. It never posts IP addresses.
- `queue lock`, `queue pass` and the other subcommands are part of the restricted `queue` command. `/playtime` is open to everyone, but looking up other players needs `shepherd.playtime.others`.
- Whitelist card links are only included if they are `http(s)` URLs, and the card is built with `json.encode`, so configured text can't break the card.

## Troubleshooting

Run `shepherd check` first: it checks the queue's webhooks, the database, the Steam setup, `hardcap` and the ranking roles.

| Symptom | Fix |
| --- | --- |
| Everyone is rejected for Steam | Add `set sv_enforceSteamAuth true` to `server.cfg` and update FXServer to build 38004 or newer, or set `Requirements.Steam = false`. Players must have Steam running and, if FiveM asks, link their Steam account. |
| Everyone is "not whitelisted" | The `Rankings` roles don't resolve. Check the shepherd-discord console for `role ... could not be resolved`, and check that `GuildId` is correct. |
| Players get "could not verify your Discord roles" | Discord or shepherd-discord is unavailable, and `WhitelistRequired` is on (fail-closed by design). |
| Players are rejected with "server full" instead of queueing | `hardcap` is still running. See installation step 4. |
| Hostname keeps a queue prefix after a crash | Restart the resource, or reset `sv_hostname`. It is restored on a normal stop. |
| `No such export ... in resource shepherd-discord` | Start `shepherd-discord` before `shepherd-queue`. |
| `... need oxmysql: start oxmysql before this resource` | Add `ensure oxmysql` above `ensure shepherd-queue`, and check its `mysql_connection_string`. |
| No outage alerts in Discord | Set `shepherd_queue_actions_webhook` or `shepherd_queue_admin_webhook`. Without either, alerts only go to the console. |
| Your bot gets `429 too_many_attempts` | That address sent too many wrong keys. Fix the key and wait `HttpApi.LockoutSeconds`, or restart the resource. |
| A player with a blocked role is still in game | They are removed when shepherd-discord next reads their roles: turn on `AcePerms.AutoRefresh` or `RoleWatch`, or run `refreshPerms <id>`. |
| Departments always show 0 | The department roles don't resolve (check the names), nobody with those roles joined since the resource started, or the department has `duty` set and nobody is on duty. |
| `shepherd check` fails "join log" | `set shepherd_queue_joinlog_webhook "..."` is missing from `server.cfg`, or the webhook was deleted. |
| No whitelist card | It needs `WhitelistRequired = true`, and a start-up warning names a bad link. |
| `/playtime` says playtime isn't tracked | Turn on `PlaytimePriority` with oxmysql running. `Tiers = {}` tracks hours without a bonus. |
| A player is told the server is locked | Someone ran `queue lock`; `queue unlock` opens it. The lock survives restarts. |
| No "Server restarts in ..." message | Only txAdmin's *scheduled* restarts are announced, and `TxAdmin.RestartWarning` must be `true`. |

## Testing

To check your setup on your own server:

1. Set `sv_maxclients 1` and join with one account.
2. Connect with a second account and check the `[Queue] ... [1/1]` message and the hostname prefix.
3. Have the first account leave, and confirm the second is admitted.
4. While queued, cancel and reconnect, and confirm there is still one entry (`GetQueueSize()` = 1).
5. While queued, close FiveM and reconnect within 3 minutes, and confirm you are back in the same place (`queue list` shows `(disconnected, place held)` while you are away).
6. Stop the resource while someone waits, and confirm they get the restart message and `hardcap` is running again.
7. Run `shepherd check` and `queue reload`, and confirm both report no errors.
8. With txAdmin, schedule a restart a few minutes ahead and confirm waiting players see "Server restarts in ... min." and the status board shows it.
9. With `shepherd_queue_actions_webhook` or `shepherd_queue_admin_webhook` set, briefly put a wrong bot token in `shepherd_discord_token` and restart shepherd-discord. After about 2 minutes the staff channel should get "Discord unreachable", and a recovery message once the right token is back.
10. Give yourself a test role listed in `BlockedRoles`, and confirm you can't connect.
11. Run `queue lock`, confirm a normal account is turned away and staff can join, then `queue unlock`.
12. Run `queue pass <your Discord ID> 1 1`, and confirm you queue first with the pass message.
13. Run `/playtime` in game.

## Migrating from Bad-DiscordQueue

1. Install `shepherd-discord` first. It replaces the `Badger_Discord_API` dependency.
2. Remove `Bad-DiscordQueue` and install `shepherd-queue`.
3. Port your config using the table below. Move the webhook URL to the convar.

| Old | New |
| --- | --- |
| `Default_Prio` | `DefaultPriority` |
| `AllowedPerTick` | `MaxConnecting` |
| `CheckForGhostUsers` | Removed. Checks run every second. |
| `HostDisplayQueue` | `Hostname.Enabled`. The format is now configurable; the default is `[N in queue] name` instead of `[N/N+1] name`. |
| `onlyActiveWhenFull` | `OnlyActiveWhenFull` |
| `Requirements`, `WhitelistRequired`, `Debug`, `Displays` | Same names. `Displays.Messages` now only holds overrides; the default text moved to `locales/`. |
| `Webhook = 'url'` | `Webhook.Enabled = true` plus `set shepherd_queue_webhook "url"` |
| `Rankings = { ['role'] = { prio, msg } }` | Same form accepted. The list form `{ role, priority, message }` is preferred. |
| `DiscordQueue:Activated` net event + `client.lua` | **Removed.** The server uses `playerJoining`. |
| (internal `Queue:*` functions) | Not public before. The new exports are `GetQueueSize`, `GetQueuePosition` and `GetConnectingCount`. |

Behaviour changes (bug fixes):

- **Ordering.** The original sorted by `priority + arrivalCounter`. After enough connections, a later high-priority player could sort behind earlier low-priority players. Ordering is now strictly priority, then arrival.
- **Duplicate connections.** The original replied "already in the queue" but kept processing the connection anyway. Now the newest connection takes over the entry and keeps its place.
- **Admitted players retrying.** A player who was admitted and reconnects within `ConnectingTimeoutSeconds` keeps their slot instead of queueing again.
- **Animation.** The waiting animation now actually advances.
- **Busy loop.** The original read `sv_hostname` in a loop with no wait. It is now read once at start.
- **Discord outage with whitelist.** Players are still rejected, but now with a "try again" message instead of the misleading "not whitelisted". Without a whitelist they queue at `DefaultPriority`, as before.

## For developers

- Type definitions for the exports are in `types/shepherd-queue.lua`. With the Lua language server (for example the sumneko Lua extension in VS Code) and this folder in your workspace, write `local queue = exports['shepherd-queue'] ---@type ShepherdQueue` to get autocomplete. FiveM doesn't load the file.
- The code is split by job: `server/main.lua` holds the shared state, and `server/parts/` does the work (`admission`, `access` for roles, blocked roles, departments, passes and the lock, `hardware`, `boards`, `joinlog`, `persistence`, `integrations`, `commands`). Pure helpers such as `passes.lua`, `cards.lua`, `queue_core.lua` and `priority.lua` sit in `server/` and are covered by the test suite.
- Changes between releases are in [CHANGELOG.md](CHANGELOG.md).

## Credits and license

`shepherd-queue` is a remake of [Bad-DiscordQueue](https://github.com/JaredScar/Bad-DiscordQueue) by [JaredScar](https://github.com/JaredScar), MIT, © 2020 Jared. The original was used as a behavioural reference; this code is a rewrite. The project is not affiliated with or endorsed by the original author. It is released under the MIT License with the Commons Clause, and [LICENSE](LICENSE) includes the upstream copyright notices.

Running this on a server that takes donations is allowed. Selling the script itself, or a modified version of it, is not.
