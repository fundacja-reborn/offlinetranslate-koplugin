--[[--
Provider for LibreTranslate - the development backend (`tools/libretranslate.sh`).

Someone else's API, so this file adapts to it rather than the other way round:

    GET  /languages -> [{"code":"en","name":"English","targets":["pl", …]}, …]
    POST /translate {"q":"…","source":"en","target":"pl","format":"text"}
                    -> 200 {"translatedText":"…"}
                    -> 400 {"error":"pl is not supported"}

No API key is sent. The point of the plugin is a server on the device, and a
LibreTranslate that asks for a key is a hosted one.

@module offlinetranslate.providers.libretranslate
--]]--

local Http = require("offlinetranslate/http")

local LibreTranslate = {
    id = "libretranslate",
    -- Nothing to hand-shake: this contract is not ours to version, and
    -- `/languages` is as close to a health endpoint as the server offers.
    has_protocol = false,
}

--- Translates one selection.
-- @string text
-- @string source_lang
-- @string target_lang
-- @treturn string|nil translated text
-- @treturn string|nil normalized error code
function LibreTranslate:translate(text, source_lang, target_lang)
    local response, err = Http.requestJson{
        url = Http.join(self.endpoint, "/translate"),
        method = "POST",
        json = { q = text, source = source_lang, target = target_lang, format = "text" },
        block_timeout = self.block_timeout,
        total_timeout = self.total_timeout,
    }
    if not response then
        return nil, err
    end

    if response.code == 200 then
        local translated = response.json and response.json.translatedText
        if type(translated) ~= "string" then
            return nil, "bad_response"
        end
        return translated
    end

    -- A language the server has no model for comes back as 400 with a message
    -- naming it ("pl is not supported"). Calling that a bad response would send
    -- the user hunting for a broken server; it is the same situation the
    -- companion app reports as `model_missing`. Any other 400 keeps the
    -- generic code - including this one on a server answering in a language we
    -- do not match, which is a worse message but never a wrong one.
    if response.code == 400 then
        local message = type(response.json) == "table" and response.json.error
        if type(message) == "string" and message:lower():find("not supported", 1, true) then
            return nil, "model_missing"
        end
    end
    return nil, Http.errorForStatus(response.code)
end

--- Reads and validates `/languages`.
-- @treturn table|nil decoded list, as the server sent it
-- @treturn string|nil normalized error code
function LibreTranslate:fetchLanguages()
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
    -- A list of languages, each with a code, is what makes this a
    -- LibreTranslate rather than any other service answering on that port -
    -- and it is what tells the two known local servers apart when the plugin
    -- goes looking for one.
    local languages = response.json
    if type(languages) ~= "table" or type(languages[1]) ~= "table"
            or type(languages[1].code) ~= "string" then
        return nil, "bad_response"
    end
    return languages
end

--- Reads `/languages`, which doubles as this server's sign of life.
--
-- No engine is reported: LibreTranslate does not name the one behind it
-- (Argos/CTranslate2), and inventing a name here would put a made-up line in
-- front of the user.
--
-- @string[opt] source_lang together with target_lang, asks whether that pair
-- can be translated
-- @string[opt] target_lang
-- @treturn table|nil `{pair_supported}`
-- @treturn string|nil normalized error code
function LibreTranslate:checkHealth(source_lang, target_lang)
    local languages, err = self:fetchLanguages()
    if not languages then
        return nil, err
    end

    local info = {}
    if source_lang and target_lang then
        info.pair_supported = self.findPair(languages, source_lang, target_lang)
    end
    return info
end

--- Copies out the target codes of one language.
--
-- Nil stays nil: a server that does not report targets is not a server with
-- none, and the difference decides whether the picker narrows anything.
--
-- @treturn table|nil list of language codes
local function targetsOf(targets)
    if type(targets) ~= "table" then
        return nil
    end
    local codes = {}
    for _, code in ipairs(targets) do
        if type(code) == "string" then
            codes[#codes + 1] = code
        end
    end
    return codes
end

--- What this server can translate.
--
-- Plain values only, built into a fresh table rather than handed on as decoded:
-- the result travels back from a subprocess through LuaJIT's serializer, which
-- has no way to carry what rapidjson leaves in a decoded structure.
--
-- @treturn table|nil `{{code, name, targets}, …}`, where `targets` is nil when
-- the server does not report them - versions before 1.3 do not
-- @treturn string|nil normalized error code
function LibreTranslate:listLanguages()
    local languages, err = self:fetchLanguages()
    if not languages then
        return nil, err
    end
    local list = {}
    for _, language in ipairs(languages) do
        if type(language) == "table" and type(language.code) == "string" then
            list[#list + 1] = {
                code = language.code,
                name = type(language.name) == "string" and language.name or nil,
                targets = targetsOf(language.targets),
            }
        end
    end
    return list
end

--- Looks a pair up in a decoded `/languages` list.
-- @treturn boolean|nil nil when the server lists languages but not their
-- targets, as versions before 1.3 do - unknown is not the same answer as no
function LibreTranslate.findPair(languages, source_lang, target_lang)
    for _, language in ipairs(languages) do
        if type(language) == "table" and language.code == source_lang then
            if type(language.targets) ~= "table" then
                return nil
            end
            for _, target in ipairs(language.targets) do
                if target == target_lang then
                    return true
                end
            end
            return false
        end
    end
    return false
end

return LibreTranslate
