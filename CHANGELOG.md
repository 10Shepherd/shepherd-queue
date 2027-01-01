# Changelog

All notable changes to shepherd-queue. Versions follow [Semantic Versioning](https://semver.org/).

## Unreleased

### Added
- `StatusBoard.ShowTodayStats`: show today's peak, different players, players let in, longest queue and average wait on the public status board.
- `shepherd_queue_actions_webhook`: a separate webhook for staff actions (`queue front`, `kick`, `lock`, `unlock`, `pass`) and automatic alerts (Discord outages, blocked roles, possible alt accounts, automatic restart locks). Without it they still go to `shepherd_queue_admin_webhook`.

### Changed
- The public status board no longer shows today's numbers by default. Set `StatusBoard.ShowTodayStats = true` to bring them back. The staff stats board is unchanged.

### Fixed
- "Access" on the status board shows that the queue is locked, instead of "Open to everyone" or "Whitelist".

## 1.7.0

### Added
- The status board shows free slots, today's peak, different players, players let in, longest queue and average wait, and whether the whitelist is on.
- The status board lists departments with a `duty` resource under "On duty", apart from those counted by role.
- `config.lua` counts police (shepherd-policejob) and EMS (shepherd-ambulancejob) on duty by default.
- `shepherd check` tells whether each department's duty resource is running.

### Changed
- A department with `duty` needs no `roles` and `priority`, unless it uses `minOnline` or shares its duty export.
- `Departments.Enabled` is on in the default `config.lua`.

## 1.6.0

### Added
- `Departments.List[].duty`: count only players who are on duty in a job resource such as shepherd-policejob, instead of everyone with the Discord role.
- `HardwareTokens`: the reconnect limit also counts per computer, and staff are told when two Rockstar accounts use the same one.
- `HttpApi.AllowedIps`: answer only your bot's or proxy's address.
- `TxAdmin.AutoLock`: lock the queue before a scheduled restart and hold waiting players in their place.
- `AdminBoard.HistoryDays`: average and longest wait of earlier days on the staff board.

### Changed
- Webhook posts that pile up go out together, up to 10 per message, and are sent again after a rate limit or a Discord outage. The backlog holds 200 posts instead of 50, so a rush of joins no longer pushes entries out of the join log.

## 1.5.0

### Added
- `/queue list` opens an ox_lib menu in game: move players to the front, kick them, give priority passes, and lock or unlock the queue. The resource now has a client script, so it is no longer `server_only`.
- Staff action log: `front`, `kick`, `lock`, `unlock`, `pass` and `pass remove` are posted to `shepherd_queue_admin_webhook` when it is set, and so are players removed in game for a blocked role.

### Changed
- In-game messages are ox_lib notifications in the top right corner instead of chat messages. Command output with several lines comes as one notification. Players need ox_lib running to see them.
- The license includes the Commons Clause.

## 1.4.0

### Added

- `BlockedRoles`: players with a listed Discord role can't join, and players in game who get one are removed (`KickOnline`).
- `WhitelistCard`: players who aren't whitelisted see a card with Apply and Discord buttons.
- `Departments`: members of a short-handed department (fewer than `minOnline` in game) get priority, and the status board can show how many of each department are online.
- Temporary priority passes: `queue pass`, `queue pass remove` and `queue passes`, kept across restarts, plus the `GrantPriorityPass`, `RemovePriorityPass` and `GetPriorityPasses` exports.
- Queue lock: `queue lock [max priority] [message]` and `queue unlock`, kept across restarts, shown on the status board, plus the `IsQueueLocked` export and `locked` in the HTTP API status.
- `JoinLog`: a staff-only join and leave log with Discord, license, Steam and FiveM IDs and session length (never IP addresses), through `shepherd_queue_joinlog_webhook`.
- `/playtime` for players, and `/playtime <server id>` for staff with `shepherd.playtime.others`.

### Changed

- With `Rankings` empty, Discord roles are still read when blocked roles or departments need them.

## 1.3.0

### Added

- HTTP API lockout: an address that sends `HttpApi.MaxBadKeys` wrong keys (default 5) is refused with `429` for `HttpApi.LockoutSeconds` (default 10 minutes).
- Discord outage alert (`DiscordAlert`): a console warning, and a post to the staff webhook, when Discord has been unreachable for 2 minutes, and another when it recovers.
- txAdmin restart warnings (`TxAdmin.RestartWarning`): waiting players and the status board show scheduled restarts. Data is saved on txAdmin's shutdown warning.
- Editor type definitions for the exports in `types/shepherd-queue.lua`.
- This changelog.

### Changed

- Playtime for all online players is saved in one query a minute instead of one per player.
- `server/main.lua` is split into `server/parts/` (admission, boards, persistence, integrations, commands). Behaviour is unchanged.
- The health check's "staff stats board" line is now "staff webhook", since outage alerts use it too.

### Fixed

- The Steam check followed FiveM's old setup. Since the Steam authentication update, `steam_webApiKey` is deprecated: with `Requirements.Steam = true`, the health check and a start-up warning now check for `set sv_enforceSteamAuth true` and FXServer build 38004 or newer instead.

## 1.2.0

### Added

- `MinAccountAgeDays`: reject young Discord accounts.
- `QueueGrace`: a disconnected player keeps their place for 3 minutes.
- `PlaytimePriority` and `RestartPriority`, using oxmysql (optional).
- Staff stats board (`AdminBoard`) with a daily summary.
- `queue reload`, and the `ReloadConfig`, `HealthCheck` and `GetPlaytimeMinutes` exports.

## 1.1.0

### Added

- Reserved slots, booster priority and the `{QUEUE_ETA}` wait estimate.
- Staff command: `queue list`, `queue front`, `queue kick`.
- Events `playerQueued`, `playerAdmitted`, `playerLeft`, and the `checkPlayer` veto. `GetQueueList` export.
- Reconnect rate limit, `TimePriority`, the HTTP API for a Discord bot and the public status board.
- Translations: English, German, French and Spanish.
- Update notice at start (`UpdateCheck`).
- GitHub Actions luacheck workflow.

## 1.0.0

First release. Replaces Bad-DiscordQueue, with new names (see the migration section in the README). Includes crash priority (crashes, "stopped working" errors and timeouts).
