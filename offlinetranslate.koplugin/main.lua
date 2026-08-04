--[[--
Offline translation of multi-word selections through a local NMT server.

This module wires the plugin into KOReader. Nothing here touches the paths a
user already relies on: no override of `Translator`, no change to the built-in
"Translate" button, no change to what a long press on a single word does -
single words stay with the built-in dictionaries.

@module koplugin.OfflineTranslate
--]]--

local BD = require("ui/bidi")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local util = require("util")
local T = require("ffi/util").template
local Config = require("offlinetranslate/config")
local _ = require("offlinetranslate/i18n")

local OfflineTranslate = WidgetContainer:extend{
    name = "offlinetranslate",
    is_doc_only = false,
}

--- Provider ids are stable keys in the settings file; these are what the user
-- sees. "LibreTranslate" is a product name and stays untranslated.
local function providerName(provider)
    if provider == "companion" then
        return _("Companion app")
    elseif provider == "libretranslate" then
        return "LibreTranslate"
    end
    return provider
end

function OfflineTranslate:init()
    self.ui.menu:registerToMainMenu(self)
end

function OfflineTranslate:addToMainMenu(menu_items)
    menu_items.offlinetranslate = {
        -- An out-of-tree plugin is not listed in KOReader's menu order, so
        -- without a sorting hint this item would be treated as an orphan: it
        -- would land in the first menu, prefixed with "NEW:"
        -- (frontend/ui/menusorter.lua).
        sorting_hint = "more_tools",
        text = _("Offline translate"),
        sub_item_table = {
            {
                text_func = function()
                    return T(_("Provider: %1"), providerName(Config.get("provider")))
                end,
                sub_item_table = self:genProviderItems(),
            },
            {
                text_func = function()
                    return T(_("Server address: %1"), BD.ltr(Config.getEndpoint()))
                end,
                tap_input_func = function()
                    return {
                        title = _("Server address"),
                        input = Config.getEndpoint(),
                        callback = function(input)
                            self:setEndpoint(input)
                        end,
                    }
                end,
            },
        },
    }
end

function OfflineTranslate:genProviderItems()
    local providers = Config.getProviders()
    local items = {}
    for i = 1, #providers do
        local provider = providers[i]
        items[i] = {
            text = providerName(provider),
            radio = true,
            checked_func = function()
                return Config.get("provider") == provider
            end,
            callback = function()
                Config.set("provider", provider)
            end,
        }
    end
    return items
end

--- Stores the endpoint of the currently selected provider, refusing anything
-- that is not a usable URL and confirming anything that leaves the device.
function OfflineTranslate:setEndpoint(input)
    local url = util.trim(input or "")
    if not Config.parseEndpoint(url) then
        UIManager:show(InfoMessage:new{
            text = T(_("%1 is not a valid server address. Enter a full URL, for example %2"),
                url, "http://127.0.0.1:8787"),
        })
        return
    end

    local provider = Config.get("provider")
    if Config.isLoopback(url) then
        Config.setEndpoint(provider, url)
        return
    end

    -- The plugin exists so that no text leaves the device. An address that is
    -- not on it is allowed - someone may run the server on their own machine -
    -- but never silently: it is confirmed once, when it is set.
    UIManager:show(ConfirmBox:new{
        text = T(_("%1 is not an address on this device. Text you translate will leave it over the network."),
            url),
        ok_text = _("Use this address"),
        ok_callback = function()
            Config.setEndpoint(provider, url)
        end,
    })
end

return OfflineTranslate
