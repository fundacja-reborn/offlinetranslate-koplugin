-- The widget layer bubblewidget.lua sits on, reduced to what the harness needs.
-- Test scaffolding only; loaded by stubs/koreader.lua.
--
-- Text metrics are fake but deterministic (one character is CHAR_W wide, one
-- line is LINE_H tall, wrapping is greedy on spaces), which is the point: the
-- arithmetic under test is the bubble's, not the font engine's.

local function register(name, module)
    package.loaded[name] = module
    return module
end

local SCREEN_W, SCREEN_H = 1000, 1400
local CHAR_W, LINE_H = 10, 24

local Screen = {}
function Screen:getWidth() return SCREEN_W end
function Screen:getHeight() return SCREEN_H end
function Screen:getSize() return { x = 0, y = 0, w = SCREEN_W, h = SCREEN_H } end
function Screen:scaleBySize(px) return math.floor(px) end

register("device", {
    screen = Screen,
    isTouchDevice = function() return true end,
    hasKeys = function() return true end,
    input = { group = { Back = { "Back" } } },
})

register("ffi/blitbuffer", { COLOR_WHITE = "white", COLOR_DARK_GRAY = "dark_gray" })

register("ui/size", {
    border = { window = 1 },
    margin = { default = 5 },
    padding = { default = 5, small = 2, large = 10 },
    radius = { window = 7 },
    line = { thin = 1, medium = 1, thick = 2 },
})

-- The base every paintable widget extends. Only markswidget.lua needs it, and
-- only to exist: what it paints is a smoke test, not a check in here.
local Widget = {}
function Widget:extend(subclass)
    subclass = subclass or {}
    subclass.extend = self.extend
    subclass.new = self.new
    return setmetatable(subclass, { __index = self })
end
function Widget:new(o)
    o = o or {}
    setmetatable(o, { __index = self })
    return o
end
register("ui/widget/widget", Widget)

register("ui/font", {
    getFace = function(_self, _name, size) return { size = size or 20 } end,
})

local Geom = {}
function Geom:new(o) return o or {} end
register("ui/geometry", Geom)

register("ui/gesturerange", { new = function(_self, o) return o end })

-- Containers. Only the sizes have to be right; nothing here paints.
local function extend(self, subclass)
    subclass = subclass or {}
    setmetatable(subclass, self)
    self.__index = self
    return subclass
end

local function new(self, o)
    o = self:extend(o)
    if o._init then o:_init() end
    if o.init then o:init() end
    return o
end

local InputContainer = { extend = extend, new = new }
function InputContainer:_init()
    self.key_events = self.key_events or {}
    self.ges_events = self.ges_events or {}
end
function InputContainer:paintTo() end
register("ui/widget/container/inputcontainer", InputContainer)

local FrameContainer = { extend = extend, new = new }
function FrameContainer:getSize()
    local content = self[1]:getSize()
    local edge = (self.margin or 0) + (self.bordersize or 0)
    local padding = self.padding or 0
    return {
        w = content.w + 2 * (edge + padding),
        h = content.h + 2 * edge + (self.padding_top or padding) + (self.padding_bottom or padding),
    }
end
register("ui/widget/container/framecontainer", FrameContainer)

register("ui/widget/container/centercontainer", { extend = extend, new = new })
register("ui/widget/container/movablecontainer", { extend = extend, new = new })

local TextWidget = { extend = extend, new = new }
function TextWidget:getSize()
    return { w = #self.text * CHAR_W, h = LINE_H }
end
function TextWidget:free() end
register("ui/widget/textwidget", TextWidget)

-- A button row is BUTTON_H tall, and its label needs the same 10px per
-- character plus padding on both sides.
local BUTTON_H, BUTTON_PADDING = 40, 20
local BUTTON_MIN_W = 100

local ButtonTable = { extend = extend, new = new }
function ButtonTable:init()
    local needed = BUTTON_MIN_W
    for _, row in ipairs(self.buttons) do
        for _, button in ipairs(row) do
            needed = math.max(needed, #button.text * CHAR_W + 2 * BUTTON_PADDING)
        end
    end
    if self.shrink_unneeded_width and needed < self.width then
        self.width = needed
    end
    self.rows = #self.buttons
end
function ButtonTable:getSize()
    return { w = self.width, h = self.rows * BUTTON_H }
end
function ButtonTable:free() end
register("ui/widget/buttontable", ButtonTable)

local VerticalSpan = { extend = extend, new = new }
function VerticalSpan:getSize() return { w = 0, h = self.width } end
register("ui/widget/verticalspan", VerticalSpan)

local VerticalGroup = { extend = extend, new = new }
function VerticalGroup:getSize()
    local w, h = 0, 0
    for _, child in ipairs(self) do
        local size = child:getSize()
        w = math.max(w, size.w)
        h = h + size.h
    end
    return { w = w, h = h }
end
function VerticalGroup:free() end
register("ui/widget/verticalgroup", VerticalGroup)

local TextBoxWidget = { extend = extend, new = new }
function TextBoxWidget:init()
    local per_line = math.max(1, math.floor(self.width / CHAR_W))
    self.lines = 1
    local used = 0
    for word in self.text:gmatch("%S+") do
        local needed = used == 0 and #word or used + 1 + #word
        if needed <= per_line then
            used = needed
        else
            self.lines = self.lines + 1
            used = #word
        end
    end
end
function TextBoxWidget:getAllLineCount() return self.lines end
function TextBoxWidget:getLineHeight() return LINE_H end
function TextBoxWidget:getSize()
    return { w = self.width, h = self.lines * LINE_H }
end
function TextBoxWidget:free() end
register("ui/widget/textboxwidget", TextBoxWidget)

return {
    screen_w = SCREEN_W, screen_h = SCREEN_H,
    char_w = CHAR_W, line_h = LINE_H,
    button_h = BUTTON_H, button_min_w = BUTTON_MIN_W,
}
