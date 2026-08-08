--[[--
Offline translation of what a reader selects, through a local NMT server.

This module wires the plugin into KOReader. Nothing here touches the paths a
user already relies on: no override of `Translator`, no change to the built-in
"Translate" button, and no change to what a long press does - a word held down
goes to the built-in dictionaries, exactly as before. What this plugin answers
for is the other gesture, a selection dragged out (D24).

@module koplugin.OfflineTranslate
--]]--

local BD = require("ui/bidi")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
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
local Export = require("offlinetranslate/export")
local LookedUp = require("offlinetranslate/lookedup")
local Lookups = require("offlinetranslate/lookups")
local Marks = require("offlinetranslate/marks")
local MarksWidget = require("offlinetranslate/markswidget")
local Remembered = require("offlinetranslate/remembered")
local Translator = require("offlinetranslate/translator")
local Words = require("offlinetranslate/words")
local _ = require("offlinetranslate/i18n")

local OfflineTranslate = WidgetContainer:extend{
    name = "offlinetranslate",
    is_doc_only = false,
}

--- Characters, not a setting (D11): this plugin is for phrases and sentences,
-- and a selection past this size means the user grabbed half a chapter, which
-- no local model will translate in a time worth waiting for.
local MAX_SELECTION_CHARS = 1000

--- The sentence somebody needs when they look at "Server address" and see what
-- reads like a network setting. One msgid, shown in two places: the dialog
-- where the address is edited, and long-press help. A function rather than a
-- constant because `_()` resolves against the language in force when it runs.
local function addressHelp()
    return _("127.0.0.1 is this device itself: the server is an app on this reader, not one on the network.")
end

--- Provider ids are stable keys in the settings file; these are what the reader
-- sees. "LibreTranslate" is a product name and stays untranslated.
local function providerName(provider)
    if provider == "libretranslate" then
        return "LibreTranslate"
    end
    return provider
end

--- Whether a selection is this plugin's business: it holds a word (D24).
--
-- **The gesture decides, not the word count.** A long press is the dictionaries'
-- and never arrives here - KOReader sends it straight to `lookupDictWord`, and
-- that path is untouched. Everything that does arrive here was dragged over, and
-- somebody who drags over a word wants that word. Counting words instead was the
-- old test, and what it produced was a selection menu that did nothing by itself:
-- a dragged single word is not KOReader's `is_word_selection` either, so it
-- reached neither the dictionary nor this plugin.
--
-- Punctuation on its own is left alone: there is nothing there to translate.
local function isTranslatable(text)
    if type(text) ~= "string" then
        return false
    end
    return Words.any(util.cleanupSelectedText(text))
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

--- How a language is written wherever the reader sees one: the name the server
-- gave it, with the code the plugin actually works with. Not translated - the
-- names come from the server, and a catalog of them here would be a second
-- source of truth that goes stale. Same shape KOReader's own translator uses.
local function languageLabel(code, name)
    if name and name ~= "" then
        return T("%1 (%2)", name, code)
    end
    return code
end

--- How a configured language reads, using whatever name a server has given it.
-- @string setting `source_lang` or `target_lang`
local function configuredLanguageLabel(setting)
    local code = Config.get(setting)
    return languageLabel(code, Config.getLanguageName(code))
end

--- Text of a language menu item, which is also the title of the picker it
-- opens: one sentence, so the picker says which of the two is being changed.
-- @string setting `source_lang` or `target_lang`
local function languageMenuText(setting)
    local label = configuredLanguageLabel(setting)
    if setting == "source_lang" then
        return T(_("Translate from: %1"), label)
    end
    return T(_("Translate into: %1"), label)
end

--- What importing KOReader's lookup history actually does, for the reader who
-- long-presses the item. A function rather than a constant for the reason
-- `addressHelp` is one: `_()` resolves against the language in force when it
-- runs, not when the file loads.
local function importHelp()
    return _("KOReader records every dictionary lookup. Importing counts those as if the plugin had been watching.")
end

--- How a lookup threshold reads. Sentences rather than a bare number: "2" in a
-- menu says nothing about what it counts, and this setting is the one a reader
-- will come back to change once they have seen what a page looks like.
local function lookupThresholdName(threshold)
    if threshold == 1 then
        return _("Every word you look up")
    end
    return T(_("Looking it up %1 times"), threshold)
end

--- Words that are underlined at the threshold in force.
local function markedWordCount()
    return Lookups.countAtLeast(Config.getLookupThreshold())
end

--- KOReader's own record of every dictionary lookup, or nil when there is none.
--
-- Read, never written. This is core's file (`ReaderDictionary` opens it the same
-- way), it holds `{word, book_title, time}` per lookup, and a reader who turned
-- lookup history off simply has nothing here - which is not an error, only an
-- import with nothing in it.
local function readLookupHistory()
    local DataStorage = require("datastorage")
    local LuaData = require("luadata")
    local history = LuaData:open(
        DataStorage:getSettingsDir() .. "/lookup_history.lua", "LookupHistory")
    local list = history and history:readSetting("lookup_history")
    if type(list) ~= "table" or #list == 0 then
        return nil
    end
    return list
end

--- Names of what a finished selection does, in menu order. The stored setting
-- is a boolean; these are what the reader sees.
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
        self:installMarks()
        self:installDictButton()
    end
end

--- Puts "Learned" in the dictionary popup, for the words this plugin marks.
--
-- `ReaderDictionary:addToDictButtons` is KOReader's documented way for a plugin
-- to add one (`dictquicklookup.lua`, "Dictionary button extension API"), and the
-- way `vocabbuilder.koplugin` adds its own. `conditional` keeps it out of the
-- button customization menu, which is right: this is not a button a reader
-- would go looking for, it is one that appears on the words they marked.
--
-- Without it the two kinds of mark would not behave alike - a tapped phrase
-- offers "Learned" in its bubble, and a tapped word would offer nothing.
function OfflineTranslate:installDictButton()
    local dictionary = self.ui.dictionary
    if not dictionary or type(dictionary.addToDictButtons) ~= "function" then
        logger.warn("offlinetranslate: ReaderDictionary:addToDictButtons is gone,",
            "a looked-up word cannot be marked as learned from its definition")
        return
    end
    dictionary:addToDictButtons({
        id = "offlinetranslate_learned",
        text = _("Learned"),
        conditional = true,
        show_func = function(dict_popup)
            return self:markedWord(dict_popup and dict_popup.word) ~= nil
        end,
        callback = function(dict_popup)
            local mark = self:markedWord(dict_popup and dict_popup.word)
            if not mark then
                return
            end
            -- All of them, and before the refresh: the word the reader has
            -- learned is underlined everywhere it stands on this page.
            local gone = self:marksFor(mark.text)
            -- Written through, unlike forgetting from the list: that happens in
            -- runs and flushes when the list closes, while this is one word and
            -- the reader is going straight back to reading.
            Lookups.remove(mark.entry.key)
            Lookups.flush()
            dict_popup:onClose()
            self:refreshMarks()
            -- The popup was sitting beside the word, not over it, so closing it
            -- does not repaint the underlines that have to disappear.
            self:repaintMarks(gone)
        end,
    })
end

--- A word that is currently underlined on the page, or nil for any other.
--
-- Asked of the marks on the page rather than of the tally: the button belongs on
-- words this plugin has put an underline under, and a word merely looked up
-- twice in another language is not one of them.
function OfflineTranslate:markedWord(word)
    if type(word) ~= "string" or word == "" then
        return nil
    end
    local text = Marks.normalize(word)
    for _, mark in ipairs(self.marks_widget and self.marks_widget.marks or {}) do
        if mark.kind == "word" and mark.text == text then
            return mark
        end
    end
    return nil
end

--- Puts the layer that underlines remembered phrases on the page.
--
-- `ReaderView:registerViewModule` is KOReader's documented way in for something
-- outside the core that has to draw on every page, and view modules are painted
-- last - so the marks land on top of the text and cover nothing. If a release
-- ever takes that method away, this feature turns itself off and the rest of the
-- plugin carries on, which is the same bargain `installAutoTranslate` makes.
function OfflineTranslate:installMarks()
    local view = self.view
    if not view or type(view.registerViewModule) ~= "function" then
        logger.warn("offlinetranslate: ReaderView:registerViewModule is gone,",
            "underlining remembered phrases is disabled")
        return
    end
    -- The view goes in so that the marks can give way to the reader's own
    -- highlights when they are painted; `registerViewModule` hands the widget
    -- nothing to find it by.
    self.marks_widget = MarksWidget:new{ view = view }
    view:registerViewModule("offlinetranslate_marks", self.marks_widget)
    self:installMarkTap()
end

--- Makes a tap on an underlined phrase show what it means.
--
-- The zone overrides the two things that would otherwise get the tap first -
-- KOReader's own highlights and turning the page - but only so that the order
-- is decided here rather than by which module happened to register first.
-- Precedence is then handed back in the handler, which is where it can be
-- decided by what is actually under the finger.
--
-- What makes this safe is the dispatch: `if tzone.gs_range:match(ev) and
-- tzone.handler(ev) then return true` (inputcontainer.lua). A handler that
-- returns nothing lets the tap carry on to whoever is next, so every tap that
-- is not on one of our marks reaches the page exactly as it did before.
function OfflineTranslate:installMarkTap()
    if type(self.ui.registerTouchZones) ~= "function" then
        logger.warn("offlinetranslate: ReaderUI:registerTouchZones is gone,",
            "tapping a marked phrase is disabled")
        return
    end
    self.ui:registerTouchZones({
        {
            id = "offlinetranslate_tap_mark",
            ges = "tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = {
                "readerhighlight_tap",
                "tap_forward",
                "tap_backward",
            },
            handler = function(ges)
                return self:onTapMark(ges)
            end,
        },
    })
end

--- Decides whether a tap belongs to this plugin, and returns nothing when it
-- does not - which is what lets the page turn.
--
-- A highlight the reader made themselves wins over a mark the plugin derived:
-- one is their annotation, the other is bookkeeping made visible.
function OfflineTranslate:onTapMark(ges)
    local marks = self.marks_widget and self.marks_widget.marks
    if not marks or not ges or not ges.pos then
        return nil
    end
    -- A selection under way belongs to ReaderHighlight whatever is beneath the
    -- finger. It treats a tap during a long press as an accidental one and ends
    -- the selection with it, and it has a select mode of its own
    -- (`ReaderHighlight:onTap`); taking either of those would break a path that
    -- has nothing to do with this plugin.
    local highlight = self.ui.highlight
    if highlight and (highlight.hold_pos or highlight.select_mode) then
        return nil
    end

    local pos = self.view:screenToPageTransform(ges.pos)
    if not pos or self:tappedOwnHighlight(pos) then
        return nil
    end

    local hit = Marks.at(marks, pos)
    if #hit == 0 then
        return nil
    end
    if #hit == 1 then
        self:showMark(hit[1])
    else
        self:chooseMark(hit)
    end
    return true
end

--- Whether one of KOReader's own highlights is under the point. The boxes it
-- keeps are the ones it drew for this page, which is exactly the question.
function OfflineTranslate:tappedOwnHighlight(pos)
    local boxes = self.view.highlight and self.view.highlight.visible_boxes
    for _, box in ipairs(boxes or {}) do
        local rect = box.rect
        if rect and rect.x <= pos.x and pos.x <= rect.x + rect.w
            and rect.y <= pos.y and pos.y <= rect.y + rect.h then
            return true
        end
    end
    return false
end

--- Offers the phrases under a finger when more than one is.
--
-- Same shape KOReader uses for overlapping highlights
-- (`ReaderHighlight:showChooseHighlightDialog`): one row per phrase, no title.
-- Guessing which one was meant would be cheaper by a tap and wrong often enough
-- to matter, and being shown the wrong translation is worse than choosing.
function OfflineTranslate:chooseMark(marks)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    for i, mark in ipairs(marks) do
        buttons[i] = {{
            text = mark.text,
            avoid_text_truncation = false,
            menu_style = true,
            callback = function()
                UIManager:close(dialog)
                self:showMark(mark)
            end,
        }}
    end
    dialog = ButtonDialog:new{ buttons = buttons }
    UIManager:show(dialog)
end

--- Shows what a marked phrase means, or what a marked word means.
--
-- Both answer the same question - "what was this, again?" - and a reader should
-- not have to remember which kind of mark they are looking at to know what a tap
-- will do. The answers come from different places because the plugin translates
-- phrases and has never translated a word: for a word the dictionary is asked,
-- exactly as a long press would ask it.
function OfflineTranslate:showMark(mark)
    if mark.kind == "word" then
        return self:lookUpMark(mark)
    end
    local entry = mark.entry
    self:showResult({
        text = entry.text,
        translated = entry.translated,
        boxes = mark.boxes,
        source_lang = entry.source_lang,
        target_lang = entry.target_lang,
        button_text = _("Learned"),
        button_callback = function()
            -- Read before the refresh replaces them, because they are what has
            -- to be wiped off the screen - and the phrase may be underlined
            -- more than once on this page.
            local gone = self:marksFor(mark.text)
            -- Written through, unlike forgetting from the list: that happens in
            -- runs and flushes when the list closes, while this is one phrase
            -- and the reader is going straight back to reading.
            Cache.remove(entry.key)
            Cache.flush()
            self:refreshMarks()
            self:repaintMarks(gone)
        end,
    })
end

--- Hands a marked word to KOReader's dictionaries.
--
-- The same event a long press ends in, with the same arguments: the word is
-- already clean, so `is_sane` is true, and the rectangles let `DictQuickLookup`
-- place itself without covering the word it is about
-- (`dictquicklookup.lua`, `word_boxes`).
--
-- Nothing here reaches into the dictionary path. The popup that comes up is the
-- one a reader gets by holding the word, down to which dictionaries answer.
function OfflineTranslate:lookUpMark(mark)
    self.ui:handleEvent(Event:new("LookupWord", mark.text, true, mark.boxes))
end

--- Every mark on the page for one text.
--
-- Rarely one. The same word stands on a page more than once often enough that
-- the page is the ordinary case, not the odd one - which is the whole reason a
-- lookup underlines all of them at once (`onWordLookedUp`) - and a phrase does
-- it too. Whoever forgets one of them has to repaint all of them.
function OfflineTranslate:marksFor(text)
    local found = {}
    for _, mark in ipairs(self.marks_widget and self.marks_widget.marks or {}) do
        if mark.text == text then
            found[#found + 1] = mark
        end
    end
    return found
end

--- Repaints just the lines some marks were on.
--
-- Neither the bubble nor the dictionary popup sits over the phrase it is about,
-- so closing one does not repaint the underline that has to disappear. Regions
-- and "ui" mode, never a full refresh: this is a few lines of a page on an
-- e-ink screen.
--
-- **One region per mark, not one around them all.** Two occurrences in opposite
-- corners have a bounding box the size of the page, and repainting the page to
-- take away eight dots is exactly what this avoids elsewhere. What overlaps,
-- UIManager merges.
function OfflineTranslate:repaintMarks(marks)
    for _, mark in ipairs(marks) do
        local x0, y0, x1, y1
        for _, box in ipairs(mark.boxes) do
            x0 = math.min(x0 or box.x, box.x)
            y0 = math.min(y0 or box.y, box.y)
            x1 = math.max(x1 or box.x + box.w, box.x + box.w)
            y1 = math.max(y1 or box.y + box.h, box.y + box.h)
        end
        if x0 then
            UIManager:setDirty(self.view.dialog, "ui",
                Geom:new{ x = x0, y = y0, w = x1 - x0, h = y1 - y0 })
        end
    end
end

--- Works out which remembered phrases are on the page now.
--
-- Called when the page changes rather than when it is painted: a page is
-- repainted every time a dialog closes over it, and none of that changes which
-- phrases are on it. The document is already sitting on the new page by the
-- time these events go out - `ReaderRolling:_gotoPos` moves it and only then
-- broadcasts - so what gets read here is what is about to be drawn.
--
-- The index is rebuilt only when the cache or the language pair has changed;
-- `Cache.generation` is what makes that comparison cheap.
function OfflineTranslate:refreshMarks()
    if not self.marks_widget then
        return
    end
    local mark_phrases = Config.get("mark_remembered")
    local mark_words = Config.get("mark_looked_up")
    if not mark_phrases and not mark_words then
        self.marks_widget.marks = nil
        self.marks_index = nil
        return
    end

    local source_lang = Config.get("source_lang")
    local target_lang = Config.get("target_lang")
    local threshold = Config.getLookupThreshold()
    -- Two tallies, so two generations. Added rather than compared one by one:
    -- either of them moving has to rebuild the index, and a sum says that in
    -- one number. Both only ever count up, so the sum does too.
    local generation = (mark_phrases and Cache.generation() or 0)
        + (mark_words and Lookups.generation() or 0)
    if not self.marks_index
        or self.marks_generation ~= generation
        or self.marks_source ~= source_lang
        or self.marks_target ~= target_lang
        or self.marks_threshold ~= threshold
        or self.marks_phrases ~= mark_phrases
        or self.marks_words ~= mark_words then
        self.marks_index = Marks.buildIndex(
            mark_phrases and Cache.list() or {},
            mark_words and Lookups.list(threshold) or {},
            source_lang, target_lang)
        self.marks_generation = generation
        self.marks_source, self.marks_target = source_lang, target_lang
        self.marks_threshold = threshold
        self.marks_phrases, self.marks_words = mark_phrases, mark_words
    end

    local text = self:visiblePageText()
    local candidates = text and Marks.candidates(self.marks_index, text)
    if not candidates or #candidates == 0 then
        self.marks_widget.marks = nil
        return
    end
    self.marks_widget.marks = Marks.locate(self.document, candidates)
    self:restoreSelection()
end

--- Puts back a selection that locating the marks wiped off the page.
--
-- Searching for a phrase makes crengine highlight it, and clearing that up
-- takes the reader's own selection with it - crengine has one selection, not
-- one per caller. It matters in exactly one place, and that place is the most
-- visible one there is: a phrase translated a moment ago, whose bubble is about
-- to come up beside the selection it is about.
function OfflineTranslate:restoreSelection()
    local selected = self.ui.highlight and self.ui.highlight.selected_text
    if not selected or not selected.pos0 or not selected.pos1 then
        return
    end
    if not self.ui.rolling or type(self.document.getTextFromXPointers) ~= "function" then
        return
    end
    -- The third argument is what draws it, the way KOReader redraws a selection
    -- it has moved (`ReaderHighlight:updateHighlight`).
    self.document:getTextFromXPointers(selected.pos0, selected.pos1, true)
end

--- Text the reader can currently see, or nil when this document cannot say.
--
-- Screen corners rather than a page number: this is the same call a drag across
-- the page makes, so it runs at the speed of a finger and answers the same way
-- in scroll mode and with two pages side by side. The third argument keeps it
-- from drawing a selection on the way past.
--
-- Paged documents are not asked at all yet. Their words and rectangles come
-- from a different call (`KoptInterface:getTextBoxes`), which is the easier of
-- the two - but it is a separate path with its own mistakes in it, and shipping
-- it unmeasured would be guessing.
function OfflineTranslate:visiblePageText()
    local document = self.document
    if not self.ui.rolling or not document
        or type(document.getTextFromPositions) ~= "function" then
        return nil
    end
    local screen = Device.screen
    local range = document:getTextFromPositions(
        { x = 0, y = 0 },
        { x = screen:getWidth() - 1, y = screen:getHeight() - 1 },
        true)
    return range and range.text
end

-- Nothing here returns a value: these events belong to every module that wants
-- them, and swallowing one would stop it reaching whoever comes after.
function OfflineTranslate:onPageUpdate()
    self:refreshMarks()
end

function OfflineTranslate:onPosUpdate()
    self:refreshMarks()
end

--- A font or margin change moves every rectangle on the page while the text
-- stays what it was, so the positions have to be asked for again.
function OfflineTranslate:onDocumentRerendered()
    self:refreshMarks()
end

function OfflineTranslate:onReaderReady()
    self:refreshMarks()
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
                return isTranslatable(this.selected_text and this.selected_text.text)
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
-- selection this reader asked to have translated".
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
    Lookups.flush()
end

--- Where the cache reaches the disk. KOReader broadcasts this before suspending
-- and when a widget closes, which on a reader happens many times a day - so
-- keeping entries in memory until then costs almost nothing, and saves
-- rewriting the whole file once per translated phrase.
function OfflineTranslate:onFlushSettings()
    Cache.flush()
    Lookups.flush()
end

--- Counts a word the reader looked up in a dictionary.
--
-- `ReaderDictionary:stardictLookup` broadcasts this for every lookup it makes,
-- which is how `vocabbuilder.koplugin` collects the same words. Being a listener
-- is the whole design: the dictionary path is not touched, not wrapped and not
-- overridden, and a reader who never turns this on cannot tell the plugin is
-- listening, because it is not.
--
-- **Returns nothing, deliberately.** An event handler that returns true stops
-- the event reaching the modules after it, and one of those is the vocabulary
-- builder.
--
-- The word arrives as the dictionary was asked for it, so a lookup that found
-- nothing is counted too. The threshold sorts that out: a mistyped or
-- mis-tapped word is not one anybody looks up twice.
--
-- **The whole page, not only the word under the finger.** A word that crosses
-- the threshold is underlined everywhere it occurs on the page in front of the
-- reader, which is the state the next page event reaches anyway: leaving one
-- occurrence marked and its neighbours bare, until a page turn nobody made it
-- for, reads as the plugin changing its mind about them.
--
-- That costs one refresh, and a refresh searches - which is what this used to be
-- written to avoid, because `Marks.locate` ends in `clearSelection` and the
-- selection it would take is the one the definition is about. It is affordable
-- now for two reasons the first version did not have. The selection is put back
-- (`restoreSelection`), from xpointers `ReaderHighlight` is still holding, the
-- same way it is put back under a bubble. And the search is the cheap end of the
-- one a page turn makes: this word is on this page, so it stops almost at once.
-- The lookup around it is meanwhile reading dictionaries off the disk.
--
-- What a search cannot promise is that it finds this word - see
-- `markLookedUpWord`, which runs after it and is the answer for when it does not.
function OfflineTranslate:onWordLookedUp(word)
    if not Config.get("mark_looked_up") or type(word) ~= "string" then
        return
    end
    local count = Lookups.record(Config.get("source_lang"), word)
    -- Exactly on the crossing. Below it there is nothing to draw, above it the
    -- word is already underlined, and the count only ever rises by one.
    if count == Config.getLookupThreshold() then
        self:refreshMarks()
        self:markLookedUpWord(word)
    end
end

--- Underlines the word the reader just looked up, when the search did not.
--
-- The refresh in `onWordLookedUp` is what ordinarily draws it, along with every
-- other occurrence on the page. What that refresh cannot promise is this one:
-- a hit comes back without rectangles when crengine answers with an occurrence
-- off the visible page, and a word whose letters also sit inside a longer word
-- here is dropped rather than guessed at when the document will not say which
-- hit is which (`Marks.locate`). Everywhere else a missing underline reads as a
-- word not looked up often enough; here it would read as nothing happening, in
-- front of somebody who has just asked what this word means.
--
-- So this one asks the document nothing. `ReaderHighlight` is still holding the
-- selection it made for this lookup, and the rectangles are in screen
-- coordinates already for the documents this feature runs on
-- (`ReaderView:pageToScreenTransform` hands a rolling document's back
-- unchanged).
--
-- The mark is added to the page as it stands rather than recomputed, so the
-- underline is there when the popup closes over it. It lives until the next page
-- event, when the index is rebuilt from the tally - the lookup moved
-- `Lookups.generation`, so that is guaranteed to happen.
--
-- The word looked up through a tap on an existing mark never reaches here: it
-- was already past the threshold. And a lookup with no selection behind it -
-- from the file manager, or typed in - simply gets nothing to draw, which is
-- correct, because there is no page to draw it on.
function OfflineTranslate:markLookedUpWord(word)
    local marks = self.marks_widget and self.marks_widget.marks
    if not marks and not self.marks_widget then
        return
    end
    local text = Marks.normalize(word)
    -- The refresh found it - here, and wherever else it stands on this page.
    -- Whatever it drew is better placed than a second set of dots from the
    -- selection would be, and a phrase that covers this word outranks it
    -- outright: it has a translation to show for itself (`Marks.buildIndex`).
    for _, mark in ipairs(marks or {}) do
        if mark.text == text then
            return
        end
    end
    local selected = self.ui.highlight and self.ui.highlight.selected_text
    if not selected or not selected.text then
        return
    end
    -- The selection is what the reader dragged over; the word is what the
    -- dictionary was asked. They differ when KOReader tidied one into the other,
    -- and rectangles from a different word would underline the wrong thing.
    if Marks.normalize(util.cleanupSelectedText(selected.text)) ~= text then
        return
    end
    local boxes = self:selectedWordBoxes(selected)
    if not boxes then
        return
    end
    local lang = Config.get("source_lang")
    marks = marks or {}
    marks[#marks + 1] = {
        text = text,
        kind = "word",
        entry = {
            key = Lookups.key(lang, word),
            lang = lang,
            text = word,
        },
        boxes = boxes,
    }
    self.marks_widget.marks = marks
end

--- The rectangles to underline a selected word with, one per line it runs over.
--
-- **Not the ones the selection is carrying.** `ReaderHighlight` keeps a word
-- selection's rectangles as `{ word.sbox }` - a single box, however many lines
-- the word covers - and `CreDocument:getWordFromPosition` fills that in with
-- `Geom.boundingBox` of the line segments it found. A word broken across a line
-- end has segments on two lines, so their bounding box is the whole block
-- between them, left margin to right, and a rule along its foot underlines the
-- entire lower line. A phrase never showed this: its rectangles come from
-- `getTextFromPositions`, which hands back the segments themselves.
--
-- Those segments are one question away, and it is a quiet question: this is the
-- call `ReaderView` makes for every saved highlight it draws, and it is not
-- among the ones that leave crengine's own selection changed (`credocument.lua`
-- lists those, and `findText` is one of them - which is why `Marks.locate`
-- cleans up after itself, and why this path cannot simply refresh).
--
-- What the selection carries is still the answer for a document that has no such
-- method. That means a paged one, where the marks pipeline does not run anyway.
--
-- @tparam table selected `ReaderHighlight.selected_text`
-- @treturn table|nil rectangles, nil when there are none to draw
function OfflineTranslate:selectedWordBoxes(selected)
    if selected.pos0 and selected.pos1 and self.document
        and type(self.document.getScreenBoxesFromPositions) == "function" then
        local segments = self.document:getScreenBoxesFromPositions(
            selected.pos0, selected.pos1, true)
        if segments and #segments > 0 then
            return segments
        end
    end
    local sboxes = selected.sboxes
    if sboxes and #sboxes > 0 then
        return sboxes
    end
    return nil
end

--- What to translate instead of opening the selection menu, or nil to let the
-- menu open exactly as KOReader intended.
--
-- Everything this says no to is untouched core behaviour, which is why the
-- checks are all here rather than spread around: an existing highlight the
-- reader tapped (that is the menu's job), the feature being off, a selection
-- with no word in it, and one past the length limit - half a chapter is not what
-- this mode is for, and a message about a limit nobody mentioned would be a
-- worse answer than the menu they expected.
--
-- @tparam table highlight the ReaderHighlight instance
-- @param index annotation index when an existing highlight was tapped
-- @treturn string|nil cleaned-up selection
function OfflineTranslate:autoTranslatableText(highlight, index)
    if index ~= nil or not Config.get("auto_translate") then
        return nil
    end
    local selection = highlight.selected_text
    if not selection or not isTranslatable(selection.text) then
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

--- Lets go of a selection this plugin took over, when nothing else will.
--
-- KOReader hands a selection to whatever the reader chose to do with it, and
-- that thing owns it from then on: `hold_pos` and `selected_text` live until
-- somebody calls `ReaderHighlight:clear`. Every core path ends in that call.
-- This plugin has to as well, and in more places than is obvious, because it
-- takes over `onShowHighlightMenu` - the very dialog whose `tap_close_callback`
-- would otherwise do the clearing never opens.
--
-- A selection left behind is not only a highlight nobody asked for: `hold_pos`
-- outlives it, and `ReaderHighlight:onTap` reads a tap while `hold_pos` is set
-- as a tap ending a long press, so it hands every later tap back to
-- `onHoldRelease`. Taps stop turning pages and start replaying the last
-- translation instead, for as long as the document stays open.
--
-- **Identity, not `highlight.highlight_dialog`.** Reading that field as "a menu
-- is open, it will clear this" is what core's own translation does, and it is
-- safe there only because that path runs with the menu still open underneath.
-- Nothing nils it when the reader taps the menu away - `ButtonDialog:onClose`
-- runs `tap_close_callback` and closes the widget, and the field goes on
-- pointing at it - so a plugin that trusts it stops clearing anything at all
-- after the first dismissed selection menu.
--
-- @tparam table highlight the ReaderHighlight instance
-- @tparam[opt] table selection the selection this call is about; when given,
-- nothing is cleared unless it is still the one on screen
function OfflineTranslate:releaseSelection(highlight, selection)
    if not highlight or type(highlight.clear) ~= "function" then
        return
    end
    -- A selection made since is somebody else's, and clearing it would wipe a
    -- highlight the reader is in the middle of.
    if selection ~= nil and highlight.selected_text ~= selection then
        return
    end
    highlight:clear()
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
    -- Held so that every way out of here can hand the selection back, and so
    -- that one made in the meantime is never mistaken for it. See
    -- `releaseSelection` for what a selection nobody hands back does to taps.
    local selection = highlight and highlight.selected_text
    -- Where a failed translation leaves the reader. In auto mode the selection
    -- menu never opened and is still owed to them; otherwise it opened, closed
    -- keeping the selection for a translation that is not coming, and nothing
    -- else is going to take that selection back.
    local abandon = function()
        if auto then
            self:showSelectionMenu()
        else
            self:releaseSelection(highlight, selection)
        end
    end

    local length = selectionLength(text)
    if length > MAX_SELECTION_CHARS then
        UIManager:show(InfoMessage:new{
            text = T(_("The selection is too long: %1 characters, the limit is %2."),
                length, MAX_SELECTION_CHARS),
            icon = "notice-warning",
            -- Reachable from the selection menu only - auto mode hands a
            -- selection this long back to the menu instead of claiming it -
            -- and that menu has closed, keeping the selection for this.
            dismiss_callback = function()
                self:releaseSelection(highlight, selection)
            end,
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
            -- Which is what puts "Learned" under it: the reader is being shown
            -- something they have already been shown once.
            remembered = true,
            source_lang = source_lang,
            target_lang = target_lang,
        })
        return
    end

    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, translated, err = Trapper:dismissableRunInSubprocess(function()
            return Translator.translate(text, source_lang, target_lang)
        end, _("Translating…"))
        if not completed then
            -- Dismissed: the user knows what they gave up on. Not the selection
            -- menu, unlike a failure - a tap that says "stop" is answered with
            -- the page, not with a dialog - but the selection does have to go,
            -- the same way a cancelled dictionary lookup drops it
            -- (`ReaderDictionary:stardictLookup`, `lookupCancelled`).
            self:releaseSelection(highlight, selection)
            return
        end

        if not translated then
            self:showFailure({
                err = err,
                -- Offered once per attempt: a switch that still cannot reach a
                -- server must not send the reader round the same loop again.
                retry = not retried and function()
                    self:translateSelection(text, highlight, auto, true)
                end or nil,
                -- An error is not a reason to make the reader select the same
                -- words again, so in auto mode this leads to the menu that
                -- never opened rather than throwing the selection away.
                on_dismiss = abandon,
            })
            return
        end

        -- Kept here rather than inside the task: that ran in a fork, and
        -- anything it wrote died with it.
        Translator.remember(text, source_lang, target_lang, translated)
        -- A phrase just remembered is a phrase to underline, and it is on this
        -- page by definition. Drawn when the page next comes up, which is what
        -- closing the bubble does.
        self:refreshMarks()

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
-- The default address is the one both known servers use, so most installs never
-- need this. What it is for is the address typed one digit wrong, or a server
-- moved to another port: "cannot reach the server" is a useless thing to say
-- while that server is listening two ports away. It runs only after a failure -
-- no scanning at startup, no scanning in the background, loopback only.
--
-- Must run inside a `Trapper:wrap`: probing is a network call like any other,
-- and has to stay interruptible.
--
-- @tparam table opts err, retry, on_dismiss
function OfflineTranslate:showFailure(opts)
    local context = {
        endpoint = Config.getEndpoint(),
        source_lang = Config.get("source_lang"),
        target_lang = Config.get("target_lang"),
    }

    local found
    if opts.retry and opts.err == "unreachable" then
        local Trapper = require("ui/trapper")
        local completed
        completed, found = Trapper:dismissableRunInSubprocess(function()
            return Translator.detectServer()
        end, _("Looking for a translation server…"))
        if not completed then
            -- Dismissed before the reader was told anything, which leaves this
            -- the only exit from the failure: the caller has to hear about it
            -- the same way it would hear about a dismissed message.
            if opts.on_dismiss then
                opts.on_dismiss()
            end
            return
        end
    end

    if found then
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

    -- Nothing was found to offer, so this dialog is the whole answer the reader
    -- gets - and on a fresh install it is the first thing the plugin ever says.
    -- Naming the address is not enough there: what is missing is a server, and
    -- the message has to say so.
    local text = Errors.message(opts.err, context)
    local hint = Errors.hint(opts.err, context)
    if hint then
        text = text .. "\n\n" .. hint
    end
    UIManager:show(InfoMessage:new{
        text = text,
        icon = "notice-warning",
        dismiss_callback = opts.on_dismiss,
    })
end

--- Rows for a language picker: what the server offers, narrowed to what can be
-- picked without producing a pair it cannot translate.
--
-- A source has to be a language something can be translated *from*, and a
-- target has to be one the configured source reaches. A server that reports no
-- targets at all (LibreTranslate before 1.3) narrows nothing: unknown is not
-- the same answer as none, and hiding every language would be a worse mistake
-- than offering one pair too many.
--
-- @tparam table languages normalized list from the provider
-- @string setting `source_lang` or `target_lang`
-- @string source_lang the configured source, which is what narrows the targets
-- @treturn table list of `{code, name}`, in the order the server sent them
function OfflineTranslate.languageChoices(languages, setting, source_lang)
    local reachable
    if setting == "target_lang" then
        for _, language in ipairs(languages) do
            if language.code == source_lang and language.targets then
                reachable = {}
                for _, code in ipairs(language.targets) do
                    reachable[code] = true
                end
                break
            end
        end
    end

    local choices = {}
    for _, language in ipairs(languages) do
        local keep
        if setting == "target_lang" then
            -- No list to narrow by means the source is not one this server
            -- knows, or it does not report targets. Either way, guessing which
            -- targets are gone is not something this side can do.
            keep = reachable == nil or reachable[language.code] == true
        else
            keep = language.targets == nil or #language.targets > 0
        end
        if keep then
            choices[#choices + 1] = { code = language.code, name = language.name }
        end
    end
    return choices
end

--- Lets the reader pick one of the two languages, out of what the server says
-- it can do.
--
-- The list is fetched every time instead of being kept for the session: a
-- reader who opens this, does not find their language, downloads it in the
-- translation app and comes back has to see it appear. That is the whole reason
-- the list comes from the server rather than from a table in here.
--
-- Runs through Trapper like every other call, so a server that is not answering
-- cannot freeze the reader, and this is also the first place someone with
-- nothing configured lands - which is why a failure here can offer to go
-- looking for a server.
--
-- @string setting `source_lang` or `target_lang`
-- @tparam table touchmenu_instance menu to refresh once something is picked
-- @bool[opt] retried true when this run follows a server the plugin found
-- itself, so it does not go looking for another one
function OfflineTranslate:chooseLanguage(setting, touchmenu_instance, retried)
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, languages, err = Trapper:dismissableRunInSubprocess(function()
            return Translator.languages()
        end, _("Loading languages…"))
        if not completed then
            return -- dismissed: the reader knows what they gave up on
        end

        if not languages then
            self:showFailure({
                err = err,
                retry = not retried and function()
                    self:chooseLanguage(setting, touchmenu_instance, true)
                end or nil,
            })
            return
        end
        self:showLanguagePicker(setting, languages, touchmenu_instance)
    end)
end

--- The picker itself: one row per language, the current one in bold.
--
-- A Menu rather than a submenu of the settings menu, because the rows are not
-- known until the server has answered - and `sub_item_table_func` is called
-- while the menu is opening, which is no place for a network call. `ui/widget/
-- menu` is required here rather than at the top of the file for the same reason
-- Trapper is: it belongs to KOReader, so its search path stays valid, and a
-- reader who never opens this never loads it.
--
-- @string setting `source_lang` or `target_lang`
-- @tparam table languages normalized list from the provider
-- @tparam table touchmenu_instance menu to refresh once something is picked
function OfflineTranslate:showLanguagePicker(setting, languages, touchmenu_instance)
    local choices = OfflineTranslate.languageChoices(
        languages, setting, Config.get("source_lang"))
    if #choices == 0 then
        UIManager:show(InfoMessage:new{
            -- Both are reachable, and they call for different things: a server
            -- with no models at all needs one downloading, while a source that
            -- reaches nothing is a working server pointed the wrong way.
            text = setting == "target_lang"
                and T(_("This server cannot translate anything from %1."),
                    configuredLanguageLabel("source_lang"))
                or _("The translation server has no models installed."),
            icon = "notice-warning",
        })
        return
    end

    local current = Config.get(setting)
    local picked = false
    local items = {}
    for i, choice in ipairs(choices) do
        items[i] = {
            text = languageLabel(choice.code, choice.name),
            callback = function()
                Config.setLanguage(setting, choice.code, choice.name)
                picked = true
            end,
        }
        if choice.code == current then
            -- Menu shows this one in bold and opens on its page, so a list of
            -- fifty languages still starts at the one that is set.
            items.current = i
        end
    end

    local Menu = require("ui/widget/menu")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Screen = require("device").screen
    local menu = Menu:new{
        title = languageMenuText(setting),
        item_table = items,
        is_borderless = true,
        is_popout = false,
        single_line = true,
    }
    local container = CenterContainer:new{
        dimen = Screen:getSize(),
        covers_fullscreen = true, -- hint for UIManager:_repaint()
        menu,
    }
    menu.show_parent = container
    menu.close_callback = function()
        UIManager:close(container)
        -- The item that opened this still shows the language it had. Done after
        -- the picker is closed, and only when something was picked: doing it in
        -- the row's callback would repaint the menu underneath, and doing it
        -- unconditionally would cost a refresh for backing out.
        if picked and touchmenu_instance then
            touchmenu_instance:updateItems()
        end
        if picked then
            -- The pair decides which phrases are marked at all, so the page
            -- under this menu is about to be about a different set of them.
            self:refreshMarks()
        end
    end
    UIManager:show(container)
end

--- Shows a finished translation: in a bubble when there is room for one next to
-- the selection, in a modal when there is not.
--
-- Both ways out of the bubble matter. Closing it clears the selection, the same
-- rule the built-in translation follows; the button has to hand it back itself,
-- because `BubbleWidget:onButtonTap` deliberately does not run
-- `close_callback` - the way back to the selection menu is about that very
-- selection and must not clear it.
--
-- **What the one button says depends on how the reader got here.** In auto mode
-- the selection menu never opened and is still owed to them, and it is the way
-- to everything else selecting those words might have meant. Otherwise, a
-- translation that came back out of the cache is one they have looked up before,
-- and the answer to "again?" is the same everywhere else in this plugin:
-- "Learned". A translation made just now gets no button - being asked whether
-- you have learned a phrase in the same breath as being told what it means is
-- not a question anybody needs.
--
-- @tparam table opts text, translated, highlight, auto, remembered, source_lang,
-- target_lang
function OfflineTranslate:showTranslation(opts)
    local highlight = opts.highlight
    -- The selection this bubble is about, and the one it is allowed to clear.
    local selection = highlight and highlight.selected_text

    local button_text, button_callback
    if opts.auto then
        button_text = _("Selection menu")
        button_callback = function()
            self:showSelectionMenu()
        end
    elseif opts.remembered then
        button_text = _("Learned")
        button_callback = function()
            Translator.forget(opts.text, opts.source_lang, opts.target_lang)
            self:refreshMarks()
            -- Nothing else will: this exit skips `close_callback`, and a
            -- selection nobody hands back stops every later tap from turning
            -- the page. See `releaseSelection`. The repaint it ends in is also
            -- what takes the underline off the page.
            self:releaseSelection(highlight, selection)
        end
    end

    self:showResult({
        text = opts.text,
        translated = opts.translated,
        boxes = self:selectionBoxes(highlight),
        source_lang = opts.source_lang,
        target_lang = opts.target_lang,
        close_callback = function()
            -- Unless a new selection has started in the meantime: a bubble
            -- still open behind a newer one must not clear what the reader has
            -- just selected.
            self:releaseSelection(highlight, selection)
        end,
        button_text = button_text,
        button_callback = button_callback,
    })
end

--- A translation next to the text it belongs to: a bubble when there is room
-- for one, a modal when there is not.
--
-- Shared by both ways a reader gets here - finishing a translation, and tapping
-- a phrase that was translated once before - because the answer to "what does
-- this mean" should not depend on which of the two they did.
--
-- @tparam table opts text, translated, boxes, source_lang, target_lang,
-- close_callback, button_text, button_callback
function OfflineTranslate:showResult(opts)
    local bubble = opts.boxes and BubbleWidget:newIfItFits{
        text = opts.translated,
        boxes = opts.boxes,
        close_callback = opts.close_callback,
        button_text = opts.button_text,
        button_callback = opts.button_callback,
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
        buttons_table = opts.button_callback and {{
            {
                text = opts.button_text,
                callback = function()
                    -- Closed from the outside on purpose: TextViewer:onClose
                    -- would run close_callback, and for a selection that means
                    -- clearing it before the button has done its work.
                    UIManager:close(viewer)
                    opts.button_callback()
                end,
            },
        }} or nil,
        close_callback = opts.close_callback,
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
            -- The pair comes first: it is what a reader changes, while the
            -- provider and its address are plumbing that autodetection usually
            -- settles on its own.
            {
                text_func = function()
                    return languageMenuText("source_lang")
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    self:chooseLanguage("source_lang", touchmenu_instance)
                end,
            },
            {
                text_func = function()
                    return languageMenuText("target_lang")
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    self:chooseLanguage("target_lang", touchmenu_instance)
                end,
                separator = true,
            },
            {
                text_func = function()
                    return T(_("Server address: %1"), BD.ltr(Config.getEndpoint()))
                end,
                -- Long-press help stays for the reader who goes looking, but it
                -- cannot be the only place this is said: finding it means
                -- already suspecting it is there. The dialog carries the same
                -- sentence, in front of everyone who opens the address.
                help_text_func = addressHelp,
                callback = function()
                    self:editEndpoint()
                end,
            },
            {
                text_func = function()
                    return T(_("After dragging out a selection: %1"),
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
            },
            {
                text = _("Underline remembered phrases"),
                checked_func = function()
                    return Config.get("mark_remembered")
                end,
                -- Nothing to draw on outside the reader, and an option that
                -- does nothing is worse than no option.
                enabled_func = function()
                    return self.marks_widget ~= nil
                end,
                callback = function()
                    Config.set("mark_remembered", not Config.get("mark_remembered"))
                    -- The page is under the menu, so the marks appear or go
                    -- when it closes; nothing is worth a refresh behind it.
                    self:refreshMarks()
                end,
            },
            {
                -- A submenu where marking phrases is one line, because this one
                -- is four decisions rather than a switch: whether to mark words
                -- at all, how stubborn a word has to be, which ones are marked
                -- now, and where the first batch comes from.
                text = _("Words you looked up"),
                sub_item_table_func = function()
                    return self:genLookedUpItems()
                end,
                separator = true,
            },
            {
                text_func = function()
                    return T(_("Remembered translations (%1)"), Cache.count())
                end,
                enabled_func = function()
                    return Cache.count() > 0
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    -- Both items below and above count the entries in their own
                    -- labels, and forgetting a few is the point of opening this.
                    Remembered.show(function()
                        if touchmenu_instance then
                            touchmenu_instance:updateItems()
                        end
                        -- A phrase forgotten here stops being underlined, and
                        -- the page underneath is about to be repainted.
                        self:refreshMarks()
                    end)
                end,
            },
            {
                text = _("Export remembered translations"),
                -- No count of its own, unlike the two items around it. Theirs
                -- is the whole cache and this one writes a single language
                -- pair, so the number here would differ from the number above
                -- it - and counting a pair means walking every entry on every
                -- redraw of the menu, to print a figure that would read as
                -- entries having gone missing.
                enabled_func = function()
                    return Cache.count() > 0
                end,
                keep_menu_open = true,
                callback = function()
                    self:exportRemembered()
                end,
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

--- The submenu behind "Words you looked up".
--
-- The toggle is the only item that needs a page to draw on; the rest are about
-- the tally, which is worth looking at and clearing from the file manager too.
function OfflineTranslate:genLookedUpItems()
    return {
        {
            text = _("Underline them on the page"),
            checked_func = function()
                return Config.get("mark_looked_up")
            end,
            -- Nothing to draw on outside the reader, and an option that does
            -- nothing is worse than no option.
            enabled_func = function()
                return self.marks_widget ~= nil
            end,
            callback = function()
                Config.set("mark_looked_up", not Config.get("mark_looked_up"))
                self:refreshMarks()
            end,
            help_text = _("While this is off the plugin does not count what you look up at all."),
        },
        {
            text_func = function()
                return T(_("Underline after: %1"),
                    lookupThresholdName(Config.getLookupThreshold()))
            end,
            sub_item_table = self:genLookupThresholdItems(),
            separator = true,
        },
        {
            text_func = function()
                return T(_("Words underlined now (%1)"), markedWordCount())
            end,
            enabled_func = function()
                return markedWordCount() > 0
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                LookedUp.show(function()
                    if touchmenu_instance then
                        touchmenu_instance:updateItems()
                    end
                    self:refreshMarks()
                end)
            end,
        },
        {
            text = _("Import from KOReader's lookup history"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                self:importLookupHistory(touchmenu_instance)
            end,
            help_text = importHelp(),
        },
        {
            text_func = function()
                return T(_("Clear looked-up words (%1)"), Lookups.count())
            end,
            enabled_func = function()
                return Lookups.count() > 0
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                Lookups.clear()
                if touchmenu_instance then
                    touchmenu_instance:updateItems()
                end
                self:refreshMarks()
            end,
        },
    }
end

function OfflineTranslate:genLookupThresholdItems()
    local items = {}
    for i, threshold in ipairs(Config.getLookupThresholds()) do
        items[i] = {
            text = lookupThresholdName(threshold),
            radio = true,
            checked_func = function()
                return Config.getLookupThreshold() == threshold
            end,
            callback = function()
                Config.set("lookup_threshold", threshold)
                self:refreshMarks()
            end,
        }
    end
    return items
end

--- Reads KOReader's own lookup history into the tally, and says what happened.
--
-- Confirmed first, because it is not reversible in the way the reader would
-- expect: the words go in beside whatever is already there, and taking them out
-- again means the list, a row at a time. The language it will stamp them with is
-- in the question, since that is the part the plugin is guessing at.
function OfflineTranslate:importLookupHistory(touchmenu_instance)
    local lang = Config.get("source_lang")
    UIManager:show(ConfirmBox:new{
        text = T(_("Count every word in KOReader's lookup history as looked up in %1?"),
            languageLabel(lang, Config.getLanguageName(lang))),
        ok_text = _("Import"),
        ok_callback = function()
            local history = readLookupHistory()
            if not history then
                UIManager:show(InfoMessage:new{
                    text = _("KOReader has no lookup history to import."),
                })
                return
            end
            local added, counted = Lookups.import(history, lang)
            if touchmenu_instance then
                touchmenu_instance:updateItems()
            end
            self:refreshMarks()
            UIManager:show(InfoMessage:new{
                text = T(_("Imported %1 lookups of %2 new words."), counted, added),
            })
        end,
    })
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

--- Opens the address for editing, with the sentence explaining what that
-- address is above the field.
--
-- Built here rather than handed to `tap_input_func`, which is what this was:
-- `InputContainer:onInput` passes title, input, hint, type and buttons through
-- and drops everything else, so a description was not reachable that way. The
-- shape is the one core plugins use for the same job (`kosync.koplugin`), and
-- the menu still closes behind it, exactly as it did before.
function OfflineTranslate:editEndpoint()
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = _("Server address"),
        description = addressHelp(),
        input = Config.getEndpoint(),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("OK"),
                    is_enter_default = true,
                    callback = function()
                        local input = dialog:getInputText()
                        -- Closed first: what follows can be a warning about an
                        -- address off this device, and it must not come up
                        -- behind a keyboard.
                        UIManager:close(dialog)
                        self:setEndpoint(input)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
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
            icon = "notice-info",
        })
    end)
end

--- Text of the connection report for a server that answered. A server that did
-- not answer goes through `showFailure`, which can offer another one.
-- @tparam table info result of `Translator.testConnection`
-- @treturn string
function OfflineTranslate:connectionReport(info)
    local lines = {
        T(_("Connected to %1 at %2."), providerName(info.provider), BD.ltr(info.endpoint)),
    }
    if info.pair_supported == true then
        table.insert(lines, T(_("Model for translating from %1 to %2 is installed."),
            info.source_lang, info.target_lang))
    elseif info.pair_supported == false then
        table.insert(lines, T(_("No model installed for translating from %1 to %2."),
            info.source_lang, info.target_lang))
    end
    return table.concat(lines, "\n")
end

--- Writes what is remembered for the current pair to a file on the device.
--
-- The current pair, and the same rows the list shows: a deck of phrases running
-- in mixed directions is broken by definition, and an export that disagreed
-- with the list one tap away would be a second answer to the same question.
--
-- The path is in the message because a reader has no file manager in front of
-- them, and a file they cannot find is a file that was not written.
function OfflineTranslate:exportRemembered()
    local source_lang = Config.get("source_lang")
    local target_lang = Config.get("target_lang")
    local rows = Remembered.visible(Cache.list(), source_lang, target_lang)
    if #rows == 0 then
        -- Reachable with a cache that is not empty: everything in it belongs to
        -- another pair. That is a sentence the reader needs, not an empty file.
        UIManager:show(InfoMessage:new{
            text = T(_("No remembered translations from %1 to %2."), source_lang, target_lang),
            icon = "notice-warning",
        })
        return
    end

    local path = Export.path(source_lang, target_lang)
    local written, err = Export.write(path, Export.serialize(rows))
    if not written then
        logger.warn("offlinetranslate: could not write", path, "-", err)
        UIManager:show(InfoMessage:new{
            -- The reason comes from the operating system and is not translated.
            -- It is also the only thing telling a full device apart from a
            -- directory somebody deleted, which is why it is shown at all.
            text = T(_("Could not save %1."), BD.filepath(path)) .. (err and "\n" .. err or ""),
            icon = "notice-warning",
        })
        return
    end

    UIManager:show(InfoMessage:new{
        text = T(_("Saved %1 → %2 to:"), source_lang, target_lang) .. "\n" .. BD.filepath(path),
        icon = "notice-info",
    })
end

return OfflineTranslate
