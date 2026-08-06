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

--- Builds the lookup used on every page: first word -> phrases starting with it.
--
-- Narrowed to the configured source language, and to nothing else. In
-- particular **not** to the endpoint, even though the cache key holds one:
-- pointing the plugin at another server must not silently extinguish every mark
-- in the book. Where one phrase was translated into two languages, the
-- configured target wins, and failing that the one used most recently - which
-- is why the list arrives in that order.
--
-- @tparam table list from `Cache.list`
-- @string source_lang configured source language
-- @string target_lang configured target language
-- @treturn table index
function Marks.buildIndex(list, source_lang, target_lang)
    local best = {}
    for _, entry in ipairs(list) do
        if entry.source_lang == source_lang then
            local text = Marks.normalize(entry.text)
            local kept = best[text]
            if not kept then
                best[text] = entry
            elseif entry.target_lang == target_lang and kept.target_lang ~= target_lang then
                best[text] = entry
            end
        end
    end

    local index = {}
    for text, entry in pairs(best) do
        local first = firstWord(text)
        if first then
            index[first] = index[first] or {}
            table.insert(index[first], { text = text, entry = entry })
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

--- Remembered phrases that the page text contains.
--
-- Each phrase is checked once however many times its first word occurs on the
-- page: without that, a phrase starting with "the" would be tested for every
-- "the" on the page, which is work for nothing.
--
-- @tparam table index from `Marks.buildIndex`
-- @string page_text text of the visible page
-- @int[opt] limit phrases to return before giving up
-- @treturn table list of {text, entry, count}
-- @treturn bool whether the limit cut the list short
function Marks.candidates(index, page_text, limit)
    limit = limit or LIMIT
    local haystack = Marks.normalize(page_text)
    local seen, found = {}, {}

    for _, piece in ipairs(util.splitToWords(haystack)) do
        local bucket = isWord(piece) and index[piece]
        if bucket then
            for _, mark in ipairs(bucket) do
                if not seen[mark.text] then
                    seen[mark.text] = true
                    local count = occurrences(haystack, mark.text)
                    if count > 0 then
                        if #found >= limit then
                            logger.info("offlinetranslate: more than", limit,
                                "remembered phrases on this page, marking the first", limit)
                            return found, true
                        end
                        found[#found + 1] = {
                            text = mark.text,
                            entry = mark.entry,
                            count = count,
                        }
                    end
                end
            end
        end
    end
    return found, false
end

--- Where those phrases are on screen.
--
-- One search per phrase, bounded by the number of times the page text says it
-- occurs. That bound is the whole reason this is affordable: the search starts
-- at the current page and stops as soon as it has that many hits, so it never
-- leaves the page it was asked about.
--
-- Hits that yield no rectangles are dropped rather than drawn at a guess.
-- crengine may answer with an occurrence sitting on the page before or after
-- the visible one (KOReader's own search says so and loops past them), and an
-- off-screen range simply has no boxes.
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
-- @treturn table list of {text, entry, boxes}
function Marks.locate(document, candidates)
    local located = {}
    for _, mark in ipairs(candidates) do
        -- origin 0 (from the current page), forward, case-insensitive, no
        -- regex, no search flags - the arguments KOReader's own search uses.
        local hits = document:findText(mark.text, 0, 0, true, nil, false, mark.count, 0)
        for _, hit in ipairs(hits or {}) do
            if hit.start then
                local boxes = document:getScreenBoxesFromPositions(hit.start, hit["end"], true)
                if boxes and #boxes > 0 then
                    located[#located + 1] = {
                        text = mark.text,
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

return Marks
