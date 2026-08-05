--[[--
The facade the UI talks to: picks the configured provider, hands it the text,
and returns either a translation or one normalized error code.

Everything here is written to run inside `Trapper:dismissableRunInSubprocess`,
which is how the UI stays responsive while a server is not answering. That means
a fork: whatever a call learns dies with the child process. Anything the parent
should keep comes back as the last return value and is applied with
`Translator.noteResult`.

@module offlinetranslate.translator
--]]--

local logger = require("logger")
local util = require("util")
local Cache = require("offlinetranslate/cache")
local Config = require("offlinetranslate/config")
local Registry = require("offlinetranslate/providers/registry")

--- Range of the companion contract this plugin implements (D9). Bumped only
-- when the contract changes in a way the other side cannot follow.
local PROTOCOL_MIN, PROTOCOL_MAX = 1, 1

local Translator = {}

-- Per session, per (provider, endpoint): a handshake that succeeded once does
-- not need repeating. Only meaningful in the parent process, see `noteResult`.
local protocol_checked = {}

local function protocolKey(provider_id, endpoint)
    return provider_id .. " " .. tostring(endpoint)
end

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

--- Compares a version reported by a server with what this plugin speaks.
-- @int|nil protocol version from `/health`
-- @treturn string|nil nil when compatible, else `server_newer` or `server_older`
function Translator.protocolMismatch(protocol)
    if type(protocol) ~= "number" then
        return nil -- a provider whose contract carries no version
    end
    if protocol > PROTOCOL_MAX then
        return "server_newer"
    elseif protocol < PROTOCOL_MIN then
        return "server_older"
    end
    return nil
end

--- Checks the protocol once per session before the first translation.
-- @treturn string|nil normalized error code
-- @treturn table|nil what the parent should learn from the handshake
local function handshake(provider)
    if not provider.has_protocol then
        return nil
    end
    if protocol_checked[protocolKey(provider.id, provider.endpoint)] then
        return nil
    end

    local info, err = provider:checkHealth()
    if not info then
        -- Whatever stopped the handshake would have stopped the translation
        -- too; report it now instead of paying for a second round trip.
        return err
    end

    local detail = {
        provider = provider.id,
        endpoint = provider.endpoint,
        -- Carried back for the cache: a server that swapped its model reports a
        -- different engine, and what the old one produced has to stop being
        -- served (`Cache.noteEngine`).
        engine = info.engine,
        version = info.version,
        protocol = info.protocol,
        protocol_mismatch = Translator.protocolMismatch(info.protocol),
    }
    if detail.protocol_mismatch then
        -- An answer this plugin cannot read is a bad response; the detail is
        -- what turns it into a sentence naming the side that is behind.
        return "bad_response", detail
    end
    return nil, detail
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
-- through its own provider's `checkHealth`, so what tells the two known servers
-- apart is the same check used everywhere else - both answer `/health`, and only
-- the shape of the answer settles which is which.
--
-- @treturn table|nil `{provider, endpoint, engine, version, protocol,
-- protocol_mismatch}`; nil when nothing on this device answered
function Translator.detectServer()
    local failed = currentProvider()
    local mismatched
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
            info.protocol_mismatch = Translator.protocolMismatch(info.protocol)
            if not info.protocol_mismatch then
                return info
            end
            -- A server this plugin cannot talk to is still worth reporting: it
            -- names the side that has to be updated, which beats "nothing
            -- found" while the app is listening right there. Kept only as a
            -- fallback - a usable server later in the list wins.
            mismatched = mismatched or info
        end
    end
    return mismatched
end

--- Translates a selection.
--
-- @string text selection, exactly as the user made it
-- @string source_lang
-- @string target_lang
-- @treturn string|nil translated text
-- @treturn string|nil normalized error code
-- @treturn table|nil detail to pass to `Translator.noteResult`
function Translator.translate(text, source_lang, target_lang)
    local provider = currentProvider()
    if not provider then
        return nil, "unreachable"
    end

    local err, detail = handshake(provider)
    if err then
        return nil, err, detail
    end

    -- Text comes out of a book, and a badly encoded one hands us bytes that are
    -- not valid UTF-8. A replacement character in the request is a better
    -- outcome than a request that cannot be built at all.
    local translated, translate_err = provider:translate(
        util.fixUtf8(text, "�"), source_lang, target_lang)
    return translated, translate_err, detail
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
-- @treturn table|nil detail to pass to `Translator.noteResult`
function Translator.languages()
    local provider = currentProvider()
    if not provider then
        return nil, "unreachable"
    end

    -- Handshake first, like every other call that talks to a provider: a server
    -- whose contract this plugin cannot read should say so, rather than have
    -- its answer come back as an unexplained "unexpected response". It costs a
    -- round trip once per session, not once per menu.
    local err, detail = handshake(provider)
    if err then
        return nil, err, detail
    end

    local list, list_err = provider:listLanguages()
    return list, list_err, detail
end

--- Asks the configured server what it is - the "Test connection" menu item.
--
-- @treturn table|nil `{provider, endpoint, source_lang, target_lang, engine,
-- version, protocol, protocol_mismatch, pair_supported}`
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
    info.protocol_mismatch = Translator.protocolMismatch(info.protocol)
    return info
end

--- Applies to this process what a call learned about the server.
--
-- A call that ran inside `Trapper:dismissableRunInSubprocess` ran in a forked
-- child whose memory is gone by the time its result arrives here. Feeding the
-- returned detail back is what keeps the protocol handshake down to once per
-- session instead of once per translation, and what lets the cache notice a
-- server that came back with a different engine.
--
-- @tparam table|nil detail last return value of `translate` or `testConnection`
function Translator.noteResult(detail)
    if type(detail) ~= "table" or detail.protocol_mismatch then
        return
    end
    if not detail.provider or not detail.endpoint then
        return
    end
    Cache.noteEngine(detail.provider, detail.endpoint, detail.engine, detail.version)
    if type(detail.protocol) == "number" then
        protocol_checked[protocolKey(detail.provider, detail.endpoint)] = true
    end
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
-- the task would die with the fork (§6 of the architecture notes), which is the
-- same reason `noteResult` exists.
function Translator.remember(text, source_lang, target_lang, translated)
    if not Config.get("cache_enabled") or type(translated) ~= "string" then
        return
    end
    Cache.put(cacheKey(text, source_lang, target_lang), translated)
end

return Translator
