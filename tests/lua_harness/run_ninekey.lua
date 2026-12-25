#!/usr/bin/env lua
-- The nine-key Pinyin keyboard: which words it offers, and what its keys do.
--   lua run_ninekey.lua
-- Uses the real word list; KOReader's widgets are stubbed. Prints ALL OK.

io.stdout:setvbuf("line")

local root = (arg and arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
local plugin_dir = root .. "/plugin/kindleanki.koplugin"
package.path = plugin_dir .. "/?.lua;" .. package.path

local failures = 0
local function check(name, ok, got)
    print((ok and "ok   " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(got)))
    if not ok then failures = failures + 1 end
end

local NineKey = require("ninekey")
local file = assert(io.open(plugin_dir .. "/ninekey/words.txt", "rb"))
local engine = NineKey:new(file:read("*a"))
file:close()

local function typed(pinyin)
    local state = NineKey.typed()
    for digit in NineKey.digits_of(pinyin):gmatch(".") do NineKey.add(state, digit) end
    return state
end
local function place(list, text)
    for index, word in ipairs(list) do if word.text == text then return index end end
end
local function names(list)
    local out = {}
    for index = 1, math.min(#list, 8) do out[index] = list[index].text end
    return table.concat(out, " ")
end

-- ------------------------------------------------------------------
-- Words
-- ------------------------------------------------------------------

for pinyin, first in pairs({
    wo = "我", women = "我们", weishenme = "为什么", hunningtu = "混凝土",
    zhegeshishenmeyisi = "这个是什么意思", weishenmezhegedaanshicuode = "为什么这个答案是错的",
}) do
    local list = engine:candidates(typed(pinyin))
    check(pinyin .. " gives " .. first, list[1].text == first and list[1].used == #pinyin, names(list))
end
do
    local list, shown = engine:candidates(typed("zheg"))
    check("a word not typed to its end", list[1].text == "这个" and list[1].used == 4, names(list))
    check("shows only what is typed", shown == "zhe'g", shown)
    list = engine:candidates(typed("yufa"))
    check("a finished word goes before a longer one", place(list, "语法") < place(list, "遇到"), names(list))
    list = engine:candidates(typed("woxiangwen"))
    check("words for the beginning take only their digits", list[place(list, "我想")].used == 7 and list[place(list, "我")].used == 2)
    local seen, twice = {}, nil
    for _, word in ipairs(list) do twice = twice or seen[word.text] and word.text seen[word.text] = true end
    check("no word is offered twice", twice == nil, twice)
    check("nothing typed, nothing offered", #engine:candidates(NineKey.typed()) == 0)
end
-- Whatever the digits, there is something to choose and it goes forward.
do
    local bad
    math.randomseed(7)
    for _ = 1, 1000 do
        local state = NineKey.typed()
        for _ = 1, math.random(1, 14) do
            NineKey.add(state, tostring(math.random(2, 9)))
            local list = engine:syllables(state)
            local chance = math.random(1, 12)
            if chance == 1 then NineKey.break_here(state)
            elseif chance == 2 then NineKey.back(state)
            elseif chance == 3 and list[1] then NineKey.choose_syllable(state, list[math.random(1, #list)]) end
        end
        local all, steps = state.digits, 0
        while state.digits ~= "" and steps < 50 do
            local list, shown = engine:candidates(state)
            local letters = shown:gsub("'", "")
            if not list[1] or list[1].used < 1 or list[1].used > #state.digits or NineKey.digits_of(letters) ~= state.digits then
                bad = all .. " at " .. state.digits .. " shows " .. shown
                break
            end
            NineKey.take(state, list[1].used)
            steps = steps + 1
        end
        if bad then break end
    end
    check("any digits lead to words", bad == nil, bad)
    local state = typed(("wo"):rep(40))
    check("the length has an end", #state.digits == NineKey.MAX_DIGITS)
end

-- Which syllable is meant.
do
    local state = typed("yufa")
    local list = engine:syllables(state)
    check("offers the syllables of the first digits", place(list, "yu") and place(list, "wu") and not place(list, "ni"), names(list))
    NineKey.choose_syllable(state, list[place(list, "yu")])
    local words, shown = engine:candidates(state)
    check("a chosen syllable rules the others out", not place(words, "无法") and place(words, "语法") ~= nil and shown:sub(1, 3) == "yu'", names(words))
    list = engine:syllables(state)
    check("then those of the next digits", place(list, "fa") and not place(list, "yu"), names(list))
    NineKey.choose_syllable(state, list[place(list, "fa")])
    words = engine:candidates(state)
    check("both chosen", words[1].text == "语法" and #engine:syllables(state) == 0, names(words))
    NineKey.back(state)
    check("taking a letter back frees its syllable", state.digits == "983" and state.letters[1] == "y" and state.letters[3] == nil)
    NineKey.take(state, 2)
    check("what is left keeps its own", state.digits == "3" and next(state.letters) == nil and next(state.breaks) == nil)

    state = typed("xi")
    NineKey.break_here(state)
    for digit in NineKey.digits_of("an"):gmatch(".") do NineKey.add(state, digit) end
    words, shown = engine:candidates(state)
    check("split: 西安, not 先", words[1].text == "西安" and shown == "xi'an" and not place(words, "先"), names(words))
    state = typed("xian")
    list = engine:syllables(state)
    NineKey.choose_syllable(state, list[place(list, "xian")])
    words = engine:candidates(state)
    check("chosen whole: 先, not 西安", place(words, "先") and not place(words, "西安"), names(words))
    state = typed("xi")
    NineKey.break_here(state)
    NineKey.back(state)
    check("a split is taken back first", state.digits == "94" and state.breaks[2] == nil)
end

-- ------------------------------------------------------------------
-- The keyboard
-- ------------------------------------------------------------------

local function stub(name, value) package.preload[name] = function() return value end end
local function class(base)
    local new = setmetatable({}, { __index = base })
    function new:extend(fields)
        local child = fields or {}
        return setmetatable(child, { __index = self })
    end
    function new:new(fields)
        local object = setmetatable(fields or {}, { __index = self })
        if object.init then object:init() end
        return object
    end
    return new
end
stub("ffi/blitbuffer", { Color8 = function(value) return value end, COLOR_BLACK = 0, COLOR_WHITE = 255 })
stub("device", {
    screen = { getWidth = function() return 600 end, getHeight = function() return 800 end, scaleBySize = function(_, size) return size end },
    hasKeys = function() return false end, performHapticFeedback = function() end,
})
stub("ui/font", { getFace = function(_, _, size) return size end })
stub("ui/geometry", { new = function(_, fields) return fields end })
stub("ui/gesturerange", { new = function(_, fields) return fields end })
stub("ui/time", { ms = function(value) return value end })
stub("ui/uimanager", { setDirty = function() end, isWidgetShown = function() return true end })
stub("util", { tableDeepCopy = function(value) return value end })
stub("gettext", { current_lang = "zh_CN" })
stub("ui/widget/textwidget", { new = function(_, fields)
    return { getSize = function() return { w = select(2, fields.text:gsub("[^\128-\191]", "")) * fields.face, h = fields.face } end, free = function() end }
end })
local VirtualKeyboard = class()
VirtualKeyboard.dimen = { h = 320 }
function VirtualKeyboard:showKeyboard() self.visible = true end
function VirtualKeyboard:hideKeyboard() self.visible = false end
function VirtualKeyboard:free() end
stub("ui/widget/virtualkeyboard", VirtualKeyboard)
local InputText = class()
function InputText:init() self.text = "" self:initKeyboard() end
function InputText:addChars(text) self.text = self.text .. text end
function InputText:delChar() self.text = self.text:gsub("[^\128-\191][\128-\191]*$", "") end
function InputText:delToStartOfLine() self.text = "" end
function InputText:getText() return self.text end
function InputText:onShowKeyboard() self.keyboard:showKeyboard() end
function InputText:onCloseKeyboard() self.keyboard:hideKeyboard() end
stub("ui/widget/inputtext", InputText)
G_reader_settings = { isTrue = function() return false end, readSetting = function(_, _, default) return default end }

local field = require("ninekeyboard").Input:new{ parent = {} }
local keyboard = field.keyboard
local function find(text)
    for _, cell in ipairs(keyboard.cells) do if cell.text == text or cell.note == text then return cell end end
end
local function gesture(kind, text, direction)
    local cell = find(text)
    if not cell then check("there is a key " .. text, false) return end
    keyboard[kind](keyboard, nil, { pos = { x = cell.x + cell.w / 2, y = cell.y + cell.h / 2 }, direction = direction })
end
local function tap(...) for _, text in ipairs({ ... }) do gesture("onTapKey", text) end end
local function type_in(pinyin) for digit in NineKey.digits_of(pinyin):gmatch(".") do tap(digit) end end

local function covered()
    local area = 0
    for _, cell in ipairs(keyboard.cells) do
        if cell.x < 0 or cell.x + cell.w > 600 or cell.y < keyboard.dimen.y or cell.y + cell.h > 800 then return "outside: " .. cell.text end
        if not cell.flat then area = area + cell.w * cell.h end
        for _, other in ipairs(keyboard.cells) do
            if other ~= cell and cell.x < other.x + other.w and other.x < cell.x + cell.w
                    and cell.y < other.y + other.h and other.y < cell.y + cell.h then
                return cell.text .. " lies on " .. other.text
            end
        end
    end
end
check("keys lie side by side", covered() == nil, covered())
check("as high as KOReader's keyboard", keyboard.dimen.h == 64 * 5)

type_in("weishenme")
check("still side by side while typing", covered() == nil, covered())
check("nothing in the field before a word is chosen", field.text == "")
tap("为什么", "？")
check("a tapped word, then punctuation", field.text == "为什么？", field.text)
type_in("women")
tap("空格", "空格")
check("space takes the first word, then is a space", field.text == "为什么？我们 ", field.text)
tap("⌫", "⌫")
check("backspace in the field", field.text == "为什么？我", field.text)
type_in("ni")
tap("⌫")
check("backspace takes digits first", keyboard.typed.digits == "6" and field.text == "为什么？我")
gesture("onHoldKey", "⌫")
check("held, all digits", keyboard.typed.digits == "" and field.text == "为什么？我")
gesture("onHoldKey", "⌫")
check("held again, the line", field.text == "")
type_in("hao")
tap("重输")
check("retype", keyboard.typed.digits == "" and field.text == "")
gesture("onHoldKey", "2")
gesture("onSwipeKey", "4", "east")
check("a slow or slipped tap counts", keyboard.typed.digits == "24")
tap("重输", "换行")
check("new line", field.text == "\n")
field.text = ""

type_in("shi")
tap("更多")
check("all words side by side", covered() == nil, covered())
local first_page = keyboard.cells[1].text
tap("▼")
local second_page = keyboard.cells[1].text
gesture("onSwipeKey", second_page, "south")
check("pages turn both ways", second_page ~= first_page and keyboard.cells[1].text == first_page)
tap("▼", "▼", "▲")
check("one page back, not to the first", keyboard.cells[1].text == second_page)
tap("返回")
check("back to the keys, still typing", find("分词") ~= nil and keyboard.typed.digits == "744")
tap("更多", first_page)
check("a word from the pages", field.text == first_page and find("符号") ~= nil)
field.text = ""

tap("符号")
check("symbols side by side", covered() == nil, covered())
tap("《", "》", "▼", "%", "返回", "123", "3", "0", ".", "5", "拼音")
check("symbols and numbers", field.text == "《》%30.5", field.text)
field.text = ""

type_in("weishenme")
check("sending keeps what was not chosen yet", field:getText() == "为什么" and keyboard.typed.digits == "")
type_in("women")
tap("英文")
check("English: nothing lost, other keyboard shown", field.text == "为什么我们" and field.keyboard ~= keyboard
    and field.keyboard.visible and not keyboard.visible)
check("a new field of the same window stays in English", require("ninekeyboard").Input:new{ parent = field.parent }.keyboard.cells == nil)
field.keyboard:setKeyboardLayout("zh_CN")
check("and back", field.keyboard.cells ~= nil and field.keyboard.visible)

if failures > 0 then
    print(failures .. " FAILED")
    os.exit(1)
end
print("ALL OK")
