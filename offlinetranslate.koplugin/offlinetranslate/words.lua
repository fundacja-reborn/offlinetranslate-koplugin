--[[--
Where one word ends and the next begins.

Two questions are asked of a piece of text in this plugin, and both of them are
about word boundaries. Which words a page holds, so that a remembered phrase can
be recognized on it (`offlinetranslate.marks`). And whether a selection is one
word or several, which is what decides between the dictionaries and this plugin
(`main.lua`). They are asked differently and answered differently, so they live
here together where the difference can be seen.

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

--- Characters that stand inside a word rather than between two, in either the
-- typewriter or the typographic spelling. A hyphen is deliberately not one of
-- them (D23): "self-efficacy" is two words, "don't" is one.
local JOINS = {
    ["'"] = true,
    ["\226\128\153"] = true, -- U+2019 right single quotation mark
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

--- Whether a character stands between two words, for a reader looking at them.
local function breaks(char)
    if JOINS[char] then
        return false
    end
    if #char == 1 then
        return char:find("[%s%p]") ~= nil
    end
    for _, pattern in ipairs(BREAKS) do
        if char:find(pattern) then
            return true
        end
    end
    return false
end

--- Whether a piece of text holds more than one word - the question that decides
-- whether a selection is this plugin's business (D23).
--
-- Not `#Words.split(text) > 1`, and the difference is the point. That tokenizer
-- has to agree with the page, so it breaks on every punctuation mark, hyphen and
-- apostrophe alike. This one answers for what a reader sees: "self-efficacy" is
-- two words joined by a hyphen and worth translating, while "don't" and
-- "Terry's" are one word and belong to the dictionaries.
--
-- @string text a selection, already cleaned up
-- @treturn bool
function Words.several(text)
    local words, inside = 0, false
    for _, char in ipairs(util.splitToChars(text)) do
        if breaks(char) then
            inside = false
        elseif not inside then
            words, inside = words + 1, true
            if words > 1 then
                return true
            end
        end
    end
    return false
end

return Words
