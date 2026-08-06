--[[--
The translation of a selection, in a bubble anchored over that selection.

A modal covers the page, and with it the sentence the reader asked about. This
widget takes only the room its text needs and sits right next to the selection,
so the original stays readable next to its translation - that is the whole point
of it. When the translation needs more room than the page around the selection
has, there is nothing to anchor sensibly and the caller falls back to the modal:
see `newIfItFits`.

Positioning is not done by hand: the bubble hands a target rectangle to
`MovableContainer`, the same mechanism the core selection menu uses to pop up
next to a highlight (`ReaderHighlight:_getDialogAnchor`). It places the widget
above the anchor when it fits there and below it otherwise, which is exactly the
rule this bubble needs.

@module offlinetranslate.bubblewidget
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local MovableContainer = require("ui/widget/container/movablecontainer")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen

--- Tallest a bubble may get. Past this the reader is no longer glancing at a
-- phrase, and a modal is the better shape for the text. This is an upper bound,
-- not the whole test: next to a selection on the first line of a page, even two
-- lines may not fit.
local MAX_LINES = 4

--- Widest a bubble may get, as a fraction of the screen. Wider than this and
-- the eye loses the line it was reading.
local WIDTH_FACTOR = 0.8

--- Frame of the bubble. Kept explicit rather than left to FrameContainer's
-- defaults, because the measurements below have to match what gets painted.
local BORDER = Size.border.window
local PADDING = Size.padding.default

local BubbleWidget = InputContainer:extend{
    --- Text to show - the translation, nothing else: the original is on the
    -- page, right under the bubble.
    text = nil,
    --- Rectangles of the selection, in screen coordinates. Order does not
    -- matter; the topmost and bottommost ones are what anchor the bubble.
    boxes = nil,
    --- Called after the bubble is closed, like `TextViewer.close_callback`.
    close_callback = nil,
    --- Optional single button under the text, and what it does.
    --
    -- Two callers want different things there, which is why neither is named in
    -- here: a bubble that came up on its own without the selection menu ever
    -- opening carries the way back to that menu, and a bubble opened by tapping
    -- an already-remembered phrase carries "Learned".
    button_text = nil,
    button_callback = nil,
    face = nil,
    --- Whether the bubble found room next to the selection. Set by `init`;
    -- `newIfItFits` is the way to ask.
    fits = nil,
}

--- Builds a bubble, or nil when the translation does not fit next to the
-- selection and the caller should show a modal instead.
--
-- Fitting cannot be answered without laying the text out, so this builds the
-- widget and throws it away when the answer is no.
--
-- @tparam table o same fields as `BubbleWidget:new`
-- @treturn BubbleWidget|nil
function BubbleWidget:newIfItFits(o)
    local bubble = BubbleWidget:new(o)
    if bubble.fits then
        return bubble
    end
    return nil
end

--- The bubble's one button, in the shape ButtonTable expects.
function BubbleWidget:genButtons()
    return {{
        {
            text = self.button_text,
            callback = function()
                self:onButtonTap()
            end,
        },
    }}
end

--- Topmost and bottommost rectangle of the selection.
-- A selection running over several lines has one rectangle per line, and they
-- are not guaranteed to come in reading order (the core anchoring code makes
-- the same check).
local function selectionEdges(boxes)
    if type(boxes) ~= "table" or #boxes == 0 then
        return nil
    end
    local top, bottom = boxes[1], boxes[#boxes]
    if top.y > bottom.y then
        top, bottom = bottom, top
    end
    return top, bottom
end

function BubbleWidget:init()
    self.face = self.face or Font:getFace("infofont")
    self.fits = false

    local top_box, bottom_box = selectionEdges(self.boxes)
    if not top_box or type(self.text) ~= "string" or self.text == "" then
        return
    end

    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    -- Enough to keep the frame off the selection it belongs to, and off the
    -- screen edges.
    local gap = Size.padding.small
    local edge = Size.padding.large
    local space_above = top_box.y - gap
    local space_below = screen_h - (bottom_box.y + bottom_box.h + gap)

    local chrome = 2 * (BORDER + PADDING)
    local max_text_width = math.max(1,
        math.min(math.floor(screen_w * WIDTH_FACTOR), screen_w - 2 * edge) - chrome)
    -- A short translation gets a short bubble: measure what the text actually
    -- needs before capping it. TextBoxWidget wraps to the width it is given and
    -- never shrinks below it, so the natural width has to come from elsewhere.
    local measure = TextWidget:new{ text = self.text, face = self.face }
    local natural_width = measure:getSize().w
    measure:free()
    if self.button_callback then
        -- A bubble carrying a button has to be wide enough for its label,
        -- otherwise the one thing in it that gets truncated is the way out.
        -- A ButtonTable built to shrink settles on exactly that width.
        local probe = ButtonTable:new{
            width = max_text_width,
            shrink_unneeded_width = true,
            buttons = self:genButtons(),
            show_parent = self,
        }
        natural_width = math.max(natural_width, probe.width)
        probe:free()
    end
    local text_width = math.max(1, math.min(natural_width, max_text_width))

    self.text_widget = TextBoxWidget:new{
        text = self.text,
        face = self.face,
        width = text_width,
        alignment = "left",
    }
    local content_widget = self.text_widget
    if self.button_callback then
        self.button_table = ButtonTable:new{
            width = text_width,
            buttons = self:genButtons(),
            zero_sep = true, -- a separating line, the shape every core popup has
            show_parent = self,
        }
        content_widget = VerticalGroup:new{
            align = "left",
            self.text_widget,
            VerticalSpan:new{ width = PADDING },
            self.button_table,
        }
    end
    self.frame = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE,
        bordersize = BORDER,
        padding = PADDING,
        -- A ButtonTable brings its own bottom spacing, again as in the core.
        padding_bottom = self.button_table and 0 or nil,
        margin = 0,
        radius = Size.radius.window,
        content_widget,
    }
    local content = self.frame:getSize()

    -- Two independent limits: the space this page actually offers around the
    -- selection, and the height past which a bubble stops being a bubble. The
    -- line count is the text's alone - a button row does not make a translation
    -- longer, it just takes room that the first limit already accounts for.
    if self.text_widget:getAllLineCount() > MAX_LINES
            or content.h > math.max(space_above, space_below) then
        self.text_widget:free()
        if self.button_table then
            self.button_table:free()
        end
        return
    end
    self.fits = true

    -- MovableContainer puts us above the anchor when we fit there and below it
    -- otherwise, so centre on whichever end of the selection we will end up
    -- next to.
    local ref_box = content.h <= space_above and top_box or bottom_box
    local left = math.floor(ref_box.x + ref_box.w / 2 - content.w / 2)
    left = math.max(edge, math.min(left, screen_w - edge - content.w))
    local top = top_box.y - gap

    self.movable = MovableContainer:new{
        -- Dragging a transient bubble around buys nothing and costs a refresh
        -- per move on e-ink; this container is here for its anchoring.
        unmovable = true,
        -- Passing our own width as the anchor width, rather than the width of
        -- the selection, is what centres the bubble in both layout directions:
        -- MovableContainer aligns to the anchor's left edge, or to its right
        -- edge in a mirrored UI, and with equal widths both land in the same
        -- place.
        anchor = Geom:new{
            x = left,
            y = top,
            w = content.w,
            h = bottom_box.y + bottom_box.h + gap - top,
        },
        self.frame,
    }
    self[1] = CenterContainer:new{
        dimen = Screen:getSize(),
        self.movable,
    }

    if Device:isTouchDevice() then
        self.ges_events.TapClose = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h },
            },
        }
    end
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
    end
end

--- E-ink: only the bubble's own region, and never a flashing refresh - the page
-- around it must not blink when a translation appears.
function BubbleWidget:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.movable.dimen
    end)
    return true
end

function BubbleWidget:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "ui", self.movable.dimen
    end)
end

function BubbleWidget:onClose()
    UIManager:close(self)
    if self.close_callback then
        self.close_callback()
    end
    return true
end

--- Any tap closes the bubble, inside it or not - a reader who is done with it
-- should not have to aim. The button, when there is one, is not an exception it
-- has to make: a child widget gets the gesture first and consumes it
-- (`WidgetContainer:handleEvent` propagates down before handling anything).
function BubbleWidget:onTapClose()
    return self:onClose()
end

--- The button's exit. Separate from `onClose`, and deliberately not routed
-- through it: `close_callback` is where the caller clears the selection, and
-- what the button leads to is about that selection.
function BubbleWidget:onButtonTap()
    UIManager:close(self)
    if self.button_callback then
        self.button_callback()
    end
    return true
end

function BubbleWidget:paintTo(...)
    InputContainer.paintTo(self, ...)
    -- What UIManager repaints and hit-tests is the bubble, not the full-screen
    -- container it is centred in.
    self.dimen = self.movable.dimen
end

return BubbleWidget
