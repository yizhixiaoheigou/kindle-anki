-- The plugin's own full-screen pages, drawn with KOReader's widgets:
--   Screens.Card  one card, its question or its answer
--   Screens.Page  a column of things: the library, a pack's decks, a round's end
-- They only draw and pass taps on; main.lua says what is on them. Sizes are
-- those of a 600 pixel wide Kindle, scaled to the screen.

local Blitbuffer = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local FocusManager = require("ui/widget/focusmanager")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconButton = require("ui/widget/iconbutton")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local MUTED = Blitbuffer.Color8(0x55)
local RULE = Blitbuffer.Color8(0xAA)
local TRACK = Blitbuffer.Color8(0xD9)

local function S(size) return Screen:scaleBySize(size) end

local MARGIN = 28

local function face(size) return Font:getFace("cfont", math.floor(size + 0.5)) end

-- One line of text. `least` lets it shrink to that size before it is cut off.
local function line(text, size, options)
    options = options or {}
    local widget
    repeat
        if widget then widget:free() end
        widget = TextWidget:new{
            text = text, face = face(size), bold = options.bold, padding = 0,
            fgcolor = options.color or BLACK,
            max_width = options.width and size <= (options.least or size) and options.width or nil,
        }
        size = size - 1
    until not options.width or widget:getSize().w <= options.width or size < (options.least or size + 1)
    return widget
end

local function rule(width, thickness, color)
    return LineWidget:new{ background = color or RULE, dimen = Geom:new{ w = width, h = math.max(1, S(thickness)) } }
end

local function gap(height) return VerticalSpan:new{ width = S(height) } end

-- ------------------------------------------------------------------
-- Things to tap
-- ------------------------------------------------------------------

local Tap = InputContainer:extend{ callback = nil, enabled = true }

function Tap:init()
    self.dimen = Geom:new(self[1]:getSize())
    if Device:isTouchDevice() then
        self.ges_events = {
            TapSelect = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
        }
    end
end

function Tap:onTapSelect()
    if not self.enabled then return true end
    self.callback()
    return true
end

-- Kindles with a five-way button: the chosen thing is shown inverted.
function Tap:onFocus() self[1].invert = true return true end
function Tap:onUnfocus() self[1].invert = false return true end

local function plain_frame(widget, padding_v)
    return FrameContainer:new{
        bordersize = 0, margin = 0, padding = 0, padding_top = padding_v or 0, padding_bottom = padding_v or 0,
        background = WHITE, widget,
    }
end

-- Whether to draw the likely choice black. Without a touch screen black is
-- what the five-way button would press, so it starts there instead.
local function stands_out(button)
    return button.ticked or button.primary and Device:isTouchDevice()
end

-- A box with a label, and a smaller line under it.
local function box_button(button, width, height)
    local black = stands_out(button)
    local color = black and WHITE or button.enabled == false and MUTED or BLACK
    local border = S(2)
    local inner = width - 2 * border - S(8)
    local content = VerticalGroup:new{ align = "center",
        line(button.text, button.note and 24 or 23, { bold = true, color = color, width = inner, least = 14 }) }
    if button.note then
        table.insert(content, line(button.note, 17, { color = color, width = inner, least = 11 }))
    end
    return Tap:new{
        callback = button.callback, enabled = button.enabled ~= false, primary = button.primary,
        FrameContainer:new{
            bordersize = border, radius = S(8), margin = 0, padding = 0,
            background = black and BLACK or WHITE,
            CenterContainer:new{ dimen = Geom:new{ w = width - 2 * border, h = height - 2 * border }, content },
        },
    }
end

-- Texts side by side at the bottom, each with its share of the width to tap.
local function footer_row(items, height, layout)
    local widgets, size, total = nil, 20, 0
    local width = Screen:getWidth()
    repeat
        for _index, widget in ipairs(widgets or {}) do widget:free() end
        widgets, total = {}, 0
        for _index, item in ipairs(items) do
            local widget = line(item.text, size, { color = item.enabled == false and MUTED or BLACK,
                width = math.floor(width / #items) * (size <= 13 and 1 or 9) })
            table.insert(widgets, widget)
            total = total + widget:getSize().w
        end
        size = size - 1
    until total + S(20) * #items <= width or size < 13
    local group, focus = HorizontalGroup:new{}, {}
    local spare = math.floor((width - total) / #items)
    for index, item in ipairs(items) do
        local tap = Tap:new{
            callback = item.callback, enabled = item.enabled ~= false,
            plain_frame(CenterContainer:new{
                dimen = Geom:new{ w = widgets[index]:getSize().w + spare, h = height }, widgets[index],
            }),
        }
        table.insert(group, tap)
        table.insert(focus, tap)
    end
    table.insert(layout, focus)
    return group
end

-- ------------------------------------------------------------------
-- What both pages share: the frame, the bar on top, closing, scrolling
-- ------------------------------------------------------------------

local FullScreen = FocusManager:extend{ covers_fullscreen = true }

function FullScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.NextPage = { { Device.input.group.PgFwd } }
        self.key_events.PreviousPage = { { Device.input.group.PgBack } }
    end
    if Device:isTouchDevice() then
        self.ges_events.SwipePage = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } }
    end
    self:build()
end

function FullScreen:top_bar()
    local icon, width = S(28), self.dimen.w
    local side = S(MARGIN) + icon + S(18)
    local function button(name, left, callback)
        return IconButton:new{
            icon = name, width = icon, height = icon, callback = callback, allow_flash = false, show_parent = self,
            padding_top = S(14), padding_bottom = S(14),
            padding_left = left and S(MARGIN) or S(18), padding_right = left and S(18) or S(MARGIN),
        }
    end
    local height = icon + S(28)
    local function blank() return HorizontalSpan:new{ width = side } end
    local left = self.back and button("chevron.left", true, self.back)
        or self.menu and button("appbar.menu", true, function() self.menu(self.menu_anchor) end) or nil
    -- Under the icon, so that the menu opens where it was asked for.
    self.menu_anchor = function()
        return Geom:new{ x = S(MARGIN) - S(8), y = 0, w = icon, h = height }, true
    end
    local right = self.close and not self.back and button("close", false, function() self:onClose() end) or nil
    local title = self.title and line(self.title, 20, { width = width - 2 * side, least = 17 }) or VerticalSpan:new{ width = 0 }
    self.icons = {}
    if left then table.insert(self.icons, left) end
    if right then table.insert(self.icons, right) end
    return HorizontalGroup:new{
        left or blank(),
        CenterContainer:new{ dimen = Geom:new{ w = width - 2 * side, h = height }, title },
        right or blank(),
    }, height
end

-- Put the page together: `top` and `content` from above, `bottom` at the end.
function FullScreen:assemble(top, content, bottom, layout)
    if #self.icons > 0 then table.insert(layout, self.icons) end
    if #layout == 0 then layout = { { Tap:new{ callback = function() end, plain_frame(gap(0)) } } } end
    self.layout = layout
    self.below = BottomContainer:new{ dimen = self.dimen:copy(), bottom }
    self[1] = FrameContainer:new{
        background = WHITE, bordersize = 0, margin = 0, padding = 0,
        width = self.dimen.w, height = self.dimen.h,
        OverlapGroup:new{
            dimen = self.dimen:copy(),
            VerticalGroup:new{ align = "left", top, content },
            self.below,
        },
    }
end

local function indented(widget)
    return HorizontalGroup:new{ HorizontalSpan:new{ width = S(MARGIN) }, widget }
end

-- Without a touch screen, show what the five-way button would press: what it
-- was on, or at first the likely choice.
function FullScreen:show_focus(stay)
    if not Device:hasDPad() or Device:isTouchDevice() then return end
    local column, row = 1, 1
    if stay then column, row = self.selected.x, self.selected.y end
    for y, items in ipairs(stay and {} or self.layout) do
        for x, item in ipairs(items) do
            if item.primary then column, row = x, y end
        end
    end
    self:moveFocusTo(column, row)
end

function FullScreen:onShow()
    self:show_focus()
    UIManager:setDirty(self, function() return "partial", self.dimen end)
    return true
end

function FullScreen:onCloseWidget()
    UIManager:setDirty(nil, function() return "partial", self.dimen end)
end

function FullScreen:onClose()
    local leave = self.back or self.close
    if leave then leave() end
    return true
end

function FullScreen:onSwipePage(_, gesture)
    if gesture.direction == "north" or gesture.direction == "west" then
        self:turn(1)
    elseif gesture.direction == "south" or gesture.direction == "east" then
        self:turn(-1)
    end
    return true
end
function FullScreen:onNextPage() self:turn(1) return true end
function FullScreen:onPreviousPage() self:turn(-1) return true end

-- ------------------------------------------------------------------
-- The card
-- ------------------------------------------------------------------

-- The letter of an option, in a box like that of an answer sheet.
local LetterBox = Widget:extend{ letter = "", w = 0, h = 0, size = 20, filled = false, struck = false, color = BLACK }

function LetterBox:getSize() return Geom:new{ w = self.w, h = self.h } end

function LetterBox:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local radius, border = S(4), math.max(2, S(2.5))
    bb:paintRoundedRect(x, y, self.w, self.h, self.filled and BLACK or WHITE, radius)
    bb:paintBorder(x, y, self.w, self.h, border, self.filled and BLACK or self.color, radius)
    local text = line(self.letter, self.size, { bold = true, color = self.filled and WHITE or self.color })
    local size = text:getSize()
    text:paintTo(bb, x + math.floor((self.w - size.w) / 2), y + math.floor((self.h - size.h) / 2))
    text:free()
    if self.struck then
        for step = border, self.w - border - 1 do
            local height = math.floor((self.h - 1) * step / (self.w - 1))
            bb:paintRect(x + step, math.max(y, y + self.h - 1 - height - math.floor(border / 2)), 1, border, BLACK)
        end
    end
end

-- KOReader's own font for the HTML parts too, so that Latin letters look the
-- same everywhere. The path is relative to the resource directory "/".
local FONT_DIRECTORY
local function card_css()
    local lfs = require("libs/libkoreader-lfs")
    FONT_DIRECTORY = FONT_DIRECTORY or (lfs.currentdir() or "") .. "/fonts/noto/NotoSans-"
    local fonts, family = "", "sans-serif"
    if lfs.attributes(FONT_DIRECTORY .. "Regular.ttf", "mode") == "file" then
        local path = FONT_DIRECTORY:sub(2)
        fonts = string.format("@font-face{font-family:card;src:url('%sRegular.ttf')}"
            .. "@font-face{font-family:card;font-weight:bold;src:url('%sBold.ttf')}", path, path)
        family = "card,sans-serif"
    end
    return fonts .. "@page{margin:0}body{margin:0;text-align:left;line-height:1.4;font-family:" .. family .. "}"
end

--[[ What a card needs:
    title, progress (0 to 1), font_size
    verdict = { title, note }       how a choice went, in large type
    lead, main, whole               texts: { html = } or { text =, scale = }
    choices = { { letter, text, html, ticked, mark, note, callback } }
    buttons = rows of { id, text, note, primary, enabled, callback }
    footer = { { text, enabled, callback } }
    menu(anchor), close()
`lead`, the choices and `main` are drawn as they are if there is room. If not,
`whole`, which has everything, scrolls, and the letters go to the buttons. ]]
local Card = FullScreen:extend{ font_size = 20, compact = false }

-- A text at its natural height, or nil if it needs more than `height`.
function Card:text_box(body, width, height)
    if body.html then
        local HtmlBoxWidget = require("ui/widget/htmlboxwidget")
        local box = HtmlBoxWidget:new{ dimen = Geom:new{ w = width, h = height }, dialog = self }
        box:setContent(body.html, card_css(), S(self.font_size), false, nil, "/")
        if box.page_count ~= 1 then box:free() return nil end
        local page = box.document:openPage(1)
        local _x, top, _right, used = page:getUsedBBox()
        page:close()
        -- `even`: as much room below the text as above it.
        used = math.ceil(used + (body.even and top or S(2)))
        -- Nothing drawn, such as a picture that is missing, counts as -infinity.
        box.dimen.h = math.max(1, math.min(height, used))
        return box, box.dimen.h
    end
    local box = TextBoxWidget:new{ text = body.text, face = face(self.font_size * (body.scale or 1)), width = width,
        fgcolor = body.color }
    if box:getSize().h > height then box:free() return nil end
    return box, box:getSize().h
end

-- The same in a window of that height, to scroll through.
function Card:scroll_box(body, width, height)
    local box
    if body.html then
        box = require("ui/widget/scrollhtmlwidget"):new{
            html_body = body.html, css = card_css(), default_font_size = S(self.font_size),
            width = width, height = height, dialog = self, html_resource_directory = "/",
        }
    else
        box = require("ui/widget/scrolltextwidget"):new{
            text = body.text, face = face(self.font_size * (body.scale or 1)),
            width = width, height = height, dialog = self,
        }
    end
    self.scroller = box
    return box
end

function Card:verdict_line(width)
    local title = line(self.verdict.title, 34, { bold = true, width = width, least = 24 })
    local group = HorizontalGroup:new{ align = "center", title }
    if self.verdict.note then
        local spare = width - title:getSize().w - S(14)
        table.insert(group, HorizontalSpan:new{ width = S(14) })
        table.insert(group, line(self.verdict.note, 22, { width = spare, least = 14 }))
    end
    return group
end

function Card:choice_row(choice, width)
    local compact = self.compact
    local color = choice.mark == "other" and MUTED or BLACK
    local box = LetterBox:new{
        letter = choice.letter, size = compact and 17 or 20, color = color,
        w = S(compact and 42 or 52), h = S(compact and 28 or 34),
        filled = choice.ticked or choice.mark == "right", struck = choice.mark == "wrong",
    }
    local note = choice.note and line(choice.note, 17, { bold = true })
    local room = width - box.w - S(18) - (note and note:getSize().w + S(12) or 0)
    local text = self:text_box({
        html = choice.html, even = true, text = choice.text, scale = compact and 1 or 1.15, color = color,
    }, room, Screen:getHeight())
    if not text then return nil end
    local group = HorizontalGroup:new{ align = "center", box, HorizontalSpan:new{ width = S(18) }, text }
    if note then
        table.insert(group, HorizontalSpan:new{ width = S(12) })
        table.insert(group, note)
    end
    if compact then return plain_frame(group, S(6)) end
    local row = Tap:new{ callback = choice.callback, plain_frame(group, S(14)) }
    row.letter_box = box
    return row
end

-- Question, options and explanation one under the other. Nil if that does not
-- fit; a long explanation may scroll in what is left, if that is enough.
function Card:split_content(width, room, layout)
    if not self.choices then return nil end
    local group, used = VerticalGroup:new{ align = "left" }, 0
    local function add(widget)
        table.insert(group, widget)
        used = used + widget:getSize().h
    end
    local function fail()
        group:free()
        self.rows, self.scroller = nil, nil
        return nil
    end
    add(gap(self.verdict and 14 or 20))
    if self.verdict then add(self:verdict_line(width)) add(gap(8)) end
    if self.lead then
        local lead = used < room and self:text_box(self.lead, width, room - used)
        if not lead then return fail() end
        add(lead)
        add(gap(self.compact and 6 or 18))
    end
    self.rows = {}
    for index, choice in ipairs(self.choices) do
        local row = self:choice_row(choice, width)
        if not row then return fail() end
        if not self.compact then add(rule(width, 1)) end
        add(row)
        self.rows[index] = row
        if used > room then return fail() end
    end
    if not self.compact then add(rule(width, 1)) end
    if self.main then
        add(gap(10))
        add(rule(width, 2.5, BLACK))
        add(gap(12))
        local left = room - used
        if left < S(40) then return fail() end
        local main = self:text_box(self.main, width, left)
        if not main and left >= room * 0.4 then main = self:scroll_box(self.main, width, left) end
        if not main then return fail() end
        add(main)
    end
    if used > room then return fail() end
    if not self.compact then
        for _index, row in ipairs(self.rows) do table.insert(layout, { row }) end
    end
    return group
end

function Card:whole_content(width, room)
    local group = VerticalGroup:new{ align = "left", gap(self.verdict and 14 or 20) }
    room = room - group[1]:getSize().h
    if self.verdict then
        local verdict = self:verdict_line(width)
        table.insert(group, verdict)
        table.insert(group, gap(8))
        room = room - verdict:getSize().h - S(8)
    end
    table.insert(group, self:text_box(self.whole, width, room) or self:scroll_box(self.whole, width, room))
    return group
end

local BUTTONS_PER_ROW = 5

-- The letters as buttons, for a question that fills the screen.
function Card:letter_rows()
    local rows = {}
    -- Six options make two rows of three, not one of five and one alone.
    local per_row = math.ceil(#self.choices / math.ceil(#self.choices / BUTTONS_PER_ROW))
    for index, choice in ipairs(self.choices) do
        if (index - 1) % per_row == 0 then table.insert(rows, {}) end
        table.insert(rows[#rows], { text = choice.letter, ticked = choice.ticked, callback = choice.callback })
    end
    for _index, row in ipairs(self.buttons or {}) do table.insert(rows, row) end
    return rows
end

function Card:bottom(rows, width, layout)
    local group = VerticalGroup:new{ align = "center" }
    for _index, row in ipairs(rows) do
        local between = S(10)
        local each = math.floor((width - between * (#row - 1)) / #row)
        local buttons, focus = HorizontalGroup:new{}, {}
        for index, button in ipairs(row) do
            local widget = box_button(button, each, S(button.note and 66 or 54))
            if index > 1 then table.insert(buttons, HorizontalSpan:new{ width = between }) end
            table.insert(buttons, widget)
            table.insert(focus, widget)
        end
        table.insert(group, buttons)
        table.insert(group, gap(8))
        table.insert(layout, focus)
    end
    if #(self.footer or {}) > 0 then table.insert(group, footer_row(self.footer, S(58), layout)) end
    return group
end

function Card:build()
    self.rows, self.scroller = nil, nil
    local width, layout = self.dimen.w - 2 * S(MARGIN), {}
    local bar, bar_height = self:top_bar()
    local done = math.floor(self.dimen.w * math.max(0, math.min(1, self.progress or 0)))
    local top = VerticalGroup:new{ align = "left", bar, HorizontalGroup:new{
        LineWidget:new{ background = BLACK, dimen = Geom:new{ w = done, h = S(5) } },
        LineWidget:new{ background = TRACK, dimen = Geom:new{ w = self.dimen.w - done, h = S(5) } },
    } }
    local used = bar_height + S(5) + S(12)
    local below = {}
    self.letters = false
    local bottom = self:bottom(self.buttons or {}, width, below)
    local content = self:split_content(width, self.dimen.h - used - bottom:getSize().h, layout)
    if not content then
        layout = {}
        if self.choices and not self.compact then
            self.letters, below = true, {}
            bottom:free()
            bottom = self:bottom(self:letter_rows(), width, below)
        end
        content = self:whole_content(width, self.dimen.h - used - bottom:getSize().h)
    end
    self.above = #layout
    for _index, row in ipairs(below) do table.insert(layout, row) end
    self:assemble(top, indented(content), bottom, layout)
end

-- Tick an option where it is, and give the button `id` below its new text.
-- Only what changes is drawn anew: the e-ink does not flash, and a long
-- question stays where it was turned to.
function Card:tick(index, ticked, id, text)
    self.choices[index].ticked = ticked
    local changed = self.letters
    for _index, row in ipairs(self.buttons or {}) do
        for _position, button in ipairs(row) do
            if button.id == id and button.text ~= text then button.text, changed = text, true end
        end
    end
    local box = self.rows and self.rows[index] and self.rows[index].letter_box
    if box then
        box.filled = ticked
        UIManager:setDirty(self, function() return "ui", box.dimen end)
    end
    if changed then self:redraw_bottom() end
end

function Card:redraw_bottom()
    local below = {}
    local bottom = self:bottom(self.letters and self:letter_rows() or self.buttons, self.dimen.w - 2 * S(MARGIN), below)
    self.below[1]:free()
    self.below[1] = bottom
    for index, row in ipairs(below) do self.layout[self.above + index] = row end
    self:show_focus(true)
    local height = bottom:getSize().h
    UIManager:setDirty(self, function()
        return "ui", Geom:new{ x = 0, y = self.dimen.h - height, w = self.dimen.w, h = height }
    end)
end

function Card:turn(direction)
    if self.scroller then self.scroller:scrollText(direction) end
end

-- ------------------------------------------------------------------
-- The column
-- ------------------------------------------------------------------

--[[ What a page needs: title, back() or menu(anchor) and close(), footer, and
blocks from top to bottom:
    { lead = "104 cards", small = "Still to do today" }
    { section = "From Anki", button = { text, callback } }
    { row = "Name", note, value, dim, callback }
    { text = "…" }
    { tally = { { text, count, shade } } }
    { button = "Sync", count, primary, callback } ]]
local Page = FullScreen:extend{ page = 1 }

function Page:block(block, width)
    if block.lead then
        local group = VerticalGroup:new{ align = "left" }
        if block.small then table.insert(group, line(block.small, 19, { color = MUTED, width = width })) end
        table.insert(group, line(block.lead, 60, { bold = true, width = width, least = 30 }))
        return group
    elseif block.section then
        local button = block.button and Tap:new{ callback = block.button.callback, FrameContainer:new{
            bordersize = S(2), radius = S(6), margin = 0, background = WHITE,
            padding = 0, padding_left = S(16), padding_right = S(16), padding_top = S(5), padding_bottom = S(5),
            line(block.button.text, 18, { bold = true }),
        } }
        local side = button and button:getSize().w + S(12) or 0
        local text = line(block.section, 18, { bold = true, width = width - side, least = 14 })
        local group = HorizontalGroup:new{ align = "center", text }
        if button then
            table.insert(group, HorizontalSpan:new{ width = width - text:getSize().w - button:getSize().w })
            table.insert(group, button)
        end
        return VerticalGroup:new{ align = "left", gap(24), group, gap(8), rule(width, 2.5, BLACK) }, button
    elseif block.row then
        local value = line(block.value or "", block.value_size or 32, { bold = true, color = block.dim and MUTED or BLACK })
        local room = width - value:getSize().w - S(16)
        local texts = VerticalGroup:new{ align = "left",
            line(block.row, 23, { bold = true, width = room, color = block.dim and MUTED or BLACK }) }
        if block.note then
            table.insert(texts, gap(3))
            table.insert(texts, line(block.note, 18, { width = room, color = MUTED, least = 15 }))
        end
        local row = Tap:new{ callback = block.callback, plain_frame(HorizontalGroup:new{ align = "center",
            texts, HorizontalSpan:new{ width = width - texts:getSize().w - value:getSize().w }, value,
        }, S(12)) }
        return VerticalGroup:new{ align = "left", row, rule(width, 1) }, row
    elseif block.text then
        return VerticalGroup:new{ align = "left", gap(12),
            TextBoxWidget:new{ text = block.text, face = face(19), width = width, fgcolor = MUTED } }
    elseif block.tally then
        local total, bar, words = 0, HorizontalGroup:new{}, HorizontalGroup:new{}
        for _index, part in ipairs(block.tally) do total = total + part.count end
        local border = S(2)
        local inner, left = width - 2 * border, width - 2 * border
        local seen = 0
        for _index, part in ipairs(block.tally) do
            if part.count > 0 then
                seen = seen + part.count
                -- The last part takes what rounding left over.
                local wide = seen == total and left or math.floor(inner * part.count / total)
                left = left - wide
                table.insert(bar, LineWidget:new{ background = Blitbuffer.Color8(part.shade),
                    dimen = Geom:new{ w = math.max(0, wide - (seen < total and border or 0)), h = S(24) } })
                if seen < total then
                    table.insert(bar, LineWidget:new{ background = BLACK, dimen = Geom:new{ w = border, h = S(24) } })
                end
            end
            table.insert(words, CenterContainer:new{
                dimen = Geom:new{ w = math.floor(width / #block.tally), h = S(28) },
                line(part.text .. " " .. part.count, 19, { width = math.floor(width / #block.tally), least = 13 }),
            })
        end
        return VerticalGroup:new{ align = "left", gap(22),
            FrameContainer:new{ bordersize = border, margin = 0, padding = 0, bar }, gap(8), words }
    elseif block.button then
        local black = stands_out(block)
        local color = black and WHITE or BLACK
        local border, padding = S(2), S(20)
        local count = line(block.count and tostring(block.count) or "", 23, { bold = true, color = color })
        local inner = width - 2 * border - 2 * padding
        local text = line(block.button, 23, { bold = true, color = color, width = inner - count:getSize().w - S(12), least = 16 })
        local button = Tap:new{ callback = block.callback, primary = block.primary, FrameContainer:new{
            bordersize = border, radius = S(8), margin = 0, background = black and BLACK or WHITE,
            padding = 0, padding_left = padding, padding_right = padding,
            CenterContainer:new{ dimen = Geom:new{ w = inner, h = S(58) }, HorizontalGroup:new{ align = "center",
                text, HorizontalSpan:new{ width = inner - text:getSize().w - count:getSize().w }, count } },
        } }
        return VerticalGroup:new{ align = "left", gap(14), button }, button
    end
end

-- The blocks on pages, each as [widget, what to tap]. A section's title does
-- not stay behind alone at the end of a page.
function Page:paginate(width, room)
    local pages, used = { {} }, 0
    for index, block in ipairs(self.blocks) do
        local widget, target = self:block(block, width)
        local height = widget:getSize().h
        if used + height > room and #pages[#pages] > 0 then
            local last = pages[#pages]
            local carried = #last > 1 and last[#last].section and table.remove(last) or nil
            table.insert(pages, { carried })
            used = carried and carried.height or 0
        end
        table.insert(pages[#pages], { widget = widget, target = target, height = height,
            section = block.section ~= nil and self.blocks[index + 1] ~= nil })
        used = used + height
    end
    return pages
end

function Page:build()
    local _ = require("i18n").t
    local width, layout = self.dimen.w - 2 * S(MARGIN), {}
    local top, top_height = self:top_bar()
    local footer_height = S(58)
    local room = self.dimen.h - top_height - S(8)
    local pages = self:paginate(width, room - (#(self.footer or {}) > 0 and footer_height or 0))
    if #pages > 1 then pages = self:paginate(width, room - footer_height) end
    self.pages = #pages
    self.page = math.max(1, math.min(self.page, self.pages))
    local group, below = VerticalGroup:new{ align = "left" }, {}
    for _index, item in ipairs(pages[self.page]) do
        table.insert(group, item.widget)
        if item.target then table.insert(layout, { item.target }) end
    end
    local footer = {}
    if self.pages > 1 then
        table.insert(footer, { text = _("Previous page"), enabled = self.page > 1, callback = function() self:turn(-1) end })
        table.insert(footer, { text = self.page .. " / " .. self.pages, enabled = false, callback = function() end })
        table.insert(footer, { text = _("Next page"), enabled = self.page < self.pages, callback = function() self:turn(1) end })
    end
    for _index, item in ipairs(self.footer or {}) do table.insert(footer, item) end
    local bottom = #footer > 0 and footer_row(footer, footer_height, below) or gap(0)
    for _index, row in ipairs(below) do table.insert(layout, row) end
    self:assemble(top, indented(group), bottom, layout)
end

function Page:redraw()
    if self[1] then self[1]:free() end
    self:build()
    self:show_focus()
    UIManager:setDirty(self, function() return "partial", self.dimen end)
end

function Page:turn(direction)
    local page = self.page + direction
    if page < 1 or page > self.pages then return end
    self.page = page
    self:redraw()
end

-- New contents on the page that is open, wherever the reader has turned to.
function Page:update(contents)
    for key, value in pairs(contents) do self[key] = value end
    self:redraw()
end

return { Card = Card, Page = Page, MUTED = MUTED }
