--[[--
Runs the plugin's modules outside KOReader, on stubs, and checks what no smoke
test can reach: how a server's answer becomes a normalized error code, the
protocol handshake, where a bubble lands, which selections the plugin claims for
itself, and how it goes looking for a server. Everything a reader can see is
checked by hand instead - those scenarios live in the project's SMOKE-TESTS
document, not here.

No test framework, for the same reason the plugin has no dependencies: a runner
that is twenty lines of `check()` costs nothing to keep working, and this has to
survive KOReader releases for years.

Fixtures are answers real servers gave, never answers invented to pass.

    tools/test.sh        # finds a Lua interpreter
    lua test/run.lua     # from the repository root

@script test.run
--]]--

package.path = "test/stubs/?.lua;offlinetranslate.koplugin/?.lua;" .. package.path

local state = require("state")
require("koreader")

local Config = require("offlinetranslate/config")
local Errors = require("offlinetranslate/errors")
local Http = require("offlinetranslate/http")
local I18n = require("offlinetranslate/i18n")
local Registry = require("offlinetranslate/providers/registry")
local Translator = require("offlinetranslate/translator")

local failures, checks = 0, 0

local function check(label, got, expected)
    checks = checks + 1
    if got ~= expected then
        failures = failures + 1
        print(string.format("FAIL %s\n  got:      %s\n  expected: %s",
            label, tostring(got), tostring(expected)))
    end
end

local function reset(responses)
    state.responses = responses or {}
    state.requests = {}
    state.warnings = {}
end

local function provider(id, endpoint)
    return Registry.create(id, {
        endpoint = endpoint or "http://127.0.0.1:5000",
        block_timeout = 2,
        total_timeout = 8,
    })
end

-- URL building ---------------------------------------------------------------

check("join plain", Http.join("http://127.0.0.1:5000", "/translate"), "http://127.0.0.1:5000/translate")
check("join trailing slash", Http.join("http://127.0.0.1:5000/", "/translate"), "http://127.0.0.1:5000/translate")
check("join many slashes", Http.join("http://host///", "/health"), "http://host/health")
check("status 500", Http.errorForStatus(500), "server_error")
check("status 404", Http.errorForStatus(404), "bad_response")

-- LibreTranslate: answers copied from a running container --------------------

local LIBRE_LANGUAGES =
    '[{"code": "en", "name": "English", "targets": ["en", "pl"]},' ..
    ' {"code": "pl", "name": "Polish", "targets": ["en", "pl"]}]'

reset({ ["POST /translate"] = { code = 200, body = '{"translatedText":"Szybki lis."}\n' } })
local text, err = provider("libretranslate"):translate("A quick fox.", "en", "pl")
check("libre ok text", text, "Szybki lis.")
check("libre ok err", err, nil)
check("libre ok request count", #state.requests, 1)
-- Key order is whatever pairs() gives, so the body is compared as JSON.
local sent = require("rapidjson").decode(state.requests[1].body)
check("libre ok body q", sent.q, "A quick fox.")
check("libre ok body source", sent.source, "en")
check("libre ok body target", sent.target, "pl")
check("libre ok body format", sent.format, "text")
check("libre ok content-length", state.requests[1].headers["Content-Length"],
    tostring(#state.requests[1].body))
check("libre ok block timeout", state.requests[1].block_timeout, 2)
check("libre ok total timeout", state.requests[1].total_timeout, 8)

reset({ ["POST /translate"] = { code = 400, body = '{"error":"de is not supported"}\n' } })
text, err = provider("libretranslate"):translate("hello", "en", "de")
check("libre unsupported pair", err, "model_missing")
check("libre unsupported pair text", text, nil)

reset({ ["POST /translate"] = { code = 400, body = '{"error":"Invalid request: missing q parameter"}\n' } })
check("libre other 400", select(2, provider("libretranslate"):translate("", "en", "pl")), "bad_response")

reset({ ["POST /translate"] = { code = 500, body = "<html>boom</html>" } })
check("libre 500", select(2, provider("libretranslate"):translate("hi", "en", "pl")), "server_error")

reset({ ["POST /translate"] = { code = 200, body = "<html>not json</html>" } })
check("libre non-json 200", select(2, provider("libretranslate"):translate("hi", "en", "pl")), "bad_response")

reset({ ["POST /translate"] = { code = 200, body = '{"detectedLanguage":"en"}' } })
check("libre 200 without text", select(2, provider("libretranslate"):translate("hi", "en", "pl")), "bad_response")

reset({}) -- nothing listening
check("libre unreachable", select(2, provider("libretranslate"):translate("hi", "en", "pl")), "unreachable")

reset({ ["POST /translate"] = { err = "timeout" } })
check("libre timeout", select(2, provider("libretranslate"):translate("hi", "en", "pl")), "timeout")

reset({ ["POST /translate"] = { err = "sink timeout" } })
check("libre sink timeout", select(2, provider("libretranslate"):translate("hi", "en", "pl")), "timeout")

reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
local info
info, err = provider("libretranslate"):checkHealth("en", "pl")
check("libre health no engine", info and info.engine, nil)
check("libre health pair", info and info.pair_supported, true)
check("libre health err", err, nil)

-- Something else answering on that port is not a LibreTranslate.
reset({ ["GET /languages"] = { code = 200, body = '{"status":"ok"}' } })
info, err = provider("libretranslate"):checkHealth("en", "pl")
check("libre health wrong shape", info, nil)
check("libre health wrong shape err", err, "bad_response")

reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
check("libre pair missing target", provider("libretranslate"):checkHealth("en", "de").pair_supported, false)
reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
check("libre pair missing source", provider("libretranslate"):checkHealth("de", "pl").pair_supported, false)
reset({ ["GET /languages"] = { code = 200, body = '[{"code": "en", "name": "English"}]' } })
check("libre pair unknown targets", provider("libretranslate"):checkHealth("en", "pl").pair_supported, nil)
reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
check("libre health without pair", provider("libretranslate"):checkHealth().pair_supported, nil)

-- The same endpoint, read as the list the pickers are built from.

reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
local languages
languages, err = provider("libretranslate"):listLanguages()
check("libre list length", languages and #languages, 2)
check("libre list code", languages and languages[1].code, "en")
check("libre list name", languages and languages[1].name, "English")
check("libre list targets", languages and #languages[1].targets, 2)
check("libre list target code", languages and languages[1].targets[2], "pl")
check("libre list err", err, nil)

-- A server from before targets were reported: unknown has to stay unknown, or
-- the picker would narrow the targets down to none.
reset({ ["GET /languages"] = { code = 200, body = '[{"code":"en","name":"English"}]' } })
check("libre list without targets",
    provider("libretranslate"):listLanguages()[1].targets, nil)

reset({ ["GET /languages"] = { code = 200, body = '{"status":"ok"}' } })
languages, err = provider("libretranslate"):listLanguages()
check("libre list wrong shape", languages, nil)
check("libre list wrong shape err", err, "bad_response")

reset({})
check("libre list unreachable",
    select(2, provider("libretranslate"):listLanguages()), "unreachable")

-- Companion ------------------------------------------------------------------

reset({ ["POST /translate"] = { code = 200, body = '{"translation":"Szybki lis.","ms":18}' } })
text, err = provider("companion", "http://127.0.0.1:8787"):translate("A quick fox.", "en", "pl")
check("companion ok text", text, "Szybki lis.")
check("companion ok err", err, nil)

reset({ ["POST /translate"] = { code = 409, body = '{"error":"model_missing","source":"en","target":"pl"}' } })
check("companion 409", select(2, provider("companion"):translate("hi", "en", "pl")), "model_missing")

reset({ ["POST /translate"] = { code = 503, body = '{"error":"loading"}' } })
check("companion 503", select(2, provider("companion"):translate("hi", "en", "pl")), "loading")

reset({ ["POST /translate"] = { code = 404, body = "" } })
check("companion 404", select(2, provider("companion"):translate("hi", "en", "pl")), "bad_response")

reset({ ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","version":"0.1.0","protocol":1}' } })
info, err = provider("companion"):checkHealth()
check("companion health engine", info and info.engine, "bergamot")
check("companion health version", info and info.version, "0.1.0")
check("companion health protocol", info and info.protocol, 1)
check("companion health err", err, nil)
check("companion health single request", #state.requests, 1)

reset({ ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot"}' } })
check("companion health protocol default", provider("companion"):checkHealth().protocol, 1)

-- A LibreTranslate answering the companion's /health, which is what a wrong
-- port looks like: bare {"status":"ok"} with nothing identifying the engine.
reset({ ["GET /health"] = { code = 200, body = '{"status":"ok"}' } })
info, err = provider("companion"):checkHealth()
check("companion health not ours", info, nil)
check("companion health not ours err", err, "bad_response")

reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":1}' },
    ["GET /languages"] = { code = 200, body =
        '{"pairs":[{"source":"en","target":"pl","installed":true},' ..
        '{"source":"en","target":"de","installed":false}]}' },
})
check("companion pair installed", provider("companion"):checkHealth("en", "pl").pair_supported, true)
reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":1}' },
    ["GET /languages"] = { code = 200, body =
        '{"pairs":[{"source":"en","target":"de","installed":false}]}' },
})
check("companion pair not installed", provider("companion"):checkHealth("en", "de").pair_supported, false)
reset({ ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot"}' } })
check("companion pair unknown", provider("companion"):checkHealth("en", "pl").pair_supported, nil)

-- Pairs folded into the one shape both providers answer with. "de" is named
-- only by a model that is not installed, and "pl" only ever as a target.
reset({ ["GET /languages"] = { code = 200, body =
    '{"pairs":[{"source":"en","target":"pl","installed":true},' ..
    '{"source":"en","target":"de","installed":false}]}' } })
languages = provider("companion"):listLanguages()
check("companion list length", languages and #languages, 3)
check("companion list source", languages and languages[1].code, "en")
check("companion list no names", languages and languages[1].name, nil)
check("companion list installed target", languages and #languages[1].targets, 1)
check("companion list keeps the installed one", languages and languages[1].targets[1], "pl")
check("companion list target-only language", languages and languages[2].code, "pl")
check("companion list a target translates nothing", languages and #languages[2].targets, 0)
check("companion list names an uninstalled target", languages and languages[3].code, "de")

-- Listed without the flag counts as installed, the same rule as isPairInstalled.
reset({ ["GET /languages"] = { code = 200, body = '{"pairs":[{"source":"en","target":"pl"}]}' } })
check("companion list unflagged pair", provider("companion"):listLanguages()[1].targets[1], "pl")

reset({ ["GET /languages"] = { code = 200, body = '[{"code":"en"}]' } })
languages, err = provider("companion"):listLanguages()
check("companion list wrong shape", languages, nil)
check("companion list wrong shape err", err, "bad_response")

reset({})
check("companion list unreachable",
    select(2, provider("companion"):listLanguages()), "unreachable")

-- Protocol range -------------------------------------------------------------

check("protocol 1", Translator.protocolMismatch(1), nil)
check("protocol 2", Translator.protocolMismatch(2), "server_newer")
check("protocol 0", Translator.protocolMismatch(0), "server_older")
check("protocol none", Translator.protocolMismatch(nil), nil)

-- Facade ---------------------------------------------------------------------

Config.set("provider", "companion")
Config.set("source_lang", "en")
Config.set("target_lang", "pl")

reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":1}' },
    ["POST /translate"] = { code = 200, body = '{"translation":"Szybki lis."}' },
})
local detail
text, err, detail = Translator.translate("A quick fox.", "en", "pl")
check("facade text", text, "Szybki lis.")
check("facade err", err, nil)
check("facade handshake happened", #state.requests, 2)
check("facade detail endpoint", detail and detail.endpoint, "http://127.0.0.1:8787")
check("facade detail protocol", detail and detail.protocol, 1)

-- Second call in the same session: the handshake is not repeated, but only
-- because the parent was told about the first one.
Translator.noteResult(detail)
reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":1}' },
    ["POST /translate"] = { code = 200, body = '{"translation":"Znowu."}' },
})
text = Translator.translate("Again.", "en", "pl")
check("facade second text", text, "Znowu.")
check("facade second no handshake", #state.requests, 1)

-- A different endpoint is a different server, so it is checked again.
Config.setEndpoint("companion", "http://127.0.0.1:9999")
reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":4}' },
    ["POST /translate"] = { code = 200, body = '{"translation":"nope"}' },
})
text, err, detail = Translator.translate("Again.", "en", "pl")
check("facade mismatch text", text, nil)
check("facade mismatch err", err, "bad_response")
check("facade mismatch detail", detail and detail.protocol_mismatch, "server_newer")
check("facade mismatch stops before translating", #state.requests, 1)
Translator.noteResult(detail)
reset({ ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":4}' } })
Translator.translate("Again.", "en", "pl")
check("facade mismatch is not remembered as ok", #state.requests, 1)

-- An unreachable server during the handshake is reported as such, not as a
-- protocol problem.
Config.setEndpoint("companion", "http://127.0.0.1:8787")
reset({})
text, err, detail = Translator.translate("Again.", "en", "pl")
check("facade handshake unreachable", err, "unreachable")
check("facade handshake unreachable text", text, nil)
check("facade handshake unreachable detail", detail, nil)

-- LibreTranslate has no handshake to do.
Config.set("provider", "libretranslate")
reset({ ["POST /translate"] = { code = 200, body = '{"translatedText":"Szybki lis."}' } })
text, err, detail = Translator.translate("A quick fox.", "en", "pl")
check("facade libre text", text, "Szybki lis.")
check("facade libre err", err, nil)
check("facade libre single request", #state.requests, 1)
check("facade libre no detail", detail, nil)

-- Text that is not valid UTF-8 must not stop the request from being built.
reset({ ["POST /translate"] = { code = 200, body = '{"translatedText":"ok"}' } })
-- The byte is spelled out rather than escaped: `\xE9` is Lua 5.2 syntax, and
-- these tests have to load on whatever interpreter a contributor happens to have.
text, err = Translator.translate("caf" .. string.char(0xE9) .. " broken", "en", "pl")
check("facade broken utf8 text", text, "ok")
check("facade broken utf8 err", err, nil)

-- Test connection ------------------------------------------------------------

reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
info, err = Translator.testConnection()
check("test libre provider", info and info.provider, "libretranslate")
check("test libre endpoint", info and info.endpoint, "http://127.0.0.1:5000")
check("test libre langs", info and (info.source_lang .. info.target_lang), "enpl")
check("test libre pair", info and info.pair_supported, true)
check("test libre err", err, nil)

reset({})
info, err = Translator.testConnection()
check("test unreachable info", info, nil)
check("test unreachable err", err, "unreachable")

-- The list the pickers are built from -----------------------------------------

reset({ ["GET /languages"] = { code = 200, body = LIBRE_LANGUAGES } })
languages, err = Translator.languages()
check("facade languages", languages and #languages, 2)
check("facade languages err", err, nil)
check("facade languages single request", #state.requests, 1)

-- The companion contract is versioned, so its list comes after the handshake,
-- and a server speaking a version this plugin cannot read is reported as that
-- rather than as an answer nobody can parse. Fresh addresses on purpose: a
-- handshake is remembered per endpoint for the session.
Config.set("provider", "companion")
Config.setEndpoint("companion", "http://127.0.0.1:7777")
reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":4}' },
    ["GET /languages"] = { code = 200, body = '{"pairs":[{"source":"en","target":"pl"}]}' },
})
languages, err, detail = Translator.languages()
check("facade languages mismatch", languages, nil)
check("facade languages mismatch err", err, "bad_response")
check("facade languages mismatch detail", detail and detail.protocol_mismatch, "server_newer")
check("facade languages stops before listing", #state.requests, 1)

Config.setEndpoint("companion", "http://127.0.0.1:7778")
reset({
    ["GET /health"] = { code = 200, body = '{"status":"ok","engine":"bergamot","protocol":1}' },
    ["GET /languages"] = { code = 200, body = '{"pairs":[{"source":"en","target":"pl"}]}' },
})
languages, err = Translator.languages()
check("facade languages after handshake", languages and #languages, 2)
check("facade languages err after handshake", err, nil)
check("facade languages handshake first", #state.requests, 2)

Config.setEndpoint("companion", "http://127.0.0.1:8787")
Config.set("provider", "libretranslate")

-- Settings robustness --------------------------------------------------------

Config.set("provider", "gemini")
check("unknown provider falls back", Config.getProvider(), "libretranslate")
check("unknown provider endpoint", Config.getEndpoint(), "http://127.0.0.1:5000")
check("unknown provider warns", #state.warnings > 0, true)
Config.set("provider", "libretranslate")
check("known provider kept", Config.getProvider(), "libretranslate")

check("loopback 127", Config.isLoopback("http://127.0.0.1:5000"), true)
check("loopback 127 block", Config.isLoopback("http://127.1.2.3:5000"), true)
check("loopback localhost", Config.isLoopback("http://localhost:5000"), true)
check("loopback ipv6", Config.isLoopback("http://[::1]:5000"), true)
check("loopback lan", Config.isLoopback("http://192.168.1.10:5000"), false)
check("loopback nonsense", Config.isLoopback("127.0.0.1:5000"), false)

-- The report main.lua builds out of a result ---------------------------------

local OfflineTranslate = dofile("offlinetranslate.koplugin/main.lua")

-- The rule that keeps single words with the built-in dictionaries: build the
-- plugin against a fake ReaderHighlight and ask the registered button whether
-- it wants to be shown.
local highlight_buttons = {}
local core_menu_calls = {}
local fake_highlight = {
    addToHighlightDialog = function(_self, idx, fn_button)
        highlight_buttons[idx] = fn_button
    end,
    selected_text = nil,
    -- Stands in for the core method the plugin wraps.
    onShowHighlightMenu = function(_self, index)
        core_menu_calls[#core_menu_calls + 1] = index or "no index"
    end,
}
local plugin = setmetatable({
    document = {},
    ui = {
        menu = { registerToMainMenu = function() end },
        highlight = fake_highlight,
    },
}, { __index = OfflineTranslate })
plugin:init()

check("button registered after the built-in one",
    highlight_buttons["07_translate_offline"] ~= nil, true)
local offline_button = highlight_buttons["07_translate_offline"](fake_highlight)
check("button text", offline_button.text, "Translate (offline)")

local function shownFor(selection)
    fake_highlight.selected_text = selection and { text = selection } or nil
    return offline_button.show_in_highlight_dialog_func()
end

check("phrase shows the button", shownFor("lonely village"), true)
check("sentence shows the button", shownFor("He was born in a lonely village."), true)
check("selection across a line break", shownFor("lonely\nvillage"), true)
check("single word stays with the dictionary", shownFor("village"), false)
check("hyphen does not split a word", shownFor("well-known"), false)
check("apostrophe does not split a word", shownFor("don't"), false)
check("padded single word", shownFor("  village \n"), false)
check("no selection at all", shownFor(nil), false)

check("report companion full",
    OfflineTranslate:connectionReport({
        provider = "companion", endpoint = "http://127.0.0.1:8787",
        engine = "bergamot", version = "0.1.0", protocol = 1,
        source_lang = "en", target_lang = "pl", pair_supported = true,
    }),
    "Connected to Companion app at http://127.0.0.1:8787.\n" ..
    "Engine: bergamot 0.1.0\n" ..
    "Model for translating from en to pl is installed.")

check("report companion no model",
    OfflineTranslate:connectionReport({
        provider = "companion", endpoint = "http://127.0.0.1:8787",
        engine = "bergamot", source_lang = "en", target_lang = "de",
        pair_supported = false,
    }),
    "Connected to Companion app at http://127.0.0.1:8787.\n" ..
    "Engine: bergamot\n" ..
    "No model installed for translating from en to de.")

check("report libretranslate",
    OfflineTranslate:connectionReport({
        provider = "libretranslate", endpoint = "http://127.0.0.1:5000",
        source_lang = "en", target_lang = "pl", pair_supported = true,
    }),
    "Connected to LibreTranslate at http://127.0.0.1:5000.\n" ..
    "Model for translating from en to pl is installed.")

check("report mismatch",
    OfflineTranslate:connectionReport({
        provider = "companion", endpoint = "http://127.0.0.1:8787",
        engine = "bergamot", protocol = 4, protocol_mismatch = "server_newer",
    }),
    "The server at http://127.0.0.1:8787 speaks a newer protocol than this plugin. Update the plugin.")

Config.set("provider", "libretranslate")
Config.setEndpoint("libretranslate", "http://127.0.0.1:5000")

-- Which languages a picker offers ---------------------------------------------

local function choiceCodes(list, setting, source_lang)
    local codes = {}
    for _, choice in ipairs(OfflineTranslate.languageChoices(list, setting, source_lang)) do
        codes[#codes + 1] = choice.code
    end
    return table.concat(codes, " ")
end

-- One model installed, en to pl: pl is a language this server knows and cannot
-- translate anything from, so it is a target and never a source.
local one_model = {
    { code = "en", name = "English", targets = { "pl" } },
    { code = "pl", name = "Polish", targets = {} },
}
check("source list drops what translates nothing", choiceCodes(one_model, "source_lang"), "en")
check("targets narrowed to what the source reaches",
    choiceCodes(one_model, "target_lang", "en"), "pl")
check("a source that reaches nothing offers nothing",
    choiceCodes(one_model, "target_lang", "pl"), "")

-- A server that does not report targets narrows nothing: unknown is not the
-- same answer as none, and hiding every language would be the worse mistake.
local no_targets = { { code = "en", name = "English" }, { code = "pl", name = "Polish" } }
check("sources with no targets reported", choiceCodes(no_targets, "source_lang"), "en pl")
check("targets with none reported", choiceCodes(no_targets, "target_lang", "en"), "en pl")

-- Same when the configured source is not one this server has at all.
check("targets for a source the server does not know",
    choiceCodes(one_model, "target_lang", "de"), "en pl")

check("name carried through for the label",
    OfflineTranslate.languageChoices(one_model, "source_lang")[1].name, "English")
check("nothing to offer at all", choiceCodes({}, "source_lang"), "")

-- Picking a language stores the code the providers are given, and the name only
-- to show. The name belongs to the code, not to the setting: a settings file
-- edited by hand must not make one language wear another one's name.
Config.setLanguage("source_lang", "de", "German")
check("picked code stored", Config.get("source_lang"), "de")
check("picked name remembered", Config.getLanguageName("de"), "German")
check("other codes unaffected", Config.getLanguageName("fr"), nil)
Config.set("source_lang", "fr") -- what a hand-edited file looks like
check("a code nobody named has no name", Config.getLanguageName("fr"), nil)
Config.setLanguage("target_lang", "de", nil) -- a server that reports no names
check("a nameless pick keeps the name it had", Config.getLanguageName("de"), "German")
Config.setLanguage("source_lang", "en", "English")
Config.setLanguage("target_lang", "pl", "Polish")

-- Messages -------------------------------------------------------------------

local context = { endpoint = "http://127.0.0.1:8787", source_lang = "en", target_lang = "pl" }
check("message unreachable", Errors.message("unreachable", context),
    "Cannot reach the translation server at http://127.0.0.1:8787.")
check("message model_missing", Errors.message("model_missing", context),
    "No model installed for translating from en to pl.")
check("message timeout", Errors.message("timeout", context),
    "The translation server did not respond in time.")
check("message server_error", Errors.message("server_error", context),
    "The translation server reported an error.")
check("message loading", Errors.message("loading", context),
    "The translation server is still loading models. Try again in a moment.")
check("message bad_response", Errors.message("bad_response", context),
    "The translation server sent an unexpected response.")
check("message unknown code", Errors.message(nil, nil),
    "The translation server sent an unexpected response.")
check("message server_newer",
    Errors.message("bad_response", { endpoint = "http://x", protocol_mismatch = "server_newer" }),
    "The server at http://x speaks a newer protocol than this plugin. Update the plugin.")
check("message server_older",
    Errors.message("bad_response", { endpoint = "http://x", protocol_mismatch = "server_older" }),
    "The server at http://x speaks an older protocol than this plugin. Update the server.")

-- Every message has a Polish translation, and keeps its placeholders.
I18n.setLanguage("pl")
check("catalog language", I18n.getLanguage(), "pl")
for _, code in ipairs({ "unreachable", "timeout", "model_missing", "server_error", "loading", "bad_response" }) do
    local message = Errors.message(code, context)
    check("pl message translated: " .. code, message:find("translation server") == nil, true)
    if code == "unreachable" then
        check("pl message keeps endpoint", message:find("127.0.0.1:8787", 1, true) ~= nil, true)
    elseif code == "model_missing" then
        check("pl message keeps langs", message:find("en") ~= nil and message:find("pl") ~= nil, true)
    end
end
I18n.setLanguage("en")

-- The bubble: where it lands, and when it gives up ---------------------------

-- Stub metrics (stubs/koreader_widgets.lua): screen 1000x1400, a character is
-- 10px wide, a line 24px tall, the frame adds 2*(border 1 + padding 5) = 12px
-- on both axes, the gap to the selection is 2px and to the screen edge 10px.
local BubbleWidget = require("offlinetranslate/bubblewidget")

local function bubbleFor(translation, boxes)
    return BubbleWidget:newIfItFits{ text = translation, boxes = boxes }
end

local mid_page = { { x = 100, y = 600, w = 400, h = 30 } }
local bubble = bubbleFor("Ala ma kota", mid_page)
check("bubble above a selection mid-page", bubble ~= nil, true)
check("bubble is as wide as its text", bubble.movable.anchor.w, 11 * 10 + 12)
check("bubble centred on the selection", bubble.movable.anchor.x, 239) -- 100 + 400/2 - 122/2
check("bubble anchored one gap above", bubble.movable.anchor.y, 598)
check("bubble anchor spans the selection", bubble.movable.anchor.h, 34) -- 600+30+2 - 598

-- Two lines of selection with no room above: the bubble goes below, and
-- centres on the line it will sit next to, not on the first one.
local under_top_edge = {
    { x = 600, y = 5, w = 300, h = 30 },
    { x = 100, y = 40, w = 200, h = 30 },
}
bubble = bubbleFor("Ala ma kota", under_top_edge)
check("bubble below when the top of the page is taken", bubble ~= nil, true)
check("bubble centred on the last line", bubble.movable.anchor.x, 139) -- 100 + 200/2 - 122/2
check("bubble anchor starts at the selection", bubble.movable.anchor.y, 3)
check("bubble anchor ends below the selection", bubble.movable.anchor.h, 69) -- 40+30+2 - 3

-- Rectangles do not have to come in reading order.
local reversed = { under_top_edge[2], under_top_edge[1] }
check("bubble reads the selection edges in any order",
    bubbleFor("Ala ma kota", reversed).movable.anchor.y, 3)

-- Kept inside the screen margins, whichever edge the selection hugs.
check("bubble clamped at the right edge",
    bubbleFor("Ala ma kota", { { x = 950, y = 600, w = 40, h = 30 } }).movable.anchor.x,
    1000 - 10 - 122)
check("bubble clamped at the left edge",
    bubbleFor("Ala ma kota", { { x = 0, y = 600, w = 20, h = 30 } }).movable.anchor.x, 10)

-- Two independent reasons to fall back to the modal.
local two_lines = string.rep("wordy ", 17)
local seven_lines = string.rep("wordy ", 80)
check("long translation goes to the modal", bubbleFor(seven_lines, mid_page), nil)
check("long translation fits nowhere either",
    bubbleFor(seven_lines, { { x = 100, y = 40, w = 400, h = 1330 } }), nil)
check("short translation with no room goes to the modal",
    bubbleFor(two_lines, { { x = 100, y = 40, w = 400, h = 1330 } }), nil)
check("the same translation fits mid-page", bubbleFor(two_lines, mid_page) ~= nil, true)

check("no rectangles, no bubble", bubbleFor("Ala ma kota", {}), nil)
check("no text, no bubble", bubbleFor("", mid_page), nil)

-- Locating the selection on screen, including the ways it can fail.
local function boxesFor(ui, view, selected_text)
    local reader = setmetatable({ ui = ui, view = view }, { __index = OfflineTranslate })
    return reader:selectionBoxes({ selected_text = selected_text })
end

local identity_view = { pageToScreenTransform = function(_self, _page, rect) return rect end }
local offscreen_view = { pageToScreenTransform = function() return nil end }
local selection = { sboxes = mid_page, pos0 = { page = 3 } }

check("crengine rectangles are already on screen",
    boxesFor({}, identity_view, selection)[1].y, 600)
check("paged document transforms rectangles",
    boxesFor({ paging = true }, identity_view, selection)[1].y, 600)
check("page not on screen, no bubble",
    boxesFor({ paging = true }, offscreen_view, selection), nil)
check("paged document without a page, no bubble",
    boxesFor({ paging = true }, identity_view, { sboxes = mid_page }), nil)
check("no rectangles, no bubble", boxesFor({}, identity_view, { sboxes = {} }), nil)
check("no selection, no bubble", boxesFor({}, identity_view, nil), nil)
check("no view, no bubble", boxesFor({}, nil, selection), nil)

-- The bubble's way back to the selection menu -------------------------------

-- Stub button metrics: a row is 40px tall, its label needs 10px per character
-- plus 20px of padding on each side, and never less than 100px wide.
local function bubbleWithButton(translation, boxes)
    return BubbleWidget:newIfItFits{
        text = translation,
        boxes = boxes,
        button_text = "Selection menu",
        menu_callback = function() end,
    }
end

bubble = bubbleWithButton("Ala ma kota", mid_page)
check("bubble with a button fits mid-page", bubble ~= nil, true)
-- The label needs 14*10 + 40 = 180, which is wider than the translation's 110.
check("bubble widened to fit its button", bubble.movable.anchor.w, 180 + 12)
check("bubble without a button stays narrow", bubbleFor("Ala ma kota", mid_page).movable.anchor.w,
    110 + 12)

-- A button row costs height, so the same translation can fit without one and
-- not with it: 36px against 76px, in a gap of 50px above and 46px below.
local tight = { { x = 100, y = 52, w = 400, h = 1300 } }
check("bubble without a button fits the gap", bubbleFor("Ala ma kota", tight) ~= nil, true)
check("bubble with a button does not", bubbleWithButton("Ala ma kota", tight), nil)

-- Translating straight from a selection ---------------------------------------

-- The plugin wrapped fake_highlight:onShowHighlightMenu at init. Everything it
-- does not claim has to reach the core method untouched.
local translated_calls = {}
plugin.translateSelection = function(_self, claimed, _highlight, auto)
    translated_calls[#translated_calls + 1] = { text = claimed, auto = auto }
end

local function selectionMenu(selected, index)
    core_menu_calls, translated_calls = {}, {}
    fake_highlight.selected_text = selected and { text = selected } or nil
    fake_highlight:onShowHighlightMenu(index)
end

check("wrapper installed", plugin.core_highlight_menu ~= nil, true)

-- Default: the setting is off, so nothing changes for anyone.
selectionMenu("lonely village")
check("menu opens when the setting is off", #core_menu_calls, 1)
check("nothing translated when the setting is off", #translated_calls, 0)

Config.set("auto_translate", true)
check("setting stored", Config.get("auto_translate"), true)

selectionMenu("  He was born in a\n lonely village. ")
check("phrase translated instead of opening the menu", #core_menu_calls, 0)
check("translated text is cleaned up", translated_calls[1].text,
    "He was born in a\nlonely village.")
check("translation knows the menu never opened", translated_calls[1].auto, true)

selectionMenu("village")
check("single word still opens the menu", #core_menu_calls, 1)
check("single word never translated", #translated_calls, 0)

selectionMenu("lonely village", 7)
check("tapping a saved highlight opens the menu", #core_menu_calls, 1)
check("saved highlight never translated", #translated_calls, 0)

selectionMenu(string.rep("word ", 300))
check("selection past the limit opens the menu", #core_menu_calls, 1)
check("selection past the limit is not translated", #translated_calls, 0)

selectionMenu(nil)
check("no selection opens the menu", #core_menu_calls, 1)

-- And the patch comes back off.
plugin:onCloseDocument()
check("core method restored", plugin.core_highlight_menu, nil)
selectionMenu("lonely village")
check("menu opens again after the patch is removed", #core_menu_calls, 1)
check("nothing translated after the patch is removed", #translated_calls, 0)
plugin:onCloseDocument()
check("removing the patch twice is harmless", plugin.core_highlight_menu, nil)

-- A wrapper that could not be taken off (the reader was torn down before the
-- document closed) still opens the menu, and claims nothing: the core method is
-- held by the closure, not read back off a plugin that has already detached.
plugin:installAutoTranslate()
plugin.ui.highlight = nil
plugin:onCloseDocument()
plugin.ui.highlight = fake_highlight
selectionMenu("lonely village")
check("detached wrapper still opens the menu", #core_menu_calls, 1)
check("detached wrapper claims nothing", #translated_calls, 0)
Config.set("auto_translate", false)
check("setting cleared", Config.get("auto_translate"), false)

-- Looking for a server after an unreachable ----------------------------------

local COMPANION_HEALTH = '{"status":"ok","engine":"bergamot","version":"0.1.0","protocol":1}'
local COMPANION_NEWER = '{"status":"ok","engine":"bergamot","protocol":4}'
local LIBRE_AT_5000 = "GET http://127.0.0.1:5000/languages"
local COMPANION_AT_8787 = "GET http://127.0.0.1:8787/health"

local function detectWith(provider_id, endpoint, responses)
    reset(responses)
    Config.set("provider", provider_id)
    Config.setEndpoint(provider_id, endpoint)
    return Translator.detectServer()
end

-- The case this exists for: a fresh install points at the companion app on
-- 8787, and what is actually running on this desktop is LibreTranslate.
local found = detectWith("companion", "http://127.0.0.1:8787", {
    [LIBRE_AT_5000] = { code = 200, body = LIBRE_LANGUAGES },
})
check("finds the development backend", found and found.provider, "libretranslate")
check("finds it at its own address", found and found.endpoint, "http://127.0.0.1:5000")

check("nothing listening, nothing found",
    detectWith("companion", "http://127.0.0.1:8787", {}), nil)

-- The failed address is not probed again: it just answered with silence.
found = detectWith("companion", "http://127.0.0.1:8787", {
    [COMPANION_AT_8787] = { code = 200, body = COMPANION_HEALTH },
})
check("the address that just failed is skipped", found, nil)

-- The other direction, and the mistyped-port case in one: the configured
-- companion address is one digit off, and the app is on the default port.
found = detectWith("companion", "http://127.0.0.1:8788", {
    [COMPANION_AT_8787] = { code = 200, body = COMPANION_HEALTH },
})
check("falls back to the built-in address", found and found.provider, "companion")
check("and reports where it found it", found and found.endpoint, "http://127.0.0.1:8787")

-- A server answering a protocol this plugin cannot read is still an answer.
found = detectWith("libretranslate", "http://127.0.0.1:5000", {
    [COMPANION_AT_8787] = { code = 200, body = COMPANION_NEWER },
})
check("reports a server it cannot talk to", found and found.provider, "companion")
check("and says which side is behind", found and found.protocol_mismatch, "server_newer")

-- But a usable one wins, wherever it sits in the list.
found = detectWith("companion", "http://127.0.0.1:8788", {
    [COMPANION_AT_8787] = { code = 200, body = COMPANION_NEWER },
    [LIBRE_AT_5000] = { code = 200, body = LIBRE_LANGUAGES },
})
check("a usable server beats an unusable one", found and found.provider, "libretranslate")

-- Autodetection looks for a local server. An address on the network is one
-- somebody chose on purpose, and is never probed.
Config.setEndpoint("libretranslate", "http://192.168.1.10:5000")
found = detectWith("companion", "http://127.0.0.1:8787", {
    ["GET http://192.168.1.10:5000/languages"] = { code = 200, body = LIBRE_LANGUAGES },
})
check("an address off this device is not probed", found, nil)
Config.setEndpoint("libretranslate", "http://127.0.0.1:5000")

-- Probing uses its own short timeouts, not the ones a translation gets.
detectWith("companion", "http://127.0.0.1:8787", {})
check("probe block timeout", state.requests[1].block_timeout, 1)
check("probe total timeout", state.requests[1].total_timeout, 3)

-- Translations kept between sessions ------------------------------------------

local Cache = require("offlinetranslate/cache")

Config.set("provider", "libretranslate")
Config.setEndpoint("libretranslate", "http://127.0.0.1:5000")
Cache.clear()

-- What counts as the same request. Two selections that differ only in how the
-- line broke are one translation.
check("same text, same key",
    Cache.key("p", "e", "en", "pl", " to  wander\nworking "),
    Cache.key("p", "e", "en", "pl", "to wander working"))
check("different target, different key",
    Cache.key("p", "e", "en", "pl", "x") ~= Cache.key("p", "e", "en", "de", "x"), true)
check("different endpoint, different key",
    Cache.key("p", "e1", "en", "pl", "x") ~= Cache.key("p", "e2", "en", "pl", "x"), true)

check("nothing remembered yet", Translator.cached("to wander", "en", "pl"), nil)
Translator.remember("to wander", "en", "pl", "wędrować")
check("remembered", Translator.cached("to wander", "en", "pl"), "wędrować")
check("remembered through whitespace", Translator.cached(" to   wander ", "en", "pl"), "wędrować")
check("other language pair is a different question",
    Translator.cached("to wander", "en", "de"), nil)
check("one entry", Cache.count(), 1)

-- Switching provider or address must not serve what another server said.
Config.set("provider", "companion")
check("another provider does not see it", Translator.cached("to wander", "en", "pl"), nil)
Config.set("provider", "libretranslate")
Config.setEndpoint("libretranslate", "http://127.0.0.1:5001")
check("another address does not see it", Translator.cached("to wander", "en", "pl"), nil)
Config.setEndpoint("libretranslate", "http://127.0.0.1:5000")

-- The setting is a real off switch, in both directions.
Config.set("cache_enabled", false)
check("disabled, nothing is served", Translator.cached("to wander", "en", "pl"), nil)
Translator.remember("mist", "en", "pl", "mgła")
Config.set("cache_enabled", true)
check("disabled, nothing was kept", Translator.cached("mist", "en", "pl"), nil)
check("disabled, count unchanged", Cache.count(), 1)

-- Nothing reaches the disk until it is flushed: on a reader that means once per
-- suspend, not once per phrase.
local cache_file
for path in pairs(state.files) do
    if path:find("offlinetranslate_cache", 1, true) then cache_file = path end
end
check("the cache has a file of its own", cache_file ~= nil, true)
state.flushes = 0
Translator.remember("mist", "en", "pl", "mgła")
check("remembering does not write", state.flushes, 0)
Cache.flush()
check("flushing writes once", state.flushes, 1)
Cache.flush()
check("flushing again writes nothing", state.flushes, 1)
check("what was written is what is held",
    state.files[cache_file].entries ~= nil, true)

-- A server that came back with a different engine invalidates what the old one
-- produced - and only that server's.
Config.set("provider", "companion")
Config.setEndpoint("companion", "http://127.0.0.1:8787")
Translator.remember("mist", "en", "pl", "mgła (bergamot)")
Translator.noteResult({
    provider = "companion", endpoint = "http://127.0.0.1:8787",
    engine = "bergamot", version = "0.1.0", protocol = 1,
})
check("first engine report keeps entries", Translator.cached("mist", "en", "pl"), "mgła (bergamot)")
Translator.noteResult({
    provider = "companion", endpoint = "http://127.0.0.1:8787",
    engine = "bergamot", version = "0.1.0", protocol = 1,
})
check("same engine again keeps entries", Translator.cached("mist", "en", "pl"), "mgła (bergamot)")
Translator.noteResult({
    provider = "companion", endpoint = "http://127.0.0.1:8787",
    engine = "bergamot", version = "0.2.0", protocol = 1,
})
check("a new engine drops what the old one said", Translator.cached("mist", "en", "pl"), nil)
Config.set("provider", "libretranslate")
check("and leaves the other provider alone", Translator.cached("to wander", "en", "pl"), "wędrować")

-- LibreTranslate names no engine; treating that as "changed" would empty the
-- cache on every run.
Translator.noteResult({
    provider = "libretranslate", endpoint = "http://127.0.0.1:5000",
})
check("a provider with no engine drops nothing",
    Translator.cached("to wander", "en", "pl"), "wędrować")

-- Least recently used, not oldest: reading an entry has to save it.
Cache.clear()
for i = 1, 5000 do
    Translator.remember("phrase " .. i, "en", "pl", "tłumaczenie " .. i)
end
check("filled to the limit", Cache.count(), 5000)
check("the first entry is still there", Translator.cached("phrase 1", "en", "pl"), "tłumaczenie 1")
Translator.remember("one too many", "en", "pl", "za dużo")
check("still at the limit", Cache.count(), 5000)
check("the entry just read survived", Translator.cached("phrase 1", "en", "pl"), "tłumaczenie 1")
check("the least recently used one went", Translator.cached("phrase 2", "en", "pl"), nil)
check("the new one is in", Translator.cached("one too many", "en", "pl"), "za dużo")

-- The other limit: a reader who translates long sentences must not end up with
-- a file that takes a second to rewrite at every suspend.
Cache.clear()
local long = string.rep("x", 1000)
for i = 1, 2500 do
    Translator.remember(long .. i, "en", "pl", long)
end
check("held well under the entry limit by weight", Cache.count() < 2500, true)
check("but still holding a useful number", Cache.count() > 500, true)
check("the last phrase is the one kept", Translator.cached(long .. "2500", "en", "pl"), long)

Cache.clear()
check("clearing empties it", Cache.count(), 0)
local written = 0
for _ in pairs(state.files[cache_file].entries) do
    written = written + 1
end
check("clearing writes through, without waiting for a flush", written, 0)

-- Reopening: what a flush wrote is what the next session starts with. This
-- loads a second copy of the module, so it goes last - Translator still holds
-- the first one.
Translator.remember("to wander", "en", "pl", "wędrować")
Cache.flush()
package.loaded["offlinetranslate/cache"] = nil
local ReloadedCache = require("offlinetranslate/cache")
check("a new session finds what the last one wrote", ReloadedCache.count(), 1)
check("and can read it back",
    ReloadedCache.get(ReloadedCache.key("libretranslate", "http://127.0.0.1:5000",
        "en", "pl", "to wander")),
    "wędrować")

-- A file that survived being mangled must cost the reader a cache, not a
-- translation. Everything readable in it is kept.
local good_key = ReloadedCache.key("p", "e", "en", "pl", "good")
state.files[cache_file] = {
    clock = 5,
    engines = {},
    entries = {
        [good_key] = { text = "dobre", used = 1 },
        ["half written"] = { used = 2 },
        ["not even a table"] = "nonsense",
    },
}
package.loaded["offlinetranslate/cache"] = nil
local RecoveredCache = require("offlinetranslate/cache")
check("a mangled file loads without an error", RecoveredCache.count(), 1)
check("and keeps what was readable", RecoveredCache.get(good_key), "dobre")

print(string.format("%d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
