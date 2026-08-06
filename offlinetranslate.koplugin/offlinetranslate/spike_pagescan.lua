--[[--
SPIKE - a measurement, not a feature. This branch is not for merging.

It answers one question and nothing else: can the plugin work out which
remembered phrases are on the page the reader is looking at, cheaply enough to
do it on every page turn, on the device this plugin targets - an e-ink Android
reader?

The design being measured never asks the document "where is this phrase".
`findText` scans the whole book for one pattern, so N remembered phrases would
cost N book scans per page turn, and the cost would be dominated by the phrases
that are *not* there. Instead the document is asked once for the text it is
currently showing, and the matching happens in Lua against an index keyed by the
first word of each phrase. Per page turn that is one extraction plus one hash
lookup per word on the page: a cost that does not grow with the size of the
cache. This is what the numbers have to confirm or destroy.

Four steps, and the last two are the risky ones:

1. extracting the visible text,
2. probing a full-sized index with the words of that page,
3. `findText` for a phrase that IS on the page - the plan for turning a match
   back into something drawable, cheap only because the scan stops at the first
   hit,
4. `findText` for a phrase that is nowhere in the book - the cliff a false
   positive from step 2 falls off, and the reason KOReader's own search wraps
   that call in `Device:setIgnoreInput` "to avoid ANRs on Android"
   (frontend/apps/reader/modules/readersearch.lua).

EPUB only. Paged documents have no open question: `getTextBoxes(doc, pageno)`
hands over one page's words with their rectangles and never touches the rest of
the document.

Nothing here is translated and nothing is written: a spike that put phrases in
the reader's cache would be measuring a mess it had made itself.

@module offlinetranslate.spike_pagescan
--]]--

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")

--- Pulled in when the spike is run, not when it is loaded. Both belong to
-- KOReader, so their search path stays valid at any point - unlike this
-- plugin's own modules, which PluginLoader's `package.path` restore makes a
-- top-of-file affair. Which is the point: main.lua has to require this module
-- at the top, the test harness loads main.lua, and it has no business growing
-- stubs for a measurement that will never be merged.
local Device, time

local Spike = {}

--- Repeats per step. The lowest time is what gets reported, not the average:
-- this is looking for the cost of the work, and everything above the minimum is
-- the device doing something else at the same time.
local REPEATS = 5

--- Phrases in the synthetic index. A full cache is the only interesting case,
-- and this is the cache's own entry limit.
local INDEX_SIZE = 5000

--- Words taken off the page to build phrases that are guaranteed to match.
local PLANTED_PHRASES = 3
local PLANTED_WORDS = 3

--- Milliseconds of one run of `fn`, lowest of `REPEATS`.
--
-- `time.monotonic` rather than `time.now`, which is the coarse clock: several
-- of these steps are expected to land under a millisecond, which is precisely
-- the resolution the coarse one gives up.
local function fastest(fn)
    local lowest
    for _ = 1, REPEATS do
        local started = time.monotonic()
        fn()
        local took = time.to_ms(time.monotonic() - started)
        if not lowest or took < lowest then
            lowest = took
        end
    end
    return lowest
end

--- The text the reader can currently see, with the xpointers bounding it.
--
-- Screen corners rather than a page number: this is the same call a drag across
-- the page makes (`CreDocument:getTextFromPositions`), so it is already known to
-- run at the speed of a finger, and it works the same in scroll mode and in
-- two-page mode. The third argument keeps it from drawing a selection while it
-- is at it.
local function visibleText(document)
    local screen = Device.screen
    return document:getTextFromPositions(
        { x = 0, y = 0 },
        { x = screen:getWidth() - 1, y = screen:getHeight() - 1 },
        true)
end

--- Words of a page, punctuation and whitespace dropped.
--
-- `util.splitToWords` is what a real implementation would use - it knows about
-- CJK, which a `%S+` loop does not - but it hands back the separators as well
-- as the words, so they are filtered out here.
local function wordsOf(text)
    local words = {}
    for _, piece in ipairs(util.splitToWords(text)) do
        if not piece:find("^[%s%p]*$") then
            words[#words + 1] = piece:lower()
        end
    end
    return words
end

--- An index of phrases keyed by their first word, the shape a real
-- implementation would keep in memory and rebuild once per session.
local function buildIndex(phrases)
    local index = {}
    for _, phrase in ipairs(phrases) do
        local first = phrase:match("^(%S+)")
        if first then
            first = first:lower()
            index[first] = index[first] or {}
            table.insert(index[first], phrase)
        end
    end
    return index
end

--- What one page turn would cost: every word of the page looked up in the
-- index, and every candidate that comes back checked against the page text.
--
-- @treturn int phrases confirmed to be on this page
-- @treturn table those phrases
local function probe(index, words, haystack)
    local found = {}
    for _, word in ipairs(words) do
        local candidates = index[word]
        if candidates then
            for _, phrase in ipairs(candidates) do
                if haystack:find(phrase:lower(), 1, true) then
                    found[#found + 1] = phrase
                end
            end
        end
    end
    return #found, found
end

--- Phrases that are certainly on this page, cut out of the page's own words,
-- plus enough noise to fill an index the size of a full cache.
--
-- The noise has to be noise: a made-up word as the first one means it can never
-- collide with the page, so what the probe measures is the cost of looking,
-- not the cost of a lucky hit.
local function syntheticPhrases(words)
    local phrases = {}
    for i = 1, PLANTED_PHRASES do
        local at = (i - 1) * PLANTED_WORDS + 1
        if words[at + PLANTED_WORDS - 1] then
            local parts = {}
            for offset = 0, PLANTED_WORDS - 1 do
                parts[#parts + 1] = words[at + offset]
            end
            phrases[#phrases + 1] = table.concat(parts, " ")
        end
    end
    local planted = #phrases
    for i = planted + 1, INDEX_SIZE do
        phrases[i] = "zqx" .. i .. " gwyn" .. i .. " vrolt" .. i
    end
    return phrases, planted
end

--- Runs the measurement and shows what it found.
-- @tparam table ui the ReaderUI instance
function Spike.run(ui)
    Device = Device or require("device")
    time = time or require("ui/time")

    local document = ui and ui.document
    if not document or not ui.rolling then
        UIManager:show(InfoMessage:new{
            text = "Page scan spike: EPUB only.\n\nPaged documents get one page's" ..
                " words and their rectangles from getTextBoxes(), so there is" ..
                " nothing open to measure there.",
            icon = "notice-warning",
        })
        return
    end

    local range = visibleText(document)
    if not range or not range.text or range.text == "" then
        UIManager:show(InfoMessage:new{
            text = "Page scan spike: no text on this page.",
            icon = "notice-warning",
        })
        return
    end

    local extraction = fastest(function() visibleText(document) end)

    local haystack = range.text:lower()
    local words = wordsOf(range.text)
    local tokenizing = fastest(function() wordsOf(range.text) end)

    local phrases, planted = syntheticPhrases(words)
    local index
    local indexing = fastest(function() index = buildIndex(phrases) end)

    local hits, found = probe(index, words, haystack)
    local probing = fastest(function() probe(index, words, haystack) end)

    -- Steps 3 and 4: the same call, once for a phrase this page holds and once
    -- for one no book holds. The gap between them is the whole risk of turning
    -- a match back into a rectangle this way.
    local present = found[1]
    local absent = "qzzx vrolt gwyn nothingholdsthis"
    local on_page, nowhere, boxes, box_count

    Device:setIgnoreInput(true) -- exactly what core does around findText
    if present then
        on_page = fastest(function()
            document:findText(present, 0, 0, true, nil, false, 1, 0)
        end)
        -- Each result carries `start` and `end` xpointers
        -- (frontend/apps/reader/modules/readersearch.lua).
        local result = document:findText(present, 0, 0, true, nil, false, 1, 0)
        local hit = result and result[1]
        if hit and hit.start then
            boxes = fastest(function()
                document:getScreenBoxesFromPositions(hit.start, hit["end"], true)
            end)
            -- Counted as well as timed. Core warns that crengine may hand back
            -- a hit sitting on the page before or after the one being shown,
            -- and an off-screen range yields no rectangles: zero here would
            -- mean the timing above measured a miss, not the work.
            local got = document:getScreenBoxesFromPositions(hit.start, hit["end"], true)
            box_count = got and #got or 0
        end
    end
    -- Once, not REPEATS times: this is the expensive one, and the number it
    -- gives is an order of magnitude, not a benchmark.
    local started = time.monotonic()
    document:findText(absent, 0, 0, true, nil, false, 1, 0)
    nowhere = time.to_ms(time.monotonic() - started)
    Device:setIgnoreInput(false)

    local function line(label, ms)
        if not ms then
            return string.format("%-26s %s", label, "not run")
        end
        return string.format("%-26s %8.2f ms", label, ms)
    end

    local report = table.concat({
        -- Named in the report itself: two of these get pasted next to each
        -- other, and only one of the two machines decides anything.
        string.format("%s (%s)", tostring(Device.model or "unknown"),
            Device:isEmulator() and "emulator - timings do not transfer" or "device"),
        string.format("%d chars visible, %d words", #range.text, #words),
        string.format("index of %d phrases, %d planted, %d confirmed on this page",
            #phrases, planted, hits),
        "",
        "per page turn:",
        line("  extract page text", extraction),
        line("  split into words", tokenizing),
        line("  probe the index", probing),
        "",
        "once per session:",
        line("  build the index", indexing),
        "",
        "per phrase found on the page:",
        line("  findText, hit here", on_page),
        line("  boxes from the hit", boxes),
        string.format("%-26s %8s", "  rectangles returned",
            box_count and tostring(box_count) or "-"),
        "",
        "the cliff, per false positive:",
        line("  findText, absent", nowhere),
    }, "\n")

    logger.info("offlinetranslate spike_pagescan:\n" .. report)

    local TextViewer = require("ui/widget/textviewer")
    UIManager:show(TextViewer:new{
        title = "Page scan spike",
        text = report,
        text_type = "code",
    })
end

return Spike
