# Changelog

All notable changes to shepherd-queue. Versions follow [Semantic Versioning](https://semver.org/).

## 1.3.1

### Fixed
- The Steam check followed FiveM's old setup. Since the Steam authentication update, `steam_webApiKey` is deprecated: with `Requirements.Steam = true`, the health check and a start-up warning now check for `set sv_enforceSteamAuth true` and FXServer build 38004 or newer instead.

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
