--[[--
The translations the plugin has remembered, and the only place they can be
forgotten one at a time.

The cache exists to save a local model the seconds it would spend translating a
phrase twice. The same entries are also a record of what a reader kept having to
look up, and for someone reading in order to learn a language, deleting one is
the act of saying "I know this one now". The menu already had "Clear remembered
translations", which is the wrong instrument for that: it is all or nothing.

Rows carry the source phrase alone. The translation is one tap away, which keeps
a row readable on a narrow screen - a phrase and its translation on one line
would be truncated to neither - and makes the list usable as a self-test, which
is the whole reason someone would page through it.

@module offlinetranslate.remembered
--]]--

local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local T = ffiUtil.template
local Cache = require("offlinetranslate/cache")
local Config = require("offlinetranslate/config")
local _ = require("offlinetranslate/i18n")

local Remembered = {}

--- Entries to show, in the order to show them.
--
-- Two things happen to what the cache hands over, and both come from what this
-- list is actually read for: reviewing and pruning, not seeing what happened
-- last.
--
-- **Only the pair being read.** Someone working through an English novel has no
-- use for the Polish sentences they translated in another book last month, and
-- with a few dozen entries those are what fills the screen.
--
-- **Alphabetical, through `strcoll`.** Lua's `<` compares bytes, which would
-- file "Śmierć" after "Zamek" and every capital letter before every lower-case
-- one. `strcoll` is the collation KOReader sorts its own lists with
-- (`ui/widget/booklist.lua`).
--
-- Nothing is thrown away, only hidden, and the caller is told how much: this
-- list is the only place a single entry can be deleted, and entries from a pair
-- the reader has moved on from are precisely the ones worth deleting.
--
-- @tparam table list from `Cache.list`
-- @string source_lang configured source
-- @string target_lang configured target
-- @bool[opt] show_all every pair rather than the configured one
-- @treturn table entries to show
-- @treturn int how many were left out
function Remembered.visible(list, source_lang, target_lang, show_all)
    local shown = {}
    for _, entry in ipairs(list) do
        if show_all or (entry.source_lang == source_lang
            and entry.target_lang == target_lang) then
            shown[#shown + 1] = entry
        end
    end
    table.sort(shown, function(a, b)
        if ffiUtil.strcoll(a.text, b.text) then
            return true
        end
        if ffiUtil.strcoll(b.text, a.text) then
            return false
        end
        -- Two phrases the locale calls equal still need one fixed order, or
        -- they would swap places between openings.
        return a.key < b.key
    end)
    return shown, #list - #shown
end

--- How a language pair reads next to a phrase.
local function pairLabel(entry)
    return entry.source_lang .. " → " .. entry.target_lang
end

--- Menu rows for a list of cache entries, in the order they were given.
--
-- The language pair appears only when the list actually holds more than one:
-- for the reader who has translated everything from English into Polish it is
-- the same six characters on every row, which is noise standing where a long
-- phrase would otherwise be shown.
--
-- Pure, and separate from the widget for that reason: this is the part worth a
-- test, while what a Menu does with the rows is what a smoke test is for.
--
-- @tparam table list from `Cache.list`
-- @treturn table Menu item_table
function Remembered.rows(list)
    local pair, mixed
    for _, entry in ipairs(list) do
        local this_pair = pairLabel(entry)
        if not pair then
            pair = this_pair
        elseif this_pair ~= pair then
            mixed = true
            break
        end
    end

    local rows = {}
    for i, entry in ipairs(list) do
        rows[i] = {
            text = entry.text,
            mandatory = mixed and pairLabel(entry) or nil,
            entry = entry,
        }
    end
    return rows
end

--- Shows one remembered translation, with the way to forget it.
--
-- Same shape as the modal a fresh translation falls back to when no bubble
-- fits: the translation first, the phrase it came from below it. A reader
-- opening a row is answering their own question, so the answer goes on top.
--
-- The button says "Learned", not "Forget". Forgetting is what the plugin does;
-- what the reader is doing is declaring they no longer need this one, which is
-- the whole point of reading in a language you are still learning. The plugin's
-- bookkeeping is not what a button should be named after.
--
-- @tparam table entry from `Cache.list`
-- @tparam function on_forget called after the reader said they know this one
local function showEntry(entry, on_forget)
    -- Required here rather than at the top of the file: it belongs to KOReader,
    -- so its search path stays valid, and a reader who never opens the list
    -- never loads it. (Modules of this plugin cannot be required this way -
    -- PluginLoader restores package.path right after loading.)
    local TextViewer = require("ui/widget/textviewer")
    local viewer
    viewer = TextViewer:new{
        title = T(_("Translation (%1 → %2)"), entry.source_lang, entry.target_lang),
        text = entry.translated .. "\n\n" .. _("Original:") .. "\n" .. entry.text,
        text_type = "lookup",
        add_default_buttons = true,
        buttons_table = {{
            {
                text = _("Learned"),
                callback = function()
                    UIManager:close(viewer)
                    on_forget()
                end,
            },
        }},
    }
    UIManager:show(viewer)
end

--- Opens the list.
--
-- Nothing reaches the disk while rows are being deleted, only when the list
-- closes: the file is rewritten whole, and a reader clearing out twenty phrases
-- would otherwise pay for twenty rewrites of up to two megabytes on a reader's
-- flash storage. Closing is also the moment the caller has to hear about it,
-- because the menu behind this one counts the entries in its own labels.
--
-- @tparam[opt] function on_close called after the list is gone
function Remembered.show(on_close)
    local Menu = require("ui/widget/menu")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Screen = require("device").screen

    local menu, container
    local show_all = false

    -- Rebuilt rather than patched: a forgotten row changes which rows share a
    -- language pair, and that decides whether any of them shows one at all.
    local function build()
        local source_lang = Config.get("source_lang")
        local target_lang = Config.get("target_lang")
        local shown, hidden = Remembered.visible(
            Cache.list(), source_lang, target_lang, show_all)
        local rows = Remembered.rows(shown)
        -- A row rather than a button in the title bar: it says what it does and
        -- how much there is, and it only exists when there is something to say.
        if hidden > 0 then
            rows[#rows + 1] = {
                text = T(_("Show all language pairs (%1 more)"), hidden),
                show_all_row = true,
            }
        end
        local subtitle = show_all and _("All language pairs")
            or T("%1 → %2", source_lang, target_lang)
        return rows, subtitle
    end

    local function refresh(to_first_page)
        local rows, subtitle = build()
        -- The page the reader is on, not the row they tapped: the rows below it
        -- have moved up by one, and landing back where they were looking is the
        -- only answer that stays true whichever row went.
        local landing = to_first_page and 1 or (menu.page - 1) * menu.perpage + 1
        menu:switchItemTable(nil, rows, landing, nil, subtitle)
    end

    local rows, subtitle = build()
    menu = Menu:new{
        title = _("Remembered translations"),
        subtitle = subtitle,
        item_table = rows,
        is_borderless = true,
        is_popout = false,
        single_line = true,
        -- Overridden on the instance, the way KOReader's own lists do it
        -- (frontend/apps/filemanager/filemanagersetdefaults.lua,
        -- plugins/archiveviewer.koplugin): the default closes the menu on every
        -- selection, and here a selection is a look at one row out of many.
        onMenuSelect = function(_this, item)
            if item.show_all_row then
                -- Back to the top: the list the reader is now looking at is a
                -- different list, not the same one further down.
                show_all = true
                refresh(true)
                return true
            end
            showEntry(item.entry, function()
                Cache.remove(item.entry.key)
                refresh()
            end)
            return true
        end,
    }
    container = CenterContainer:new{
        dimen = Screen:getSize(),
        covers_fullscreen = true, -- hint for UIManager:_repaint()
        menu,
    }
    menu.show_parent = container
    menu.close_callback = function()
        UIManager:close(container)
        Cache.flush()
        if on_close then
            on_close()
        end
    end
    UIManager:show(container)
end

return Remembered
