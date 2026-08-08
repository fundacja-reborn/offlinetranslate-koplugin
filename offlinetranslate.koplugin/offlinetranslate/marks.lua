--[[--
Which remembered phrases are on the page in front of the reader.

A phrase looked up once is worth recognizing when it comes back - forty pages
later, or in another book entirely. That is where the learning happens, and it
is why the cache being global earns its keep here rather than only saving a
model some seconds.

**The document is never asked "where is this phrase".** `findText` scans the
whole book for one pattern (`CreDocument:findText`), so asking it per remembered
phrase would cost one book scan each, on every page turn - and the cost would be
dominated by the phrases that are *not* there, which is nearly all of them.
KOReader's own search wraps that call in `Device:setIgnoreInput` "to avoid ANRs
on Android", which is the platform this plugin targets.

So the question is turned around. The document is asked **once** for the text it
is showing; the matching happens here, against an index keyed by the first word
of each phrase. Per page that is one hash lookup per word on the page, and the
cost does not grow with the size of the cache. Only phrases the page text
actually contains are then handed back to the document for their position, which
makes that scan stop almost immediately - it is looking for something that is
right there.

Measured on the target device (Boox Page, EPUB, index of 5000 phrases): 1-2 ms
per page turn all told, and 9-12 ms for the one case this design is built to
avoid - a phrase that is not in the book at all.

Matching is literal. "stary człowiek" will not light up on "starego człowieka":
there is no lemmatization here, and the value lands on short fixed expressions,
which is also where a phrase translation helps a reader most.

**Two kinds of mark, one pipeline.** Phrases come from the translation cache;
single words come from the tally of dictionary lookups, which the plugin keeps
without ever translating a word itself. They are indexed, found and placed by
the same code, and differ in exactly two places: a word has to match a whole
word rather than a run of letters inside one (below), and tapping it opens the
dictionary rather than a translation (`main.lua`).

@module offlinetranslate.marks
--]]--

local logger = require("logger")
local util = require("util")

local Marks = {}

--- Phrases marked on one page before the rest are dropped.
--
-- A page where twenty remembered phrases match is already pathological, and the
-- rectangles are what costs: this is a bound on drawing, not on searching. When
-- it bites it is logged, because a silent cap reads afterwards like "everything
-- was covered".
local LIMIT = 20

--- Text as the index and the page are both spelled: lower case, whitespace
-- collapsed. `util.stringLower` rather than `string.lower`, which only knows
-- ASCII - a plugin whose whole subject is other languages cannot fold "Śmierć"
-- to "śmierć" with the C locale.
function Marks.normalize(text)
    return (util.stringLower(text):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

--- Whether a piece from `util.splitToWords` is a word rather than the
-- punctuation and whitespace it hands back between them.
local function isWord(piece)
    return not piece:find("^[%s%p]*$")
end

--- First word of a phrase, by the same tokenizer the page is read with.
--
-- Both sides have to agree, or a phrase that opens with a quotation mark would
-- be filed under `"the` and never found under the page's `the`.
local function firstWord(text)
    for _, piece in ipairs(util.splitToWords(text)) do
        if isWord(piece) then
            return piece
        end
    end
end

--- Builds the lookup used on every page: first word -> marks starting with it.
--
-- Narrowed to the configured source language, and to nothing else. In
-- particular **not** to the endpoint, even though the cache key holds one:
-- pointing the plugin at another server must not silently extinguish every mark
-- in the book. Where one phrase was translated into two languages, the
-- configured target wins, and failing that the one used most recently - which
-- is why the list arrives in that order.
--
-- Words arrive already filtered by how many times they were looked up: the
-- threshold is the reader's setting, and keeping it out of here leaves this
-- function with one job. A word that is somehow also a remembered phrase loses
-- to the phrase, which has a translation to show for itself.
--
-- @tparam table list from `Cache.list`
-- @tparam table words from `Lookups.list`, already above the threshold
-- @string source_lang configured source language
-- @string target_lang configured target language
-- @treturn table index
function Marks.buildIndex(list, words, source_lang, target_lang)
    local best = {}
    for _, entry in ipairs(list) do
        if entry.source_lang == source_lang then
            local text = Marks.normalize(entry.text)
            local kept = best[text]
            if not kept then
                best[text] = { kind = "phrase", entry = entry }
            elseif entry.target_lang == target_lang
                and kept.entry.target_lang ~= target_lang then
                best[text] = { kind = "phrase", entry = entry }
            end
        end
    end
    for _, word in ipairs(words or {}) do
        if word.lang == source_lang then
            local text = Marks.normalize(word.text)
            if not best[text] then
                best[text] = { kind = "word", entry = word }
            end
        end
    end

    local index = {}
    for text, mark in pairs(best) do
        local first = firstWord(text)
        if first then
            index[first] = index[first] or {}
            table.insert(index[first], {
                text = text,
                kind = mark.kind,
                entry = mark.entry,
            })
        end
    end
    return index
end

--- How many times a phrase appears in the page text.
--
-- Not curiosity: it is what lets the document be asked for exactly as many
-- positions as there are, and no more. Ask for one too many and the search runs
-- off the end of the page and through the rest of the book looking for it.
local function occurrences(haystack, needle)
    local found, from = 0, 1
    while true do
        local at = haystack:find(needle, from, true)
        if not at then
            return found
        end
        found = found + 1
        from = at + 1
    end
end

--- Marks that the page text contains.
--
-- Each mark is checked once however many times its first word occurs on the
-- page: without that, a phrase starting with "the" would be tested for every
-- "the" on the page, which is work for nothing.
--
-- **A word has to be a whole word.** crengine has no such thing as a whole-word
-- search - its flags cover diacritics, hyphens and spaces, and the only way
-- past that is a regular expression, which costs more than this whole module.
-- So a word gets two numbers instead of one. `count` is how many times the page
-- holds it as a word, counted from the same tokens the index is keyed by, and
-- it is what should end up underlined. `bound` is how many times the page holds
-- those letters at all, "man" inside "human" included, and it is what the
-- search has to be allowed to find before it gives up - because that is the
-- order crengine will hand them over in.
--
-- Where the two agree there is nothing ambiguous on this page and `locate` can
-- take every hit, which is the ordinary case and costs exactly what it did
-- before. Where they differ, the hits have to be checked one by one.
--
-- Phrases keep a single number: a run of words with spaces in it is not going
-- to turn up inside another word, and giving the shipped path a second
-- codepath to be wrong in buys nothing.
--
-- @tparam table index from `Marks.buildIndex`
-- @string page_text text of the visible page
-- @int[opt] limit marks to return before giving up
-- @treturn table list of {text, kind, entry, count, bound}
-- @treturn bool whether the limit cut the list short
function Marks.candidates(index, page_text, limit)
    limit = limit or LIMIT
    local haystack = Marks.normalize(page_text)
    local pieces = util.splitToWords(haystack)

    -- One pass to learn what the page is made of, so a word's whole-word count
    -- is a table lookup rather than a scan of the page per word.
    local words_on_page = {}
    for _, piece in ipairs(pieces) do
        if isWord(piece) then
            words_on_page[piece] = (words_on_page[piece] or 0) + 1
        end
    end

    local seen, found = {}, {}
    for _, piece in ipairs(pieces) do
        local bucket = words_on_page[piece] and index[piece]
        if bucket then
            for _, mark in ipairs(bucket) do
                if not seen[mark.text] then
                    seen[mark.text] = true
                    local bound = occurrences(haystack, mark.text)
                    local count = bound
                    if mark.kind == "word" then
                        count = words_on_page[mark.text] or 0
                    end
                    if count > 0 then
                        if #found >= limit then
                            logger.info("offlinetranslate: more than", limit,
                                "marks on this page, showing the first", limit)
                            return found, true
                        end
                        found[#found + 1] = {
                            text = mark.text,
                            kind = mark.kind,
                            entry = mark.entry,
                            count = count,
                            bound = bound,
                        }
                    end
                end
            end
        end
    end
    return found, false
end

--- Whether a hit really is the word, and not the middle of a longer one.
--
-- Asked of the document rather than worked out from the page text, because the
-- page text cannot say which of several matches crengine handed back: a hit is
-- a pair of xpointers, and the only way to learn what is around them is to ask
-- what word covers the place they landed on. `getWordFromPosition` is the call
-- a long press on a word makes, given the middle of the first rectangle.
--
-- The second argument keeps it from drawing a selection, and `locate` clears
-- one anyway.
local function isWholeWord(document, boxes, text)
    if type(document.getWordFromPosition) ~= "function" then
        return false
    end
    local box = boxes[1]
    local found = document:getWordFromPosition({
        x = box.x + box.w / 2,
        y = box.y + box.h / 2,
    }, true)
    return found ~= nil and found.word ~= nil
        and Marks.normalize(found.word) == text
end

--- Where those marks are on screen.
--
-- One search per mark, bounded by the number of times the page text says its
-- letters occur. That bound is the whole reason this is affordable: the search
-- starts at the current page and stops as soon as it has that many hits, so it
-- never leaves the page it was asked about.
--
-- Hits that yield no rectangles are dropped rather than drawn at a guess.
-- crengine may answer with an occurrence sitting on the page before or after
-- the visible one (KOReader's own search says so and loops past them), and an
-- off-screen range simply has no boxes.
--
-- A word whose letters also sit inside a longer word on this page is checked
-- hit by hit, and only then; see `Marks.candidates` for why that case is the
-- rare one. A document that cannot answer the question loses those marks rather
-- than guessing at them - an underline in the wrong place reads as a bug, while
-- a missing one reads as a word not looked up often enough.
--
-- **Searching leaves a mark of its own.** crengine highlights what `findText`
-- finds - that is how KOReader's own search shows its results, and
-- `CreDocument` lists the call among those that "may have crengine do native
-- highlight or unhighlight". Asking for several phrases therefore leaves the
-- last one looking selected, in a plugin whose whole business here is a much
-- quieter kind of mark. What this function dirties, it cleans.
--
-- @tparam table document the KOReader document
-- @tparam table candidates from `Marks.candidates`
-- @treturn table list of {text, kind, entry, boxes}
function Marks.locate(document, candidates)
    local located = {}
    for _, mark in ipairs(candidates) do
        local bound = mark.bound or mark.count
        local ambiguous = bound > mark.count
        -- origin 0 (from the current page), forward, case-insensitive, no
        -- regex, no search flags - the arguments KOReader's own search uses.
        local hits = document:findText(mark.text, 0, 0, true, nil, false, bound, 0)
        local kept = 0
        for _, hit in ipairs(hits or {}) do
            -- Never more than the page says are there: a longer word can hold
            -- the letters several times over, and the hits past the count
            -- belong to occurrences this page does not have.
            if hit.start and kept < mark.count then
                local boxes = document:getScreenBoxesFromPositions(hit.start, hit["end"], true)
                if boxes and #boxes > 0
                    and (not ambiguous or isWholeWord(document, boxes, mark.text)) then
                    kept = kept + 1
                    located[#located + 1] = {
                        text = mark.text,
                        kind = mark.kind,
                        entry = mark.entry,
                        boxes = boxes,
                    }
                end
            end
        end
    end
    -- Unconditional: any of the searches above may have left a phrase
    -- highlighted, including one that yielded no rectangles.
    document:clearSelection()
    return located
end

--- Whether a point is inside a rectangle. Bounds inclusive at both ends, the
-- way KOReader tests a tap against its own highlights (`inside_box`,
-- readerhighlight.lua) - a finger landing on the edge of a phrase meant that
-- phrase.
local function inside(pos, box)
    return box.x <= pos.x and pos.x <= box.x + box.w
        and box.y <= pos.y and pos.y <= box.y + box.h
end

--- Marks under a point, shortest phrase first.
--
-- More than one can be under a finger: a reader who translated "the old man"
-- and later "the old man and the sea" has both underlining the same words. The
-- shortest goes first because that is the more specific of the two, and it is
-- what a chooser should offer at the top.
--
-- @tparam table marks from `Marks.locate`
-- @tparam table pos {x, y} in screen coordinates
-- @treturn table marks under the point, possibly none
function Marks.at(marks, pos)
    local hit = {}
    if not pos then
        return hit
    end
    for _, mark in ipairs(marks or {}) do
        for _, box in ipairs(mark.boxes) do
            if inside(pos, box) then
                hit[#hit + 1] = mark
                break -- one phrase, however many lines it runs over
            end
        end
    end
    table.sort(hit, function(a, b)
        if #a.text ~= #b.text then
            return #a.text < #b.text
        end
        return a.text < b.text -- so the order never depends on where they came from
    end)
    return hit
end

--- Whether one of the reader's own highlights is sitting on this rectangle.
--
-- A tap there already belongs to the highlight, not to the mark under it: a
-- reader's own annotation outranks a mark derived from a translation, which is
-- what `OfflineTranslate:onTapMark` hands the tap back for. Drawing follows the
-- same rule, because a dotted underline where the tap has been given away
-- promises something no finger can reach. Line by line rather than phrase by
-- phrase, so the dots stop exactly where the tap does and no sooner: a highlight
-- over one line of a phrase leaves the other line marked, and still tappable.
--
-- **Both rectangles are in screen coordinates**, which holds because marks exist
-- only on rolling documents (`OfflineTranslate:visiblePageText` asks no other
-- kind) and there `ReaderView` fills `visible_boxes` from
-- `getScreenBoxesFromPositions`. A paged document keeps page coordinates in
-- there instead, so whoever brings marks to those has to transform first.
--
-- Strict inequalities: the boxes of two neighbouring lines meet along an edge
-- without either sitting on the other, and a highlight one line up must not
-- extinguish the line below it.
--
-- @tparam table box one line of a mark, from `Marks.locate`
-- @tparam[opt] table highlights `ReaderView.highlight.visible_boxes`
-- @treturn bool
function Marks.covered(box, highlights)
    for _, highlight in ipairs(highlights or {}) do
        local rect = highlight.rect
        if rect
            and box.x < rect.x + rect.w and rect.x < box.x + box.w
            and box.y < rect.y + rect.h and rect.y < box.y + box.h then
            return true
        end
    end
    return false
end

return Marks
