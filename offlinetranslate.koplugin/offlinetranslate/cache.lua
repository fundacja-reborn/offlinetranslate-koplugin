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

**A translation is only valid for the model that produced it.** The engine and
its version do not sit in the key (they are not known until a server answers,
which is after a lookup has to happen); instead a server reporting a different
engine than last time drops that provider's entries. Same guarantee, and the
lookup stays a plain table read - see `Cache.noteEngine`.

@module offlinetranslate.cache
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local logger = require("logger")

local CACHE_FILE = DataStorage:getSettingsDir() .. "/offlinetranslate_cache.lua"

--- Entries kept before the least recently used one is dropped. Not a setting:
-- a number nobody can reason about is not worth a line in a menu.
local LIMIT = 5000

--- ...and this much text, whichever runs out first. A selection may be a
-- thousand characters, so the entry count alone would permit a ten-megabyte
-- file - and that file is rewritten whole every time the device suspends. Two
-- limits make the bound a real one instead of a guess about phrase length.
local BYTE_LIMIT = 2 * 1024 * 1024

--- Separates the parts of a key. A byte that cannot be typed keeps the parts
-- from running into each other; the key is never split back apart, only matched
-- by its provider prefix.
local SEPARATOR = "\0"

local Cache = {}

local store        -- LuaSettings, opened on first use
local entries      -- key -> {text, used}
local engines      -- "provider endpoint" -> "engine version"
local count        -- entries, counted rather than recomputed
local bytes        -- what those entries weigh, keys included
local clock        -- monotonic, orders entries by last use
local dirty        -- whether memory and disk disagree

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
    engines = store:readSetting("engines") or {}
    clock = tonumber(store:readSetting("clock")) or 0
    dirty = false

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
        bytes = bytes - #entry.text + #text
        entry.text = text
    else
        entry = { text = text }
        entries[key] = entry
        count = count + 1
        bytes = bytes + weigh(key, text)
    end
    clock = clock + 1
    entry.used = clock
    dirty = true
    -- Trimmed after the insert, not before: the entry that just arrived is the
    -- most recently used one, so it is never the one that goes.
    Cache.trim()
end

--- Remembers what engine a server reported, and drops what an older one
-- produced.
--
-- This is the answer to a model being replaced under the plugin's feet: a
-- companion app that swaps in a new model reports a new engine or version, and
-- everything it translated before stops being served. Nothing happens on the
-- usual path, where the report matches what was stored.
--
-- @string provider provider id
-- @string endpoint address that answered
-- @string|nil engine as reported by the server, nil when it names none
-- @string|nil version
function Cache.noteEngine(provider, endpoint, engine, version)
    if not engine then
        -- A provider that names no engine (LibreTranslate does not) has nothing
        -- to compare, and inventing a tag would drop the cache on every run.
        return
    end
    load()
    local key = provider .. SEPARATOR .. endpoint
    local tag = engine .. " " .. (version or "")
    if engines[key] == tag then
        return
    end
    if engines[key] then
        logger.info("offlinetranslate: engine changed to", tag, "- dropping cached translations")
        Cache.forgetProvider(provider)
    end
    engines[key] = tag
    dirty = true
end

--- Drops every entry made against one provider, leaving the others alone.
function Cache.forgetProvider(provider)
    load()
    local prefix = provider .. SEPARATOR
    for key, entry in pairs(entries) do
        if key:sub(1, #prefix) == prefix then
            bytes = bytes - weigh(key, entry.text)
            entries[key] = nil
            count = count - 1
        end
    end
    dirty = true
end

--- @treturn int entries currently held
function Cache.count()
    load()
    return count
end

--- Empties the cache, on disk as well as in memory.
--
-- Written through immediately, unlike everything else here: someone who clears
-- a cache means now, and the reasons for clearing one include not wanting its
-- contents on the device any more.
function Cache.clear()
    load()
    entries, engines, count, bytes = {}, {}, 0, 0
    dirty = true
    Cache.flush()
end

--- Writes the cache out, if there is anything to write.
function Cache.flush()
    if not entries or not dirty then
        return
    end
    store:saveSetting("entries", entries)
    store:saveSetting("engines", engines)
    store:saveSetting("clock", clock)
    store:flush()
    dirty = false
end

return Cache
