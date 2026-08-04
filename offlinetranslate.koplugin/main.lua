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
local Errors = require("offlinetranslate/errors")
local Translator = require("offlinetranslate/translator")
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
                    return T(_("Provider: %1"), providerName(Config.getProvider()))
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
            {
                text = _("Test connection"),
                keep_menu_open = true,
                callback = function()
                    self:testConnection()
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
                return Config.getProvider() == provider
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

    local provider = Config.getProvider()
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

--- Asks the configured server what it is, and says so in one dialog.
--
-- The request runs in a subprocess through Trapper: a server that is not there
-- must not freeze the reader until the timeout, and a tap has to be able to
-- give up on it. `ui/trapper` is required here rather than at the top of the
-- file because it belongs to KOReader - its search path stays valid, unlike the
-- plugin's own, which PluginLoader restores right after loading - and this way
-- a reader that never opens the menu never loads it.
function OfflineTranslate:testConnection()
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, info, err = Trapper:dismissableRunInSubprocess(function()
            return Translator.testConnection()
        end, _("Testing connection…"))
        if not completed then
            return -- dismissed: the user knows what they gave up on
        end
        -- The check ran in a forked child, so the parent is told separately
        -- what it found out about the server.
        Translator.noteResult(info)
        local reachable = info ~= nil and not info.protocol_mismatch
        UIManager:show(InfoMessage:new{
            text = self:connectionReport(info, err),
            icon = reachable and "notice-info" or "notice-warning",
        })
    end)
end

--- Text of the connection report, for a server that answered and one that did not.
-- @tparam table|nil info result of `Translator.testConnection`
-- @string|nil err normalized error code
-- @treturn string
function OfflineTranslate:connectionReport(info, err)
    if not info then
        return Errors.message(err, {
            endpoint = Config.getEndpoint(),
            source_lang = Config.get("source_lang"),
            target_lang = Config.get("target_lang"),
        })
    end
    if info.protocol_mismatch then
        return Errors.message("bad_response", info)
    end

    local lines = {
        T(_("Connected to %1 at %2."), providerName(info.provider), BD.ltr(info.endpoint)),
    }
    if info.engine then
        -- Engine and version are one line of diagnostics, not a sentence: the
        -- server is free to report either without the other.
        local engine = info.version and (info.engine .. " " .. info.version) or info.engine
        table.insert(lines, T(_("Engine: %1"), engine))
    end
    if info.pair_supported == true then
        table.insert(lines, T(_("Model for translating from %1 to %2 is installed."),
            info.source_lang, info.target_lang))
    elseif info.pair_supported == false then
        table.insert(lines, T(_("No model installed for translating from %1 to %2."),
            info.source_lang, info.target_lang))
    end
    return table.concat(lines, "\n")
end

return OfflineTranslate
