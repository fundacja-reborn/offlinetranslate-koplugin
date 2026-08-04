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

--- Characters, not a setting (D11): this plugin is for phrases and sentences,
-- and a selection past this size means the user grabbed half a chapter, which
-- no local model will translate in a time worth waiting for.
local MAX_SELECTION_CHARS = 1000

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

--- Whether a selection is this plugin's business. A single word belongs to the
-- built-in dictionaries, and taking it would change a path readers already
-- rely on. Whitespace after cleanup is the whole test: a hyphen or an
-- apostrophe does not split a word, while a selection running across a line
-- break carries a newline and counts.
local function isPhrase(text)
    if type(text) ~= "string" then
        return false
    end
    return util.cleanupSelectedText(text):find("%s") ~= nil
end

--- Length of a selection in characters.
-- Bytes are never fewer than characters, so the cheap count settles every
-- selection that is comfortably inside the limit; only a long one pays for
-- being split.
local function selectionLength(text)
    if #text <= MAX_SELECTION_CHARS then
        return #text
    end
    return #util.splitToChars(text)
end

function OfflineTranslate:init()
    self.ui.menu:registerToMainMenu(self)
    -- Same guard as plugins/qrclipboard.koplugin: there is no highlight module
    -- in the file manager.
    if self.document then
        self:addToHighlightDialog()
    end
end

--- Adds one button to the selection menu, next to the built-in one.
--
-- Buttons are ordered alphabetically by index, so "07_translate_offline" lands
-- directly after the core "07_translate", which stays exactly where readers
-- expect it (frontend/apps/reader/modules/readerhighlight.lua).
function OfflineTranslate:addToHighlightDialog()
    self.ui.highlight:addToHighlightDialog("07_translate_offline", function(this)
        return {
            text = _("Translate (offline)"),
            show_in_highlight_dialog_func = function()
                return isPhrase(this.selected_text and this.selected_text.text)
            end,
            callback = function()
                local text = util.cleanupSelectedText(this.selected_text.text)
                -- Close the button dialog but keep the selection highlighted:
                -- the result is about that text, and it stays visible next to
                -- the translation.
                this:onClose(true)
                self:translateSelection(text, this)
            end,
        }
    end)
end

--- Translates a selection and shows the result.
--
-- The request runs in a subprocess through Trapper, so a server that is not
-- answering cannot freeze the reader and a tap abandons the wait. Both
-- `ui/trapper` and `ui/widget/textviewer` are required here rather than at the
-- top of the file: they belong to KOReader, so their search path stays valid,
-- and a reader that never translates anything does not load them. (Modules of
-- this plugin cannot be required this way - PluginLoader restores package.path
-- right after loading.)
--
-- @string text selection, already cleaned up
-- @tparam table highlight the ReaderHighlight instance the selection came from
function OfflineTranslate:translateSelection(text, highlight)
    local length = selectionLength(text)
    if length > MAX_SELECTION_CHARS then
        UIManager:show(InfoMessage:new{
            text = T(_("The selection is too long: %1 characters, the limit is %2."),
                length, MAX_SELECTION_CHARS),
            icon = "notice-warning",
        })
        return
    end

    local Trapper = require("ui/trapper")
    local source_lang = Config.get("source_lang")
    local target_lang = Config.get("target_lang")
    Trapper:wrap(function()
        local completed, translated, err, detail = Trapper:dismissableRunInSubprocess(function()
            return Translator.translate(text, source_lang, target_lang)
        end, _("Translating…"))
        if not completed then
            return -- dismissed: the user knows what they gave up on
        end
        -- The translation ran in a forked child, so the parent is told
        -- separately what it found out about the server.
        Translator.noteResult(detail)

        if not translated then
            UIManager:show(InfoMessage:new{
                text = Errors.message(err, {
                    endpoint = Config.getEndpoint(),
                    source_lang = source_lang,
                    target_lang = target_lang,
                    protocol_mismatch = detail and detail.protocol_mismatch,
                }),
                icon = "notice-warning",
            })
            return
        end

        local TextViewer = require("ui/widget/textviewer")
        UIManager:show(TextViewer:new{
            title = T(_("Translation (%1 → %2)"), source_lang, target_lang),
            text = translated,
            text_type = "lookup",
            add_default_buttons = true,
            close_callback = function()
                -- Only if no new selection has started in the meantime, the
                -- same guard the built-in translation uses.
                if not highlight.highlight_dialog then
                    highlight:clear()
                end
            end,
        })
    end)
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
