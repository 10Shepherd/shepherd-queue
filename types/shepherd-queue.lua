---@meta
-- Editor type definitions for exports['shepherd-queue']. Not loaded by FiveM.
-- In your resource:  local queue = exports['shepherd-queue'] ---@type ShepherdQueue

---@class ShepherdQueueEntry
---@field position integer
---@field source integer temporary connecting ID
---@field name string
---@field priority number rank priority (lower goes first)
---@field waitingSeconds integer
---@field disconnected boolean true while QueueGrace holds the place

---@class ShepherdQueueCheckInfo
---@field name string
---@field license string
---@field discordId? string
---@field priority number

---@class ShepherdQueueHealthLine
---@field level 'ok'|'warn'|'fail'
---@field text string

---@class ShepherdQueuePass
---@field id string Discord ID, or license for players without Discord
---@field priority number
---@field expires integer unix time
---@field by string who gave it
---@field note? string

---@class ShepherdQueue
local ShepherdQueue = {}

---@return integer
function ShepherdQueue:GetQueueSize() end

---@param src integer connecting server ID
---@return integer|nil position 1-based
function ShepherdQueue:GetQueuePosition(src) end

---@return integer
function ShepherdQueue:GetConnectingCount() end

---@return ShepherdQueueEntry[]
function ShepherdQueue:GetQueueList() end

---Total minutes played, including the current session. nil without PlaytimePriority's database.
---@param src integer in-game server ID
---@return integer|nil
function ShepherdQueue:GetPlaytimeMinutes(src) end

---@return string[] lines
function ShepherdQueue:ReloadConfig() end

---@return ShepherdQueueHealthLine[]
function ShepherdQueue:HealthCheck() end

---Gives a timed priority pass. target: Discord ID, 'license:xxx' or the server ID of a connected player.
---@param target string|integer
---@param priority number
---@param hours number up to PriorityPasses.MaxHours
---@param note? string
---@return boolean ok
function ShepherdQueue:GrantPriorityPass(target, priority, hours, note) end

---@param target string|integer
---@return boolean removed
function ShepherdQueue:RemovePriorityPass(target) end

---@return ShepherdQueuePass[] passes sorted by expiry
function ShepherdQueue:GetPriorityPasses() end

---@return boolean locked
---@return number|nil maxPriority
function ShepherdQueue:IsQueueLocked() end

return ShepherdQueue
