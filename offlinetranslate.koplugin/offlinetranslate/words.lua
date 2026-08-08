--[[--
Where one word ends and the next begins.

Which words a page holds, so that a remembered phrase can be recognized on it
(`offlinetranslate.marks`), and whether a selection holds a word at all, which is
what a selection has to do to be this plugin's business (`main.lua`). One
tokenizer answers both, and it has to: an index built one way and a page read
another is an index that finds nothing.

**Lua cannot see typographic punctuation.** `%p` and `%s` are `ispunct` and
`isspace` from the C library, in the C locale, so they answer for ASCII and for
nothing else. Everything a typesetter actually reaches for is outside it: the
quotation marks `“ ” „ « ‘`, the en and em dashes, the ellipsis `…`, the
non-breaking space. `util.splitToWords` splits on `[%s%p]+`, so on a real page a
line reading `“self-efficacy` holds a word spelled `“self`, and a phrase filed
under `self` is invisible on the one page that opens it with a quotation mark. A
word standing after an em dash or an ellipsis goes the same way. That was the bug
this module was written for; `Words.plain` is the fix.

@module offlinetranslate.words
--]]--

local util = require("util")

local Words = {}

--- The punctuation and spaces `%p` and `%s` cannot see, as UTF-8 byte patterns:
-- one line per block, which is what keeps this to two lines instead of a list of
-- characters. Blocks rather than a hand-picked set because a book will find the
-- one character that was left out, and neither block holds a letter of any
-- script.
local BREAKS = {
    -- U+00A0 no-break space, U+00A1 ¡, U+00AB «, U+00AD soft hyphen,
    -- U+00B7 ·, U+00BB », U+00BF ¿. Picked out one by one: their neighbours in
    -- Latin-1 include ª and º, which are letters in Spanish and Portuguese.
    "\194[\160\161\171\173\183\187\191]",
    -- U+2000..U+207F: the spaces, dashes, quotation marks, ellipsis, bullets,
    -- primes and footnote marks of the General Punctuation block.
    "\226[\128-\129][\128-\191]",
}

--- What each edge of a word is allowed to touch: ASCII punctuation and space,
-- plus the marks above, which Lua would otherwise take for part of the word.
local EDGES = { "[%s%p]" }
for _, pattern in ipairs(BREAKS) do
    EDGES[#EDGES + 1] = pattern
end

--- Text with every space and punctuation mark outside ASCII replaced by a plain
-- space, so that `%s` and `%p` can see them.
--
-- **Byte offsets do not survive this** - a three-byte quotation mark leaves one
-- space behind - so it is for tokenizing and nothing else. Whatever has to point
-- back into the page (a search pattern, an occurrence count) works on the text
-- itself.
function Words.plain(text)
    -- Both blocks above start with one of these two bytes, and a page turn runs
    -- this over every word on the page: text with nothing to replace should not
    -- pay for a pass per block to find that out.
    if not text:find("[\194\226]") then
        return text
    end
    for _, pattern in ipairs(BREAKS) do
        text = text:gsub(pattern, " ")
    end
    return text
end

--- The words of a piece of text, as both a page and the index over it are read.
--
-- `util.splitToWords` underneath rather than a tokenizer of our own, because of
-- CJK: it splits those scripts character by character, which is the only reason
-- a mark in them can be found at all, and that knowledge belongs to KOReader
-- rather than here. All this adds is the punctuation it cannot see.
--
-- @string text
-- @treturn table words, without the punctuation between them
function Words.split(text)
    local words = {}
    for _, piece in ipairs(util.splitToWords(Words.plain(text))) do
        -- What splitToWords hands back between words: it is asked to return the
        -- separators too, and after `plain` they are all ASCII.
        if not piece:find("^[%s%p]*$") then
            words[#words + 1] = piece
        end
    end
    return words
end

--- First word of a piece of text, by the tokenizer the page is read with.
--
-- Both sides have to agree, or a phrase that opens with a quotation mark would
-- be filed under `“the` and never found under the page's `the`. Not
-- `Words.split(text)[1]`, because this runs once per remembered phrase whenever
-- the index is rebuilt, and the rest of the phrase is of no interest here.
function Words.first(text)
    for _, piece in ipairs(util.splitToWords(Words.plain(text))) do
        if not piece:find("^[%s%p]*$") then
            return piece
        end
    end
end

--- Whether the character before `at` ends a word.
--
-- Four bytes hold whatever character stands there, UTF-8 needing no more than
-- that, and a fixed slice keeps this off the length of the page. The slice ends
-- on a character boundary because `at` is where a match starts.
local function edgeBefore(text, at)
    if at <= 1 then
        return true
    end
    local chunk = text:sub(math.max(1, at - 4), at - 1)
    for _, pattern in ipairs(EDGES) do
        if chunk:find(pattern .. "$") then
            return true
        end
    end
    return false
end

--- Whether the character at `at` starts a new word.
local function edgeAfter(text, at)
    if at > #text then
        return true
    end
    local chunk = text:sub(at, at + 3)
    for _, pattern in ipairs(EDGES) do
        if chunk:find("^" .. pattern) then
            return true
        end
    end
    return false
end

--- How many times a text holds `word` as a word of its own, rather than inside a
-- longer one.
--
-- The count `Marks.candidates` normally takes from the page's own words, for the
-- words the page tokenizer cannot hold as one: `self-efficacy` and `don't` are
-- split by the hyphen and the apostrophe, so they are never a token, and asking
-- the page for them by name always answered nothing.
--
-- @string haystack text to look in
-- @string word
-- @treturn int
function Words.whole(haystack, word)
    local found, from = 0, 1
    while true do
        local at = haystack:find(word, from, true)
        if not at then
            return found
        end
        if edgeBefore(haystack, at) and edgeAfter(haystack, at + #word) then
            found = found + 1
        end
        from = at + 1
    end
end

--- Whether a piece of text holds a word at all - which is the whole of what
-- makes a selection this plugin's business (D24).
--
-- How many there are is deliberately not asked. Counting words was the old test
-- ("one word belongs to the dictionaries") and it kept meeting readers from the
-- wrong side: a dragged `self-efficacy`, then a dragged `Todd's`, each time a
-- selection menu that did nothing by itself. What the count could never see is
-- that the reader had already said which of the two paths they wanted, with the
-- gesture: a long press is the dictionary's and never reaches this plugin, while
-- dragging is what somebody does when they want the thing they dragged over.
--
-- @string text a selection, already cleaned up
-- @treturn bool
function Words.any(text)
    return Words.first(text) ~= nil
end

return Words
