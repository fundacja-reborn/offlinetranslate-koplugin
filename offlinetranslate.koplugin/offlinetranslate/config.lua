--[[--
Plugin settings: built-in defaults plus whatever the user changed.

The settings file lives in `DataStorage:getSettingsDir()` rather than in the
plugin directory, so it survives a plugin update. A missing or corrupt file is
never a reason for the plugin not to work: LuaSettings degrades to an empty
table and every read here falls back to a default.

@module offlinetranslate.config
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local logger = require("logger")

local SETTINGS_FILE = DataStorage:getSettingsDir() .. "/offlinetranslate.lua"

--- Provider ids, in menu order. One today; the registry holding the
-- implementations comes with the provider layer, and what belongs here is their
-- settings side - which one is selected, and where each one listens. Both stay
-- plural because a second contract costs a file and an id, and the alternative
-- is unpicking the provider layer now and rebuilding it later.
local PROVIDERS = { "libretranslate" }

-- Per provider on purpose. With one shared address field, switching providers
-- would keep pointing at the previous port, and the failure would read as
-- "the server is down" instead of "wrong port".
local DEFAULT_ENDPOINTS = {
    libretranslate = "http://127.0.0.1:5000",
}

--- Steps offered for how many lookups make a word worth underlining. Four of
-- them, not a number the reader types: the interesting range is small, and the
-- difference between three and four is not something anybody can hold an
-- opinion about, while the difference between "every word" and "only the
-- stubborn ones" is the whole choice.
local LOOKUP_THRESHOLDS = { 1, 2, 3, 5 }

local DEFAULTS = {
    -- The one contract every local translation server speaks: the Translator
    -- app (F-Droid, dev.davidv.translator) serves it on 127.0.0.1:5000, which
    -- is also where a LibreTranslate container listens during development. So
    -- a fresh install points at an address that has something behind it on a
    -- reader and on a desktop alike.
    provider = "libretranslate",
    source_lang = "en",
    target_lang = "pl",
    cache_enabled = true,
    -- On. Translating is what somebody who installed this dragged out the
    -- selection for, and the menu in between asks a question they have already
    -- answered. Nothing is taken away by it: every translation carries a
    -- `Selection menu` button, so highlighting, copying and notes are a tap
    -- away rather than gone, and everything this mode declines - a tapped
    -- highlight, a selection with no word in it, one past the length limit, a
    -- translation that failed - opens the menu KOReader would have opened. See
    -- `OfflineTranslate:autoTranslatableText`.
    --
    -- Not a setting this plugin fully owns, which is worth knowing before
    -- reading a report that it does nothing: KOReader's own long-press action
    -- decides first, and anything other than "Ask with popup dialog" leaves
    -- this inert.
    auto_translate = true,
    -- On. Unlike the setting above, this one is the plugin: reading a page and
    -- seeing what you have already had to look up is the whole feature, and
    -- somebody who installed a translation plugin has asked for it. It was off
    -- through 0.5.x on a no-regression argument aimed at the wrong reader - the
    -- one who never wanted a changed page is the one who never installed this.
    mark_remembered = true,
    -- On, for the same reason. The privacy objection that used to keep it off
    -- does not survive being looked at: KOReader keeps a dictionary lookup
    -- history of its own, by default, and that is the very record `Import from
    -- KOReader's lookup history` reads. Counting lookups here records nothing
    -- about the reader that the reader is not already keeping, and like
    -- everything else in this plugin it never leaves the device.
    mark_looked_up = true,
    -- Lookups of the same word before it is underlined. One: a word you had to
    -- look up is a word you did not know, which is the whole of what a mark
    -- claims. Two was a guess at when a word becomes worth marking, and the
    -- tools this feature is modelled on mark from the first encounter.
    --
    -- A setting, unlike the cache limit next door, and the difference is
    -- whether anybody can picture it: nobody has an intuition for 5000 entries,
    -- while this one shows its effect on the very next page. It is also the dial
    -- that decides how crowded a page gets, which is what everything else about
    -- this feature costs - so it belongs to the reader rather than to a guess
    -- made here.
    lookup_threshold = 1,
    -- Seconds. Loopback answers at once when the server is up, so a short
    -- connect timeout keeps "nothing is listening" quick to report, while the
    -- total budget still covers a model load on the first request.
    connect_timeout = 2,
    total_timeout = 8,
}

local Config = {}

local settings

local function store()
    if not settings then
        settings = LuaSettings:open(SETTINGS_FILE)
    end
    return settings
end

--- Provider ids, in the order they should appear in the menu.
-- @treturn table list of strings; treat as read-only
function Config.getProviders()
    return PROVIDERS
end

--- Reads a setting, falling back to its built-in default.
-- @string key setting name
function Config.get(key)
    local value = store():readSetting(key)
    if value == nil then
        return DEFAULTS[key]
    end
    return value
end

--- Writes a setting straight through to disk. Settings change rarely and a
-- reader can be killed at any moment, so there is nothing to gain by batching.
-- @string key setting name
-- @param value value to store
function Config.set(key, value)
    store():saveSetting(key, value):flush()
end

--- Stores a language the reader picked from what a server offers.
--
-- The name is kept so the menu can say "Polish (pl)" instead of "pl" without
-- asking a server that may not be running - and it is kept in a map from code
-- to name rather than beside each setting, so a name can never end up shown
-- against a different code than the one it belongs to. A settings file edited
-- by hand is the case that makes the difference: an unknown code then reads as
-- itself, instead of wearing the previous language's name.
--
-- Names are only ever shown. Nothing reads one back to decide anything, so a
-- server that reports none costs a nicer label and nothing else.
--
-- @string key `source_lang` or `target_lang`
-- @string code language code, which is what the providers are given
-- @string[opt] name what the server calls it
function Config.setLanguage(key, code, name)
    Config.set(key, code)
    if not name or name == "" then
        return
    end
    local names = store():readSetting("language_names") or {}
    names[code] = name
    Config.set("language_names", names)
end

--- What a server called this language, the last time one was asked.
-- @string code language code
-- @treturn string|nil
function Config.getLanguageName(code)
    local names = store():readSetting("language_names")
    return names and names[code]
end

--- Lookups a word needs before it is underlined, in the menu's order.
-- @treturn table list of integers; treat as read-only
function Config.getLookupThresholds()
    return LOOKUP_THRESHOLDS
end

--- How many lookups a word needs before it is underlined.
--
-- Guarded the way `getProvider` is, and against the same thing: a settings file
-- edited by hand, or written by a version with other steps in this menu. A
-- threshold of zero would underline every word in the book, which is not a
-- setting anybody chose - so anything unrecognized falls back to the default
-- rather than being used as it stands.
--
-- @treturn int one of `Config.getLookupThresholds()`
function Config.getLookupThreshold()
    local threshold = Config.get("lookup_threshold")
    for _, known in ipairs(LOOKUP_THRESHOLDS) do
        if known == threshold then
            return threshold
        end
    end
    logger.warn("offlinetranslate: unknown lookup threshold", threshold,
        "- using", DEFAULTS.lookup_threshold)
    return DEFAULTS.lookup_threshold
end

--- Selected provider, guarded against a settings file naming one this version
-- does not have - hand-edited, or written by a newer plugin and then rolled
-- back. A setting nobody can act on must not be the thing that stops a
-- translation.
-- @treturn string provider id, always one of `Config.getProviders()`
function Config.getProvider()
    local provider = Config.get("provider")
    for _, known in ipairs(PROVIDERS) do
        if known == provider then
            return provider
        end
    end
    logger.warn("offlinetranslate: unknown provider", provider, "- using", DEFAULTS.provider)
    return DEFAULTS.provider
end

--- Endpoint URL of a provider.
-- @string[opt] provider provider id; defaults to the selected one
-- @treturn string URL
function Config.getEndpoint(provider)
    provider = provider or Config.getProvider()
    local endpoints = store():readSetting("endpoints")
    local url = endpoints and endpoints[provider]
    return url or DEFAULT_ENDPOINTS[provider]
end

--- Built-in endpoint of a provider, whatever the user has set since.
--
-- Worth asking for when looking for a server that is running while the settings
-- point somewhere else: an address typed one digit wrong is exactly the case
-- where the default is the right guess.
--
-- @string provider provider id
-- @treturn string|nil URL, nil for an unknown provider
function Config.getDefaultEndpoint(provider)
    return DEFAULT_ENDPOINTS[provider]
end

--- @string provider provider id
-- @string url endpoint URL, already validated by `Config.parseEndpoint`
function Config.setEndpoint(provider, url)
    local endpoints = store():readSetting("endpoints") or {}
    endpoints[provider] = url
    Config.set("endpoints", endpoints)
end

--- Splits an endpoint URL, or returns nil when the string cannot serve as one.
--
-- Requests are built on top of this string, so a bare "127.0.0.1:8787" has to
-- be rejected where the user types it, not at request time. Parsing by hand
-- instead of through `socket.url` keeps luasocket out of the startup path: a
-- reader that never translates anything should not pay for loading it.
--
-- @string url candidate URL
-- @treturn table|nil `{scheme = "http", host = "127.0.0.1"}`
function Config.parseEndpoint(url)
    if type(url) ~= "string" then return nil end
    local scheme, authority = url:match("^(%a[%w+.%-]*)://([^/]+)")
    if not scheme then return nil end
    scheme = scheme:lower()
    if scheme ~= "http" and scheme ~= "https" then return nil end
    authority = authority:gsub("^[^@]*@", "") -- drop user:password@
    -- IPv6 literals are bracketed: http://[::1]:8787
    local host = authority:match("^%[([^%]]+)%]") or authority:match("^([^:]+)")
    if not host or host == "" then return nil end
    return { scheme = scheme, host = host }
end

--- Whether an endpoint keeps the text on the device. The plugin exists to keep
-- text off the network, so anything else is worth confirming before it is set.
-- @string url endpoint URL
-- @treturn boolean
function Config.isLoopback(url)
    local parsed = Config.parseEndpoint(url)
    if not parsed then return false end
    local host = parsed.host
    if host == "localhost" or host == "::1" then return true end
    -- The whole 127.0.0.0/8 block loops back, not just 127.0.0.1.
    return host:match("^127%.%d+%.%d+%.%d+$") ~= nil
end

return Config
