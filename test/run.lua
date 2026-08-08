--[[--
Runs the plugin's modules outside KOReader, on stubs, and checks what no smoke
test can reach: how a server's answer becomes a normalized error code, where a
bubble lands, which selections the plugin claims for itself, and how it goes
looking for a server. Everything a reader can see is checked by hand instead -
those scenarios live in the project's SMOKE-TESTS document, not here.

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

-- The charset is load-bearing, not decoration: a NanoHTTPD server decodes the
-- body as US-ASCII without it, and every non-ASCII byte becomes U+FFFD before
-- the JSON is parsed. Sending a Polish sentence is the whole point of the
-- plugin in one direction, so this header has a test of its own.
check("request declares utf-8", state.requests[1].headers["Content-Type"],
    "application/json; charset=utf-8")

-- Text with Polish diacritics reaches the request as the bytes it started as.
-- "książek" is the word that came back as "Ksi ek" from a server reading the
-- body as ASCII (Boox, 2026-08-05).
reset({ ["POST /translate"] = { code = 200, body = '{"translatedText":"books"}' } })
local polish = "wi\195\169cej ksi\196\133\197\188ek"
provider("libretranslate"):translate(polish, "pl", "en")
check("multibyte text survives encoding",
    require("rapidjson").decode(state.requests[1].body).q, polish)
check("content-length counts bytes, not characters",
    tonumber(state.requests[1].headers["Content-Length"]), #state.requests[1].body)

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

-- Built-in defaults -----------------------------------------------------------

-- Has to run before the first Config.set in this file: Config opens the
-- settings store once and keeps it, so every later case is reading a store
-- something has already written to. These are what a fresh install gets, and
-- what a reader who never opens the menu lives with, so they are worth pinning
-- down rather than leaving to a smoke test nobody repeats.
check("default marks phrases", Config.get("mark_remembered"), true)
check("default marks looked-up words", Config.get("mark_looked_up"), true)
check("default underlines on the first lookup", Config.get("lookup_threshold"), 1)
check("default remembers translations", Config.get("cache_enabled"), true)
check("default translates without the menu", Config.get("auto_translate"), true)

-- Facade ---------------------------------------------------------------------

Config.set("provider", "libretranslate")
Config.set("source_lang", "en")
Config.set("target_lang", "pl")

reset({ ["POST /translate"] = { code = 200, body = '{"translatedText":"Szybki lis."}' } })
text, err = Translator.translate("A quick fox.", "en", "pl")
check("facade text", text, "Szybki lis.")
check("facade err", err, nil)
-- One request, and there is nothing that could make it two: a translation is a
-- translation, with no handshake in front of it.
check("facade single request", #state.requests, 1)

reset({})
text, err = Translator.translate("Again.", "en", "pl")
check("facade unreachable", err, "unreachable")
check("facade unreachable text", text, nil)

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

reset({})
languages, err = Translator.languages()
check("facade languages unreachable", languages, nil)
check("facade languages unreachable err", err, "unreachable")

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
-- A selection is a selection, however many words it holds (D24): what sends a
-- single word to the dictionaries is the long press, which never gets here.
check("a dragged single word shows the button too", shownFor("village"), true)
check("a hyphenated one as well", shownFor("well-known"), true)
check("and an apostrophed one", shownFor("don't"), true)
check("padded single word", shownFor("  village \n"), true)
check("punctuation on its own has nothing to translate", shownFor("\226\128\148"), false)
check("nor has whitespace", shownFor("  \n "), false)
check("no selection at all", shownFor(nil), false)

check("report connected with a model",
    OfflineTranslate:connectionReport({
        provider = "libretranslate", endpoint = "http://127.0.0.1:5000",
        source_lang = "en", target_lang = "pl", pair_supported = true,
    }),
    "Connected to LibreTranslate at http://127.0.0.1:5000.\n" ..
    "Model for translating from en to pl is installed.")

check("report connected without one",
    OfflineTranslate:connectionReport({
        provider = "libretranslate", endpoint = "http://127.0.0.1:5000",
        source_lang = "en", target_lang = "de", pair_supported = false,
    }),
    "Connected to LibreTranslate at http://127.0.0.1:5000.\n" ..
    "No model installed for translating from en to de.")

-- A server that lists languages but not their targets cannot answer the
-- question, and the report says nothing rather than guessing.
check("report says nothing about an unknown pair",
    OfflineTranslate:connectionReport({
        provider = "libretranslate", endpoint = "http://127.0.0.1:5000",
        source_lang = "en", target_lang = "pl",
    }),
    "Connected to LibreTranslate at http://127.0.0.1:5000.")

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

local context = { endpoint = "http://127.0.0.1:5001", source_lang = "en", target_lang = "pl" }
check("message unreachable", Errors.message("unreachable", context),
    "Cannot reach the translation server at http://127.0.0.1:5001.")
check("message model_missing", Errors.message("model_missing", context),
    "No model installed for translating from en to pl.")
check("message timeout", Errors.message("timeout", context),
    "The translation server did not respond in time.")
check("message server_error", Errors.message("server_error", context),
    "The translation server reported an error.")
check("message bad_response", Errors.message("bad_response", context),
    "The translation server sent an unexpected response.")
check("message unknown code", Errors.message(nil, nil),
    "The translation server sent an unexpected response.")

-- The hint is the fresh-install case: nothing is listening because nothing was
-- ever started. It stays off every other code, where "ask the server" is all
-- anyone could say.
check("hint unreachable on loopback",
    Errors.hint("unreachable", context):find("this device is running", 1, true) ~= nil, true)
check("hint unreachable off device",
    Errors.hint("unreachable", { endpoint = "http://192.168.1.10:5000" })
        :find("at that address", 1, true) ~= nil, true)
check("hint without an endpoint assumes this device",
    Errors.hint("unreachable", nil):find("this device is running", 1, true) ~= nil, true)
for _, code in ipairs({ "timeout", "model_missing", "server_error", "bad_response" }) do
    check("no hint for " .. code, Errors.hint(code, context), nil)
end

-- Every message has a Polish translation, and keeps its placeholders.
I18n.setLanguage("pl")
check("catalog language", I18n.getLanguage(), "pl")
for _, code in ipairs({ "unreachable", "timeout", "model_missing", "server_error", "bad_response" }) do
    local message = Errors.message(code, context)
    check("pl message translated: " .. code, message:find("translation server") == nil, true)
    if code == "unreachable" then
        check("pl message keeps endpoint", message:find("127.0.0.1:5001", 1, true) ~= nil, true)
    elseif code == "model_missing" then
        check("pl message keeps langs", message:find("en") ~= nil and message:find("pl") ~= nil, true)
    end
end
for _, endpoint in ipairs({ "http://127.0.0.1:5001", "http://192.168.1.10:5000" }) do
    check("pl hint translated: " .. endpoint,
        Errors.hint("unreachable", { endpoint = endpoint }):find("Check that", 1, true) == nil, true)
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

-- The bubble's one button ----------------------------------------------------

-- Stub button metrics: a row is 40px tall, its label needs 10px per character
-- plus 20px of padding on each side, and never less than 100px wide.
local function bubbleWithButton(translation, boxes)
    return BubbleWidget:newIfItFits{
        text = translation,
        boxes = boxes,
        button_text = "Selection menu",
        button_callback = function() end,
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

-- Switched off, which stopped being the default in 0.6.0. The core menu has to
-- open untouched: that is the whole of what the off position promises, and it
-- is now a position somebody has to choose rather than one they are left in.
Config.set("auto_translate", false)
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

-- Whatever was dragged over is translated (D24). Counting words was the old
-- test, and it left a dragged single word reaching nothing at all: KOReader
-- does not call it a word selection either, so the dictionary never opened for
-- it. The long press, which is the dictionaries' gesture, never comes here.
selectionMenu("village")
check("a dragged single word is translated", #core_menu_calls, 0)
check("...as it stands", translated_calls[1].text, "village")

selectionMenu("self-efficacy")
check("a hyphenated compound too", #core_menu_calls, 0)
check("and it is translated whole", translated_calls[1].text, "self-efficacy")

selectionMenu("Terry’s")
check("an apostrophed word as well", #core_menu_calls, 0)
check("with the apostrophe as the book set it", translated_calls[1].text, "Terry’s")

selectionMenu("\226\128\148")
check("punctuation on its own opens the menu", #core_menu_calls, 1)
check("there is nothing there to translate", #translated_calls, 0)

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

-- Giving the selection back ---------------------------------------------------

-- Every way out of a translation has to end with the selection handed back,
-- because with "translate right away" nothing else can hand it back: the
-- selection menu, whose dismissal is what clears a selection in KOReader, never
-- opened. A selection nobody clears is not just a highlight left on the page -
-- `hold_pos` outlives it, and `ReaderHighlight:onTap` then reads every later tap
-- as one ending a long press and replays this translation instead of turning the
-- page, for as long as the document stays open.

local UIManager = require("ui/uimanager")
local core_show = UIManager.show
local popped_up = {}
UIManager.show = function(_self, widget)
    popped_up[#popped_up + 1] = widget
    return widget
end

-- Trapper, reduced to the two decisions the plugin makes with it: the task runs
-- (in-process here, not forked), and the reader can walk away from the wait.
local trapper = { dismissed = false }
package.loaded["ui/trapper"] = {
    wrap = function(_self, task) return task() end,
    dismissableRunInSubprocess = function(_self, task)
        if trapper.dismissed then
            return false
        end
        return true, task()
    end,
}

local menu_opened
-- A ReaderHighlight holding a selection, with the one thing that matters here:
-- `clear` counted. `highlight_dialog` is set on purpose - KOReader leaves it
-- pointing at a selection menu it has already closed (`ButtonDialog:onClose`
-- nils nothing), and reading it as "a menu is open, it will clear this" is what
-- made a bubble stop clearing anything at all.
local function readerHolding(selected)
    local cleared = 0
    local highlight = {
        selected_text = selected or { text = "father said", sboxes = mid_page },
        highlight_dialog = { closed_but_still_pointed_at = true },
        clear = function(this)
            cleared = cleared + 1
            this.selected_text = nil
            this.hold_pos = nil
        end,
    }
    menu_opened = 0
    popped_up = {}
    local selector = setmetatable({
        ui = { highlight = highlight },
        view = identity_view,
        core_highlight_menu = function() menu_opened = menu_opened + 1 end,
    }, { __index = OfflineTranslate })
    return selector, highlight, function() return cleared end
end

local function bubbleAsShown(selector, highlight, auto, remembered)
    selector:showTranslation({
        text = "father said",
        translated = "Ojciec powiedzia\197\130",
        highlight = highlight,
        auto = auto,
        remembered = remembered,
        source_lang = "en",
        target_lang = "pl",
    })
    return popped_up[#popped_up]
end

local selector, holding, clears = readerHolding()
local result_bubble = bubbleAsShown(selector, holding, true)
check("the translation went into a bubble", result_bubble ~= nil and result_bubble.fits, true)
result_bubble:onClose()
check("closing it clears the selection, whatever highlight_dialog says", clears(), 1)

-- The way back to the menu is the one exit that must not clear: the menu that
-- opens next is a menu about that selection.
selector, holding, clears = readerHolding()
bubbleAsShown(selector, holding, true):onButtonTap()
check("the way back to the menu keeps the selection", clears(), 0)
check("and opens the menu", menu_opened, 1)

-- A phrase that came back out of the cache is one the reader has looked up
-- before, and the answer to "again?" is the same one the underline offers:
-- "Learned". It matters most where the underline cannot be tapped at all,
-- because the reader highlighted those words themselves.
selector, holding = readerHolding()
check("a translation made just now carries no button",
    bubbleAsShown(selector, holding).button_text, nil)

Translator.remember("father said", "en", "pl", "Ojciec powiedzia\197\130")
selector, holding, clears = readerHolding()
local seen_before = bubbleAsShown(selector, holding, false, true)
check("one seen before offers Learned", seen_before.button_text, "Learned")
seen_before:onButtonTap()
check("...which forgets it", Translator.cached("father said", "en", "pl"), nil)
-- This exit does not run close_callback, so nothing else would.
check("...and still hands the selection back", clears(), 1)

-- In auto mode the button slot is owed to the menu that never opened: without it
-- the reader cannot reach highlighting, copying or a note at all.
Translator.remember("father said", "en", "pl", "Ojciec powiedzia\197\130")
selector, holding = readerHolding()
check("the way back to the menu outranks Learned",
    bubbleAsShown(selector, holding, true, true).button_text, "Selection menu")
Translator.forget("father said", "en", "pl")

-- A bubble is not modal, so a long press can start a new selection while one is
-- still open. Closing the older bubble then clears a selection it is not about.
selector, holding, clears = readerHolding()
local left_behind = bubbleAsShown(selector, holding, true)
holding.selected_text = { text = "seemed to point out", sboxes = mid_page }
left_behind:onClose()
check("a bubble left behind does not clear a newer selection", clears(), 0)

-- Walking away from the wait. Not the selection menu, unlike a failure: a tap
-- that says "stop" is answered with the page. But the selection still goes.
trapper.dismissed = true
reset()
Config.set("cache_enabled", false) -- straight past the cache, into the wait
selector, holding, clears = readerHolding()
selector:translateSelection("father said", holding, true)
check("a cancelled translation does not leave the selection behind", clears(), 1)
check("and does not answer a cancellation with a menu", menu_opened, 0)
trapper.dismissed = false

-- A failure is not the reader's doing, so it leads back to the menu that never
-- opened rather than throwing away the words they selected.
selector, holding, clears = readerHolding()
selector:translateSelection("father said", holding, true)
local failure = popped_up[#popped_up]
check("an unreachable server is reported", failure ~= nil and failure.icon, "notice-warning")
failure.dismiss_callback()
check("dismissing it opens the menu that never opened", menu_opened, 1)
check("and leaves the selection for that menu", clears(), 0)

-- The same failure reached from the selection menu: that menu has closed,
-- keeping the selection for a translation that is not coming.
selector, holding, clears = readerHolding()
selector:translateSelection("father said", holding)
popped_up[#popped_up].dismiss_callback()
check("a failure after the menu closed drops the selection", clears(), 1)
check("without reopening a menu nobody asked for", menu_opened, 0)

-- Refusing a selection outright is an exit like any other.
selector, holding, clears = readerHolding()
selector:translateSelection(string.rep("word ", 300), holding)
popped_up[#popped_up].dismiss_callback()
check("a selection too long to translate is not left behind", clears(), 1)

-- And nothing here reaches into a reader that has no highlight module: the
-- plugin runs in the file manager too.
check("no highlight module, nothing to clear and nothing to crash on",
    pcall(OfflineTranslate.releaseSelection, selector, nil), true)
check("nor one that no longer answers to clear",
    pcall(OfflineTranslate.releaseSelection, selector, { selected_text = nil }), true)

Config.set("cache_enabled", true)
UIManager.show = core_show
package.loaded["ui/trapper"] = nil

-- Looking for a server after an unreachable ----------------------------------

local LIBRE_AT_5000 = "GET http://127.0.0.1:5000/languages"

local function detectWith(endpoint, responses)
    reset(responses)
    Config.set("provider", "libretranslate")
    Config.setEndpoint("libretranslate", endpoint)
    return Translator.detectServer()
end

-- The case this exists for: the configured address is one digit off, and the
-- server is sitting on the built-in one.
local found = detectWith("http://127.0.0.1:5001", {
    [LIBRE_AT_5000] = { code = 200, body = LIBRE_LANGUAGES },
})
check("falls back to the built-in address", found and found.provider, "libretranslate")
check("and reports where it found it", found and found.endpoint, "http://127.0.0.1:5000")

check("nothing listening, nothing found", detectWith("http://127.0.0.1:5001", {}), nil)

-- The address that just failed is not probed again: it answered with silence a
-- moment ago, and asking twice would only make the reader wait twice.
found = detectWith("http://127.0.0.1:5000", {
    [LIBRE_AT_5000] = { code = 200, body = LIBRE_LANGUAGES },
})
check("the address that just failed is skipped", found, nil)

-- Something answering that is not a translation server is not a find.
found = detectWith("http://127.0.0.1:5001", {
    [LIBRE_AT_5000] = { code = 200, body = '{"status":"ok"}' },
})
check("an answer in the wrong shape is not a server", found, nil)

-- Autodetection looks for a local server. An address on the network is one
-- somebody chose on purpose, and is never probed.
found = detectWith("http://192.168.1.10:5000", {
    ["GET http://192.168.1.10:5000/languages"] = { code = 200, body = LIBRE_LANGUAGES },
})
check("an address off this device is not probed", found, nil)
check("only the loopback default was tried", #state.requests, 1)
check("and that is the address it went to", state.requests[1].url,
    "http://127.0.0.1:5000/languages")

-- Probing uses its own short timeouts, not the ones a translation gets.
detectWith("http://127.0.0.1:5001", {})
check("probe block timeout", state.requests[1].block_timeout, 1)
check("probe total timeout", state.requests[1].total_timeout, 3)

Config.setEndpoint("libretranslate", "http://127.0.0.1:5000")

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
-- One provider ships today, but the key keeps room for a second contract, the
-- same way the registry and the settings do.
check("different provider, different key",
    Cache.key("p1", "e", "en", "pl", "x") ~= Cache.key("p2", "e", "en", "pl", "x"), true)

check("nothing remembered yet", Translator.cached("to wander", "en", "pl"), nil)
Translator.remember("to wander", "en", "pl", "wędrować")
check("remembered", Translator.cached("to wander", "en", "pl"), "wędrować")
check("remembered through whitespace", Translator.cached(" to   wander ", "en", "pl"), "wędrować")
check("other language pair is a different question",
    Translator.cached("to wander", "en", "de"), nil)
check("one entry", Cache.count(), 1)

-- Pointing the plugin somewhere else must not serve what the last server said.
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

-- Listing what is remembered, and forgetting one at a time --------------------

-- The phrase a reader recognizes lives inside the key, so listing has to take it
-- back out. Everything before the text is separator-free, which is what makes
-- four splits enough however the phrase itself is punctuated.
local parsed = Cache.parseKey(Cache.key("libretranslate", "http://127.0.0.1:5000",
    "en", "pl", "to wander  home"))
check("a key parses back: provider", parsed.provider, "libretranslate")
check("a key parses back: endpoint", parsed.endpoint, "http://127.0.0.1:5000")
check("a key parses back: source", parsed.source_lang, "en")
check("a key parses back: target", parsed.target_lang, "pl")
check("a key parses back: the phrase, as it was stored", parsed.text, "to wander home")
check("what is not a key does not parse", Cache.parseKey("no separators here"), nil)

Cache.clear()
Translator.remember("to wander", "en", "pl", "wędrować")
Translator.remember("the mist", "en", "pl", "mgła")
Translator.remember("a heath", "en", "de", "eine Heide")

local listed = Cache.list()
check("everything held is listed", #listed, 3)
check("most recently used first", listed[1].text, "a heath")
check("then the one before it", listed[2].text, "the mist")
check("the translation comes with the phrase", listed[1].translated, "eine Heide")
check("and the pair it was made for", listed[1].target_lang, "de")

-- Looking must not decide what gets evicted next: a reader paging through the
-- list would otherwise reorder the whole cache by doing nothing to it.
local again = Cache.list()
check("looking does not make an entry recently used", again[3].used, listed[3].used)
check("so the order is the same next time", again[3].key, listed[3].key)

check("forgetting one says so", Cache.remove(listed[2].key), true)
check("forgetting it twice says there was nothing", Cache.remove(listed[2].key), false)
check("it is gone from the count", Cache.count(), 2)
check("gone from the list", #Cache.list(), 2)
check("gone from lookups", Translator.cached("the mist", "en", "pl"), nil)
check("what was not forgotten stays", Translator.cached("to wander", "en", "pl"), "wędrować")

-- Weight has to come off with the entry. A cache that had once held a long
-- phrase would otherwise keep evicting as though it still did.
Cache.clear()
local huge = string.rep("y", 1500 * 1024)
Translator.remember("huge", "en", "pl", huge)
check("one heavy entry is in", Cache.count(), 1)
Cache.remove(Cache.key("libretranslate", "http://127.0.0.1:5000", "en", "pl", "huge"))
local heavy = string.rep("z", 900 * 1024)
Translator.remember("heavy one", "en", "pl", heavy)
Translator.remember("heavy two", "en", "pl", heavy)
check("both fit once the heavy one was forgotten", Cache.count(), 2)

Cache.clear()

-- Rows of the list itself. What a Menu does with them is a smoke test; which
-- rows it is handed is this.
local Remembered = require("offlinetranslate/remembered")

check("no entries, no rows", #Remembered.rows({}), 0)

-- What the list narrows to. Ordered by Cache.list's rule (most recently used
-- first) on the way in, so the sorting below is doing real work.
local held = {
    { text = "wizard or mage", key = "k1", source_lang = "en", target_lang = "pl" },
    { text = "Od tego czasu", key = "k2", source_lang = "pl", target_lang = "en" },
    { text = "a lonely village", key = "k3", source_lang = "en", target_lang = "pl" },
    { text = "greatest voyager", key = "k4", source_lang = "en", target_lang = "pl" },
}
local shown, hidden = Remembered.visible(held, "en", "pl")
check("only the pair being read", #shown, 3)
check("and the rest is counted, not lost", hidden, 1)
check("sorted, first", shown[1].text, "a lonely village")
check("sorted, second", shown[2].text, "greatest voyager")
check("sorted, last", shown[3].text, "wizard or mage")

-- The three above are lower-case ASCII, where byte order and collation agree,
-- so the order they come back in is a real check. Nothing here asserts where a
-- capital or a diacritic lands: that is `strcoll` and a locale, and the stub is
-- a byte comparison - a test of it would only be checking the stub.
local everything, none_hidden = Remembered.visible(held, "en", "pl", true)
check("asked for all pairs, everything is there", #everything, 4)
check("and nothing is hidden", none_hidden, 0)
check("a pair nobody has translated into shows nothing",
    #Remembered.visible(held, "de", "fr"), 0)

local one_pair = Remembered.rows({
    { text = "to wander", source_lang = "en", target_lang = "pl" },
    { text = "the mist", source_lang = "en", target_lang = "pl" },
})
check("a row carries the phrase", one_pair[1].text, "to wander")
check("one pair everywhere is not worth repeating on every row",
    one_pair[1].mandatory, nil)

local two_pairs = Remembered.rows({
    { text = "to wander", source_lang = "en", target_lang = "pl" },
    { text = "eine Heide", source_lang = "de", target_lang = "pl" },
})
check("two pairs, so every row says which one it is", two_pairs[1].mandatory, "en → pl")
check("including the second", two_pairs[2].mandatory, "de → pl")
check("the entry travels with the row, so a tap knows what it opened",
    two_pairs[2].entry.text, "eine Heide")

-- Writing what is remembered out to a file -------------------------------------

local Export = require("offlinetranslate/export")

-- Escaping is the whole of the format: a tab would open a column and a newline
-- a row, and both are things a translation can come back holding.
check("a tab cannot open a column", Export.field("half\tway"), "half way")
check("a newline cannot open a row", Export.field("half\nway"), "half way")
check("whitespace collapses the way the cache keys it",
    Export.field("  half \t\n way  "), "half way")
check("a comma is not a separator here, and stays", Export.field("well, yes"), "well, yes")
check("text with nothing to escape is untouched", Export.field("wędrować"), "wędrować")
check("a field that is not there is empty, not an error", Export.field(nil), "")

check("one entry, one row of two columns",
    Export.serialize({ { text = "to wander", translated = "wędrować" } }),
    "to wander\twędrować\n")
check("one row per entry, in the order they were given",
    Export.serialize({
        { text = "the mist", translated = "mgła" },
        { text = "to wander", translated = "wędrować" },
    }),
    "the mist\tmgła\nto wander\twędrować\n")
check("nothing to write is an empty file, not a blank line", Export.serialize({}), "")

check("the language pair is in the name, because it is not in the file",
    Export.filename("en", "pl"), "offlinetranslate-en-pl.tsv")
-- Codes come from the settings file, and that can be edited by hand.
check("a language code cannot name a path", Export.filename("../etc", "pl"),
    "offlinetranslate-___etc-pl.tsv")
check("written where KOReader's own exporter writes",
    Export.path("en", "pl"):find("/clipboard/offlinetranslate-en-pl.tsv", 1, true) ~= nil, true)

-- The one part of the plugin that writes with `io`, so the one part checked
-- against a real file. Everything above this is arithmetic on strings.
local export_path = state.data_dir .. "/offlinetranslate-export-test.tsv"
local exported, export_err = Export.write(export_path, "to wander\twędrować\n")
check("writing says it worked", exported, true)
check("and has nothing to report", export_err, nil)
local exported_file = io.open(export_path, "r")
check("the file holds what was serialized, byte for byte",
    exported_file and exported_file:read("*a"), "to wander\twędrować\n")
if exported_file then exported_file:close() end

-- Exporting twice is a copy of what is remembered now, never a growing log.
Export.write(export_path, "the mist\tmgła\n")
exported_file = io.open(export_path, "r")
check("a second export replaces the first",
    exported_file and exported_file:read("*a"), "the mist\tmgła\n")
if exported_file then exported_file:close() end
os.remove(export_path)

check("a directory that is not there is reported, not raised",
    Export.write(state.data_dir .. "/no-such-directory/x.tsv", "x"), nil)

-- Where one word ends and the next begins -------------------------------------

-- Lua's %p and %s answer for ASCII and nothing else, so a page set in real
-- typography hands `util.splitToWords` back words with the punctuation still
-- attached: `“self` for a line reading “self-efficacy, and the same for a word
-- standing after an em dash. A phrase filed under "self" was then invisible on
-- the one page that opens it with a quotation mark.
local Words = require("offlinetranslate/words")
local EM_DASH = "\226\128\148" -- U+2014, as a book sets it

check("a word behind a curly quote is that word", Words.first("“self-efficacy"), "self")
check("a word behind a Polish opening quote", Words.first("„stary"), "stary")
check("a word behind a guillemet", Words.first("«le"), "le")
check("a word behind an opening single quote", Words.first("‘old"), "old")
check("a word after an em dash", #Words.split("performance”" .. EM_DASH .. "a"), 2)
check("a non-breaking space separates two words", #Words.split("mots\194\160aussi"), 2)
check("an ellipsis is not part of the word before it", Words.first("wait…"), "wait")
check("ASCII punctuation is still what it was", #Words.split("\"left to spare,\""), 3)
check("a page with nothing on it holds no words", #Words.split(""), 0)

-- The other question a selection is asked, and it is a small one (D24): does it
-- hold a word at all. How many there are is deliberately not counted.
check("one word is enough", Words.any("village"), true)
check("so is a hyphenated one", Words.any("self-efficacy"), true)
check("and an apostrophed one", Words.any("Terry’s"), true)
check("as are several", Words.any("left to spare"), true)
check("punctuation on its own holds no word", Words.any("…"), false)
check("nor does a dash", Words.any(EM_DASH), false)
check("nor whitespace", Words.any("  \n "), false)
check("nor nothing at all", Words.any(""), false)

-- Whole-word counting, for the words the page tokenizer splits in two and can
-- therefore never hold under their own name.
check("a hyphenated word is counted where it stands",
    Words.whole("called self-efficacy, and “self-efficacy is", "self-efficacy"), 2)
check("an apostrophed word too", Words.whole("don't stop, don't", "don't"), 2)
check("but not inside a longer word", Words.whole("humanity waited", "man"), 0)
check("the edges of the text count as edges", Words.whole("man", "man"), 1)
check("and so does an em dash",
    Words.whole("the man" .. EM_DASH .. "a man", "man"), 2)

-- Marking remembered phrases on the page --------------------------------------

local Marks = require("offlinetranslate/marks")

check("the page and the phrases are spelled the same way",
    Marks.normalize("  To   Wander\nHome "), "to wander home")

local index = Marks.buildIndex({
    { text = "to wander", source_lang = "en", target_lang = "pl", translated = "wędrować" },
    { text = "the mist", source_lang = "en", target_lang = "pl", translated = "mgła" },
    { text = "eine Heide", source_lang = "de", target_lang = "pl", translated = "wrzosowisko" },
}, {}, "en", "pl")
check("phrases are filed under their first word", index["to"][1].text, "to wander")
check("another source language is not this book's business", index["eine"], nil)

-- The endpoint is deliberately not part of this: pointing the plugin at another
-- server must not put every mark in the book out.
local moved_server = Marks.buildIndex({
    { text = "the mist", source_lang = "en", target_lang = "pl", endpoint = "http://127.0.0.1:5001" },
}, {}, "en", "pl")
check("a phrase remembered from another server still counts", moved_server["the"] ~= nil, true)

local two_targets = Marks.buildIndex({
    { text = "to wander", source_lang = "en", target_lang = "de", translated = "wandern" },
    { text = "to wander", source_lang = "en", target_lang = "pl", translated = "wędrować" },
}, {}, "en", "pl")
check("one phrase, one mark", #two_targets["to"], 1)
check("and it carries the pair that is configured",
    two_targets["to"][1].entry.translated, "wędrować")

-- Cache.list hands entries over most recently used first, which is what settles
-- this when neither of them is the configured pair.
local no_target = Marks.buildIndex({
    { text = "to wander", source_lang = "en", target_lang = "de", translated = "wandern" },
    { text = "to wander", source_lang = "en", target_lang = "fr", translated = "errer" },
}, {}, "en", "pl")
check("failing that, the one used most recently",
    no_target["to"][1].entry.translated, "wandern")

-- "to wander" is on this page twice, so its first word is looked up twice: the
-- phrase still has to come back once, or every "the" on a page would cost a
-- search of its own.
local page = "The mist rose. To wander home, to wander far."
local on_page = Marks.candidates(index, page)
check("both phrases on the page are found", #on_page, 2)
check("each of them once", on_page[2].text, "to wander")
check("counted for every time the page holds it", on_page[2].count, 2)
check("and once when it holds it once", on_page[1].count, 1)
check("a phrase that is not there is not found",
    #Marks.candidates(index, "Nothing of the sort."), 0)

-- The same page as a book sets it. The phrase opens right behind a quotation
-- mark, which used to leave it filed under a word the page did not appear to
-- hold.
check("a phrase behind a curly quote is still on the page",
    #Marks.candidates(index, "He found that “to wander home is the whole of it"), 1)

local crowded, crowded_page = {}, {}
for i = 1, 30 do
    crowded[i] = { text = "phrase number " .. i, source_lang = "en", target_lang = "pl" }
    crowded_page[i] = "phrase number " .. i
end
local capped, truncated = Marks.candidates(
    Marks.buildIndex(crowded, {}, "en", "pl"), table.concat(crowded_page, ". "))
check("a page cannot be covered in more marks than the limit", #capped, 20)
check("and the caller is told the list was cut", truncated, true)

-- Placing the phrases. The fake document answers the way crengine does: hits
-- carry xpointers, and a range that is not on screen has no rectangles.
local searches, selection_cleared = {}, false
local fake_document = {
    -- crengine highlights whatever findText finds, so the fake counts the calls
    -- that have to be cleaned up after.
    clearSelection = function() selection_cleared = true end,
    findText = function(_self, pattern, _origin, _direction, _ci, _page, _regex, max_hits)
        searches[#searches + 1] = { pattern = pattern, max_hits = max_hits }
        if pattern == "the mist" then
            return { { start = "on-screen", ["end"] = "on-screen-end" } }
        elseif pattern == "to wander" then
            return { { start = "elsewhere", ["end"] = "elsewhere-end" } }
        end
        return nil
    end,
    getScreenBoxesFromPositions = function(_self, pos0)
        if pos0 == "on-screen" then
            return { { x = 10, y = 20, w = 100, h = 30 } }
        end
        return {}
    end,
}
local located = Marks.locate(fake_document, on_page)
check("a phrase the document can place is marked", #located, 1)
check("with the rectangles the document gave", located[1].boxes[1].x, 10)
check("and it knows which phrase it is", located[1].text, "the mist")
-- The bound is what keeps a search from running off this page and through the
-- rest of the book: ask for exactly as many hits as the page text says exist.
check("the search is bounded by the count from the page", searches[2].max_hits, 2)
check("a hit that is not on screen is dropped, not drawn at a guess",
    located[2], nil)
-- Searching is not free of traces: crengine highlights what it finds, so the
-- last phrase asked for would sit there looking selected under a plugin whose
-- whole business is a quieter kind of mark.
check("what the searching highlighted is cleared again", selection_cleared, true)

-- Which phrase is under a finger. Two of them can be: a reader who translated
-- "the mist" and later "the mist rose" has both underlining the same words.
local overlapping = {
    { text = "the mist", entry = {}, boxes = { { x = 100, y = 200, w = 80, h = 20 } } },
    { text = "the mist rose", entry = {}, boxes = { { x = 100, y = 200, w = 140, h = 20 } } },
}
check("a tap away from every mark hits nothing",
    #Marks.at(overlapping, { x = 50, y = 400 }), 0)
check("a tap past the shorter phrase hits only the longer one",
    Marks.at(overlapping, { x = 220, y = 205 })[1].text, "the mist rose")
local both = Marks.at(overlapping, { x = 120, y = 205 })
check("a tap where they overlap hits both", #both, 2)
check("shortest first: it is the more specific of the two", both[1].text, "the mist")
check("the edge of a phrase still counts as the phrase",
    #Marks.at(overlapping, { x = 100, y = 200 }), 2)

local wrapped = {
    { text = "over two lines", entry = {}, boxes = {
        { x = 100, y = 200, w = 80, h = 20 },
        { x = 10, y = 220, w = 60, h = 20 },
    } },
}
check("a phrase running over two lines is one hit, not two",
    #Marks.at(wrapped, { x = 30, y = 230 }), 1)

-- Where the reader's own highlight is, the mark is not drawn: the tap there
-- belongs to the highlight already, and dots that cannot be tapped promise
-- something no finger can reach.
local first_line = wrapped[1].boxes[1]
check("no highlights on the page, nothing gives way",
    Marks.covered(first_line, nil), false)
check("nor when the reader has made none here",
    Marks.covered(first_line, {}), false)
check("a highlight over the words hides them",
    Marks.covered(first_line, { { rect = { x = 90, y = 198, w = 200, h = 24 } } }), true)
check("one word of it is enough, the tap goes the same way",
    Marks.covered(first_line, { { rect = { x = 170, y = 200, w = 40, h = 20 } } }), true)
check("a highlight elsewhere on the page changes nothing",
    Marks.covered(first_line, { { rect = { x = 100, y = 400, w = 200, h = 20 } } }), false)
-- Line boxes meet along an edge without either sitting on the other.
check("a highlight on the line above does not reach down a line",
    Marks.covered(first_line, { { rect = { x = 100, y = 180, w = 200, h = 20 } } }), false)
check("a box with no rectangle in it is not a highlight",
    Marks.covered(first_line, { { index = 3 } }), false)

-- And what that comes to on the page. The widget is the only part that asks
-- where the highlights are, because a highlight is made and unmade without the
-- page ever changing.
local MarksWidget = require("offlinetranslate/markswidget")
local function dottedLines(marks, highlights)
    local rows, lines = {}, {}
    local widget = MarksWidget:new{
        marks = marks,
        view = { highlight = { visible_boxes = highlights } },
    }
    widget:paintTo({ paintRect = function(_self, _x, y) rows[y] = true end })
    for y in pairs(rows) do
        lines[#lines + 1] = y
    end
    table.sort(lines)
    return lines
end

-- Dots sit inside the line box, at its foot: 200 + 20 - 2 and 220 + 20 - 2.
check("both lines of a phrase are underlined", #dottedLines(wrapped, nil), 2)
local half_highlighted = dottedLines(wrapped,
    { { rect = { x = 0, y = 198, w = 400, h = 20 } } })
check("a highlight over one line leaves the other one marked",
    #half_highlighted, 1)
check("...and it is the line the reader can still tap", half_highlighted[1], 238)
check("a highlight over the whole phrase leaves nothing to draw",
    #dottedLines(wrapped, {
        { rect = { x = 0, y = 198, w = 400, h = 20 } },
        { rect = { x = 0, y = 218, w = 400, h = 20 } },
    }), 0)
check("a page with no marks on it paints nothing",
    #dottedLines(nil, nil), 0)

-- The generation counter the index is rebuilt on -------------------------------

Cache.clear()
local gen = Cache.generation()
Translator.remember("to wander", "en", "pl", "wędrować")
check("remembering something new moves the generation", Cache.generation() > gen, true)

gen = Cache.generation()
Translator.cached("to wander", "en", "pl")
check("reading does not: it changes the order, not what is held", Cache.generation(), gen)
Translator.remember("to wander", "en", "pl", "wędrować")
check("remembering the same translation again does not", Cache.generation(), gen)

Translator.remember("to wander", "en", "pl", "błądzić")
check("a different translation for it does", Cache.generation() > gen, true)

gen = Cache.generation()
Cache.remove(Cache.key("libretranslate", "http://127.0.0.1:5000", "en", "pl", "to wander"))
check("forgetting one does", Cache.generation() > gen, true)

gen = Cache.generation()
Cache.clear()
check("clearing does", Cache.generation() > gen, true)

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

-- Counting what the reader looked up in a dictionary ---------------------------

local Lookups = require("offlinetranslate/lookups")
local lookups_file = state.settings_dir .. "/offlinetranslate_lookups.lua"

Lookups.clear()
check("a word nobody has looked up is not held", Lookups.count(), 0)
check("the first lookup is the first", Lookups.record("en", "wander"), 1)
check("and the second is the second", Lookups.record("en", "wander"), 2)
check("one word, however many lookups", Lookups.count(), 1)
check("case is not a different word", Lookups.record("en", "Wander"), 3)
check("but another language is", Lookups.record("pl", "wander"), 1)
check("...and is held separately", Lookups.count(), 2)

check("only the words past the threshold are underlined",
    Lookups.countAtLeast(2), 1)
check("a threshold nothing reaches underlines nothing",
    Lookups.countAtLeast(4), 0)
check("and the list is filtered the same way", #Lookups.list(2), 1)
check("which is not the same as forgetting the rest", #Lookups.list(1), 2)

-- The word is kept as it was looked up, because that is what a list shows; only
-- matching folds it.
Lookups.clear()
Lookups.record("pl", "Śmierć")
check("a word is shown the way it was looked up", Lookups.list()[1].text, "Śmierć")
check("and filed the way the page will spell it",
    Lookups.parseKey(Lookups.list()[1].key).word, Lookups.normalize("Śmierć"))

-- Importing KOReader's own history. The counts are what the history says, so a
-- word looked up three times over two years crosses any threshold at once.
Lookups.clear()
local added, counted = Lookups.import({
    { word = "wander", book_title = "A", time = 1 },
    { word = "mist", book_title = "A", time = 2 },
    { word = "wander", book_title = "B", time = 3 },
    { word = "wander", book_title = "B", time = 4 },
    { not_a_word = true },
}, "en")
check("every word in the history is new the first time", added, 2)
check("and every lookup of it is counted", counted, 4)
check("a word looked up three times arrives with three",
    Lookups.countAtLeast(3), 1)
check("an entry with no word in it is skipped, not imported", Lookups.count(), 2)
check("importing is written through, unlike a lookup",
    state.files[lookups_file] ~= nil, true)

Lookups.import({ { word = "wander" } }, "en")
check("importing twice adds to what is there rather than replacing it",
    Lookups.list(4)[1].text, "wander")
check("importing nothing is not an error", select(2, Lookups.import(nil, "en")), 0)

-- The generation counter, which is what tells the marks index it is stale.
local lookup_gen = Lookups.generation()
Lookups.record("en", "mist")
check("looking a known word up again moves the generation",
    Lookups.generation() > lookup_gen, true)
lookup_gen = Lookups.generation()
Lookups.remove(Lookups.key("en", "mist"))
check("forgetting one does too", Lookups.generation() > lookup_gen, true)
check("and there is nothing to forget twice",
    Lookups.remove(Lookups.key("en", "mist")), false)

-- Write-behind, the same bargain the cache makes.
Lookups.clear()
state.files[lookups_file] = nil
Lookups.record("en", "wander")
check("a lookup does not reach the disk on its own",
    state.files[lookups_file], nil)
Lookups.flush()
package.loaded["offlinetranslate/lookups"] = nil
local ReloadedLookups = require("offlinetranslate/lookups")
check("a new session finds what the last one wrote", ReloadedLookups.count(), 1)
check("with its count", ReloadedLookups.list()[1].count, 1)

-- Marking single words on the page ---------------------------------------------

local word_index = Marks.buildIndex({}, {
    { key = "en\0mist", lang = "en", text = "mist", count = 3 },
    { key = "pl\0mgla", lang = "pl", text = "mgla", count = 9 },
}, "en", "pl")
check("a word is filed under itself", word_index["mist"][1].text, "mist")
check("and marked as a word rather than a phrase",
    word_index["mist"][1].kind, "word")
check("a word from another language is not this book's business",
    word_index["mgla"], nil)

-- A word that is also a remembered phrase loses to the phrase, which has a
-- translation to show for itself.
local both_kinds = Marks.buildIndex(
    { { text = "mist", source_lang = "en", target_lang = "pl", translated = "mgła" } },
    { { key = "en\0mist", lang = "en", text = "mist", count = 3 } },
    "en", "pl")
check("one mark per text, not two", #both_kinds["mist"], 1)
check("and the phrase is the one kept", both_kinds["mist"][1].kind, "phrase")

-- The whole-word problem: crengine has no such search, so the page text has to
-- say both how many times the word is there and how many times its letters are.
local human_page = "A human hand. The man stopped. Humanity waited."
local man_index = Marks.buildIndex({}, {
    { key = "en\0man", lang = "en", text = "man", count = 2 },
}, "en", "pl")
local man = Marks.candidates(man_index, human_page)[1]
check("a word is counted only where it is a word", man.count, 1)
check("but the search has to be let past the ones inside other words",
    man.bound, 3)

local clean_page = "The man stopped. The man waited."
local clean_man = Marks.candidates(man_index, clean_page)[1]
check("where nothing is ambiguous the two numbers agree", clean_man.count, 2)
check("...which is what says no checking is needed", clean_man.bound, 2)
check("a word that is only ever inside another word is not on the page",
    #Marks.candidates(man_index, "Humanity waited."), 0)

-- A word the page tokenizer splits in two has no token of its own to be counted
-- by: "self-efficacy" is "self" and "efficacy" to it, so the page was asked for a
-- word it could never answer for, and the dots never appeared.
local compound_index = Marks.buildIndex({}, {
    { key = "en\0self-efficacy", lang = "en", text = "self-efficacy", count = 2 },
}, "en", "pl")
local compound = Marks.candidates(compound_index,
    "called self-efficacy, and “self-efficacy is both")[1]
check("a hyphenated word is on the page", compound ~= nil, true)
check("wherever it stands on it", compound.count, 2)
check("and the search is let as far as the letters go", compound.bound, 2)

-- Placing them. This document answers like crengine: findText matches letters,
-- so it offers the "man" inside "human" first, and only getWordFromPosition can
-- say which hit is a word.
local probes = 0
local word_document = {
    clearSelection = function() end,
    findText = function(_self, _pattern, _origin, _direction, _ci, _page, _regex, max_hits)
        local hits = {}
        for i = 1, max_hits do
            hits[i] = { start = "hit" .. i, ["end"] = "hit" .. i .. "-end" }
        end
        return hits
    end,
    getScreenBoxesFromPositions = function(_self, pos0)
        local at = tonumber(pos0:match("^hit(%d)")) or 1
        return { { x = 10, y = at * 100, w = 40, h = 20 } }
    end,
    -- "hit1" landed in "human", "hit2" is the word itself. Asked about the
    -- middle of a rectangle, which is where `locate` probes.
    getWordFromPosition = function(_self, pos)
        probes = probes + 1
        return { word = pos.y < 150 and "human" or "man" }
    end,
}
local placed = Marks.locate(word_document, { man })
check("the hit inside a longer word is dropped", #placed, 1)
check("and the one that is really the word is kept", placed[1].boxes[1].y, 200)
check("it is still known to be a word", placed[1].kind, "word")

probes = 0
Marks.locate(word_document, { clean_man })
check("an unambiguous word costs no extra questions of the document", probes, 0)

-- A document that cannot answer the question loses the ambiguous marks rather
-- than underlining the wrong half of a word.
local mute_document = {
    clearSelection = function() end,
    findText = word_document.findText,
    getScreenBoxesFromPositions = word_document.getScreenBoxesFromPositions,
}
check("without that call the ambiguous ones are dropped, not guessed at",
    #Marks.locate(mute_document, { man }), 0)
check("while the unambiguous ones are unaffected",
    #Marks.locate(mute_document, { clean_man }), 2)

-- The list of them --------------------------------------------------------------

local LookedUp = require("offlinetranslate/lookedup")

local words = {
    { key = "en\0mist", lang = "en", text = "mist", count = 2 },
    { key = "pl\0mgla", lang = "pl", text = "mgla", count = 5 },
    { key = "en\0wander", lang = "en", text = "Wander", count = 3 },
}
local shown_words, hidden_words = LookedUp.visible(words, "en")
check("only the language being read", #shown_words, 2)
check("and the reader is told how much that hid", hidden_words, 1)
check("in alphabetical order", shown_words[1].text, "Wander")
check("every language when asked for", #LookedUp.visible(words, "en", true), 3)

local one_language = LookedUp.rows(LookedUp.visible(words, "en"))
check("a row says how many times the word defeated the reader",
    one_language[1].mandatory, "3")
-- Two rows can otherwise read identically: "to" the English word and "to" the
-- Polish one are different entries with nothing else to tell them apart.
local many_languages = LookedUp.rows(LookedUp.visible(words, "en", true))
check("unless the list holds more than one language, which matters more",
    many_languages[2].mandatory, "pl")
check("...and then no row shows a count", many_languages[1].mandatory, "en")

-- Underlining a word the moment it crosses the threshold -----------------------

-- `Lookups` here is the instance main.lua holds: it was required before the
-- reload above, which is what makes these two agree about what has been counted.
-- The document answers the way crengine does: asked for the segments of a
-- range, it gives one rectangle per line the range runs over.
local segments_asked
local segmented_document = {
    getScreenBoxesFromPositions = function(_self, pos0, _pos1, get_segments)
        segments_asked = get_segments
        if pos0 == "over-two-lines" then
            return {
                { x = 900, y = 200, w = 100, h = 20 },
                { x = 100, y = 220, w = 60, h = 20 },
            }
        elseif pos0 == "off-page" then
            return {}
        end
        return { { x = 100, y = 200, w = 80, h = 20 } }
    end,
}

-- `rolling` is what decides whether the refresh in front of this one has a page
-- to read: `visiblePageText` answers for crengine documents and no others, so a
-- reader without it exercises the mark placed from the selection alone.
local function readerLookingAt(selected_text, document, rolling)
    local widget = { marks = nil }
    return setmetatable({
        marks_widget = widget,
        document = document,
        ui = { rolling = rolling, highlight = { selected_text = selected_text } },
    }, { __index = OfflineTranslate }), widget
end

local function marksAfterLookingUp(word, selected_text, document, rolling)
    local reader, widget = readerLookingAt(selected_text, document, rolling)
    reader:onWordLookedUp(word)
    return widget.marks or {}
end

local on_screen = { { x = 100, y = 200, w = 80, h = 20 } }
Config.set("mark_looked_up", true)
Config.set("source_lang", "en")
Config.set("lookup_threshold", 2)

Lookups.clear()
check("the first lookup underlines nothing",
    #marksAfterLookingUp("wander", { text = "wander", sboxes = on_screen }), 0)
check("but it is counted", Lookups.countAtLeast(1), 1)

-- No searching happens here: the rectangles are the ones the gesture that asked
-- for the definition already worked out.
local crossed = marksAfterLookingUp("wander", { text = "wander", sboxes = on_screen })
check("the second underlines it there and then", #crossed, 1)
check("where the selection already was", crossed[1].boxes[1].x, 100)
check("as a word, so a tap opens the dictionary", crossed[1].kind, "word")
check("and it knows which tally row to forget",
    crossed[1].entry.key, Lookups.key("en", "wander"))

check("a word already past the threshold is not marked twice",
    #marksAfterLookingUp("wander", { text = "wander", sboxes = on_screen }), 0)

-- The rectangles belong to what the reader dragged over. If KOReader tidied
-- that into a different word, they would underline the wrong thing.
Lookups.clear()
Lookups.record("en", "mist")
check("rectangles from another word are not used",
    #marksAfterLookingUp("mist", { text = "the mist rose", sboxes = on_screen }), 0)

-- A lookup from the file manager, or typed in, has no page behind it.
Lookups.clear()
Lookups.record("en", "mist")
check("no selection, nothing to draw and nothing to crash on",
    #marksAfterLookingUp("mist", nil), 0)
Lookups.clear()
Lookups.record("en", "mist")
check("a selection with no rectangles either",
    #marksAfterLookingUp("mist", { text = "mist", sboxes = {} }), 0)

-- At a threshold of one there is no waiting: the first lookup marks it.
Config.set("lookup_threshold", 1)
Lookups.clear()
check("with the threshold at one, the first lookup is the crossing",
    #marksAfterLookingUp("wander", { text = "wander", sboxes = on_screen }), 1)

-- A word broken across a line end. The selection carries one rectangle for it,
-- and that one is the bounding box of two lines - left margin to right - so a
-- rule along its foot would underline the whole lower line. The document is
-- asked for the segments instead.
Lookups.clear()
local wrapped_word = marksAfterLookingUp("intermingled", {
    text = "intermingled",
    pos0 = "over-two-lines",
    pos1 = "over-two-lines-end",
    sboxes = { { x = 100, y = 200, w = 900, h = 40 } },
}, segmented_document)
check("a word broken across a line end is underlined line by line",
    #wrapped_word[1].boxes, 2)
check("on the first line, from where the word starts",
    wrapped_word[1].boxes[1].x, 900)
check("and on the second, stopping where it ends",
    wrapped_word[1].boxes[2].w, 60)
check("which is what asking for the segments means", segments_asked, true)

-- A word on one line is the same question with one answer, and the bounding box
-- it would have used is that same rectangle.
Lookups.clear()
local one_line = marksAfterLookingUp("wander", {
    text = "wander",
    pos0 = "on-one-line",
    pos1 = "on-one-line-end",
    sboxes = on_screen,
}, segmented_document)
check("a word on one line is underlined once", #one_line[1].boxes, 1)

-- A document with no segments to give is not left with nothing to draw: a paged
-- one has no such call, and there a word cannot be broken across lines anyway.
Lookups.clear()
local no_call = marksAfterLookingUp("wander", { text = "wander", sboxes = on_screen })
check("without that call the selection's own rectangle is used",
    no_call[1].boxes[1].x, 100)
Lookups.clear()
local no_answer = marksAfterLookingUp("wander", {
    text = "wander",
    pos0 = "off-page",
    pos1 = "off-page-end",
    sboxes = on_screen,
}, segmented_document)
check("and when the call answers with nothing, the same",
    no_answer[1].boxes[1].x, 100)

-- Every occurrence on the page, not only the one under the finger --------------

-- A document that answers about the page the way crengine does: the text the
-- reader can see, and one hit per occurrence when asked to find something in it.
local searched, restored
local page_document = {
    getTextFromPositions = function()
        return { text = "The mist rose. The mist stayed." }
    end,
    findText = function(_self, pattern, _origin, _direction, _ci, _page, _regex, max_hits)
        searched = pattern
        local hits = {}
        for i = 1, max_hits do
            hits[i] = { start = "hit" .. i, ["end"] = "hit" .. i .. "-end" }
        end
        return hits
    end,
    -- "sel" is what the selection carries; the rest are what the search found.
    getScreenBoxesFromPositions = function(_self, pos0)
        if pos0 == "sel" then
            return on_screen
        end
        return { { x = (tonumber(pos0:match("^hit(%d)")) or 1) * 300, y = 400, w = 80, h = 20 } }
    end,
    clearSelection = function() end,
    getTextFromXPointers = function() restored = true end,
}

local selected_mist = { text = "mist", pos0 = "sel", pos1 = "sel-end", sboxes = on_screen }

Config.set("lookup_threshold", 2)
Lookups.clear()
Lookups.record("en", "mist")
local repeated = marksAfterLookingUp("mist", selected_mist, page_document, true)
check("the crossing underlines every occurrence on the page", #repeated, 2)
check("which took a search for the word", searched, "mist")
check("the first is where the page says it is", repeated[1].boxes[1].x, 300)
check("and the second too, rather than under the finger", repeated[2].boxes[1].x, 600)
check("the selection the definition is about is put back after it",
    restored, true)

-- The safety net. A word whose letters also sit inside a longer word on this
-- page is dropped by `Marks.locate` when the document will not say which hit is
-- which - and a reader who has just asked what "man" means would see nothing.
local mute_page_document = {
    getTextFromPositions = function()
        return { text = "A human hand. The man stopped." }
    end,
    findText = page_document.findText,
    getScreenBoxesFromPositions = page_document.getScreenBoxesFromPositions,
    clearSelection = function() end,
    getTextFromXPointers = function() end,
}
Lookups.clear()
Lookups.record("en", "man")
local ambiguous = marksAfterLookingUp("man",
    { text = "man", pos0 = "sel", pos1 = "sel-end", sboxes = on_screen },
    mute_page_document, true)
check("a hit the document will not vouch for underlines nothing", #ambiguous, 1)
check("but the word looked up is still underlined, from the selection",
    ambiguous[1].boxes[1].x, 100)

-- Same net, the other way a search comes back empty.
local blind_document = {
    getTextFromPositions = page_document.getTextFromPositions,
    findText = function() return nil end,
    getScreenBoxesFromPositions = page_document.getScreenBoxesFromPositions,
    clearSelection = function() end,
    getTextFromXPointers = function() end,
}
Lookups.clear()
Lookups.record("en", "mist")
local unfound = marksAfterLookingUp("mist", selected_mist, blind_document, true)
check("a search that finds nothing at all leaves the word underlined once",
    #unfound, 1)
check("under the finger, where it certainly is", unfound[1].boxes[1].x, 100)

-- Taking them off the screen again ---------------------------------------------

-- What "Learned" has to undo. The marks go from the widget by themselves; the
-- dots are still on the screen, because neither the bubble nor the dictionary
-- popup was ever over them.
local forgetful, forgetful_widget = readerLookingAt(nil, page_document, true)
forgetful.view = { dialog = "reader" }
forgetful_widget.marks = {
    { text = "mist", kind = "word", boxes = { { x = 300, y = 400, w = 80, h = 20 } } },
    { text = "mist", kind = "word", boxes = { { x = 600, y = 400, w = 80, h = 20 } } },
    { text = "rose", kind = "word", boxes = { { x = 20, y = 1000, w = 60, h = 20 } } },
}
check("a word is looked for wherever it stands, not once",
    #forgetful:marksFor("mist"), 2)
check("and nothing else comes with it", #forgetful:marksFor("rose"), 1)

state.repaints = {}
forgetful:repaintMarks(forgetful:marksFor("mist"))
check("each underline repaints the lines it was on", #state.repaints, 2)
check("in the mode that does not flash an e-ink screen", state.repaints[1].mode, "ui")
check("a region as wide as the word, not as the page between two of them",
    state.repaints[1].region.w, 80)

-- A phrase over two lines is one mark, and its two rectangles are one region:
-- that is the case `showMark` has always repainted, and it stays that way.
state.repaints = {}
forgetful:repaintMarks({
    { text = "the mist", boxes = {
        { x = 900, y = 400, w = 100, h = 20 },
        { x = 100, y = 420, w = 60, h = 20 },
    } },
})
check("one mark, one region, however many lines it runs over", #state.repaints, 1)
check("covering both of them", state.repaints[1].region.h, 40)

-- The promise the feature makes when it is off.
Config.set("mark_looked_up", false)
Lookups.clear()
marksAfterLookingUp("wander", { text = "wander", sboxes = on_screen })
check("switched off, nothing is counted at all", Lookups.count(), 0)
Config.set("mark_looked_up", true)
Config.set("lookup_threshold", 2)

print(string.format("%d checks, %d failures", checks, failures))
os.exit(failures == 0 and 0 or 1)
