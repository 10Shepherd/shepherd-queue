# shepherd-queue

A connection queue for FiveM. Players wait in a deterministic line, ordered by the priority of their Discord roles, and are admitted as slots free up.

This is a remake of [Bad-DiscordQueue](https://github.com/JaredScar/Bad-DiscordQueue) by JaredScar. It is an independent rewrite. It is **not** official, and it is not endorsed by or affiliated with the original author. See [Credits and license](#credits-and-license).

## Features

- **Priority by Discord role.** The lowest priority number a player qualifies for wins. Players with no matching role get `DefaultPriority`. Each rank can have its own waiting message.
- **Deterministic order.** The queue is sorted by priority, then by arrival. Admission is strictly in queue order, done by a single scheduler.
- **No duplicates.** There is one entry per Rockstar license. A reconnect takes over the existing entry and keeps its place. The older attempt is told it was superseded.
- **Server-authoritative admission.**
  - The slot is counted as "loading" until the server sees `playerJoining`, the player leaves, or `ConnectingTimeoutSeconds` passes.
  - Departed or cancelled players are removed within a second.
  - A stale `playerDropped` from an older session cannot remove a newer connection.
- **Load-in throttle.** `MaxConnecting` limits how many admitted players may be loading in at once.
- **Requirements**: Discord and/or Steam identifiers can be required, and an optional **whitelist** requires one of the ranked roles. The whitelist fails closed: if Discord can't be reached, whitelisted servers reject the player and ask them to retry.
- **`OnlyActiveWhenFull`** lets players straight in while the server has room.
- **Reserved slots.** The last few slots can be kept for staff, so they can join a full server. A normal player waiting for a slot doesn't hold up a staff member behind them.
- **Server booster priority** (optional). Players who boost your Discord server get a better priority.
- **Wait estimate.** The waiting message can show `{QUEUE_ETA}`, worked out from how fast players have recently been let in.
- **Staff command.** `/queue list`, `/queue front <player>` and `/queue kick <player> [reason]`, restricted by ACE.
- **Integration.** Other resources can veto a connection (for bans or custom whitelists), and are told when players are queued, admitted or leave.
- **Update notice** (optional, on by default). At start it asks GitHub once whether a newer release exists and logs a line if so.
- **Crash priority.** A player whose game crashes gets boosted priority for 10 minutes, once. Crashes, "stopped working" errors and timeouts count; quitting, kicks and server restarts don't.
- **Optional extras.**
  - The queue length can be shown in the server name.
  - Queue events can be posted to a Discord webhook, rate-limited and with mentions disabled.
  - The resource can stop and restart the stock `hardcap` resource.
- **Clean shutdown.** When the resource stops, waiting players are told to reconnect, the hostname is restored and `hardcap` is restarted.
- **Server only.** There is no client script.

## Requirements and supported versions

- **FXServer**: a current FiveM server artifact, with Lua 5.4 and `fx_version 'cerulean'`. The resource uses deferrals and the server events `playerConnecting`, `playerJoining`, `playerDropped` and `onResourceStop`. It has been tested on a live FXServer. See [Testing](#testing) to check your own setup.
- **[shepherd-discord](https://github.com/10Shepherd/shepherd-discord)**: required, and declared as a `dependency` in the manifest. It provides role lookups. Configure it first.
- **Steam requirement**: if `Requirements.Steam = true`, the server needs `set steam_webApiKey "..."`, or nobody will have a `steam:` identifier.

## Installation

1. Install and configure [`shepherd-discord`](https://github.com/10Shepherd/shepherd-discord).
2. Clone or download this repository into `resources`:

   ```sh
   git clone https://github.com/10Shepherd/shepherd-queue.git
   ```
3. Add the following to `server.cfg`:

   ```cfg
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

## Configuration

| Key | Default | Meaning |
| --- | --- | --- |
| `DefaultPriority` | `500000` | Priority for players without a ranked role. Lower numbers go first. |
| `MaxConnecting` | `1` | How many admitted players may be loading in at the same time. |
| `ConnectingTimeoutSeconds` | `180` | An admitted player who hasn't joined by then frees their slot. |
| `UpdateIntervalSeconds` | `3` | How often the waiting message refreshes. |
| `OnlyActiveWhenFull` | `false` | Skip the queue while there is room. `MaxConnecting` is not applied in that case. |
| `Requirements.Discord` / `.Steam` | `true` / `true` | Required identifiers. Same defaults as the original. |
| `WhitelistRequired` | `false` | Require at least one role from `Rankings`. |
| `Hostname.Enabled` / `.Format` / `.IntervalSeconds` | `true`, `'[{QUEUE_SIZE} in queue] {HOSTNAME}'`, `30` | Server-name prefix while people are waiting. |
| `ManageHardcap` | `true` | Stop `hardcap` on start and restart it on stop. |
| `ReservedSlots.Count` / `.MaxPriority` | `0`, `100` | Keep the last `Count` slots for players whose priority is `MaxPriority` or better. `0` turns it off. |
| `BoosterPriority.Enabled` / `.Priority` | `false`, `300` | Priority for Discord server boosters, used if it beats their own rank. They see `MSG_BOOSTER`. |
| `AdminCommand.Enabled` / `.Name` | `true`, `'queue'` | Staff command. It is restricted: grant `command.<Name>` with `add_ace`. |
| `UpdateCheck` | `true` | At start, ask GitHub once for the latest release and log if it is newer. |
| `CrashPriority.Enabled` / `.WindowSeconds` / `.Priority` / `.Reasons` | `true`, `600`, `10`, `{ 'crash', 'stopped working', 'timed out' }` | Boost for players who crashed (see below). |
| `Webhook.Enabled` / `.Username` | `false`, `'Queue'` | Post events to the `shepherd_queue_webhook` convar URL. |
| `Debug` | `false` | Extra logging. |
| `Displays.Prefix` | `'[Queue]'` | Prefix for every message. |
| `Displays.ConnectingLoop` | sheep frames | Animation appended to the waiting message. |
| `Displays.Messages.*` | see `config.lua` | `MSG_CONNECTING`, `MSG_CONNECTED`, `MSG_DISCORD_REQUIRED`, `MSG_STEAM_REQUIRED`, `MSG_LICENSE_REQUIRED`, `MSG_NOT_WHITELISTED`, `MSG_DISCORD_UNAVAILABLE`, `MSG_SUPERSEDED`, `MSG_RESTARTING`, `MSG_CRASH_PRIORITY`, `MSG_BOOSTER`, `MSG_KICKED`. |
| `Rankings` | example | `{ role = 'ID, alias or role name', priority = n, message = 'optional' }`. |

Messages support `{QUEUE_NUM}` (the player's position), `{QUEUE_MAX}` (the queue length) and `{QUEUE_ETA}` (the estimated wait: `estimating`, `under a minute` or `about N min`). The estimate uses the spacing of the last 10 admissions from the past 15 minutes, so it shows `estimating` until two players have been let in.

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
| `GetQueueList()` | Array, in queue order, of `{ position, source, name, priority, waitingSeconds }`. |

Staff command (restricted; grant `command.queue` with `add_ace`):

| Command | Does |
| --- | --- |
| `queue` or `queue list` | Lists waiting players with their ID, priority and time waited. |
| `queue front <id or #position>` | Moves a player to the front. They stay there if they reconnect. |
| `queue kick <id or #position> [reason]` | Removes a player from the queue and shows them the reason, or `MSG_KICKED`. |

Players are picked by the ID shown in `queue list` (their temporary connecting ID) or by position, for example `queue kick #3 Whitelist only tonight`.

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

The resource registers **no net events**. It listens to the standard server events `playerConnecting`, `playerJoining`, `playerDropped` and `onResourceStop`.

## How admission works

Once per second the scheduler does four things:

1. It removes queue entries whose player has gone.
2. It releases loading slots for players who left or timed out.
3. It works out the free slots (`maxClients − joinedPlayers − loading`) and the load-in budget (`MaxConnecting − loading`).
4. It admits players from the front of the queue until either runs out. With `ReservedSlots`, a player whose priority is worse than `MaxPriority` is only admitted while more than `Count` slots are free; they keep their place, and staff behind them can still use the reserved slots.

An admitted player stays "loading" until `playerJoining` fires for their license. A new arrival is considered immediately, so there is no one-second delay when a slot is free.

## Crash priority

When a player who was **in the game** disconnects, the queue checks FiveM's drop reason. If it contains one of `CrashPriority.Reasons` (default: `crash`, `stopped working` and `timed out`, case-insensitive), the player gets `CrashPriority.Priority` for `WindowSeconds`.

- The boost is used only if it's better than their own rank, so a Founder at priority 1 keeps priority 1.
- It's used up once they're back in game, and it expires after the window.
- They see `MSG_CRASH_PRIORITY` while waiting.
- Requirements and the whitelist still apply.
- Players who quit normally, get kicked or banned, or were only waiting in the queue get nothing.
- Timeouts count by default, so a player whose connection drops long enough to time out also gets the boost. Remove `'timed out'` from `Reasons` if you only want real crashes.
- **Server restarts don't carry it over.** The crash list lives in memory, so restarting the server (or the queue resource) clears it.

The console logs `<name> crashed; crash priority for 10 minutes` when a crash is detected. To check your server's exact drop-reason wording, set `Debug = true`: every in-game drop is then logged as `<name> dropped: <reason>`. Add any extra wording you see to `Reasons`.

## Security notes

- The webhook URL is a secret. It is read only from the `shepherd_queue_webhook` convar (set with `set`, not `setr` or `sets`), and it must be a `discord.com` webhook URL.
- Player names in webhook posts are escaped, and `allowed_mentions` is empty, so a player called `@everyone` pings nobody.
- No client code. The original client-sent `DiscordQueue:Activated` event, which any client could fire, is replaced by the server's own `playerJoining` event.
- The staff command is registered as restricted, so only principals you grant `command.queue` can use it.
- The update check (`UpdateCheck`) sends one anonymous `GET` to `api.github.com` at start. It sends no server or player data, and it can be turned off.
- Identifiers come only from FiveM, matched by exact prefix: `license:` never matches `license2:`.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Everyone is rejected for Steam | Set `steam_webApiKey`, or set `Requirements.Steam = false`. |
| Everyone is "not whitelisted" | The `Rankings` roles don't resolve. Check the shepherd-discord console for `role ... could not be resolved`, and check that `GuildId` is correct. |
| Players get "could not verify your Discord roles" | Discord or shepherd-discord is unavailable, and `WhitelistRequired` is on (fail-closed by design). |
| Players are rejected with "server full" instead of queueing | `hardcap` is still running. See installation step 4. |
| Hostname keeps a queue prefix after a crash | Restart the resource, or reset `sv_hostname`. It is restored on a normal stop. |
| `No such export ... in resource shepherd-discord` | Start `shepherd-discord` before `shepherd-queue`. |

## Testing

To check your setup on your own server:

1. Set `sv_maxclients 1` and join with one account.
2. Connect with a second account and check the `[Queue] ... [1/1]` message and the hostname prefix.
3. Have the first account leave, and confirm the second is admitted.
4. While queued, cancel and reconnect, and confirm there is still one entry (`GetQueueSize()` = 1).
5. Stop the resource while someone waits, and confirm they get the restart message and `hardcap` is running again.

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
| `Requirements`, `WhitelistRequired`, `Debug`, `Displays` | Same names, with extra `Displays.Messages` entries. |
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

## Credits and license

`shepherd-queue` is a remake of [Bad-DiscordQueue](https://github.com/JaredScar/Bad-DiscordQueue) by [JaredScar](https://github.com/JaredScar), MIT, © 2020 Jared. The original was used as a behavioural reference; this code is a rewrite. The project is not affiliated with or endorsed by the original author. It is released under the MIT License, and `LICENSE` includes the upstream copyright notices.
