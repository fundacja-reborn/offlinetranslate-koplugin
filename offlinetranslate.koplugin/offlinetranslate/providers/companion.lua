--[[--
Provider for the companion app - the contract this project owns.

The app is stage two (native Bergamot on the device, models kept in memory);
this is the client side of the HTTP contract both stages are written against:

    GET  /health     -> {"status":"ok","engine":"bergamot","version":"0.1.0","protocol":1}
    GET  /languages  -> {"pairs":[{"source":"en","target":"pl","installed":true}]}
    POST /translate  {"text":"…","source":"en","target":"pl"}
                     -> 200 {"translation":"…"}
                     -> 409 {"error":"model_missing"}
                     -> 503 {"error":"loading"}

Instances are built by the registry and carry the endpoint they talk to, so the
same code can be pointed at a candidate address without touching the settings.

@module offlinetranslate.providers.companion
--]]--

local Http = require("offlinetranslate/http")

local Companion = {
    id = "companion",
    -- This side of the contract is ours to version, so a mismatch is worth
    -- detecting before it shows up as a parse failure (D9).
    has_protocol = true,
}

--- Translates one selection.
-- @string text
-- @string source_lang
-- @string target_lang
-- @treturn string|nil translated text
-- @treturn string|nil normalized error code
function Companion:translate(text, source_lang, target_lang)
    local response, err = Http.requestJson{
        url = Http.join(self.endpoint, "/translate"),
        method = "POST",
        json = { text = text, source = source_lang, target = target_lang },
        block_timeout = self.block_timeout,
        total_timeout = self.total_timeout,
    }
    if not response then
        return nil, err
    end

    if response.code == 200 then
        local translation = response.json and response.json.translation
        if type(translation) ~= "string" then
            return nil, "bad_response"
        end
        return translation
    elseif response.code == 409 then
        return nil, "model_missing"
    elseif response.code == 503 then
        return nil, "loading"
    end
    return nil, Http.errorForStatus(response.code)
end

--- Reads `/health`, and `/languages` too when asked about a specific pair.
--
-- Only plain values are copied out of the decoded JSON: the result travels
-- back from a subprocess through LuaJIT's serializer, which has no way to carry
-- what a JSON `null` decodes into.
--
-- @string[opt] source_lang together with target_lang, asks whether that pair
-- has a model installed
-- @string[opt] target_lang
-- @treturn table|nil `{engine, version, protocol, pair_supported}`
-- @treturn string|nil normalized error code
function Companion:checkHealth(source_lang, target_lang)
    local response, err = Http.requestJson{
        url = Http.join(self.endpoint, "/health"),
        block_timeout = self.block_timeout,
        total_timeout = self.total_timeout,
    }
    if not response then
        return nil, err
    end
    if response.code ~= 200 then
        return nil, Http.errorForStatus(response.code)
    end
    if type(response.json) ~= "table" then
        return nil, "bad_response"
    end

    local health = response.json
    if type(health.engine) ~= "string" or health.engine == "" then
        -- `engine` is what identifies this contract. LibreTranslate answers
        -- `/health` too, with a bare {"status":"ok"}, so without that field a
        -- 200 here proves only that something is listening - and reporting
        -- "connected" for a server that cannot translate a word would hide
        -- exactly the misconfiguration this check exists to find.
        return nil, "bad_response"
    end

    local info = {
        engine = health.engine,
        version = type(health.version) == "string" and health.version or nil,
        -- A server that reports no version speaks the first one (D9).
        protocol = type(health.protocol) == "number" and health.protocol or 1,
    }
    if source_lang and target_lang then
        info.pair_supported = self:isPairInstalled(source_lang, target_lang)
    end
    return info
end

--- What this server can translate, in the shape every provider returns.
--
-- The contract lists pairs where the other one lists languages, so this folds
-- them: one entry per language named anywhere, carrying the targets it can be
-- translated into. A language that only ever appears as a target gets an entry
-- with no targets of its own, which is exactly what keeps it out of the list of
-- sources. Names are not part of this contract, so the picker falls back to
-- showing the code.
--
-- @treturn table|nil `{{code, name, targets}, …}`
-- @treturn string|nil normalized error code
function Companion:listLanguages()
    local response, err = Http.requestJson{
        url = Http.join(self.endpoint, "/languages"),
        block_timeout = self.block_timeout,
        total_timeout = self.total_timeout,
    }
    if not response then
        return nil, err
    end
    if response.code ~= 200 then
        return nil, Http.errorForStatus(response.code)
    end
    local pairs_list = type(response.json) == "table" and response.json.pairs
    if type(pairs_list) ~= "table" then
        return nil, "bad_response"
    end

    -- Built as plain values rather than passed on as decoded, for the same
    -- reason `checkHealth` copies its fields out: this travels back from a
    -- subprocess through LuaJIT's serializer.
    local list, seen = {}, {}
    local function entryFor(code)
        if not seen[code] then
            seen[code] = { code = code, targets = {} }
            list[#list + 1] = seen[code]
        end
        return seen[code]
    end
    for _, pair in ipairs(pairs_list) do
        if type(pair) == "table" and type(pair.source) == "string"
                and type(pair.target) == "string" then
            local source = entryFor(pair.source)
            entryFor(pair.target)
            -- Same rule as `isPairInstalled`: the flag describes a model that
            -- can be fetched, and offering one would end in `model_missing`.
            if pair.installed ~= false then
                source.targets[#source.targets + 1] = pair.target
            end
        end
    end
    return list
end

--- Whether the server has a model for a pair.
-- @treturn boolean|nil nil when `/languages` could not be read - unknown is not
-- the same answer as no, and a server that answered `/health` is working
function Companion:isPairInstalled(source_lang, target_lang)
    local response = Http.requestJson{
        url = Http.join(self.endpoint, "/languages"),
        block_timeout = self.block_timeout,
        total_timeout = self.total_timeout,
    }
    if not response or response.code ~= 200 then
        return nil
    end
    local pairs_list = type(response.json) == "table" and response.json.pairs
    if type(pairs_list) ~= "table" then
        return nil
    end
    for _, pair in ipairs(pairs_list) do
        if type(pair) == "table" and pair.source == source_lang and pair.target == target_lang then
            -- Listed without the flag counts as installed: the flag exists to
            -- describe models that can be fetched, not to hide working pairs.
            return pair.installed ~= false
        end
    end
    return false
end

return Companion
