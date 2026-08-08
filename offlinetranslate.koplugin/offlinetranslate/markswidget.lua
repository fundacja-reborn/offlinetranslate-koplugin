--[[--
The dotted underline under a phrase the plugin remembers.

Painted through `ReaderView:registerViewModule`, which is KOReader's documented
way for something outside the core to draw on every page. View modules are
painted last, after the page and after the reader's own highlights, so the marks
sit on top of the text and under nothing.

**Dots, not a line.** KOReader draws its own "underscore" highlight as a solid
rule, and a reader has to be able to tell at a glance which marks are theirs and
which the plugin put there. The gaps are also what makes this quiet enough to
read over, which is the whole point: it is a hint, not an annotation.

Nothing is computed here. The marks arrive already located, because working out
which phrases are on the page belongs to the page changing, not to the screen
being repainted - and a page gets repainted every time a dialog closes over it.

The one question that is asked at paint time is where the reader's own
highlights are, and it has to be: a highlight is made and unmade without the
page ever changing.

@module offlinetranslate.markswidget
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Marks = require("offlinetranslate/marks")
local Size = require("ui/size")
local Widget = require("ui/widget/widget")

--- Dot geometry, in pixels already scaled for the screen.
--
-- **Square dots, one dot of air between them.** A dot as long as it is thick
-- reads as a dot rather than a dash, and a gap the size of the dot keeps the
-- line from filling in at reading distance while leaving enough ink to notice.
--
-- The first version was thinner than it was wide and had two dots of air, and on
-- a 300 dpi panel it came out as something you had to go looking for - which is
-- backwards for a mark whose whole job is to catch the eye of someone reading
-- past it. Grey rather than black is doing the quietening here; the geometry
-- does not have to help.
local THICKNESS = Size.line.thick
local DOT = Size.line.thick
local GAP = DOT

--- Same grey KOReader uses for its own dashed rule (`ReaderView:paintTo`, page
-- overlap in "dashed_line" style). Black under every marked phrase would
-- compete with the text for attention, which is exactly backwards.
local COLOR = Blitbuffer.COLOR_DARK_GRAY

local MarksWidget = Widget:extend{
    --- List of {boxes = {...}} in screen coordinates, from `Marks.locate`.
    marks = nil,
    --- The `ReaderView` this is registered with, for the highlights the reader
    -- made themselves. Held rather than copied out: they change under a page
    -- that does not.
    view = nil,
}

--- Draws one dotted rule along the bottom of a rectangle.
local function paintDots(bb, box)
    -- Inside the box rather than below it: the rectangle crengine gives for a
    -- line of text already carries the descender space, and a rule drawn past
    -- it would land on the next line's letters.
    local y = box.y + box.h - THICKNESS
    local last = box.x + box.w - DOT
    local x = box.x
    while x <= last do
        bb:paintRect(x, y, DOT, THICKNESS, COLOR)
        x = x + DOT + GAP
    end
end

--- The screen coordinates the marks carry are already absolute - the same ones
-- KOReader's own highlight drawing uses, which is why it ignores the offsets it
-- is handed too (`ReaderView:drawHighlightRect`).
--
-- What the reader has highlighted themselves is not marked again underneath.
-- `visible_boxes` is filled by `ReaderView:drawSavedHighlight`, which runs
-- earlier in this same paint pass than the view modules do (`ReaderView:paintTo`
-- draws the highlights, then us), so what it holds is this page as it is about
-- to look. See `Marks.covered` for why the dots give way.
function MarksWidget:paintTo(bb, _x, _y)
    if not self.marks then
        return
    end
    local highlights = self.view and self.view.highlight
        and self.view.highlight.visible_boxes
    for _, mark in ipairs(self.marks) do
        for _, box in ipairs(mark.boxes) do
            if not Marks.covered(box, highlights) then
                paintDots(bb, box)
            end
        end
    end
end

return MarksWidget
