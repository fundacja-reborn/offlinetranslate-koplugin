--[[--
Minimal gettext-compatible translation lookup for this plugin.

KOReader's own gettext (`frontend/gettext.lua`) serves a single text domain -
"koreader", loaded from `l10n/<lang>/koreader.mo` - so strings of an out-of-tree
plugin can never reach it. This module keeps the familiar calling convention,
`_("Some string")`, but resolves against catalogs shipped inside the plugin.

English is the source language. An unknown UI language, a missing catalog or a
missing key all fall back to the msgid itself, so a translation gap degrades to
English instead of breaking the UI.

Usage:
    local _ = require("offlinetranslate/i18n")
    local T = require("ffi/util").template

    _("Translate")
    T(_("Cannot reach the translation server at %1."), endpoint)

@module offlinetranslate.i18n
--]]--

local logger = require("logger")

local SOURCE_LANG = "en"

-- Catalogs live under a plugin-specific path on purpose. PluginLoader prepends
-- the plugin root to `package.path` for every plugin, and `package.loaded` is
-- shared process-wide, so a module required as plain "i18n" or "l10n/pl" would
-- collide with any other plugin shipping the same name. See
-- frontend/pluginloader.lua (PluginLoader:_load).
local CATALOG_PATH = "offlinetranslate/l10n/"

local catalog = {}
local current_lang = SOURCE_LANG

--- Locale codes KOReader stores are either bare ("pl", "de") or regional
-- ("pt_BR", "zh_CN"). Try the exact code first, then the bare language.
local function candidatesFor(locale)
    local list = {}
    if type(locale) == "string" and locale ~= "" then
        table.insert(list, locale)
        local base = locale:match("^([%a]+)[_%-]")
        if base then
            table.insert(list, base)
        end
    end
    return list
end

local function loadCatalog(lang)
    if lang == SOURCE_LANG then
        return {} -- msgid is already the English string
    end
    local ok, loaded = pcall(require, CATALOG_PATH .. lang)
    if ok and type(loaded) == "table" then
        return loaded
    end
    if ok then
        logger.warn("offlinetranslate: catalog", lang, "is not a table, ignoring")
    end
    return nil
end

local I18n = {}

--- Selects the catalog for a locale code, falling back to English.
-- @string locale KOReader locale code, e.g. "pl", "pt_BR"
-- @treturn string the language actually in use
function I18n.setLanguage(locale)
    for _, lang in ipairs(candidatesFor(locale)) do
        local loaded = loadCatalog(lang)
        if loaded then
            catalog, current_lang = loaded, lang
            return current_lang
        end
    end
    catalog, current_lang = {}, SOURCE_LANG
    return current_lang
end

--- @treturn string language code currently used for the plugin UI
function I18n.getLanguage()
    return current_lang
end

--- Follows the KOReader UI language. Called on load; call again after the user
-- changes the language if the running instance is not restarted.
function I18n.followUiLanguage()
    local locale = G_reader_settings and G_reader_settings:readSetting("language")
    return I18n.setLanguage(locale)
end

I18n.followUiLanguage()

-- Callable module, mirroring `require("gettext")`: the returned value *is* `_`.
return setmetatable(I18n, {
    __call = function(_self, msgid)
        return catalog[msgid] or msgid
    end,
})
