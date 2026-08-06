--[[--
Remembered translations, written out as a file the reader can take away.

The plugin keeps what it has translated so that a phrase met a second time costs
no model time. The same entries are also a record of what somebody reading in a
language they are learning kept having to look up - and once it is a record, the
thing to want is to study it somewhere other than a reader. That means a file,
and the file worth writing is the one flashcard software already imports.

**Tab-separated, not comma-separated.** A phrase carries a comma far more often
than it carries a tab, so a TSV needs no quoting rules at all: taking the tabs
and the newlines out of a field is the whole of the escaping, and a quoting bug
in a file somebody imports once and trusts afterwards is an expensive kind. Anki
expects a tab by default, and every spreadsheet reads one.

**Two columns, and nothing else.** Anki maps columns onto the fields of a note,
so a third column of language codes would arrive as a third field - and the
two-field note everybody starts with either refuses the file or fills the wrong
side of a card with it. The language pair goes in the file name instead, where
nothing has to parse it. There is no date column either, for a plainer reason:
the cache holds no dates. `used` is a counter that orders evictions, not a
clock, and inventing one now would mean changing the format of a file released
versions already write.

**No header row.** Column names would import as a note of their own. What has to
be said to make an importer skip a line differs between them and between
versions, and a line that is only correct for some of them is worse than the
line not being there.

The file is written whole each time, replacing what was there: it is a copy of
what the plugin remembers now, not a log of exports.

@module offlinetranslate.export
--]]--

local DataStorage = require("datastorage")

--- What stands between the two columns, and the reason this is a TSV.
local SEPARATOR = "\t"

--- Where KOReader's own exporter writes by default
-- (`plugins/exporter.koplugin/main.lua`, `default_clipping_dir`). Writing to the
-- same place is one surprise fewer for anybody who goes looking for the file,
-- and KOReader creates the directory at startup, so it is there before this is
-- ever called (`datastorage.lua`, `initDataDir`).
local DIRECTORY = "clipboard"

local Export = {}

--- One field of one row, with everything that would break the file taken out.
--
-- A tab would open a column and a newline a row, so neither can survive in a
-- field; runs of whitespace then collapse for the same reason the cache
-- normalizes the text it keys on, which is that a phrase selected across a line
-- break is the same phrase.
--
-- @string[opt] text
-- @treturn string
function Export.field(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

--- The whole file, as one string.
-- @tparam table entries list of `{text, translated}`, in the order to write them
-- @treturn string
function Export.serialize(entries)
    local lines = {}
    for i, entry in ipairs(entries) do
        lines[i] = Export.field(entry.text) .. SEPARATOR .. Export.field(entry.translated)
    end
    if #lines == 0 then
        return ""
    end
    -- Every row ends with a newline, the last one included: an unterminated
    -- final line is the kind of thing one importer forgives and the next drops.
    lines[#lines + 1] = ""
    return table.concat(lines, "\n")
end

--- Language codes end up in a file name, and the settings file they come from
-- can be edited by hand. Anything that is not a letter, a digit, a dash or an
-- underscore is replaced, so a code holding a slash names no path.
local function safeCode(code)
    return (tostring(code):gsub("[^%w_%-]", "_"))
end

--- What the file is called. The language pair is in the name because it is not
-- in the file.
-- @string source_lang
-- @string target_lang
-- @treturn string
function Export.filename(source_lang, target_lang)
    return "offlinetranslate-" .. safeCode(source_lang) .. "-" .. safeCode(target_lang) .. ".tsv"
end

--- Where the file for a language pair goes.
-- @string source_lang
-- @string target_lang
-- @treturn string full path
function Export.path(source_lang, target_lang)
    -- `getFullDataDir` answers nil for a data directory that is neither
    -- absolute nor the working one. No install has that, but a nil here would
    -- build a path out of the word "nil", so the plain one stands in.
    local root = DataStorage:getFullDataDir() or DataStorage:getDataDir()
    return root .. "/" .. DIRECTORY .. "/" .. Export.filename(source_lang, target_lang)
end

--- Writes the file, and says why it could not rather than raising.
--
-- Replaces what was there. KOReader's exporter appends, because it collects
-- highlights from one book after another; this file is the whole of one
-- language pair, so appending would repeat every row already in it.
--
-- @string path
-- @string content
-- @treturn bool|nil true, or nil and the reason
function Export.write(path, content)
    local file, err = io.open(path, "w")
    if not file then
        return nil, err
    end
    local written, write_err = file:write(content)
    -- Closing is where a full device is noticed, so its answer counts as much
    -- as the write's.
    local closed, close_err = file:close()
    if not written then
        return nil, write_err
    end
    if not closed then
        return nil, close_err
    end
    return true
end

return Export
