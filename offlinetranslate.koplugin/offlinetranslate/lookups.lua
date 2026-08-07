--[[--
Words the reader has looked up in a dictionary, and how many times.

The plugin does not translate single words - those belong to the built-in
dictionaries, and taking them would change a path readers already rely on. But
marking a word on the page needs no translation, only the knowledge that it has
been looked up before, and KOReader announces every lookup it makes
(`ReaderDictionary:stardictLookup` fires `WordLookedUp`). So this module is a
tally, not a cache: nothing here is ever shown as an answer to anything.

**Counted, not just remembered.** A word looked up once is curiosity; a word
looked up three times is a word that keeps defeating the reader, and that is the
one worth a mark on the page. The threshold is the reader's to set, so every
lookup is counted from the first one whatever the threshold currently is -
raising it hides marks, lowering it brings them straight back, and neither
touches the file.

**Nothing is counted unless the feature is on.** A tally of everything a reader
has ever looked up is not something to collect against the day they might want
it, in a plugin whose first priority is that nothing leaves the device and its
second is that nobody who ignores it can tell it is there.

Separate from `cache.lua` on purpose. The shapes rhyme, but a translation and a
tally have different lifetimes, different actions on them, and only one of them
belongs in the list of remembered translations or in an export.

@module offlinetranslate.lookups
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local util = require("util")

local LOOKUPS_FILE = DataStorage:getSettingsDir() .. "/offlinetranslate_lookups.lua"

--- Words kept before the least recently looked-up one is dropped. Generous
-- because a word costs a few dozen bytes where a phrase costs hundreds, and a
-- reader who has looked up twenty thousand words has earned the file.
local LIMIT = 20000

--- Same separator, and the same reason, as `cache.lua`: a byte nobody can type,
-- so a language code can never run into the word after it.
local SEPARATOR = "\0"

local Lookups = {}

local store        -- LuaSettings, opened on first use
local entries      -- key -> {text, count, used}
local count        -- entries, counted rather than recomputed
local clock        -- monotonic, orders entries by last lookup
local dirty        -- whether memory and disk disagree
local generation   -- bumped whenever *which* words are held changes

--- A word as both the page and this file spell it: lower case, no surrounding
-- whitespace. `util.stringLower` rather than `string.lower`, which only knows
-- ASCII - the words this plugin deals with are the ones that are not English.
function Lookups.normalize(word)
    return (util.stringLower(word):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

--- Key for one word in one language.
function Lookups.key(lang, word)
    return lang .. SEPARATOR .. Lookups.normalize(word)
end

--- The parts a key was built from, or nil for anything that is not one.
function Lookups.parseKey(key)
    if type(key) ~= "string" then
        return nil
    end
    local at = key:find(SEPARATOR, 1, true)
    if not at then
        return nil
    end
    return { lang = key:sub(1, at - 1), word = key:sub(at + 1) }
end

--- Loads the file on first use. A tally that cannot be read is an empty tally,
-- never an error: there is nothing here worth stopping a page turn for.
local function load()
    if entries then
        return
    end
    store = LuaSettings:open(LOOKUPS_FILE)
    entries = store:readSetting("entries") or {}
    clock = tonumber(store:readSetting("clock")) or 0
    dirty = false
    -- Starts at one for the same reason as the cache's: zero means "nothing
    -- seen yet" to anything caching a view of this.
    generation = 1

    count = 0
    for key, entry in pairs(entries) do
        if type(entry) == "table" and type(entry.text) == "string" then
            entry.count = tonumber(entry.count) or 1
            entry.used = tonumber(entry.used) or 0
            count = count + 1
        else
            entries[key] = nil
        end
    end
    Lookups.trim()
end

--- Drops the word looked up longest ago.
local function evict()
    local oldest_key, oldest_used
    for key, entry in pairs(entries) do
        if not oldest_used or entry.used < oldest_used then
            oldest_key, oldest_used = key, entry.used
        end
    end
    if oldest_key then
        entries[oldest_key] = nil
        count = count - 1
        dirty = true
        generation = generation + 1
    end
end

--- Drops words until the tally is inside its limit.
function Lookups.trim()
    while count > LIMIT do
        evict()
    end
end

--- Counts one lookup of one word.
--
-- @string lang language the word was read in
-- @string word as the reader looked it up
-- @treturn int how many times it has now been looked up
function Lookups.record(lang, word)
    load()
    local key = Lookups.key(lang, word)
    local entry = entries[key]
    if entry then
        entry.count = entry.count + 1
    else
        -- The word is kept as it was looked up rather than folded: it is shown
        -- in a list, and "Śmierć" reads better there than "śmierć". Matching
        -- never uses this field.
        entry = { text = word, count = 1 }
        entries[key] = entry
        count = count + 1
        -- A new word changes which words are held; a repeat of a known one
        -- changes only its count - but the count is what decides whether it is
        -- marked, so both have to invalidate an index built from this.
    end
    generation = generation + 1
    clock = clock + 1
    entry.used = clock
    dirty = true
    Lookups.trim()
    return entry.count
end

--- @treturn int words currently held, whatever their count
function Lookups.count()
    load()
    return count
end

--- Words looked up at least this many times, which is how many are underlined.
--
-- Counted rather than taken from `Lookups.list`, because this is asked by menu
-- labels: two of them, redrawn every time the menu is opened or an item is
-- tapped, and building and sorting a list of thousands of words to print one
-- number would be the most expensive thing in the menu.
--
-- @int min_count
-- @treturn int
function Lookups.countAtLeast(min_count)
    load()
    local n = 0
    for _, entry in pairs(entries) do
        if entry.count >= min_count then
            n = n + 1
        end
    end
    return n
end

--- A number that changes whenever the tally does. Same contract as
-- `Cache.generation`, and read by the same index.
-- @treturn int
function Lookups.generation()
    load()
    return generation
end

--- Everything the tally holds, most recently looked up first.
--
-- @tparam[opt] int min_count words looked up at least this many times
-- @treturn table list of {key, lang, text, count, used}
function Lookups.list(min_count)
    load()
    min_count = min_count or 1
    local list = {}
    for key, entry in pairs(entries) do
        local parts = Lookups.parseKey(key)
        if parts and entry.count >= min_count then
            list[#list + 1] = {
                key = key,
                lang = parts.lang,
                text = entry.text,
                count = entry.count,
                used = entry.used,
            }
        end
    end
    -- The key breaks ties so the order is total, the way `Cache.list` does it:
    -- `pairs` is free to reshuffle rows that compare equal, and a list that
    -- moves under a reader's finger between openings is worse than any order.
    table.sort(list, function(a, b)
        if a.used ~= b.used then
            return a.used > b.used
        end
        return a.key < b.key
    end)
    return list
end

--- Forgets one word. Not written through: words are forgotten one after another
-- from a list, which flushes once when it closes.
-- @treturn bool whether there was anything to forget
function Lookups.remove(key)
    load()
    if not entries[key] then
        return false
    end
    entries[key] = nil
    count = count - 1
    dirty = true
    generation = generation + 1
    return true
end

--- Empties the tally, on disk as well as in memory. Written through: someone
-- clearing a record of what they have been reading means now.
function Lookups.clear()
    load()
    entries, count = {}, 0
    dirty = true
    generation = generation + 1
    Lookups.flush()
end

--- Takes over KOReader's own record of what has been looked up.
--
-- The reader has a history of dictionary lookups going back to whenever they
-- installed KOReader (`lookup_history.lua`, written by `ReaderDictionary`), and
-- with a threshold of two the feature has nothing to show until they have
-- looked the same word up twice *since turning it on*. Without this it looks
-- broken for a fortnight.
--
-- **The language is a guess, and that is why this is a menu item rather than
-- something that happens at startup.** KOReader records the word and the book
-- title, not the language, so everything imported is stamped with the language
-- the plugin is configured to read now. Somebody who reads in two languages
-- gets the wrong stamp on half of it, which is why the reader chooses the
-- moment - and why the list this feeds can be cleared a row at a time.
--
-- Counts are what the history actually says: a word looked up four times over
-- two years arrives with four, and crosses any threshold immediately.
--
-- @tparam table history from `lookup_history:readSetting("lookup_history")`
-- @string lang language to stamp the words with
-- @treturn int words that were not already held
-- @treturn int lookups counted, including those of words already held
function Lookups.import(history, lang)
    load()
    local added, counted = 0, 0
    for _, item in ipairs(history or {}) do
        local word = type(item) == "table" and item.word
        if type(word) == "string" and word ~= "" then
            local key = Lookups.key(lang, word)
            local entry = entries[key]
            if not entry then
                entry = { text = word, count = 0 }
                entries[key] = entry
                count = count + 1
                added = added + 1
            end
            entry.count = entry.count + 1
            counted = counted + 1
            -- Ordered by the history's own order rather than by its
            -- timestamps: an entry with no time would otherwise sort as the
            -- oldest thing in the file and be the first evicted.
            clock = clock + 1
            entry.used = clock
        end
    end
    if counted > 0 then
        dirty = true
        generation = generation + 1
        Lookups.trim()
        -- Written through, unlike a single lookup: this is a deliberate act
        -- with a number reported back, and losing it to a crash would leave
        -- the reader unable to tell whether it had happened.
        Lookups.flush()
    end
    return added, counted
end

--- Writes the tally out, if there is anything to write.
function Lookups.flush()
    if not entries or not dirty then
        return
    end
    store:saveSetting("entries", entries)
    store:saveSetting("clock", clock)
    store:flush()
    dirty = false
end

return Lookups
