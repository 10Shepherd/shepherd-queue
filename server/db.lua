Shepherd = Shepherd or {}

-- Thin oxmysql wrapper. Every query the resource runs is listed here.
local Db = {}
Db.__index = Db

Db.SQL = {
    createPlaytime = [[CREATE TABLE IF NOT EXISTS `shepherd_queue_playtime` (
        `license` VARCHAR(64) NOT NULL PRIMARY KEY,
        `minutes` INT UNSIGNED NOT NULL DEFAULT 0,
        `last_seen` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    )]],
    createState = [[CREATE TABLE IF NOT EXISTS `shepherd_queue_state` (
        `name` VARCHAR(64) NOT NULL PRIMARY KEY,
        `value` LONGTEXT NOT NULL,
        `updated_at` BIGINT NOT NULL
    )]],
    ping = 'SELECT 1',
    getPlaytime = 'SELECT `minutes` FROM `shepherd_queue_playtime` WHERE `license` = ?',
    addPlaytime = 'INSERT INTO `shepherd_queue_playtime` (`license`, `minutes`) VALUES (?, ?) '
        .. 'ON DUPLICATE KEY UPDATE `minutes` = `minutes` + ?',
    getState = 'SELECT `value`, `updated_at` FROM `shepherd_queue_state` WHERE `name` = ?',
    setState = 'INSERT INTO `shepherd_queue_state` (`name`, `value`, `updated_at`) VALUES (?, ?, ?) '
        .. 'ON DUPLICATE KEY UPDATE `value` = ?, `updated_at` = ?',
}

local TIMEOUT_MS = 10000

function Db.new(opts)
    return setmetatable({ resource = opts.resource, rt = opts.runtime, logger = opts.logger }, Db)
end

function Db:available()
    return self.rt.resourceState('oxmysql') == 'started'
end

-- Returns result, err. Yields until oxmysql answers or the timeout passes.
function Db:call(method, query, params)
    local pending = self.rt.newPromise()
    local settled = false
    local function settle(result, err)
        if not settled then
            settled = true
            pending:resolve({ result, err })
        end
    end
    local ok, err = pcall(function()
        self.rt.oxmysql()[method](nil, query, params or {}, function(result, queryErr)
            settle(result, queryErr)
        end, self.resource, true)
    end)
    if not ok then
        return nil, tostring(err)
    end
    self.rt.setTimeout(TIMEOUT_MS, function()
        settle(nil, 'timed out')
    end)
    local answer = self.rt.await(pending)
    if answer[2] then
        self.logger.warn(('database: %s'):format(tostring(answer[2])))
    end
    return answer[1], answer[2]
end

function Db:init()
    local _, err = self:call('query', Db.SQL.createPlaytime)
    if not err then
        _, err = self:call('query', Db.SQL.createState)
    end
    return err == nil, err
end

function Db:ping()
    local value, err = self:call('scalar', Db.SQL.ping)
    return err == nil and tonumber(value) == 1, err
end

function Db:getPlaytime(license)
    local minutes, err = self:call('scalar', Db.SQL.getPlaytime, { license })
    if err then
        return nil
    end
    return tonumber(minutes) or 0
end

function Db:addPlaytime(license, minutes)
    return self:call('update', Db.SQL.addPlaytime, { license, minutes, minutes })
end

function Db:getState(name)
    local row, err = self:call('single', Db.SQL.getState, { name })
    if err or type(row) ~= 'table' then
        return nil
    end
    return row.value, tonumber(row.updated_at)
end

function Db:setState(name, value, updatedAt)
    return self:call('update', Db.SQL.setState, { name, value, updatedAt, value, updatedAt })
end

Shepherd.Db = Db
