--[[--
The words the plugin is underlining, and the only place one can be dropped
without opening its definition.

Sibling of `remembered.lua`, and deliberately the same shape: the two lists are
read for the same reason, which is to look over what you keep having to check
and take off the ones you have stopped needing. What differs is what a row is.
A phrase carries its translation, so opening one is worth a window. A word
carries a number - how many times it defeated the reader - and that fits on the
row itself, so opening one only ever leads to the one decision there is.

**Only the words that are actually underlined.** The tally counts every lookup
from the first, whatever the threshold is set to, so that raising and lowering
it costs nothing. Showing all of that here would list words the reader has
never seen marked and cannot make sense of. What the list shows is what the
page shows.

@module offlinetranslate.lookedup
--]]--

local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local T = ffiUtil.template
local Config = require("offlinetranslate/config")
local Lookups = require("offlinetranslate/lookups")
local _ = require("offlinetranslate/i18n")

local LookedUp = {}

--- Words to show, in the order to show them.
--
-- Alphabetical through `strcoll` for the reason `remembered.lua` gives: Lua's
-- `<` compares bytes, which files "Śmierć" after "Zamek" and every capital
-- before every lower-case letter. This list is read to be paged through, so the
-- order has to be the one the reader's alphabet has.
--
-- @tparam table list from `Lookups.list`
-- @string lang configured source language
-- @bool[opt] show_all every language rather than the configured one
-- @treturn table entries to show
-- @treturn int how many were left out
function LookedUp.visible(list, lang, show_all)
    local shown = {}
    for _, entry in ipairs(list) do
        if show_all or entry.lang == lang then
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
        -- Two words the locale calls equal still need one fixed order, or they
        -- would swap places between openings.
        return a.key < b.key
    end)
    return shown, #list - #shown
end

--- Menu rows for a list of words, in the order they were given.
--
-- The count goes in the column KOReader puts on the right of a row, where it
-- reads as what it is without a word of explanation. The language appears there
-- instead when the list holds more than one, because then it is the thing that
-- tells two identical-looking rows apart - "to" the English word and "to" the
-- Polish one are different entries with nothing else to distinguish them.
--
-- Pure, and separate from the widget for that reason.
--
-- @tparam table list from `Lookups.list`
-- @treturn table Menu item_table
function LookedUp.rows(list)
    local lang, mixed
    for _, entry in ipairs(list) do
        if not lang then
            lang = entry.lang
        elseif entry.lang ~= lang then
            mixed = true
            break
        end
    end

    local rows = {}
    for i, entry in ipairs(list) do
        rows[i] = {
            text = entry.text,
            mandatory = mixed and entry.lang or tostring(entry.count),
            entry = entry,
        }
    end
    return rows
end

--- Asks about one word, with the only thing there is to do to it.
--
-- A button dialog rather than the window a remembered phrase opens: there is
-- nothing to read here. The reader already sees the word and its count on the
-- row they tapped, and what they came for is the one decision.
--
-- The button says "Learned" for the reason it says it everywhere else in this
-- plugin: forgetting is the plugin's bookkeeping, while what the reader is
-- doing is saying they are done with this one.
local function askAbout(entry, on_forget)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    dialog = ButtonDialog:new{
        title = entry.text,
        title_align = "center",
        buttons = {{
            {
                text = T(_("Learned (looked up %1 times)"), entry.count),
                callback = function()
                    UIManager:close(dialog)
                    on_forget()
                end,
            },
        }},
    }
    UIManager:show(dialog)
end

--- Opens the list.
--
-- Nothing reaches the disk while rows are being dropped, only when the list
-- closes, for the reason `remembered.lua` gives: the file is rewritten whole.
--
-- @tparam[opt] function on_close called after the list is gone
function LookedUp.show(on_close)
    local Menu = require("ui/widget/menu")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Screen = require("device").screen

    local menu, container
    local show_all = false

    local function build()
        local lang = Config.get("source_lang")
        local shown, hidden = LookedUp.visible(
            Lookups.list(Config.getLookupThreshold()), lang, show_all)
        local rows = LookedUp.rows(shown)
        if hidden > 0 then
            rows[#rows + 1] = {
                text = T(_("Show all languages (%1 more)"), hidden),
                show_all_row = true,
            }
        end
        local subtitle = show_all and _("All languages") or lang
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
        title = _("Words you looked up"),
        subtitle = subtitle,
        item_table = rows,
        is_borderless = true,
        is_popout = false,
        single_line = true,
        onMenuSelect = function(_this, item)
            if item.show_all_row then
                show_all = true
                refresh(true)
                return true
            end
            askAbout(item.entry, function()
                Lookups.remove(item.entry.key)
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
        Lookups.flush()
        if on_close then
            on_close()
        end
    end
    UIManager:show(container)
end

return LookedUp
