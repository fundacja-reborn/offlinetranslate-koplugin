--[[--
The facade the UI talks to: picks the configured provider, hands it the text,
and returns either a translation or one normalized error code.

Everything here is written to run inside `Trapper:dismissableRunInSubprocess`,
which is how the UI stays responsive while a server is not answering. That means
a fork: whatever a call learns dies with the child process, so nothing here
keeps state between calls, and everything the caller needs comes back as a
return value.

@module offlinetranslate.translator
--]]--

local logger = require("logger")
local util = require("util")
local Cache = require("offlinetranslate/cache")
local Config = require("offlinetranslate/config")
local Registry = require("offlinetranslate/providers/registry")

local Translator = {}

--- The configured provider, bound to its endpoint and timeouts.
-- @treturn table|nil nil when the settings name a provider that has no
-- implementation, which is a bug rather than a state the user can create
local function currentProvider()
    local id = Config.getProvider()
    local provider = Registry.create(id, {
        endpoint = Config.getEndpoint(id),
        block_timeout = Config.get("connect_timeout"),
        total_timeout = Config.get("total_timeout"),
    })
    if not provider then
        logger.warn("offlinetranslate: no implementation for provider", id)
    end
    return provider
end

--- Timeouts for probing an address nobody chose, in seconds. Short on purpose:
-- loopback either answers at once or refuses at once, and this runs after a
-- failure the reader has already waited through.
local PROBE_BLOCK_TIMEOUT, PROBE_TOTAL_TIMEOUT = 1, 3

--- Addresses worth probing after an `unreachable`, in provider order.
--
-- Each provider contributes both the address the user configured and its
-- built-in default: an address typed one digit wrong is exactly the case where
-- the server is running and the plugin cannot see it. The pair that just failed
-- is skipped, and so is anything off this device - autodetection looks for a
-- local server, and an address on the network is one somebody chose on purpose.
local function candidates(failed_id, failed_endpoint)
    local seen, list = {}, {}
    for _, id in ipairs(Config.getProviders()) do
        for _, endpoint in ipairs({ Config.getEndpoint(id), Config.getDefaultEndpoint(id) }) do
            local key = id .. " " .. endpoint
            local failed = id == failed_id and endpoint == failed_endpoint
            if not seen[key] and not failed and Config.isLoopback(endpoint) then
                seen[key] = true
                list[#list + 1] = { provider = id, endpoint = endpoint }
            end
        end
    end
    return list
end

--- Looks for a translation server on this device, after failing to reach the
-- configured one.
--
-- Nothing is scanned in the background and nothing is probed at startup: this
-- runs only when a call could not reach its server (D8). Each candidate is asked
-- through its own provider's `checkHealth`, so what decides whether an address
-- holds a usable server is the same check used everywhere else.
--
-- @treturn table|nil `{provider, endpoint}`; nil when nothing on this device
-- answered
function Translator.detectServer()
    local failed = currentProvider()
    for _, candidate in ipairs(candidates(failed and failed.id, failed and failed.endpoint)) do
        local provider = Registry.create(candidate.provider, {
            endpoint = candidate.endpoint,
            block_timeout = PROBE_BLOCK_TIMEOUT,
            total_timeout = PROBE_TOTAL_TIMEOUT,
        })
        local info = provider and provider:checkHealth()
        if info then
            info.provider = candidate.provider
            info.endpoint = candidate.endpoint
            return info
        end
    end
    return nil
end

--- Translates a selection.
--
-- @string text selection, exactly as the user made it
-- @string source_lang
-- @string target_lang
-- @treturn string|nil translated text
-- @treturn string|nil normalized error code
function Translator.translate(text, source_lang, target_lang)
    local provider = currentProvider()
    if not provider then
        return nil, "unreachable"
    end

    -- Text comes out of a book, and a badly encoded one hands us bytes that are
    -- not valid UTF-8. A replacement character in the request is a better
    -- outcome than a request that cannot be built at all.
    return provider:translate(util.fixUtf8(text, "�"), source_lang, target_lang)
end

--- What the configured server can translate, for the language pickers.
--
-- The list comes from the server rather than from a table in the plugin because
-- it describes one installation, not an API: the app a reader runs downloads
-- language packs one at a time, so a built-in list would offer languages that
-- device does not have and the mistake would only surface later, as a failed
-- translation.
--
-- @treturn table|nil `{{code, name, targets}, …}`; `targets` is nil for a
-- server that does not report them
-- @treturn string|nil normalized error code
function Translator.languages()
    local provider = currentProvider()
    if not provider then
        return nil, "unreachable"
    end
    return provider:listLanguages()
end

--- Asks the configured server what it is - the "Test connection" menu item.
--
-- @treturn table|nil `{provider, endpoint, source_lang, target_lang,
-- pair_supported}`
-- @treturn string|nil normalized error code
function Translator.testConnection()
    local provider = currentProvider()
    if not provider then
        return nil, "unreachable"
    end

    local source_lang = Config.get("source_lang")
    local target_lang = Config.get("target_lang")
    local info, err = provider:checkHealth(source_lang, target_lang)
    if not info then
        return nil, err
    end

    info.provider = provider.id
    info.endpoint = provider.endpoint
    info.source_lang = source_lang
    info.target_lang = target_lang
    return info
end

--- Cache key for what the settings currently point at.
local function cacheKey(text, source_lang, target_lang)
    return Cache.key(Config.getProvider(), Config.getEndpoint(), source_lang, target_lang, text)
end

--- A translation already paid for, or nil.
--
-- Answered in the parent process, before anything is forked: a hit has to be
-- instant, and a fork - with its "Translating…" widget appearing and vanishing
-- on an e-ink screen - is not instant.
--
-- @treturn string|nil
function Translator.cached(text, source_lang, target_lang)
    if not Config.get("cache_enabled") then
        return nil
    end
    return Cache.get(cacheKey(text, source_lang, target_lang))
end

--- Keeps a finished translation.
--
-- Called by the parent with what the subprocess returned. A write from inside
-- the task would die with the fork, along with everything else that ran there.
function Translator.remember(text, source_lang, target_lang, translated)
    if not Config.get("cache_enabled") or type(translated) ~= "string" then
        return
    end
    Cache.put(cacheKey(text, source_lang, target_lang), translated)
end

--- Forgets one translation, by the text rather than by a row.
--
-- What `Cache.remove` is asked from the list of remembered phrases and from a
-- tapped mark, both of which are holding the key already. A bubble is not: it
-- knows the phrase it is about, so it has to build the key the same way the
-- lookup that filled it did - which is why this lives here, with the one
-- function that knows the shape of a key.
--
-- Written through, unlike forgetting from the list: that happens in runs and
-- flushes when the list closes, while this is one phrase and the reader is going
-- straight back to reading.
function Translator.forget(text, source_lang, target_lang)
    Cache.remove(cacheKey(text, source_lang, target_lang))
    Cache.flush()
end

return Translator
