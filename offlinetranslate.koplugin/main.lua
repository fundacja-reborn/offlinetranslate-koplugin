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
local logger = require("logger")
local util = require("util")
local T = require("ffi/util").template
local BubbleWidget = require("offlinetranslate/bubblewidget")
local Cache = require("offlinetranslate/cache")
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

--- Names of what a finished multi-word selection does, in menu order. The
-- stored setting is a boolean; these are what the reader sees.
local function selectionActionName(auto)
    if auto then
        return _("Translate right away")
    end
    return _("Open the selection menu")
end

function OfflineTranslate:init()
    self.ui.menu:registerToMainMenu(self)
    -- Same guard as plugins/qrclipboard.koplugin: there is no highlight module
    -- in the file manager.
    if self.document then
        self:addToHighlightDialog()
        self:installAutoTranslate()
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

--- Lets a finished selection translate itself, skipping the selection menu.
--
-- KOReader decides what a finished multi-word selection does in a closed
-- if/elseif over `default_highlight_action`
-- (`ReaderHighlight:onHoldRelease`), and the list of actions it dispatches on is
-- a local table in that file. There is no seam a plugin can register into, so
-- the only way in is to wrap the one method standing between a selection and
-- its menu, and to hand back to the original for everything that is not "a
-- phrase this reader asked to have translated".
--
-- The wrapper goes on the **instance**, not on `ReaderHighlight` itself: it dies
-- with the document, it cannot affect a second reader window, and
-- `onCloseDocument` puts the original back. If a KOReader release renames the
-- method, the check below turns this one feature off and leaves the rest of the
-- plugin working - which is the whole reason the feature is opt-in and defaults
-- to off.
function OfflineTranslate:installAutoTranslate()
    local highlight = self.ui.highlight
    if not highlight or type(highlight.onShowHighlightMenu) ~= "function" then
        logger.warn("offlinetranslate: ReaderHighlight:onShowHighlightMenu is gone,",
            "translating straight from a selection is disabled")
        return
    end
    local core_menu = highlight.onShowHighlightMenu
    self.core_highlight_menu = core_menu
    local plugin = self
    highlight.onShowHighlightMenu = function(this, index)
        -- The core method is held by this closure, not read back off the
        -- plugin: whatever state the plugin is in, the path that opens the
        -- menu KOReader would have opened has to keep working. Claiming a
        -- selection is the part that requires the plugin to still be attached.
        local text = plugin.core_highlight_menu and plugin:autoTranslatableText(this, index)
        if text then
            plugin:translateSelection(text, this, true)
            return
        end
        return core_menu(this, index)
    end
end

--- Puts the core method back. Only a formality while a document is being closed
-- along with the ReaderHighlight instance we patched, but a patch that is not
-- removed anywhere is a patch nobody can reason about.
function OfflineTranslate:removeAutoTranslate()
    if not self.core_highlight_menu then
        return
    end
    if self.ui and self.ui.highlight then
        self.ui.highlight.onShowHighlightMenu = self.core_highlight_menu
    end
    self.core_highlight_menu = nil
end

function OfflineTranslate:onCloseDocument()
    self:removeAutoTranslate()
    Cache.flush()
end

--- Where the cache reaches the disk. KOReader broadcasts this before suspending
-- and when a widget closes, which on a reader happens many times a day - so
-- keeping entries in memory until then costs almost nothing, and saves
-- rewriting the whole file once per translated phrase.
function OfflineTranslate:onFlushSettings()
    Cache.flush()
end

--- What to translate instead of opening the selection menu, or nil to let the
-- menu open exactly as KOReader intended.
--
-- Everything this says no to is untouched core behaviour, which is why the
-- checks are all here rather than spread around: an existing highlight the
-- reader tapped (that is the menu's job), the feature being off, a single word
-- (those belong to the dictionaries), and a selection past the length limit -
-- half a chapter is not what this mode is for, and a message about a limit
-- nobody mentioned would be a worse answer than the menu they expected.
--
-- @tparam table highlight the ReaderHighlight instance
-- @param index annotation index when an existing highlight was tapped
-- @treturn string|nil cleaned-up selection
function OfflineTranslate:autoTranslatableText(highlight, index)
    if index ~= nil or not Config.get("auto_translate") then
        return nil
    end
    local selection = highlight.selected_text
    if not selection or not isPhrase(selection.text) then
        return nil
    end
    local text = util.cleanupSelectedText(selection.text)
    if selectionLength(text) > MAX_SELECTION_CHARS then
        return nil
    end
    return text
end

--- Opens the selection menu KOReader would have opened, for the selection that
-- is still on screen. This is where the button in the bubble leads.
function OfflineTranslate:showSelectionMenu()
    local highlight = self.ui and self.ui.highlight
    if self.core_highlight_menu and highlight and highlight.selected_text then
        self.core_highlight_menu(highlight)
    end
end

--- Translates a selection and shows the result.
--
-- The result goes into a bubble over the selection, so the sentence it came
-- from stays readable. Only a translation with no room around the selection
-- falls back to the modal, where covering the page is the point.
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
-- @bool[opt] auto true when the selection menu never opened, so the result has
-- to carry the way back to it
-- @bool[opt] retried true when this run follows a server the plugin found
-- itself, so it does not go looking for another one
function OfflineTranslate:translateSelection(text, highlight, auto, retried)
    local length = selectionLength(text)
    if length > MAX_SELECTION_CHARS then
        UIManager:show(InfoMessage:new{
            text = T(_("The selection is too long: %1 characters, the limit is %2."),
                length, MAX_SELECTION_CHARS),
            icon = "notice-warning",
        })
        return
    end

    local source_lang = Config.get("source_lang")
    local target_lang = Config.get("target_lang")

    -- Asked before anything is forked: a phrase looked up twice should come
    -- back with no waiting widget and no flash on an e-ink screen at all.
    local remembered = Translator.cached(text, source_lang, target_lang)
    if remembered then
        self:showTranslation({
            text = text,
            translated = remembered,
            highlight = highlight,
            auto = auto,
            source_lang = source_lang,
            target_lang = target_lang,
        })
        return
    end

    local Trapper = require("ui/trapper")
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
            self:showFailure({
                err = err,
                detail = detail,
                -- Offered once per attempt: a switch that still cannot reach a
                -- server must not send the reader round the same loop again.
                retry = not retried and function()
                    self:translateSelection(text, highlight, auto, true)
                end or nil,
                -- Nothing opened the selection menu, and the error is not a
                -- reason to make the reader select the same words again.
                on_dismiss = auto and function()
                    self:showSelectionMenu()
                end or nil,
            })
            return
        end

        -- Kept here rather than inside the task: that ran in a fork, and
        -- anything it wrote died with it.
        Translator.remember(text, source_lang, target_lang, translated)

        self:showTranslation({
            text = text,
            translated = translated,
            highlight = highlight,
            auto = auto,
            source_lang = source_lang,
            target_lang = target_lang,
        })
    end)
end

--- Reports a failed call, and when the server simply is not where the settings
-- say it is, offers the one this device actually has.
--
-- The default provider is the companion app on port 8787 (D8), which is right
-- for the reader it is written for and wrong for every desktop where the
-- development backend listens on another port. Rather than defaulting to what
-- suits developers, the plugin goes looking after a failure - which is also the
-- only moment it is allowed to: no scanning at startup, no scanning in the
-- background, loopback only.
--
-- Must run inside a `Trapper:wrap`: probing is a network call like any other,
-- and has to stay interruptible.
--
-- @tparam table opts err, detail, retry, on_dismiss
function OfflineTranslate:showFailure(opts)
    local context = {
        endpoint = Config.getEndpoint(),
        source_lang = Config.get("source_lang"),
        target_lang = Config.get("target_lang"),
        protocol_mismatch = opts.detail and opts.detail.protocol_mismatch,
    }

    local found
    if opts.retry and opts.err == "unreachable" then
        local Trapper = require("ui/trapper")
        local completed
        completed, found = Trapper:dismissableRunInSubprocess(function()
            return Translator.detectServer()
        end, _("Looking for a translation server…"))
        if not completed then
            return -- dismissed: the reader knows what they gave up on
        end
    end

    if found and not found.protocol_mismatch then
        UIManager:show(ConfirmBox:new{
            text = Errors.message(opts.err, context) .. "\n\n" ..
                T(_("Found %1 at %2. Use it instead?"),
                    providerName(found.provider), BD.ltr(found.endpoint)),
            ok_text = _("Use this server"),
            ok_callback = function()
                Config.set("provider", found.provider)
                -- Only when it is not what that provider already points at:
                -- the settings file is for what the user changed, and pinning a
                -- default here would outlive the default itself.
                if found.endpoint ~= Config.getEndpoint(found.provider) then
                    Config.setEndpoint(found.provider, found.endpoint)
                end
                opts.retry()
            end,
            -- Fires on the Cancel button and on a tap outside alike, which is
            -- what the caller means by "the reader is done with this".
            cancel_callback = opts.on_dismiss,
        })
        return
    end

    UIManager:show(InfoMessage:new{
        -- Something answered but not something this plugin can talk to: naming
        -- the side that has to be updated beats "cannot reach the server" while
        -- that server is listening right there.
        text = found and Errors.message("bad_response", found)
            or Errors.message(opts.err, context),
        icon = "notice-warning",
        dismiss_callback = opts.on_dismiss,
    })
end

--- Shows a finished translation: in a bubble when there is room for one next to
-- the selection, in a modal when there is not.
--
-- Both ways out of the bubble matter. Closing it clears the selection, the same
-- rule the built-in translation follows; leaving through the button must not,
-- because the menu that opens next is a menu about that selection.
--
-- @tparam table opts text, translated, highlight, auto, source_lang, target_lang
function OfflineTranslate:showTranslation(opts)
    local highlight = opts.highlight
    local close_callback = function()
        -- Only if no new selection has started in the meantime, the same guard
        -- the built-in translation uses.
        if not highlight.highlight_dialog then
            highlight:clear()
        end
    end
    local menu_callback = opts.auto and function()
        self:showSelectionMenu()
    end or nil

    local boxes = self:selectionBoxes(highlight)
    local bubble = boxes and BubbleWidget:newIfItFits{
        text = opts.translated,
        boxes = boxes,
        close_callback = close_callback,
        button_text = menu_callback and _("Selection menu") or nil,
        menu_callback = menu_callback,
    }
    if bubble then
        UIManager:show(bubble)
        return
    end

    -- The modal hides the page, so it carries the original too - otherwise the
    -- reader loses the sentence they asked about.
    local TextViewer = require("ui/widget/textviewer")
    local viewer
    viewer = TextViewer:new{
        title = T(_("Translation (%1 → %2)"), opts.source_lang, opts.target_lang),
        text = opts.translated .. "\n\n" .. _("Original:") .. "\n" .. opts.text,
        text_type = "lookup",
        add_default_buttons = true,
        buttons_table = menu_callback and {{
            {
                text = _("Selection menu"),
                callback = function()
                    -- Closed from the outside on purpose: TextViewer:onClose
                    -- would run close_callback and clear the selection.
                    UIManager:close(viewer)
                    menu_callback()
                end,
            },
        }} or nil,
        close_callback = close_callback,
    }
    UIManager:show(viewer)
end

--- Rectangles of the current selection, in screen coordinates.
--
-- What crengine reports is already on-screen coordinates, while a paged
-- document reports them within its page - turning those into screen
-- coordinates is what `ReaderView:pageToScreenTransform` is for, and the core
-- anchoring code (`ReaderHighlight:_getDialogAnchor`) does exactly this. A page
-- that is not on screen yields nothing, and the caller then has nothing to
-- anchor a bubble to.
--
-- @tparam table highlight the ReaderHighlight instance the selection came from
-- @treturn table|nil list of rectangles, nil when the selection cannot be located
function OfflineTranslate:selectionBoxes(highlight)
    local selected = highlight.selected_text
    local sboxes = selected and selected.sboxes
    if not sboxes or #sboxes == 0 or not self.view then
        return nil
    end
    local page = selected.pos0 and selected.pos0.page
    if self.ui.paging and not page then
        return nil
    end
    local boxes = {}
    for i = 1, #sboxes do
        local box = self.view:pageToScreenTransform(page, sboxes[i])
        if not box then
            return nil
        end
        boxes[i] = box
    end
    return boxes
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
                text_func = function()
                    return T(_("After selecting two or more words: %1"),
                        selectionActionName(Config.get("auto_translate")))
                end,
                -- Nothing to patch outside the reader, and an option that does
                -- nothing is worse than no option.
                enabled_func = function()
                    return self.core_highlight_menu ~= nil
                end,
                sub_item_table = self:genSelectionActionItems(),
            },
            {
                text = _("Test connection"),
                keep_menu_open = true,
                callback = function()
                    self:testConnection()
                end,
            },
            {
                text = _("Remember translations"),
                checked_func = function()
                    return Config.get("cache_enabled")
                end,
                callback = function()
                    Config.set("cache_enabled", not Config.get("cache_enabled"))
                end,
                separator = true,
            },
            {
                text_func = function()
                    return T(_("Clear remembered translations (%1)"), Cache.count())
                end,
                enabled_func = function()
                    return Cache.count() > 0
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    Cache.clear()
                    -- Without this the item would keep showing the count it had
                    -- before it was emptied.
                    if touchmenu_instance then
                        touchmenu_instance:updateItems()
                    end
                end,
            },
        },
    }
end

function OfflineTranslate:genSelectionActionItems()
    local items = {}
    for i, auto in ipairs({ false, true }) do
        items[i] = {
            text = selectionActionName(auto),
            radio = true,
            checked_func = function()
                return Config.get("auto_translate") == auto
            end,
            callback = function()
                Config.set("auto_translate", auto)
            end,
        }
    end
    return items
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
-- @bool[opt] retried true when this run follows a server the plugin found
-- itself, so it does not go looking for another one
function OfflineTranslate:testConnection(retried)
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
        if not info then
            -- This is the menu item people open when nothing works, so it is
            -- the first place that should offer the server that does.
            self:showFailure({
                err = err,
                retry = not retried and function()
                    self:testConnection(true)
                end or nil,
            })
            return
        end
        UIManager:show(InfoMessage:new{
            text = self:connectionReport(info),
            icon = info.protocol_mismatch and "notice-warning" or "notice-info",
        })
    end)
end

--- Text of the connection report for a server that answered. A server that did
-- not answer goes through `showFailure`, which can offer another one.
-- @tparam table info result of `Translator.testConnection`
-- @treturn string
function OfflineTranslate:connectionReport(info)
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
