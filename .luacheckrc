-- Static analysis config for the plugin sources.
--
-- The plugin runs inside KOReader's LuaJIT environment, so the settings below
-- mirror KOReader's own .luacheckrc where it matters: same standard library,
-- same globals injected by reader.lua.

std = "luajit"
unused_args = false
self = false -- ignore implicit self

globals = {
    "G_reader_settings",
    "G_defaults",
}

exclude_files = {
    "vendor/**/*.lua",
    "tmp/**/*.lua",
}

max_line_length = 120

-- A msgid is data, not code. It cannot be wrapped without either changing the
-- string or breaking the grep-based extractor in tools/check-i18n.sh, which
-- needs the literal on one line - and a translation is routinely longer than
-- its English source. These two files are nothing but translatable literals,
-- so the limit is dropped for them and enforced everywhere else.
files["offlinetranslate.koplugin/_meta.lua"] = { max_line_length = false }
files["offlinetranslate.koplugin/offlinetranslate/l10n/*.lua"] = { max_line_length = false }

-- Every module must be a clean set of locals: a global write is a bug that only
-- shows up as cross-plugin corruption at runtime, so keep 111/112/113 fatal.
