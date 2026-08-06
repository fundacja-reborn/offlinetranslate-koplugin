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
local T = require("ffi/util").template
local Cache = require("offlinetranslate/cache")
local _ = require("offlinetranslate/i18n")

local Remembered = {}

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

    -- Rebuilt rather than patched: a forgotten row changes which rows share a
    -- language pair, and that decides whether any of them shows one at all.
    local function refresh()
        -- The page the reader is on, not the row they tapped: the rows below it
        -- have moved up by one, and landing back where they were looking is the
        -- only answer that stays true whichever row went.
        local first_on_page = (menu.page - 1) * menu.perpage + 1
        menu:switchItemTable(nil, Remembered.rows(Cache.list()), first_on_page)
    end

    menu = Menu:new{
        title = _("Remembered translations"),
        item_table = Remembered.rows(Cache.list()),
        is_borderless = true,
        is_popout = false,
        single_line = true,
        -- Overridden on the instance, the way KOReader's own lists do it
        -- (frontend/apps/filemanager/filemanagersetdefaults.lua,
        -- plugins/archiveviewer.koplugin): the default closes the menu on every
        -- selection, and here a selection is a look at one row out of many.
        onMenuSelect = function(_this, item)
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
