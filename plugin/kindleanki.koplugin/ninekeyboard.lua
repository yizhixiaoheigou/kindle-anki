-- The keyboard with nine keys for Chinese, in place of KOReader's own below the
-- plugin's text fields:
--   InputDialog:new{ inputtext_class = NineKeyboard.Input, ... }
-- It is as high as KOReader's keyboard, and one key away from it for English.
-- The words come from ninekey.lua. Drawn by hand instead of with one widget
-- per key: only what changed is refreshed, which counts on e-ink.

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputText = require("ui/widget/inputtext")
local NineKey = require("ninekey")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VirtualKeyboard = require("ui/widget/virtualkeyboard")
local time = require("ui/time")
local util = require("util")
local _ = require("i18n").t
local Screen = Device.screen

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local MUTED = Blitbuffer.Color8(0x55)
local RULE = Blitbuffer.Color8(0xAA)
local SHADE = Blitbuffer.Color8(0xE6)

local PLUGIN = (debug.getinfo(1, "S").source or ""):match("^@(.*)/[^/]+$") or "."

local PUNCTUATION = { "，", "。", "？", "！" }
local NUMBER_SIDE = { ".", "+", "-", "/" }
local SYMBOLS = {
    "，", "。", "？", "！", "、", "：", "；", "…", "——", "·",
    "“", "”", "‘", "’", "（", "）", "《", "》", "【", "】",
    "+", "-", "×", "÷", "=", "≠", "<", ">", "≤", "≥",
    "%", "‰", "°", "℃", "²", "³", "/", "~", "@", "#",
}

local function S(size) return Screen:scaleBySize(size) end

-- The word list is read once, at the first digit.
local engine
local function words()
    if not engine then
        local file = io.open(PLUGIN .. "/ninekey/words.txt", "rb")
        engine = NineKey:new(file and file:read("*a") or "")
        if file then file:close() end
    end
    return engine
end

local Keyboard = VirtualKeyboard:extend{ name = "NineKeyboard" }

function Keyboard:init()
    local compact = G_reader_settings:isTrue("keyboard_key_compact")
    self.width = Screen:getWidth()
    self.height = S((compact and 48 or 64) * 5)
    self.dimen = Geom:new{ x = 0, y = Screen:getHeight() - self.height, w = self.width, h = self.height }
    self.tap_interval_override = time.ms(G_reader_settings:readSetting("ges_tap_interval_on_keyboard_ms", 0))
    local function on(gesture)
        return { GestureRange:new{ ges = gesture, range = function() return self.dimen end } }
    end
    self.ges_events = { TapKey = on("tap"), HoldKey = on("hold"), SwipeKey = on("swipe") }
    if Device:hasKeys() then self.key_events.Close = { { Device.input.group.Back } } end
    self.typed = NineKey.typed()
    self.page = "pinyin"
    self:update()
end

-- ------------------------------------------------------------------
-- What is on it. A cell is { x, y, w, h, text =, press = }.
-- ------------------------------------------------------------------

function Keyboard:composing() return self.typed.digits ~= "" end

function Keyboard:text_width(text, size)
    local widget = TextWidget:new{ text = text, face = Font:getFace("cfont", size), padding = 0 }
    local width = widget:getSize().w
    widget:free()
    return width
end

-- Fills `area` with cells as wide as their words. Returns the index of the
-- first word there was no room for.
function Keyboard:flow(items, first, area, row_height, press)
    local x, y, index = area.x, area.y, first
    while items[index] do
        local width = math.min(area.w, math.max(self:text_width(items[index].text, 24) + S(22), S(48)))
        if x + width > area.x + area.w then
            x, y = area.x, y + row_height
        end
        if y + row_height > area.y + area.h then break end
        local item = items[index]
        table.insert(self.cells, { x = x, y = y, w = width, h = row_height, text = item.text, size = 24, flat = true,
            press = function() press(item) end })
        x, index = x + width, index + 1
    end
    return index
end

function Keyboard:update()
    self.cells = {}
    local composing = self:composing()
    self.words, self.pinyin = {}, ""
    if composing then self.words, self.pinyin = words():candidates(self.typed) end

    local bar = math.floor(self.height * 0.24)
    local row = math.floor((self.height - bar) / 4)
    local side = math.floor(self.width * 0.17)
    local key = math.floor((self.width - 2 * side) / 3)
    local top = self.dimen.y + bar
    local right = self.width - side
    self.bar = Geom:new{ x = 0, y = self.dimen.y, w = self.width, h = bar }
    self.side = Geom:new{ x = 0, y = top, w = side, h = 3 * row }
    local function add(cell) table.insert(self.cells, cell) end

    -- The words, or everything one can do with them.
    local line = math.floor(bar * 0.36)
    if composing then
        local open = self.page == "more"
        local next_word = open and 1 or self:flow(self.words, 1,
            { x = S(6), y = self.dimen.y + line, w = self.width - side - S(6), h = bar - line }, bar - line,
            function(word) self:choose(word) end)
        if not open and self.words[next_word] then
            add{ x = right, y = self.dimen.y, w = side, h = bar, text = _("More"), size = 18, flat = true, press = function()
                self.page, self.first_word = "more", 1
                self:refresh()
            end }
        end
    end

    if self.page == "more" and composing or self.page == "symbols" then
        self:update_list(top, row, side)
        return
    end

    local numbers = self.page == "numbers"
    -- Left: which syllable is meant, else punctuation.
    local choices = {}
    if composing then
        local syllables = words():syllables(self.typed)
        local first = self.first_syllable or 1
        if not syllables[first] then first = 1 end
        local shown = #syllables > 4 and 3 or 4
        for index = first, math.min(first + shown - 1, #syllables) do
            local syllable = syllables[index]
            table.insert(choices, { text = syllable.text, press = function()
                NineKey.choose_syllable(self.typed, syllable)
                self.first_syllable = 1
                self:refresh("typed")
            end })
        end
        if #syllables > 4 then
            table.insert(choices, { text = "…", press = function()
                self.first_syllable = first + shown
                self:refresh("typed")
            end })
        end
    else
        for _index, sign in ipairs(numbers and NUMBER_SIDE or PUNCTUATION) do
            table.insert(choices, { text = sign, press = function() self:insert(sign) end })
        end
    end
    local choice_height = math.floor(3 * row / 4)
    for index = 1, 4 do
        local choice = choices[index] or { text = "" }
        add{ x = 0, y = top + (index - 1) * choice_height, w = side, h = index == 4 and 3 * row - 3 * choice_height or choice_height,
            text = choice.text, press = choice.press, size = 20, shade = true }
    end

    -- The nine keys.
    for number = 1, 9 do
        local digit = tostring(number)
        local letters = NineKey.LETTERS[digit]
        local cell = { x = side + (number - 1) % 3 * key, y = top + math.floor((number - 1) / 3) * row, w = key, h = row }
        if numbers then
            cell.text, cell.size = digit, 26
            cell.press = function() self:insert(digit) end
        elseif letters then
            cell.text, cell.note, cell.size = letters:upper(), digit, 22
            cell.press = function()
                NineKey.add(self.typed, digit)
                self.first_syllable = 1
                self:refresh("typed")
            end
        else
            cell.text, cell.size = composing and _("Split") or _("Symbols"), 18
            cell.press = function()
                if self:composing() then
                    NineKey.break_here(self.typed)
                    self:refresh("typed")
                else
                    self.page, self.first_word = "symbols", 1
                    self:refresh()
                end
            end
        end
        add(cell)
    end

    -- Right: taking back, and a new line.
    add{ x = right, y = top, w = side, h = row, text = "⌫", size = 30, shade = true,
        press = function()
            if self:composing() then
                NineKey.back(self.typed)
                self.first_syllable = 1
                self:refresh("typed")
            else
                self.inputbox:delChar()
            end
        end,
        hold = function()
            if self:composing() then self:clear() else self.inputbox:delToStartOfLine() end
        end }
    add{ x = right, y = top + row, w = side, h = row, text = _("Retype"), size = 18, shade = true, faint = not composing,
        press = function() if self:composing() then self:clear() end end }
    add{ x = right, y = top + 2 * row, w = side, h = row, text = _("New line"), size = 18, shade = true,
        press = function()
            if self:composing() then self:choose(self.words[1]) else self:insert("\n") end
        end }

    -- Bottom.
    local bottom, height = top + 3 * row, self.dimen.y + self.height - top - 3 * row
    add{ x = 0, y = bottom, w = side, h = height, text = numbers and _("Pinyin") or "123", size = 18, shade = true,
        press = function()
            self:flush()
            self.page = self.page == "numbers" and "pinyin" or "numbers"
            self:refresh()
        end }
    if numbers then
        add{ x = side, y = bottom, w = 2 * key, h = height, text = "0", size = 26, press = function() self:insert("0") end }
        add{ x = side + 2 * key, y = bottom, w = right - side - 2 * key, h = height, text = _("Space"), size = 18,
            press = function() self:insert(" ") end }
    else
        add{ x = side, y = bottom, w = right - side, h = height, text = _("Space"), size = 18,
            press = function()
                if self:composing() then self:choose(self.words[1]) else self:insert(" ") end
            end }
    end
    add{ x = right, y = bottom, w = side, h = height, text = _("English"), size = 18, shade = true,
        press = function()
            self:flush()
            self.inputbox:switch_keyboard(true)
        end }
end

-- All words, or all symbols, page by page.
function Keyboard:update_list(top, row, side)
    local symbols = self.page == "symbols"
    local items = self.words
    if symbols then
        items = {}
        for _index, sign in ipairs(SYMBOLS) do table.insert(items, { text = sign }) end
    end
    local first = self.first_word or 1
    if not items[first] then first = 1 end
    local width = self.width - side
    local after
    if symbols then
        local cell = math.floor(width / 5)
        after = first + 20
        for index = first, math.min(after - 1, #items) do
            local at, sign = index - first, items[index].text
            table.insert(self.cells, { x = at % 5 * cell, y = top + math.floor(at / 5) * row, w = cell, h = row, text = sign, size = 22,
                press = function() self:insert(sign) end })
        end
    else
        after = self:flow(items, first, { x = S(6), y = top, w = width - S(6), h = 4 * row }, row, function(word)
            self.first_word = 1
            self:choose(word)
        end)
    end
    self.pages = self.pages or {}
    if first == 1 then self.pages = {} end
    local function turn(to)
        self.first_word = to
        self:refresh()
    end
    local x, more, back = self.width - side, items[after] ~= nil, self.pages[#self.pages]
    self.turn_on = more and function()
        table.insert(self.pages, first)
        turn(after)
    end or nil
    self.turn_back = first > 1 and function()
        table.remove(self.pages)
        turn(back or 1)
    end or nil
    local function add(at, text, press, size)
        table.insert(self.cells, { x = x, y = top + at * row, w = side, h = row, text = text, size = size or 18, shade = true,
            faint = press == nil, press = press })
    end
    add(0, "▲", self.turn_back)
    add(1, "▼", self.turn_on)
    if symbols then
        add(2, "⌫", function() self.inputbox:delChar() end, 30)
    else
        add(2, _("Retype"), function() self:clear() end)
    end
    add(3, _("Back"), function()
        self.page = "pinyin"
        self:refresh()
    end)
end

-- ------------------------------------------------------------------
-- What the keys do
-- ------------------------------------------------------------------

function Keyboard:insert(text) self.inputbox:addChars(text) end

function Keyboard:choose(word)
    if not word then return end
    NineKey.take(self.typed, word.used)
    self.first_syllable = 1
    self:insert(word.text)
    if not self:composing() then
        local whole = self.page == "more"
        self.page = "pinyin"
        self:refresh(not whole and "typed" or nil)
    else
        self:refresh(self.page ~= "more" and "typed" or nil)
    end
end

function Keyboard:clear()
    self.typed = NineKey.typed()
    self.page, self.first_syllable = "pinyin", 1
    self:refresh()
end

-- Digits still open become the words offered first.
function Keyboard:flush()
    if not self:composing() then return end
    local text = ""
    while self:composing() do
        local word = words():candidates(self.typed, 1)[1]
        if not word then break end
        text = text .. word.text
        NineKey.take(self.typed, word.used)
    end
    self.typed = NineKey.typed()
    self.page = "pinyin"
    self:insert(text)
    self:refresh()
end

-- "typed": only the words, the syllables and the keys whose names change.
function Keyboard:refresh(what)
    local was_composing = self.was_composing
    self:update()
    self.was_composing = self:composing()
    if not UIManager:isWidgetShown(self) then return end
    if what == "typed" and was_composing == self.was_composing then
        UIManager:setDirty(self, function() return "ui", self.bar end)
        UIManager:setDirty(self, function() return "ui", self.side end)
    else
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    end
end

function Keyboard:cell_at(pos)
    for _index, cell in ipairs(self.cells) do
        if pos.x >= cell.x and pos.x < cell.x + cell.w and pos.y >= cell.y and pos.y < cell.y + cell.h then return cell end
    end
end

function Keyboard:onTapKey(_arg, ges)
    self.ignore_first_hold_release = false
    local cell = self:cell_at(ges.pos)
    if cell and cell.press then
        Device:performHapticFeedback("KEYBOARD_TAP")
        cell.press()
    end
    return true
end

-- A slow tap is a tap.
function Keyboard:onHoldKey(arg, ges)
    local cell = self:cell_at(ges.pos)
    if cell and cell.hold then
        Device:performHapticFeedback("LONG_PRESS")
        cell.hold()
        return true
    end
    return self:onTapKey(arg, ges)
end

function Keyboard:onSwipeKey(arg, ges)
    local list = self.page == "symbols" or self.page == "more"
    if list and (ges.direction == "north" or ges.direction == "west") then
        if self.turn_on then self.turn_on() end
    elseif list and (ges.direction == "south" or ges.direction == "east") then
        if self.turn_back then self.turn_back() end
    else
        -- A tap that slipped: what counts is where it began.
        return self:onTapKey(arg, ges)
    end
    return true
end

-- ------------------------------------------------------------------
-- Drawing
-- ------------------------------------------------------------------

function Keyboard:free() end

function Keyboard:getSize() return self.dimen end

local function draw(bb, text, size, color, x, y, w, h, bold)
    local widget
    repeat
        if widget then widget:free() end
        widget = TextWidget:new{ text = text, face = Font:getFace("cfont", size), fgcolor = color, bold = bold, padding = 0 }
        size = size - 1
    until widget:getSize().w <= w or size < 9
    local taken = widget:getSize()
    widget:paintTo(bb, math.floor(x + math.max(0, (w - taken.w) / 2)), math.floor(y + (h - taken.h) / 2))
    widget:free()
end

function Keyboard:paintTo(bb)
    local thin = math.max(1, S(1))
    bb:paintRect(self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h, WHITE)
    for _index, cell in ipairs(self.cells) do
        if not cell.flat then
            bb:paintRect(cell.x, cell.y, cell.w, cell.h, RULE)
            bb:paintRect(cell.x, cell.y + thin, cell.w - thin, cell.h - thin, cell.shade and SHADE or WHITE)
        end
        draw(bb, cell.text, cell.size, cell.faint and RULE or BLACK, cell.x + S(3), cell.y, cell.w - S(6), cell.h)
        if cell.note then
            draw(bb, cell.note, 13, MUTED, cell.x + cell.w - S(20), cell.y + S(2), S(18), S(18))
        end
    end
    local line = math.floor(self.bar.h * 0.36)
    if self:composing() then
        local widget = TextWidget:new{ text = self.pinyin, face = Font:getFace("cfont", 16), fgcolor = MUTED, padding = 0,
            max_width = self.width - self.side.w - S(20), truncate_left = true }
        widget:paintTo(bb, S(12), math.floor(self.bar.y + S(3) + (line - widget:getSize().h) / 2))
        widget:free()
    end
    bb:paintRect(self.dimen.x, self.dimen.y, self.dimen.w, S(2), BLACK)
end

-- ------------------------------------------------------------------
-- KOReader's keyboard for English, with a way back in place of its globe key
-- ------------------------------------------------------------------

local Letters = VirtualKeyboard:extend{}

function Letters:getKeyboardLayout() return "en" end

function Letters:initLayer(layer)
    local back = _("Pinyin")
    if not self.with_back then
        self.with_back = true
        self.KEYS = util.tableDeepCopy(self.KEYS)
        self.utf8mode_keys = { [back] = true }
        for _index, row in ipairs(self.KEYS) do
            for _position, key in ipairs(row) do
                if key.label == "🌐" then key.label = back end
            end
        end
    end
    return VirtualKeyboard.initLayer(self, layer)
end

function Letters:setKeyboardLayout() self.inputbox:switch_keyboard(false) end

-- ------------------------------------------------------------------
-- The text field
-- ------------------------------------------------------------------

local Input = InputText:extend{}

function Input:initKeyboard()
    self.key_events = {}
    -- The window makes a new field when its size changes: the choice is there.
    local letters = self.parent and self.parent.nine_key_letters
    self.keyboard = (letters and Letters or Keyboard):new{ keyboard_layer = 2, inputbox = self }
end

function Input:switch_keyboard(letters)
    local height = self.keyboard.dimen.h
    if self.parent then self.parent.nine_key_letters = letters end
    self:onCloseKeyboard()
    self.keyboard:free()
    self:initKeyboard()
    self:onShowKeyboard()
    if self.keyboard.dimen.h ~= height and self.parent and self.parent.onKeyboardHeightChanged then
        self.parent:onKeyboardHeightChanged()
    end
end

-- Sending does not lose what was typed but not chosen yet.
function Input:getText()
    if self.keyboard and self.keyboard.flush then self.keyboard:flush() end
    return InputText.getText(self)
end

-- Keyboard: for the tests.
return { Input = Input, Keyboard = Keyboard }
