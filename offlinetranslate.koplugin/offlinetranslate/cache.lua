--[[--
Translations already paid for, kept between sessions.

The point is not to save bandwidth - there is no network here - but the seconds
a local model takes on a phrase the reader has looked up before, and the battery
those seconds cost on a device that translates while it is in someone's hands.

Two decisions shape everything below:

**Nothing is written until it has to be.** A cache entry is worth nothing if it
is lost, which is exactly what makes it cheap: entries live in memory and reach
the disk when KOReader flushes its settings (closing a document, suspending) or
when the reader clears the cache. Writing the whole file on every translation
would rewrite a megabyte per phrase on a reader's flash storage, and buy nothing
but a shorter window of loss.

**A translation is only as good as the model that produced it, and the plugin
cannot tell when that changes.** The key holds the provider, the endpoint and
the language pair, which covers being pointed at a different server - but not a
server that quietly upgrades its models underneath. The LibreTranslate API
reports no engine, so there is nothing to compare against; an earlier design
dropped a server's entries when it reported a different engine, and it went out
with the contract that reported one. What is left is the honest answer: "Clear
remembered translations" in the menu, one tap, and it is written through
immediately.

@module offlinetranslate.cache
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local CACHE_FILE = DataStorage:getSettingsDir() .. "/offlinetranslate_cache.lua"

--- Entries kept before the least recently used one is dropped. Not a setting:
-- a number nobody can reason about is not worth a line in a menu.
local LIMIT = 5000

--- ...and this much text, whichever runs out first. A selection may be a
-- thousand characters, so the entry count alone would permit a ten-megabyte
-- file - and that file is rewritten whole every time the device suspends. Two
-- limits make the bound a real one instead of a guess about phrase length.
local BYTE_LIMIT = 2 * 1024 * 1024

--- Separates the parts of a key. A byte that cannot be typed keeps a text
-- ending in the separator from colliding with the next part; the key is never
-- split back apart, only looked up whole.
local SEPARATOR = "\0"

local Cache = {}

local store        -- LuaSettings, opened on first use
local entries      -- key -> {text, used}
local count        -- entries, counted rather than recomputed
local bytes        -- what those entries weigh, keys included
local clock        -- monotonic, orders entries by last use
local dirty        -- whether memory and disk disagree
local generation   -- bumped whenever *which* phrases are held changes

local function weigh(key, text)
    return #key + #text
end

--- Loads the file on first use. A cache that cannot be read is an empty cache,
-- never an error: LuaSettings already falls back to its backup and then to an
-- empty table, and there is nothing here worth stopping a translation for.
local function load()
    if entries then
        return
    end
    store = LuaSettings:open(CACHE_FILE)
    entries = store:readSetting("entries") or {}
    clock = tonumber(store:readSetting("clock")) or 0
    dirty = false
    -- Starts at one, not zero: anything caching a view of the cache can hold
    -- zero as "nothing seen yet" and never mistake it for a generation.
    generation = 1

    count, bytes = 0, 0
    for key, entry in pairs(entries) do
        if type(entry) == "table" and type(entry.text) == "string" then
            entry.used = tonumber(entry.used) or 0
            count = count + 1
            bytes = bytes + weigh(key, entry.text)
        else
            -- Nothing writes an entry like this, but a cache is never worth a
            -- crash: whatever cannot be read is simply not in the cache.
            entries[key] = nil
        end
    end
    -- A limit lowered between versions has to take effect on load, or a file
    -- written by the older one would never shrink.
    Cache.trim()
end

--- Text as it identifies a translation: leading and trailing whitespace gone,
-- runs of it collapsed. Two selections that differ only in how the line broke
-- are the same request.
local function normalize(text)
    return (text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

--- Key for one translation. The endpoint is part of it: two servers of the same
-- kind can hold different models, and the reader is the one who pointed the
-- plugin at each.
function Cache.key(provider, endpoint, source_lang, target_lang, text)
    return table.concat({
        provider, endpoint, source_lang, target_lang, normalize(text),
    }, SEPARATOR)
end

--- The parts a key was built from, or nil for anything that is not one.
--
-- Lookups never need this - the key is used whole. Listing does: the phrase a
-- reader recognizes is inside the key, and taking it from there is what lets
-- the list exist without adding a field to a file that is already written by
-- released versions.
--
-- Unambiguous because the text comes last and nothing before it can hold the
-- separator: four splits, and the rest is the phrase however much of the
-- separator-free world it contains. Plain `find` rather than a pattern - `%z`
-- is gone from Lua 5.4, and this has to keep parsing the same under whichever
-- interpreter runs the tests.
--
-- @string key from `Cache.key`
-- @treturn table|nil provider, endpoint, source_lang, target_lang, text
function Cache.parseKey(key)
    if type(key) ~= "string" then
        return nil
    end
    local parts, from = {}, 1
    for _ = 1, 4 do
        local at = key:find(SEPARATOR, from, true)
        if not at then
            return nil
        end
        parts[#parts + 1] = key:sub(from, at - 1)
        from = at + 1
    end
    return {
        provider = parts[1],
        endpoint = parts[2],
        source_lang = parts[3],
        target_lang = parts[4],
        text = key:sub(from),
    }
end

--- Drops the least recently used entry.
--
-- A scan rather than a linked list: at five thousand entries this is a fraction
-- of a millisecond, and it only runs when the cache is full. A list threaded
-- through a table that gets serialized to disk would be the more expensive
-- thing here, not the cheaper one.
local function evict()
    local oldest_key, oldest_used
    for key, entry in pairs(entries) do
        if not oldest_used or entry.used < oldest_used then
            oldest_key, oldest_used = key, entry.used
        end
    end
    if oldest_key then
        bytes = bytes - weigh(oldest_key, entries[oldest_key].text)
        entries[oldest_key] = nil
        count = count - 1
        dirty = true
        generation = generation + 1
    end
end

--- Drops entries until the cache is inside both limits.
function Cache.trim()
    while count > 0 and (count > LIMIT or bytes > BYTE_LIMIT) do
        evict()
    end
end

--- @treturn string|nil translation, nil when this one has not been seen
function Cache.get(key)
    load()
    local entry = entries[key]
    if not entry then
        return nil
    end
    -- Reading is what makes an entry recently used; without this the eviction
    -- order would be "oldest translation" rather than "least useful one".
    clock = clock + 1
    entry.used = clock
    dirty = true
    return entry.text
end

--- @string key from `Cache.key`
-- @string text translation to keep
function Cache.put(key, text)
    load()
    local entry = entries[key]
    if entry then
        if entry.text ~= text then
            bytes = bytes - #entry.text + #text
            entry.text = text
            generation = generation + 1
        end
    else
        entry = { text = text }
        entries[key] = entry
        count = count + 1
        bytes = bytes + weigh(key, text)
        generation = generation + 1
    end
    clock = clock + 1
    entry.used = clock
    dirty = true
    -- Trimmed after the insert, not before: the entry that just arrived is the
    -- most recently used one, so it is never the one that goes.
    Cache.trim()
end

--- @treturn int entries currently held
function Cache.count()
    load()
    return count
end

--- A number that changes whenever *which* phrases are held changes.
--
-- What it is for: anything that derives something expensive from the cache -
-- the index behind marking phrases on the page - needs to know when its view
-- has gone stale, and comparing whole tables would cost more than the work it
-- saves. Reading an entry does not count, because it changes the eviction order
-- and nothing about what is remembered.
--
-- @treturn int
function Cache.generation()
    load()
    return generation
end

--- Everything the cache holds, most recently used first.
--
-- Deliberately not built on `Cache.get`: reading an entry there is what marks it
-- recently used, and looking at a list must not decide what gets evicted next.
-- Someone scrolling through what they have collected would otherwise reorder
-- the whole cache by doing nothing.
--
-- @treturn table list of {key, provider, endpoint, source_lang, target_lang,
-- text, translated, used}
function Cache.list()
    load()
    local list = {}
    for key, entry in pairs(entries) do
        local parts = Cache.parseKey(key)
        if parts then
            parts.key = key
            parts.translated = entry.text
            parts.used = entry.used
            list[#list + 1] = parts
        end
    end
    -- The key breaks ties so the order is total: `pairs` hands entries over in
    -- whatever order the table feels like, and a list that reshuffles rows that
    -- compare equal would move them under a reader's finger between openings.
    table.sort(list, function(a, b)
        if a.used ~= b.used then
            return a.used > b.used
        end
        return a.key < b.key
    end)
    return list
end

--- Forgets one entry.
--
-- Not written through, unlike `Cache.clear`: entries are forgotten one after
-- another from a list, and rewriting a two-megabyte file per row is exactly the
-- cost this module is built to avoid. The list flushes once, when it closes.
--
-- @string key from `Cache.key`
-- @treturn bool whether there was anything to forget
function Cache.remove(key)
    load()
    local entry = entries[key]
    if not entry then
        return false
    end
    bytes = bytes - weigh(key, entry.text)
    entries[key] = nil
    count = count - 1
    dirty = true
    generation = generation + 1
    return true
end

--- Empties the cache, on disk as well as in memory.
--
-- Written through immediately, unlike everything else here: someone who clears
-- a cache means now, and the reasons for clearing one include not wanting its
-- contents on the device any more.
function Cache.clear()
    load()
    entries, count, bytes = {}, 0, 0
    dirty = true
    generation = generation + 1
    Cache.flush()
end

--- Writes the cache out, if there is anything to write.
function Cache.flush()
    if not entries or not dirty then
        return
    end
    store:saveSetting("entries", entries)
    store:saveSetting("clock", clock)
    store:flush()
    dirty = false
end

return Cache
