Shepherd = Shepherd or {}

local Util = Shepherd.Util

-- Adaptive card shown to players who are not whitelisted, with links to apply.
local Cards = {}

Cards.CLOSE_ID = 'shepherd_queue_close'

local function isHttpUrl(url)
    return type(url) == 'string' and url:match('^https?://[%w%-%.]+') ~= nil and not url:find('[%s"<>]')
end
Cards.isHttpUrl = isHttpUrl

function Cards.whitelist(options, message, t)
    local actions = {}
    if isHttpUrl(options.applyLink) then
        actions[#actions + 1] = { type = 'Action.OpenUrl', title = t('BUTTON_APPLY'), url = options.applyLink }
    end
    if isHttpUrl(options.discordLink) then
        actions[#actions + 1] = { type = 'Action.OpenUrl', title = t('BUTTON_DISCORD'), url = options.discordLink }
    end
    actions[#actions + 1] = {
        type = 'Action.Submit',
        title = t('BUTTON_CLOSE'),
        id = Cards.CLOSE_ID,
        data = { submitId = Cards.CLOSE_ID },
    }
    return {
        type = 'AdaptiveCard',
        version = '1.3',
        ['$schema'] = 'http://adaptivecards.io/schemas/adaptive-card.json',
        body = {
            { type = 'TextBlock', text = t('CARD_WHITELIST_TITLE'), size = 'Large', weight = 'Bolder', wrap = true },
            { type = 'TextBlock', text = Util.truncate(message, 500), wrap = true },
            { type = 'TextBlock', text = t('CARD_WHITELIST_HINT'), wrap = true, isSubtle = true },
        },
        actions = actions,
    }
end

Shepherd.Cards = Cards
