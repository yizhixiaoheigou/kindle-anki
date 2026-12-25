#!/usr/bin/env lua
-- Card review views on new and old KOReader, with KOReader modules stubbed.
--   lua run_card_view.lua
-- KOReader v2026.07 added HTML rendering to TextViewer (koreader#15588).
-- Older builds print the markup verbatim, so main.lua must send plain text
-- there. Exits 0 and prints ALL OK when every scenario passes.

io.stdout:setvbuf("line")

local root = (arg and arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
local plugin_dir = root .. "/plugin/kindleanki.koplugin"
package.path = plugin_dir .. "/?.lua;" .. package.path

local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end

-- ------------------------------------------------------------------
-- KOReader stubs
-- ------------------------------------------------------------------

local shown = {}
local scheduled = {}
local restarts = 0
package.preload["ui/uimanager"] = function()
    return {
        show = function(_, widget) table.insert(shown, widget) end,
        close = function(_, widget) widget.closed = true end,
        scheduleIn = function(_, _, fn) table.insert(scheduled, fn) end,
        unschedule = function(_, fn)
            for index = #scheduled, 1, -1 do
                if scheduled[index] == fn then table.remove(scheduled, index) end
            end
        end,
        flushSettings = function() end,
        forceRePaint = function() end,
        isWidgetShown = function(_, widget) return widget ~= nil and not widget.closed end,
        restartKOReader = function() restarts = restarts + 1 end,
    }
end

local function widget_class()
    local class = {}
    function class:new(args)
        args = args or {}
        args._class = class
        args.onShowKeyboard = args.onShowKeyboard or function() end
        return args
    end
    return class
end

local TextViewer = widget_class()
local NEW_TEXTVIEWER_FORMATS = { html = true, htm = true, md = true }
local text_viewers = {}
function TextViewer:new(args)
    args._class = TextViewer
    if self.html_text_formats then
        -- v2026.07+: scroll_widget, box_widget and onScrollOrNavigate.
        args.scroll_widget = {
            pages = {},
            onScrollDown = function(widget) table.insert(widget.pages, 1) return true end,
            onScrollUp = function(widget) table.insert(widget.pages, -1) return true end,
        }
        args.onScrollOrNavigate = function(viewer, direction)
            if direction > 0 then return viewer.scroll_widget:onScrollDown() end
            return viewer.scroll_widget:onScrollUp()
        end
    else
        -- Before v2026.07: only scroll_text_w, which pages with scrollText.
        args.scroll_text_w = {
            pages = {},
            scrollText = function(widget, direction) table.insert(widget.pages, direction) end,
        }
    end
    table.insert(text_viewers, args)
    return args
end
package.preload["ui/widget/textviewer"] = function() return TextViewer end

-- The plugin's own pages (screens.lua). A card's window has its whole text as
-- `text` and all there is to tap as `buttons_table`, the options first.
local Card, Page = widget_class(), widget_class()
function Card:new(args)
    args._class = Card
    args.text = args.whole.html or args.whole.text
    args.buttons_table, args.ticks = {}, {}
    if args.choices then
        local row = {}
        for index, choice in ipairs(args.choices) do row[index] = { text = choice.letter, callback = choice.callback } end
        table.insert(args.buttons_table, row)
    end
    for _, row in ipairs(args.buttons or {}) do table.insert(args.buttons_table, row) end
    table.insert(args.buttons_table, args.footer or {})
    args.tick = function(card, index, ticked, id, text)
        card.ticks[index] = ticked
        for _, row in ipairs(card.buttons_table) do
            for _, button in ipairs(row) do if button.id == id then button.text = text end end
        end
    end
    table.insert(text_viewers, args)
    return args
end
function Page:new(args)
    args._class = Page
    args.update = function(page, contents) for key, value in pairs(contents) do page[key] = value end end
    return args
end
package.preload["screens"] = function() return { Card = Card, Page = Page, MUTED = 0x55 } end

-- All a page says, and what one of its rows, buttons or footer texts does.
local function page_text(page)
    local parts = {}
    for _, block in ipairs(page.blocks) do
        for _, key in ipairs({ "small", "lead", "section", "row", "note", "value", "text", "button", "count" }) do
            local value = block[key]
            table.insert(parts, tostring(type(value) == "table" and value.text or value or ""))
        end
        for _, part in ipairs(block.tally or {}) do table.insert(parts, part.text .. " " .. part.count) end
    end
    return table.concat(parts, "|")
end
local function page_item(page, wanted)
    for _, block in ipairs(page.blocks) do
        if block.button == wanted or block.row == wanted then return block end
        if type(block.button) == "table" and block.button.text == wanted then return block.button end
    end
    for _, item in ipairs(page.footer or {}) do if item.text == wanted then return item end end
end

local ImageViewer = widget_class()
package.preload["ui/widget/imageviewer"] = function() return ImageViewer end
package.preload["ui/renderimage"] = function()
    return { renderImageFile = function(_, path) return { path = path } end }
end
local missing_files = {}
package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function(path, key)
            if key == "mode" and not missing_files[path] then return "file" end
            return nil
        end,
    }
end

local classes = {}
for _, name in ipairs({
    "ui/widget/buttondialog", "ui/widget/confirmbox", "ui/widget/infomessage",
    "ui/widget/inputdialog", "ui/widget/multiinputdialog", "ui/widget/menu",
}) do
    local class = widget_class()
    classes[name] = class
    package.preload[name] = function() return class end
end
local Menu = classes["ui/widget/menu"]
function Menu:new(args)
    args._class = Menu
    args.switchItemTable = function(menu, _, items, _, _, subtitle)
        menu.item_table, menu.subtitle = items, subtitle or menu.subtitle
    end
    return args
end
local ButtonDialog = classes["ui/widget/buttondialog"]
package.preload["datastorage"] = function()
    return { getSettingsDir = function() return "/tmp/kindle-anki-harness" end }
end
package.preload["luasettings"] = function()
    return { open = function() return { data = {}, readSetting = function(_, _, default) return default end } end }
end
-- The sleep timers: KOReader's is paused through pluginshare, the Kindle's
-- starts anew with resetT1Timeout.
local touch_screen = false
local sleep, PluginShare = { resets = 0 }, {}
package.preload["pluginshare"] = function() return PluginShare end
package.preload["device"] = function()
    return {
        isKindle = function() return true end,
        getPowerDevice = function() return { resetT1Timeout = function() sleep.resets = sleep.resets + 1 end } end,
        screen = {
            getWidth = function() return 1072 end,
            getHeight = function() return 1448 end,
            getSize = function() return { w = 1072, h = 1448 } end,
            scaleBySize = function(_, value) return value end,
        },
        hasKeys = function() return false end,
        hasKeyboard = function() return false end,
        isTouchDevice = function() return touch_screen end,
        input = { group = { Back = {} } },
    }
end

-- Widgets the import QR dialog is built from.
local qr_widgets = {}
for _, name in ipairs({
    "ui/widget/buttontable", "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
    "ui/widget/textboxwidget", "ui/widget/verticalgroup", "ui/widget/verticalspan",
}) do
    package.preload[name] = function() return widget_class() end
end
local QRWidgetStub = widget_class()
function QRWidgetStub:new(args) args._class = QRWidgetStub table.insert(qr_widgets, args) return args end
package.preload["ui/widget/qrwidget"] = function() return QRWidgetStub end
package.preload["ffi/blitbuffer"] = function() return { COLOR_WHITE = 0 } end
package.preload["ui/font"] = function() return { getFace = function(_, name, size) return name .. size end } end
package.preload["ui/size"] = function()
    return { padding = { large = 10 }, radius = { window = 7 }, border = { window = 1 } }
end
package.preload["ui/widget/container/inputcontainer"] = function()
    local Base = {}
    function Base:extend(class) class = class or {} setmetatable(class, { __index = self }) class.__index = class return class end
    function Base:new(object)
        object = setmetatable(object or {}, self)
        object.key_events = {}
        if object.init then object:init() end
        return object
    end
    return Base
end
package.preload["ui/trapper"] = function() return {} end
package.preload["ui/widget/container/widgetcontainer"] = function()
    return { extend = function(_, class) class.__index = class return class end }
end
package.preload["util"] = function()
    -- Same entities as KOReader's util.htmlEscape, including '/'.
    local entities = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;",
        ['"'] = "&quot;", ["'"] = "&#39;", ["/"] = "&#47;" }
    return {
        htmlEscape = function(text) return (text:gsub("[&<>\"'/]", entities)) end,
        splitToChars = function(text)
            local chars = {}
            for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do table.insert(chars, char) end
            return chars
        end,
    }
end
package.preload["ai"] = function() return {} end
package.preload["aisettings"] = function() return {} end
package.preload["ankisync"] = function() return {} end
package.preload["updater"] = function() return { new = function() return {} end } end
package.preload["updatescreen"] = function() return { is_update = function() return false end } end
package.preload["store"] = function() return {} end
package.preload["webserver"] = function() return {} end
package.preload["logger"] = function() return { warn = function() end } end

local KindleAnki = dofile(plugin_dir .. "/main.lua")
-- init() creates this; scenarios here build plugins by hand, not connected.
KindleAnki.anki_sync = { is_paired = function() return false end }
require("i18n").set_locale("zh_CN")

-- ------------------------------------------------------------------
-- Fixtures
-- ------------------------------------------------------------------

local short_card = {
    id = "c1",
    type = "short_answer",
    front = "lush\nThe island's surface is covered with a lush forest.",
    back = "茂盛的 a/b",
    front_images = { { name = "front.png", width = 300, height = 200 } },
    back_images = { "back-1.png", "back-2.png" },
}
local choice_card = {
    id = "c2",
    type = "choice",
    mode = "single",
    front = "Pick one",
    options = { "first", "second" },
    correct_indices = { 1 },
}

local function new_plugin(card)
    local plugin = setmetatable({}, KindleAnki)
    plugin.pack = { _path = "/mnt/us/kindle-anki/packs/p.kindle-anki.json", media_dir = "p.kindle-anki.media", title = "P" }
    plugin.deck = { id = "d", name = "D" }
    plugin.cards = { card }
    plugin.card_position = 1
    plugin.session_mode = "study"
    plugin.reviews = {}
    plugin.flushes = 0
    plugin.summary = { total = 1, due = 0, new = 1, new_today = 1, today = 1, starred = 0, missed = 0, daily_new = 20 }
    local function summary()
        plugin.summary.waiting = plugin.summary.waiting or 0
        return plugin.summary
    end
    plugin.store = {
        card_state = function() return { interval = 0 } end,
        is_starred = function() return false end,
        Schedule = { preview_days = function() return 1 end },
        daily_new_for = function() return plugin.summary.daily_new end,
        deck_summary = summary,
        pack_summary = summary,
        flush_progress = function() plugin.flushes = plugin.flushes + 1 end,
        record_review = function(_, _, card, rating) table.insert(plugin.reviews, rating) end,
        undo_point = function() return function() table.remove(plugin.reviews) return true end end,
        stop_card = function(_, _, card, stop) table.insert(plugin.reviews, (stop and "stop " or "return ") .. card.id) end,
        set_next_index = function() end,
        list = function() return plugin.library or {} end,
        build_session = function() return plugin.cards, {} end,
    }
    return plugin
end

local function find_button(viewer, text)
    for _, row in ipairs(viewer.buttons_table or {}) do
        for _, button in ipairs(row) do
            if button.text == text then return button end
        end
    end
end

local function has_markup(text)
    return text:find("<", 1, true) ~= nil or text:find("&#", 1, true) ~= nil
        or text:find("&amp;", 1, true) ~= nil
end

local function last_viewer() return text_viewers[#text_viewers] end

-- ------------------------------------------------------------------
-- New KOReader: HTML body with inline images
-- ------------------------------------------------------------------

TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
local plugin = new_plugin(short_card)
plugin:show_card()
local viewer = last_viewer()
check("new: front uses html", viewer.whole.html ~= nil and viewer.whole.text == nil)
check("new: front embeds image", viewer.text:find('<img src="mnt/us/kindle-anki/packs/p.kindle-anki.media/front.png"', 1, true) ~= nil)
check("new: no image button", find_button(viewer, "查看图片（1）") == nil)

plugin:show_answer(nil, "it's")
viewer = last_viewer()
check("new: back uses html", viewer.whole.html ~= nil)
check("new: typed answer is escaped once", viewer.text:find("it&#39;s", 1, true) ~= nil
    and viewer.text:find("&amp;#39;", 1, true) == nil)
check("new: back embeds images", viewer.text:find("back-2.png", 1, true) ~= nil)

-- ------------------------------------------------------------------
-- Old KOReader: plain text, images from a button
-- ------------------------------------------------------------------

TextViewer.html_text_formats = nil
plugin = new_plugin(short_card)
plugin:show_card()
viewer = last_viewer()
check("old: front is plain text", viewer.whole.html == nil)
check("old: front has no markup", not has_markup(viewer.text))
check("old: progress sits in the title", viewer.title:find("1 / 1", 1, true) ~= nil)
check("old: front shows raw apostrophe", viewer.text:find("The island's surface", 1, true) ~= nil)
check("old: front hides back", viewer.text:find("茂盛的", 1, true) == nil)
local images = find_button(viewer, "查看图片（1）")
check("old: front image button", images ~= nil)
if images then
    shown = {}
    images.callback()
    local image_viewer = shown[#shown]
    check("old: single image opens by file", image_viewer and image_viewer._class == ImageViewer
        and image_viewer.file == "/mnt/us/kindle-anki/packs/p.kindle-anki.media/front.png")
end

plugin:show_answer(nil, "it's")
viewer = last_viewer()
check("old: back has no markup", not has_markup(viewer.text))
check("old: back shows typed answer", viewer.text:find("你的答案：\nit's", 1, true) ~= nil)
check("old: back shows back text", viewer.text:find("茂盛的 a/b", 1, true) ~= nil)
images = find_button(viewer, "查看图片（2）")
check("old: back image button", images ~= nil)
check("the cross is the one way out", find_button(viewer, "退出") == nil and type(viewer.close) == "function")
if images then
    shown = {}
    images.callback()
    local image_viewer = shown[#shown]
    local list = image_viewer and image_viewer.image
    check("old: several images open as a list", type(list) == "table" and #list == 2
        and list.image_disposable == true
        and list[2]().path == "/mnt/us/kindle-anki/packs/p.kindle-anki.media/back-2.png")

    missing_files["/mnt/us/kindle-anki/packs/p.kindle-anki.media/back-1.png"] = true
    missing_files["/mnt/us/kindle-anki/packs/p.kindle-anki.media/back-2.png"] = true
    shown = {}
    images.callback()
    check("old: missing images show a message", shown[#shown] and shown[#shown]._class ~= ImageViewer)
end

plugin = new_plugin(choice_card)
plugin:show_card()
viewer = last_viewer()
check("old: choice lists options", viewer.text:find("A. first\nB. second", 1, true) ~= nil)
check("old: choice has no image button", find_button(viewer, "查看图片（1）") == nil)
plugin:show_answer({ [2] = true })
viewer = last_viewer()
check("old: choice result without markup", not has_markup(viewer.text)
    and viewer.verdict.title == "答对了" and viewer.choices[2].text == "second" and viewer.choices[2].html == nil
    and viewer.lead.html == nil and viewer.lead.text == "Pick one")

-- ------------------------------------------------------------------
-- Image-only sides: no empty text block on either build
-- ------------------------------------------------------------------

local image_only_card = {
    id = "c3",
    type = "short_answer",
    front = "",
    back = "",
    front_images = { "q.png" },
    back_images = { "a.png" },
}

TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
plugin = new_plugin(image_only_card)
plugin:show_card()
viewer = last_viewer()
check("new: image-only front embeds image", viewer.text:find('src="mnt/us/kindle-anki/packs/p.kindle-anki.media/q.png"', 1, true) ~= nil)
check("new: image-only front has no empty block", viewer.text:find("<div style=\"margin-bottom:0.8em;font-size:1.3em;line-height:1.45\"></div>", 1, true) == nil)
plugin:show_answer(nil, nil)
viewer = last_viewer()
check("new: image-only back embeds image", viewer.text:find('src="mnt/us/kindle-anki/packs/p.kindle-anki.media/a.png"', 1, true) ~= nil)
-- The question's images stay above the rule, where its text would be.
local question_at = viewer.text:find('src="mnt/us/kindle-anki/packs/p.kindle-anki.media/q.png"', 1, true)
local rule_at = viewer.text:find('<div style="border-top', 1, true)
local answer_at = viewer.text:find('src="mnt/us/kindle-anki/packs/p.kindle-anki.media/a.png"', 1, true)
check("new: image-only front shows above the rule on the back", question_at ~= nil and rule_at ~= nil
    and question_at < rule_at and rule_at < answer_at)
check("new: image-only front starts the back", viewer.text:find("^<div style=\"text%-align:center") ~= nil)
plugin = new_plugin(short_card)
plugin:show_answer(nil, nil)
check("new: a front with text keeps its images off the back",
    last_viewer().text:find("front.png", 1, true) == nil)

TextViewer.html_text_formats = nil
plugin = new_plugin(image_only_card)
plugin:show_card()
viewer = last_viewer()
check("old: image-only front is blank text", viewer.text == "")
check("old: image-only front image button", find_button(viewer, "查看图片（1）") ~= nil)
plugin:show_answer(nil, nil)
viewer = last_viewer()
check("old: image-only back is just the rule", viewer.text == "────────")
local both = find_button(viewer, "查看图片（2）")
check("old: image-only back offers question and answer images", both ~= nil)
if both then
    shown = {}
    both.callback()
    local list = shown[#shown] and shown[#shown].image
    check("old: question image comes first", type(list) == "table" and #list == 2
        and list[1]().path == "/mnt/us/kindle-anki/packs/p.kindle-anki.media/q.png"
        and list[2]().path == "/mnt/us/kindle-anki/packs/p.kindle-anki.media/a.png")
end
plugin = new_plugin(short_card)
plugin:show_answer(nil, nil)
check("old: a front with text keeps its button to back images", find_button(last_viewer(), "查看图片（2）") ~= nil)

-- KOReader's own settings, always there in the real one.
local reader_settings = {}
G_reader_settings = {
    readSetting = function(_, key) return reader_settings[key] end,
    saveSetting = function(_, key, value) reader_settings[key] = value end,
    delSetting = function(_, key) reader_settings[key] = nil end,
}

-- Typing an answer to an image-only question: say what the question is.
local InputDialog = classes["ui/widget/inputdialog"]
for _, card in ipairs({ image_only_card, short_card }) do
    plugin = new_plugin(card)
    plugin:show_card()
    shown = {}
    find_button(last_viewer(), "输入答案").callback()
    local typing = shown[#shown]
    local expected = card.front ~= "" and card.front or "这张卡的题目是图片。"
    check("typing dialog describes the question (" .. card.id .. ")", typing and typing._class == InputDialog
        and typing.description == expected)
end

-- ------------------------------------------------------------------
-- Progress is written out however the card viewer closes
-- ------------------------------------------------------------------

for _, build in ipairs({ "new", "old" }) do
    TextViewer.html_text_formats = build == "new" and NEW_TEXTVIEWER_FORMATS or nil
    plugin = new_plugin(short_card)
    plugin:show_card()
    local left = 0
    plugin.exit_session = function() left = left + 1 end
    last_viewer().close()
    check(build .. ": closing the question flushes progress", plugin.flushes == 1)
    plugin:show_answer(nil, nil)
    last_viewer().close()
    check(build .. ": closing the answer flushes progress", plugin.flushes == 2)
    check(build .. ": closing a card leads to its deck, not out of Kindle Anki", left == 2)
end

-- ------------------------------------------------------------------
-- A long question does not push the answer off the screen
-- ------------------------------------------------------------------

do
    local long = string.rep("前室面积应当满足规范要求。", 200)
    local function answer_screen(card)
        plugin = new_plugin(card)
        plugin:show_answer(nil, nil)
        return last_viewer().text
    end
    local function place(text, part) return text:find(part, 1, true) or 0 end
    for _, build in ipairs({ "new", "old" }) do
        TextViewer.html_text_formats = build == "new" and NEW_TEXTVIEWER_FORMATS or nil
        local text = answer_screen({ id = 7, type = "short_answer", front = long, back = "不小于六平方米" })
        check(build .. ": a long question comes after the answer",
            place(text, "不小于") > 0 and place(text, "不小于") < place(text, "前室面积"))
        text = answer_screen({ id = 7, type = "short_answer", front = "前室面积？", back = "不小于六平方米" })
        check(build .. ": a short one stays above it", place(text, "前室面积") < place(text, "不小于"))
        text = answer_screen({ id = 7, type = "choice", mode = "single", front = long, back = "",
            options = { "甲", "乙" }, correct_indices = { 0 } })
        check(build .. ": nothing to put first without a back", place(text, long:sub(1, 12)) < place(text, "甲"))
    end
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    plugin = new_plugin(short_card)
    check("latin letters take half the room", plugin:question_fills_screen(long)
        and not plugin:question_fills_screen(string.rep("a", 2600)))

    -- Six options are six rows to tap.
    plugin = new_plugin({ id = 8, type = "choice", mode = "single", front = "Q", back = "",
        options = { "1", "2", "3", "4", "5", "6" }, correct_indices = { 0 } })
    plugin:show_card()
    local rows = last_viewer().choices
    check("each option is a row with its letter", #rows == 6 and rows[6].letter == "F" and rows[6].text == "6")
    rows[2].callback()
    check("a tap on it answers", last_viewer().verdict.title == "答错了" and last_viewer().verdict.note == "应选 A")
    local marks = {}
    for index, choice in ipairs(last_viewer().choices) do marks[index] = choice.mark .. (choice.note or "") end
    check("the answer marks the right one and the pick", table.concat(marks, " ", 1, 3) == "right正确 wrong你选的 other")
    check("after a wrong pick, Again stands out", find_button(last_viewer(), "重来").primary
        and not find_button(last_viewer(), "良好").primary)
    plugin:show_card()
    find_button(last_viewer(), "A").callback()
    check("after a right one, Good does", last_viewer().verdict.title == "答对了" and find_button(last_viewer(), "良好").primary
        and not find_button(last_viewer(), "重来").primary)
    plugin:show_card()
    find_button(last_viewer(), "不会，看答案").callback()
    check("no pick is not called wrong", last_viewer().verdict.title == "应选 A" and find_button(last_viewer(), "重来").primary)

    -- A line of just the letters says nothing new under "应选 A".
    local function explanation(back, marks_)
        plugin = new_plugin({ id = 8, type = "choice", mode = "multiple", front = "Q", back = back, back_marks = marks_,
            options = { "1", "2", "3" }, correct_indices = { 0, 2 } })
        plugin:show_answer({})
        return last_viewer().main and last_viewer().main.html or "", last_viewer().text
    end
    local main, whole = explanation("A、C\n因为强度", { { 6, 2, "b" } })
    check("the right letters are not repeated", main:find("A、C", 1, true) == nil and whole:find("A、C", 1, true) == nil
        and main:find('#000000">强度</span>', 1, true) ~= nil and main:find("因为", 1, true) ~= nil)
    check("other letters stay", explanation("AB\n因为强度"):find("AB", 1, true) ~= nil)
    check("words stay, too", explanation("AC 都对\n因为"):find("AC 都对", 1, true) ~= nil)
    check("nothing but the letters leaves nothing", explanation("AC") == "")
end

do
    -- A back that says the question again: it stands above the answer anyway.
    local question = "某工程的总工期为多少天？\n\nA.40 B.37"
    local function answer(front, back, extra)
        local card = { id = 9, type = "short_answer", front = front, back = back }
        for key, value in pairs(extra or {}) do card[key] = value end
        local plugin = new_plugin(card)
        local blocks = plugin:card_text_blocks(card, nil, true)
        for _, block in ipairs(blocks) do
            if block.role == "main" then return block.text, block.marks end
        end
        return ""
    end
    check("the question is not repeated in the answer", answer(question, question .. "\n\n选 B") == "选 B")
    check("spaces and line breaks may differ", answer(question, "某工程的总工期为多少天？\nA. 40\nB. 37\n选 B") == "选 B")
    check("the front may end with a hint", answer(question .. "\n\n思考后翻面查看答案", question .. "\n\n答案与解析\nB") == "答案与解析\nB")
    local _, marks = answer(question, question .. "\n选 B", { back_marks = { { 0, 3, "b" }, { 26, 1, "b" } } })
    check("the marks move along", #marks == 1 and marks[1][1] == 2 and marks[1][2] == 1)
    for name, sides in pairs({
        ["a title that goes on"] = { "白雪歌送武判官归京", "白雪歌送武判官归京（岑参）\n北风卷地白草折" },
        ["a list"] = { "春", "春\n夏\n秋\n冬" },
        ["a filled gap"] = { question .. "\n[...]", question .. "\n40 天" },
        ["a filled blank"] = { question .. "\n____是首都", question .. "\n巴黎是首都" },
        ["a filled gap in a line"] = { "法国的首都是[...]，\n人口很多很多", "法国的首都是【巴黎】，\n人口很多很多" },
        ["the question later on"] = { question, "选 B\n" .. question },
        ["nothing but the question"] = { question, question },
    }) do
        check("kept whole: " .. name, answer(sides[1], sides[2]) == sides[2])
    end
    local choice = { type = "choice", mode = "single", options = { "40", "37" }, correct_indices = { 1 } }
    local stem = "某工程的总工期为多少天？"
    check("a choice loses its options, too", answer(stem, stem .. "\nA、40\nB、37\nB\n因为", choice) == "因为")
    check("or only the question", answer(stem, stem .. "\n因为", choice) == "因为")
end

do
    -- Typing: the keyboard follows the answer's language, and nothing typed is
    -- no answer.
    local InputDialog = classes["ui/widget/inputdialog"]
    local build_dialog, layout = InputDialog.new, nil
    InputDialog.new = function(...)
        layout = G_reader_settings:readSetting("keyboard_layout")
        return build_dialog(...)
    end
    local before = G_reader_settings:readSetting("keyboard_layout")
    for back, wanted in pairs({ ["v. 放弃"] = "zh_CN", ["abandon"] = before or "none", ["食べる"] = before or "none" }) do
        plugin = new_plugin({ id = 9, type = "short_answer", front = "Q", back = back })
        plugin:show_card()
        plugin:open_typing_dialog(plugin.cards[1])
        check("keyboard for " .. back, (layout or "none") == wanted
            and G_reader_settings:readSetting("keyboard_layout") == before)
    end
    InputDialog.new = build_dialog
    local typing = shown[#shown]
    for typed, seen in pairs({ [" \n"] = false, ["吃"] = true }) do
        typing.getInputText = function() return typed end
        typing.buttons[1][2].callback()
        check("your answer is shown only if there is one", (last_viewer().text:find("你的答案", 1, true) ~= nil) == seen)
    end
end
plugin = new_plugin(short_card)
for _, handler in ipairs({ "onFlushSettings", "onSaveSettings", "onSuspend", "onCloseWidget" }) do
    check(handler .. " flushes progress and lets the event through", plugin[handler](plugin) == nil)
end
check("every handler flushed", plugin.flushes == 4)
plugin.store = nil
check("handlers without a store do nothing", pcall(function()
    plugin:onSuspend()
    plugin:onCloseWidget()
end))

-- ------------------------------------------------------------------
-- AI conversation paging on both builds
-- ------------------------------------------------------------------

for _, build in ipairs({ "new", "old" }) do
    TextViewer.html_text_formats = build == "new" and NEW_TEXTVIEWER_FORMATS or nil
    plugin = new_plugin(short_card)
    plugin.ai_history = { { role = "user", content = "q" }, { role = "assistant", content = "a" } }
    local ok, err = pcall(function() plugin:show_ai_conversation(short_card, false) end)
    check(build .. ": AI conversation opens", ok or print(err))
    viewer = last_viewer()
    local ok_next = pcall(function() find_button(viewer, "下一页").callback() end)
    local ok_prev = pcall(function() find_button(viewer, "上一页").callback() end)
    local pages = (viewer.scroll_widget or viewer.scroll_text_w).pages
    check(build .. ": AI paging works", ok_next and ok_prev and pages[1] == 1 and pages[2] == -1)
end

-- ------------------------------------------------------------------
-- Language switch
-- ------------------------------------------------------------------

do
    local I18N = require("i18n")
    local saved = {}
    plugin = new_plugin(short_card)
    plugin.settings = {
        readSetting = function(_, key, default) if saved[key] ~= nil then return saved[key] end return default end,
        saveSetting = function(settings, key, value) saved[key] = value return settings end,
        flush = function() end,
    }
    local menu = {}
    plugin:addToMainMenu(menu)
    local language
    for _, item in ipairs(menu.kindle_anki.sub_item_table) do
        if item.text == "Language / 语言" then language = item end
    end
    check("menu has a bilingual language entry", language ~= nil)
    if language then
        local english = language.sub_item_table[2]
        check("Chinese is checked by default", language.sub_item_table[1].checked_func() and not english.checked_func())
        english.callback()
        check("switching saves the locale", saved.locale == "en" and english.checked_func())
        TextViewer.html_text_formats = nil
        plugin:show_card()
        check("buttons follow the language", find_button(last_viewer(), "Show back") ~= nil)
        language.sub_item_table[1].callback()
        plugin:show_card()
        check("switching back restores Chinese", find_button(last_viewer(), "显示答案") ~= nil)
    end
    I18N.set_locale("zh_CN")
end

-- The language nobody has chosen yet: KOReader's, but an installation from
-- before that stays Chinese.
do
    local I18N, LuaSettings = require("i18n"), require("luasettings")
    local open = LuaSettings.open
    local gettext = { current_lang = "C" }
    package.loaded["gettext"] = gettext
    for _, name in ipairs({ "store", "ankisync", "ankiengine" }) do
        local module = require(name)
        module.new = module.new or function() return {} end
    end
    local function start(data)
        local flushed = 0
        LuaSettings.open = function(_, path)
            -- Only the plugin's own file; there is none of the old plugin's.
            local stored = path:find("folo_anki", 1, true) and {} or data
            return {
                data = stored, readSetting = function(_, key, default)
                    if stored[key] ~= nil then return stored[key] end
                    return default
                end,
                saveSetting = function(settings, key, value) stored[key] = value return settings end,
                flush = function() flushed = flushed + 1 end,
            }
        end
        local fresh = setmetatable({ ui = { menu = { registerToMainMenu = function() end } } }, { __index = KindleAnki })
        fresh:init()
        return I18N.get_locale(), flushed
    end
    for _, case in ipairs({
        { "C", {}, "en", "auto" }, { "de", {}, "en", "auto" }, { "zh_CN", {}, "zh_CN", "auto" }, { "zh_TW", {}, "zh_CN", "auto" },
        { "C", { daily = 1 }, "zh_CN", "zh_CN" }, { "zh_CN", { locale = "en" }, "en", "en" }, { "C", { locale = "zh_CN" }, "zh_CN", "zh_CN" },
    }) do
        gettext.current_lang = case[1]
        local data, label = case[2], "KOReader in " .. case[1] .. ", plugin " .. tostring(case[2].locale or next(case[2]) or "new")
        local got = start(data)
        check(label, got == case[3] and data.locale == case[4], got .. " " .. tostring(data.locale))
        -- What it has saved by the next start must not change the answer.
        data.other = true
        local again, flushed = start(data)
        check(label .. ", second start", again == case[3] and flushed == 0, again)
    end
    -- KOReader set to another language later: the new installation goes along.
    local data = {}
    gettext.current_lang = "C"
    start(data)
    gettext.current_lang = "zh_CN"
    check("a new installation goes on following KOReader", start(data) == "zh_CN")
    LuaSettings.open, package.loaded["gettext"] = open, nil
    I18N.set_locale("zh_CN")
end

-- ------------------------------------------------------------------
-- Import via browser: QR dialog
-- ------------------------------------------------------------------

do
    local WebServerStub = require("webserver")
    local stopped = 0
    WebServerStub.active = {
        ai_code = "4821",
        url = function() return "http://192.168.1.20:8767/" end,
        stop = function() stopped = stopped + 1 end,
    }
    plugin = new_plugin(short_card)
    shown, qr_widgets = {}, {}
    plugin:show_browser_import_dialog()
    local dialog = shown[#shown]
    check("import dialog has a QR code of the page address", #qr_widgets == 1
        and qr_widgets[1].text == "http://192.168.1.20:8767/")
    check("import dialog shows the pairing code", dialog and dialog.notes
        and table.concat(dialog.notes, "\n"):find("4821", 1, true) ~= nil)
    check("import dialog explains WeChat", dialog and dialog.notes[1]:find("微信", 1, true) ~= nil)
    shown = {}
    dialog.on_stop()
    check("stop closes the server", stopped == 1 and WebServerStub.active == nil)

    -- Opened from AI settings: same page, AI tab, pairing code first.
    WebServerStub.active = {
        ai_code = "4821",
        url = function() return "http://192.168.1.20:8767/" end,
        stop = function() end,
    }
    shown, qr_widgets = {}, {}
    plugin:show_browser_import_dialog("ai")
    local ai_dialog = shown[#shown]
    check("AI entry QR opens the AI tab", #qr_widgets == 1 and qr_widgets[1].text == "http://192.168.1.20:8767/#ai")
    check("AI entry shows the plain address", ai_dialog.url == "http://192.168.1.20:8767/")
    check("AI entry leads with the pairing code", ai_dialog.notes[1]:find("4821", 1, true) ~= nil
        and ai_dialog.title == "用手机或电脑浏览器设置 AI")

    -- No Wi-Fi address: no QR code, a hint instead.
    WebServerStub.active = { ai_code = "1", url = function() return "http://<kindle-ip>:8767/" end, stop = function() end }
    shown, qr_widgets = {}, {}
    plugin:show_browser_import_dialog()
    check("the page still offers both ways out", type(shown[#shown].on_keep) == "function")
    -- A pack that arrived meanwhile is on screen when the dialog closes.
    plugin:on_web_import_result({ ok = true, title = "New" })
    local page = shown[#shown - 1]
    page.on_keep()
    local count = #shown
    check("closing the page after an import opens the library", shown[count]._class == Page)
    page.on_keep()
    check("closing it without one does not", #shown == count)
    plugin:on_web_import_result({ ok = true, title = "Newer" })
    check("an open library is updated in place", shown[#shown]._class ~= Menu and #shown == count + 1)
    shown = { page }
    check("no address means no QR code", #qr_widgets == 0
        and shown[#shown].notes[1]:find("没找到", 1, true) ~= nil)

    -- A KOReader build where the dialog cannot be built falls back to text.
    local real = package.loaded["importdialog"]
    package.loaded["importdialog"] = { new = function() error("no QRWidget here") end }
    shown = {}
    plugin:show_browser_import_dialog()
    check("dialog failure falls back to a text box", shown[#shown] and shown[#shown]._class == classes["ui/widget/confirmbox"]
        and shown[#shown].text:find("http://<kindle-ip>:8767/", 1, true) ~= nil)
    package.loaded["importdialog"] = real
    WebServerStub.active = nil
end

-- ------------------------------------------------------------------
-- Navigation screens
-- ------------------------------------------------------------------

do
    -- AI settings come only from the Kindle, never from the pack.
    plugin = new_plugin(short_card)
    local saved = { ai = { endpoint = "https://kindle.example/v1", model = "m", api_key = "sk-kindle" } }
    plugin.settings = { readSetting = function(_, key, default) return saved[key] or default end }
    plugin.pack.ai = { endpoint = "https://pack.example/v1", api_key = "sk-pack", model = "pack-model" }
    local config = plugin:ai_config()
    check("AI config ignores the pack", config.endpoint == "https://kindle.example/v1"
        and config.api_key == "sk-kindle" and config.model == "m")
    saved.ai = nil
    config = plugin:ai_config()
    check("no Kindle AI settings means no AI, even if the pack has some", config.endpoint == ""
        and config.api_key == "")
    shown = {}
    plugin:open_ai_input(short_card, false)
    check("missing AI offers to set it up", shown[#shown] and shown[#shown]._class == classes["ui/widget/confirmbox"]
        and shown[#shown].text:find("AI 还没设置", 1, true) ~= nil)

    -- "AI explain" offers an explanation at one tap, typing second.
    saved.ai = { endpoint = "https://kindle.example/v1", model = "m", api_key = "sk-kindle" }
    local asked, typed = nil, 0
    plugin.load_ai_history = function(self) self.ai_history = {} end
    plugin.send_ai = function(_, _card, _config, question) asked = question end
    plugin.open_ai_input = function() typed = typed + 1 end
    for _, revealed in ipairs({ true, false }) do
        shown, asked, typed = {}, nil, 0
        plugin:open_ai_question(short_card, revealed)
        local choice = shown[#shown]
        check("AI explain asks which way", #choice.buttons == 3 and asked == nil and typed == 0
            and (choice.buttons[1][1].text:find("会说出答案", 1, true) == nil) == revealed)
        choice.buttons[1][1].callback()
        check("the first explains at once", asked ~= nil and asked:find("讲解这张卡", 1, true) ~= nil and typed == 0)
        choice.buttons[2][1].callback()
        check("the second is for typing", typed == 1)
    end
    plugin.load_ai_history, plugin.send_ai, plugin.open_ai_input = nil, nil, nil

    -- The Pinyin keyboard is only for the question box: the reader's own
    -- layout is back once the dialog's keyboard is built.
    local InputDialog = classes["ui/widget/inputdialog"]
    local real_new = InputDialog.new
    local layout_when_built
    InputDialog.new = function(class, args)
        layout_when_built = reader_settings.keyboard_layout
        return real_new(class, args)
    end
    saved.ai = { endpoint = "https://kindle.example/v1", model = "m", api_key = "sk-kindle" }
    -- On a touch screen the field brings our nine keys, unless turned off or in English.
    local field, nine_keys = nil, true
    local plain_new = InputDialog.new
    InputDialog.new = function(class, args) field = args.inputtext_class return plain_new(class, args) end
    package.loaded["ninekeyboard"] = { Input = "nine keys" }
    plugin.settings.nilOrTrue = function() return nine_keys end
    touch_screen = true
    plugin:open_ai_input(short_card, false)
    check("AI question on nine keys", field == "nine keys" and layout_when_built == reader_settings.keyboard_layout)
    nine_keys = false
    plugin:open_ai_input(short_card, false)
    check("turned off: KOReader's Pinyin", field == nil and layout_when_built == "zh_CN")
    nine_keys = true
    require("i18n").set_locale("en")
    plugin:open_ai_input(short_card, false)
    check("in English: KOReader's keyboard", field == nil and layout_when_built ~= "zh_CN")
    touch_screen = false
    InputDialog.new = plain_new
    for _, case in ipairs({
        { locale = "zh_CN", before = "en", built = "zh_CN" },
        { locale = "zh_CN", before = nil, built = "zh_CN" },
        { locale = "en", before = "de", built = "de" },
    }) do
        require("i18n").set_locale(case.locale)
        reader_settings.keyboard_layout = case.before
        layout_when_built = "unset"
        plugin:open_ai_input(short_card, false)
        local label = case.locale .. " from " .. tostring(case.before)
        check("AI question keyboard (" .. label .. ")", layout_when_built == case.built)
        check("AI question restores the layout (" .. label .. ")", reader_settings.keyboard_layout == case.before)
    end
    require("i18n").set_locale("zh_CN")
    InputDialog.new = real_new
    saved.ai = nil

    -- The AI submenu mirrors the import submenu.
    local menu = {}
    plugin:addToMainMenu(menu)
    local function submenu(title)
        for _, item in ipairs(menu.kindle_anki.sub_item_table) do
            if item.text == title then return item.sub_item_table end
        end
    end
    local ai_menu, import_menu = submenu("AI 设置"), submenu("导入卡包")
    check("AI submenu offers the browser first", ai_menu and ai_menu[1].text == "用手机或电脑浏览器（推荐）"
        and ai_menu[2].text == "在 Kindle 上直接填写" and ai_menu[3].text == "从电脑转换器（同一 Wi-Fi）")
    check("import submenu uses the same wording", import_menu and import_menu[1].text == ai_menu[1].text
        and import_menu[3].text == ai_menu[3].text)
end

do
    -- Manage packs used to crash: its loop shadowed the `_` translator.
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    plugin = new_plugin(short_card)
    plugin.library = { plugin.pack }
    shown = {}
    local ok, err = pcall(function() plugin:open_pack_manager() end)
    check("manage packs opens", ok or print("  " .. tostring(err)))
    local manager
    for index = #shown, 1, -1 do
        if shown[index]._class == Menu then manager = shown[index] break end
    end
    check("manage packs lists packs with a delete label", manager ~= nil
        and manager.item_table[1].mandatory == "删除" and manager.title_bar_left_icon == "chevron.left")
end

local function last_of(class)
    for index = #shown, 1, -1 do
        if shown[index]._class == class then return shown[index] end
    end
end

local function dialog_button(dialog, text)
    for _, row in ipairs(dialog.buttons or {}) do
        for _, button in ipairs(row) do
            if button.text == text then return button end
        end
    end
end

do
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    local two_decks = { title = "Two", decks = { { id = 1, name = "A" }, { id = 2, name = "B" } }, cards = {} }
    plugin = new_plugin(short_card)
    plugin.library = { plugin.pack, two_decks }
    plugin.summary = { total = 30, due = 5, new = 20, new_today = 12, today = 17, starred = 2, missed = 0, daily_new = 20 }
    shown = {}
    plugin:open_library()
    local library = last_of(Page)
    check("library is a page of its own", library ~= nil and library.menu ~= nil and library.close ~= nil)
    check("library rows show today's count", page_item(library, "P").value == "17"
        and page_item(library, "P").note == "复习 5，新卡 12")
    check("and the sum on top", library.blocks[1].lead == "34 张")
    check("without Anki there is no word of it", page_text(library):find("Anki", 1, true) == nil)

    -- A single-deck pack goes straight to its deck screen.
    plugin.pack.decks = { { id = 1, name = "Only" } }
    shown = {}
    page_item(library, "P").callback()
    local home = last_of(ButtonDialog)
    check("single deck skips the deck list", home ~= nil and last_of(Page) == nil)
    check("deck title shows today's plan", home and home.title:find("今天：复习 5 张，新卡 12 张", 1, true) ~= nil)
    check("study button carries the count", home and dialog_button(home, "开始学习 (17)") ~= nil)
    local missed = home and dialog_button(home, "错题再练 (0)")
    check("empty missed list is disabled", missed ~= nil and missed.enabled == false)
    shown = {}
    dialog_button(home, "返回").callback()
    check("back from a single deck returns to the library below", home.closed and not library.closed)

    -- Several decks get a list with their own counts.
    shown = {}
    plugin:open_decks(two_decks)
    local decks = last_of(Page)
    check("multi-deck pack lists its decks", decks ~= nil and decks.title == "Two" and page_item(decks, "A") and page_item(decks, "B")
        and decks.back ~= nil)
    decks.back()
    check("back from there closes the list", decks.closed and not library.closed)
    library.close()
    check("the cross closes the library", library.closed)

    -- Nothing left today: the main button offers more instead.
    plugin.summary = { total = 30, due = 0, new = 0, new_today = 0, today = 0, starred = 0, missed = 0, daily_new = 20 }
    shown = {}
    plugin:open_deck_actions(two_decks.decks[1])
    check("finished deck offers to study more", dialog_button(last_of(ButtonDialog), "今天学完了，再学几张") ~= nil)
end

do
    -- A round: rate every card, then the summary counts the ratings.
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    local second = { id = 9, deck_id = 1, type = "short_answer", front = "Q2", back = "A2" }
    plugin = new_plugin(short_card)
    plugin.cards = { short_card, second }
    plugin.summary = { total = 2, due = 0, new = 0, new_today = 0, today = 0, starred = 0, missed = 1, daily_new = 20 }
    plugin:begin_session(plugin.deck, "study")
    check("session opens on the first card", last_viewer().title:find("1 / 2", 1, true) ~= nil)
    check("nothing to undo on the first card", find_button(last_viewer(), "撤销上一张") == nil)
    plugin:show_answer(nil, nil)
    check("answer shows the question above the back", last_viewer().text:find("lush", 1, true) ~= nil
        and last_viewer().text:find("茂盛的", 1, true) ~= nil)
    check("ratings share one row, with their times", #last_viewer().buttons[1] == 4
        and last_viewer().buttons[1][1].note == "稍后" and last_viewer().buttons[1][3].note == "1 天")
    check("nothing stands out where nothing is known", not find_button(last_viewer(), "重来").primary
        and not find_button(last_viewer(), "良好").primary)
    find_button(last_viewer(), "重来").callback()
    check("a missed card waits at the end of the round", last_viewer().title:find("2 / 3", 1, true) ~= nil
        and plugin.cards[3] == short_card)
    plugin:show_answer(nil, nil)
    find_button(last_viewer(), "良好").callback()
    check("and comes back in it", last_viewer().text:find("lush", 1, true) ~= nil)
    plugin:show_answer(nil, nil)
    shown = {}
    find_button(last_viewer(), "良好").callback()
    local done = last_of(Page)
    check("round summary counts ratings", done and page_text(done):find("重来 1|困难 0|良好 2|简单 0", 1, true) ~= nil)
    check("round summary offers missed cards", done and page_item(done, "错题再练").count == 1)
    check("ratings were recorded", plugin.reviews[1] == "again" and plugin.reviews[2] == "good")
    check("progress is flushed at the end of a round", plugin.flushes >= 1)

    -- The last card has no next card to undo from: the summary offers it.
    page_item(done, "撤销上一张").callback()
    check("undo returns to the answer it rated", last_viewer().title:find("3 / 3", 1, true) ~= nil
        and find_button(last_viewer(), "良好") ~= nil and #plugin.reviews == 2)
    find_button(last_viewer(), "简单").callback()
    done = last_of(Page)
    check("a corrected rating is counted once", page_text(done):find("重来 1|困难 0|良好 1|简单 1", 1, true) ~= nil
        and #plugin.reviews == 3)
    page_item(done, "撤销上一张").callback()
    plugin:show_card()
    find_button(last_viewer(), "撤销上一张").callback()
    plugin:show_card()
    find_button(last_viewer(), "撤销上一张").callback()
    check("undo goes back to the start of the round", plugin.card_position == 1 and #plugin.reviews == 0
        and #plugin.cards == 2)

    -- A choice keeps what was picked; a skip has no rating to take back.
    local choice = { id = 3, deck_id = 1, type = "choice", mode = "single", front = "Q3", back = "", options = { "x", "y" },
        correct_indices = { 0 } }
    plugin.cards = { choice, second }
    plugin:begin_session(plugin.deck, "study")
    find_button(last_viewer(), "B").callback()
    find_button(last_viewer(), "跳过，不评分").callback()
    find_button(last_viewer(), "上一张").callback()
    check("the right option is marked", last_viewer().text:find("A. x  ✓", 1, true) ~= nil
        and last_viewer().text:find("B. y  ✗", 1, true) ~= nil)
    check("the earlier choice is still shown", last_viewer().choices[2].note == "你选的" and #plugin.reviews == 0)
end

do
    -- The last card, missed: not again at once, unless asked for.
    plugin = new_plugin(short_card)
    plugin.summary = { total = 2, due = 0, new = 0, new_today = 0, today = 0, starred = 0, missed = 1, daily_new = 20 }
    plugin:begin_session(plugin.deck, "study")
    plugin:show_answer(nil, nil)
    plugin.summary.waiting = 1
    find_button(last_viewer(), "重来").callback()
    local pause = last_of(Page)
    check("a card missed last ends the round", pause.blocks[1].lead == "这一轮刷完了"
        and page_text(pause):find("忘了的 1 张几分钟后再来", 1, true) ~= nil and plugin.card_position == 2)
    page_item(pause, "刚才忘了的那张，现在再看一遍").callback()
    find_button(last_viewer(), "显示答案").callback()
    find_button(last_viewer(), "跳过，不评分").callback()
    check("and skipped after that, today is not called done",
        last_of(Page).blocks[1].lead ~= "刷完了")
end

do
    -- The menu behind the title bar's icon: text size, and a card to be rid of.
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    local second = { id = "c9", deck_id = 1, type = "short_answer", front = "Q2", back = "A2" }
    plugin = new_plugin(short_card)
    plugin.cards = { short_card, second }
    local saved = {}
    plugin.settings = {
        readSetting = function(_, key, default) return saved[key] or default end,
        saveSetting = function(self, key, value) saved[key] = value return self end,
        flush = function() end,
    }
    local function size() return last_viewer().font_size end
    plugin:begin_session(plugin.deck, "study")
    check("cards start at KOReader's usual size", size() == 20)
    plugin:show_answer(nil, "typed")
    shown = {}
    last_viewer().menu("here")
    check("the menu opens at its icon", last_of(ButtonDialog).anchor == "here")
    dialog_button(last_of(ButtonDialog), "字大一点").callback()
    check("larger text redraws the answer as it was", saved.card_text_size == 22 and size() == 22
        and last_viewer().text:find("typed", 1, true) ~= nil and last_viewer().text:find("茂盛的", 1, true) ~= nil)
    for _ = 1, 3 do dialog_button(last_of(ButtonDialog), "字大一点").callback() end
    check("the size stops at the largest", size() == 32
        and dialog_button(last_of(ButtonDialog), "字大一点").enabled == false)
    dialog_button(last_of(ButtonDialog), "字小一点").callback()
    check("and goes back down", size() == 28)

    -- Missed once, so it waits at the end of the round too: gone from there.
    find_button(last_viewer(), "重来").callback()
    find_button(last_viewer(), "撤销上一张").callback()
    find_button(last_viewer(), "重来").callback()
    check("undo and again leave one repeat", #plugin.cards == 3)
    plugin.card_position = 1
    plugin:show_card()
    last_viewer().menu()
    dialog_button(last_of(ButtonDialog), "以后别再出这张卡").callback()
    check("a stopped card leaves the round for good", #plugin.cards == 2 and plugin.card_position == 2
        and plugin.reviews[#plugin.reviews] == "stop c1" and last_viewer().text:find("Q2", 1, true) ~= nil)
    find_button(last_viewer(), "撤销").callback()
    check("undo brings it and its repeat back, at the question", #plugin.cards == 3 and plugin.card_position == 1
        and last_viewer().text:find("茂盛的", 1, true) == nil and plugin.reviews[#plugin.reviews] == "again")

    -- The list of stopped cards: look through it, put one back.
    plugin.cards, plugin.reviews = { short_card, second }, {}
    plugin:begin_session(plugin.deck, "stopped")
    plugin:show_answer(nil, nil)
    check("stopped cards are not rated", find_button(last_viewer(), "良好") == nil
        and find_button(last_viewer(), "仍要评分") == nil)
    find_button(last_viewer(), "重新学这张卡").callback()
    check("a card can go back into study", plugin.reviews[1] == "return c1" and plugin.card_position == 2)
    -- "Rate anyway" holds for one card of the round it was tapped in.
    plugin.cards = { short_card, second }
    plugin:begin_session(plugin.deck, "browse")
    plugin:show_answer(nil, nil)
    find_button(last_viewer(), "仍要评分").callback()
    check("browsing can rate a card", find_button(last_viewer(), "良好") ~= nil)
    plugin:begin_session(plugin.deck, "stopped")
    plugin:show_answer(nil, nil)
    check("and the next round starts without", find_button(last_viewer(), "重新学这张卡") ~= nil)
    -- Undo keeps no second list of a big deck unless it has to.
    plugin.cards = { short_card, second }
    local list = plugin.cards
    plugin:begin_session(plugin.deck, "browse")
    plugin:stop_card(short_card, true)
    check("stopping a card that does not come again copies nothing", plugin.cards == list and plugin.steps[1].cards == list)
    plugin.summary.stopped = 2
    shown = {}
    plugin:open_deck_actions(plugin.deck)
    check("the deck screen leads to them", dialog_button(last_of(ButtonDialog), "不再出的卡 (2)") ~= nil)
    plugin.summary.stopped = 0
    shown = {}
    plugin:open_deck_actions(plugin.deck)
    check("and says nothing when there are none", dialog_button(last_of(ButtonDialog), "不再出的卡 (0)") == nil)
end

do
    -- Bold, raised and lowered text; without HTML the plain text still reads right.
    local marked = {
        id = "m", type = "short_answer", front = "f_(ck) ≤ 25<30 kN·m²", back = "强度 x^(a+b)",
        front_marks = { { 1, 5, "sub" }, { 9, 2, "b" } }, back_marks = { { 0, 2, "b" }, { 4, 6, "sup" }, { 4, 6, "b" } },
        expected_answers = { "m²" },
    }
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    plugin = new_plugin(marked)
    plugin:show_card()
    check("a lowered part is drawn lowered, without its brackets",
        last_viewer().text:find('f<sub style="font-size:0.7em">ck</sub> ≤ <b>25</b>&lt;30 kN·m<sup style="font-size:0.7em">2</sup>', 1, true) ~= nil)
    plugin:show_answer(nil, "M2")
    check("bold and raised at once", last_viewer().text:find(
        '-webkit-text-stroke-color:#000000">强度</span> x<b><sup style="font-size:0.7em">a+b</sup></b>', 1, true) ~= nil)
    check("m2 is how one types m²", last_viewer().verdict and last_viewer().verdict.title == "答对了")
    plugin:show_answer(nil, "m3")
    check("m3 is still wrong", last_viewer().verdict == nil and find_button(last_viewer(), "良好").primary == false)
    local TypedAnswer = require("typedanswer")
    for _, case in ipairs({
        -- Typed in another way, but the same.
        { "m²", "m^2", true }, { "m²", "m^(2)", true }, { "f_(ck)", "fck", true }, { "f_(ck)", "f_ck", true },
        { "x₁²", "x1^2", true }, { "(a + b)/c", "(a+b)/c", true }, { "a + b", "(a+b)", true }, { "x^(a+b)", "x^(a+b)", true },
        { "10⁻³", "10^-3", true }, { "N/mm²", "n/mm2", true }, { "M/(bh₀)", "m/(bh0)", true }, { "f(x)", "f(x)", true },
        { "(北京)", "北京", true }, { "x − y", "x-y", true }, { "1/(2)", "1/2", true }, { "New York", "newyork", true },
        { "m2", "m²", true }, { "log₂8", "log_2 8", true }, { "2(³√x)", "2(^3√x)", true },
        -- Another expression.
        { "(a + b)/c", "a+b/c", false }, { "1/(x + 1)", "1/x+1", false }, { "x^(a+b)", "x^a+b", false },
        { "2³", "23", false }, { "10⁻³", "10-3", false }, { "2(³√x)", "2³√x", false }, { "x²3", "x^23", false },
        { "x²", "x_2", false }, { "1/(2x)", "1/2x", false }, { "(ab)²", "ab²", false }, { "2(3)", "23", false },
        { "√(ab)", "√ab", false }, { "(x)2", "x2", false }, { "a", "", false },
    }) do
        check("typed " .. case[2] .. " for " .. case[1], TypedAnswer.matches(case[1], case[2]) == case[3])
    end
    TextViewer.html_text_formats = nil
    plugin = new_plugin(marked)
    plugin:show_card()
    check("old: marks leave the text alone", last_viewer().text:find("f_(ck) ≤ 25<30 kN·m²", 1, true) ~= nil)

    -- The same in options: drawn in the card, and letters on the buttons.
    local choice = { id = 4, type = "choice", mode = "single", front = "哪个？", back = "B", options = { "强度", "f_(ck) 值" },
        options_marks = { {}, { { 1, 5, "sub" } } }, correct_indices = { 1 } }
    plugin = new_plugin(choice)
    plugin:show_card()
    check("old: the text has the options, the buttons the letters", find_button(last_viewer(), "B") ~= nil
        and last_viewer().text:find("B. f_(ck) 值", 1, true) ~= nil)
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    plugin:show_card()
    local drawn = 'B. f<sub style="font-size:0.7em">ck</sub> 值'
    check("an option's lowered part is drawn lowered", last_viewer().text:find(drawn, 1, true) ~= nil)
    check("also in its row, and only there", last_viewer().choices[2].html:find('f<sub style="font-size:0.7em">ck</sub> 值', 1, true) ~= nil
        and last_viewer().choices[1].html == nil)
    find_button(last_viewer(), "B").callback()
    check("also with the answer", last_viewer().text:find(drawn .. "  ✓", 1, true) ~= nil)
    choice.mode = "multiple"
    plugin:show_card()
    find_button(last_viewer(), "B").callback()
    check("several to tick work the same", last_viewer().ticks[2] == true)
end

do
    -- Importing a newer version from a file: ask before cards are dropped.
    plugin = new_plugin(short_card)
    local calls = {}
    plugin.store.import_from_path = function(_, path, options)
        table.insert(calls, options and options.allow_removal or false)
        local update = { kept = 5, added = 1, removed = 2, confirm = #calls == 1 }
        return { title = "Demo" }, nil, update.confirm, update
    end
    shown = {}
    plugin:import_file("/mnt/us/demo.zip")
    local ask = shown[#shown]
    check("update: the question names what is lost", ask._class == require("ui/widget/confirmbox") and ask.text:find("少了 2 张", 1, true) ~= nil
        and ask.text:find("5 张保留进度", 1, true) ~= nil)
    ask.ok_callback()
    check("update: a yes goes through", calls[2] == true)
    local told = false
    for _, widget in ipairs(shown) do
        if widget.text and widget.text:find("5 张卡保留了进度，新增 1 张。移除 2 张", 1, true) then told = true end
    end
    check("update: the result is reported", told)
    plugin.pack = { _path = "/old.json" }
    plugin:on_web_import_result({ ok = true, title = "Demo" }, { kept = 5, added = 0, removed = 0, old_path = "/old.json" })
    check("update: an open session on the old version is closed", plugin.pack == nil)
end

do
    -- Deleted from the browser page while a card is open here. The name can be
    -- another pack's a moment later.
    plugin = new_plugin(short_card)
    local pack = plugin.pack
    plugin.store.delete_pack = function() return nil, "I/O error" end
    plugin:show_card()
    plugin:open_typing_dialog(short_card)
    local typing, card_window = shown[#shown], plugin.card_view
    check("a pack that could not be deleted stays open", plugin:on_web_delete_pack(pack).ok == false
        and plugin.pack == pack and not typing.closed)
    plugin.store.delete_pack = function() return true end
    plugin:on_web_delete_pack({ _path = "/other.json", title = "Other" })
    check("another pack's deletion ends nothing", plugin.pack == pack and not card_window.closed)
    plugin:on_web_delete_pack(pack)
    check("its session ends, with the window on top of the card", plugin.pack == nil and typing.closed and card_window.closed)
end

do
    -- A choice card says whether the pick was right.
    TextViewer.html_text_formats = NEW_TEXTVIEWER_FORMATS
    plugin = new_plugin(choice_card)
    plugin:show_answer({ [2] = true })
    check("right choice is marked correct", last_viewer().verdict.title == "答对了")
    plugin:show_answer({ [1] = true })
    check("wrong choice is marked", last_viewer().verdict.title == "答错了")

    -- Several choices: boxes, and the button says what a tap does.
    local several = { id = 4, type = "choice", mode = "multiple", front = "Q", back = "", options = { "x", "y" },
        correct_indices = { 0, 1 } }
    plugin = new_plugin(several)
    plugin:show_card()
    check("nothing ticked yet offers the answer", find_button(last_viewer(), "可多选；不会就点这里看答案") ~= nil)
    check("the question does not give the answer away", last_viewer().text:find("✓", 1, true) == nil)
    local views = #text_viewers
    find_button(last_viewer(), "A").callback()
    check("a tick can be submitted", last_viewer().ticks[1] == true and find_button(last_viewer(), "提交选择") ~= nil)
    check("it changes the page in place", #text_viewers == views)
    find_button(last_viewer(), "A").callback()
    check("and can be taken back", last_viewer().ticks[1] == false and find_button(last_viewer(), "提交选择") == nil)
    find_button(last_viewer(), "B").callback()
    find_button(last_viewer(), "提交选择").callback()
    check("a right one not picked is called missed", last_viewer().choices[1].note == "漏选" and last_viewer().choices[2].note == "正确"
        and last_viewer().verdict.title == "答错了")
end

do
    -- What the end of a round is called depends on what the round was.
    plugin = new_plugin(short_card)
    local function title(mode, today)
        plugin.summary.today, plugin.session_mode, plugin.steps = today, mode, {}
        plugin:show_round_done()
        return last_of(Page).blocks[1].lead
    end
    check("a study round that leaves nothing reaches the goal", title("study", 0) == "刷完了")
    check("skipped cards are not the goal reached", title("study", 3) == "这一轮刷完了")
    check("retrying missed cards is not the goal", title("errors", 0) == "这一轮刷完了")
end

-- ------------------------------------------------------------------
-- Developer remote restart
-- ------------------------------------------------------------------

do
    local MARKER = "/mnt/us/kindle-anki/dev-remote-restart"
    local REQUEST = "/tmp/kindle-anki-restart"
    KindleAnki.dev_restart_watching = nil
    plugin = new_plugin(short_card)
    local exits = 0
    plugin.ui = { menu = { exitOrRestart = function(_, callback) exits = exits + 1 callback() end } }

    missing_files[MARKER] = true
    scheduled = {}
    plugin:watch_dev_restart()
    check("no marker, no watcher", #scheduled == 0)

    missing_files[MARKER] = nil
    missing_files[REQUEST] = true
    plugin:watch_dev_restart()
    plugin:watch_dev_restart()
    check("marker starts one watcher", #scheduled == 1)
    local tick = table.remove(scheduled)
    tick()
    check("no request keeps polling", restarts == 0 and #scheduled == 1)

    missing_files[REQUEST] = nil
    plugin.flushes = 0
    tick = table.remove(scheduled)
    tick()
    check("request restarts through the menu", exits == 1 and restarts == 1)
    check("progress is flushed before restart", plugin.flushes == 1)
    check("watcher stops after restarting", #scheduled == 0)
    missing_files[MARKER] = true
end

-- ------------------------------------------------------------------
-- Decks synced with Anki: connect, choose decks, sync, study, hand back
-- ------------------------------------------------------------------
do
    local I18N_ = require("i18n")
    I18N_.set_locale("en")
    local Trapper = require("ui/trapper")
    Trapper.wrap = function(_, fn) fn() end
    Trapper.dismissableRunInSubprocess = function(_, fn) return true, fn() end
    local MultiInputDialog = classes["ui/widget/multiinputdialog"]
    MultiInputDialog.fields_typed = { "192.168.1.9", "123456" }
    local original_new = MultiInputDialog.new
    function MultiInputDialog:new(args)
        args = original_new(self, args)
        args.getFields = function() return MultiInputDialog.fields_typed end
        return args
    end
    local function last() return shown[#shown] end
    local function button(widget, wanted)
        for _, row in ipairs(widget.buttons_table or widget.buttons or {}) do
            for _, item in ipairs(row) do
                if item.text:sub(1, #wanted) == wanted then return item end
            end
        end
        error("no button " .. wanted)
    end
    local function item(widget, wanted)
        for _, entry in ipairs(widget.item_table) do
            if entry.text:find(wanted, 1, true) then return entry end
        end
        error("no item " .. wanted)
    end

    local card = { id = 1, anki_id = "1", type = "short_answer", front = "q", back = "a" }
    local pack = { sync = true, title = "Exam", _path = "/s/deck-7.json", media_dir = "media", synced = 0,
        decks = { { id = 1, name = "Exam" } }, cards = { card } }
    local log = { paired = false, chosen = {}, reviews = {}, pending = 0, synced = 0 }
    local fake = {
        is_paired = function() return log.paired end,
        config = function() return log.config or {} end,
        is_direct = function() return (log.config or {}).direct == true end,
        use_engine = function(_, address, token) log.used = address .. " " .. token end,
        note_unsent = function(_, unsent) log.unsent = unsent end,
        note_unfinished = function(_, unfinished) log.unfinished = unfinished end,
        status = function() return log.status or { here = 0, total = 0, synced = 0 } end,
        may_log_in = function() return log.pending == 0 end,
        request_login = function(_, address, token, server, user, password)
            log.login = { address, token, server or "-", user, password }
            if password ~= "right" then return { ok = false, error = "login_failed" } end
            return { ok = true, decks = { { id = "7", name = "Exam", total = 3 } }, collection = "c" }
        end,
        finish_login = function(_, result, _, server, user)
            log.paired, log.config = true, { direct = true, user = user, server = server }
            return result.decks
        end,
        pair = function(_, host, code)
            if code ~= "123456" then return nil, "wrong_code" end
            log.paired, log.host = true, host
            return { { id = "7", name = "Exam", total = 3 }, { id = "8", name = "Other", total = 1 } }
        end,
        change_address = function(_, host)
            log.moved_to = host
            return { { id = "7", name = "Exam", total = 3 } }
        end,
        chosen_decks = function() return log.chosen end,
        set_chosen_decks = function(_, ids) log.chosen = ids end,
        pending_count = function() return log.pending end,
        list = function() return { pack } end,
        summary = function()
            return { total = 1, today = #log.reviews < 2 and 1 or 0, daily_new = 0, waiting = log.waiting or 0,
                first_waiting = 0, lacking = log.lacking or 0 }
        end,
        build_session = function() return { card }, {} end,
        button_label = function(_, _, _, rating) return #log.reviews == 0 and rating == "good" and "10d" or nil end,
        record_review = function(_, _, _, rating, options)
            if log.full then return nil, "disk full" end
            table.insert(log.reviews, rating)
            log.took = options.took_ms
            return rating == "again" and "again" or true, "uid" .. #log.reviews
        end,
        sync = function() log.synced = log.synced + 1 return log.reply end,
    }
    fake.undo_review = function(_, _, _, uid)
        if log.sent then return nil, "already sent" end
        log.undone = uid
        table.remove(log.reviews)
        return true
    end
    local plugin = setmetatable({ anki_sync = fake }, KindleAnki)
    plugin.store = {
        list = function() return {} end, Schedule = {},
        flush_progress = function() error("synced decks do not use the pack store") end,
        card_state = function() error("synced decks do not use the pack store") end,
    }

    MultiInputDialog.fields_typed = { "192.168.1.9", "999" }
    plugin:open_anki_sync()
    check("sync: the way through Anki comes first", last().buttons[1][1].text:find("recommended", 1, true) ~= nil)
    button(last(), "Anki on a computer").callback()
    button(last(), "Connect").callback()
    check("sync: a wrong code says what to do", last().text:find("pairing code does not match", 1, true) ~= nil)
    last().dismiss_callback()
    check("sync: after a wrong code the address is still there", last().fields[1].text == "192.168.1.9"
        and last().fields[2].text == "")
    MultiInputDialog.fields_typed = { "192.168.1.9", "123456" }
    plugin:open_anki_sync()
    button(last(), "Anki on a computer").callback()
    button(last(), "Connect").callback()
    check("sync: pairing leads to the deck list", last().title == "Choose decks" and #last().item_table == 3)
    MultiInputDialog.fields_typed = { "192.168.1.20", "" }
    plugin:ask_anki_pairing()
    button(last(), "Connect").callback()
    check("sync: a new address without a code keeps the pairing", log.moved_to == "192.168.1.20"
        and log.host == "192.168.1.9" and last().title == "Choose decks")
    item(last(), "Done").callback()
    check("sync: no deck chosen is explained", last().text:find("at least one deck", 1, true) ~= nil and log.synced == 0)
    plugin:show_anki_decks({ { id = "7", name = "Exam", total = 3 }, { id = "8", name = "Other", total = 1 } })
    item(last(), "Exam").callback()
    check("sync: a tap marks the deck", item(last(), "Exam").text:find("☑", 1, true) == 1)
    log.reply = { ok = true, ankiweb = "ok", cards = 3, skipped = 1, images_failed = 0, results = {} }
    item(last(), "Done").callback()
    check("sync: chosen deck is fetched and reported", log.synced == 1 and log.chosen[1] == "7" and #log.chosen == 1
        and last().text:find("3 cards ready", 1, true) ~= nil and last().text:find("1 cards cannot", 1, true) ~= nil)

    plugin:open_library()
    local library = last_of(Page)
    check("sync: the library shows Anki's decks", library.blocks[1].lead == "1 cards" and page_item(library, "Exam").value == "1"
        and library.blocks[2].section == "From Anki" and page_item(library, "Sync") ~= nil)
    page_item(library, "Exam").callback()
    check("sync: a tap on a deck starts it", last() == last_viewer() and last().title:find("Exam", 1, true) == 1)
    button(last(), "Show back").callback()
    local answer = last()
    check("sync: Anki's label on the button, none where unknown",
        button(answer, "Good").note == "10d" and button(answer, "Again").note == nil)
    check("sync: no star on synced cards", not pcall(button, answer, "Star"))
    log.full = true
    button(answer, "Good").callback()
    check("sync: an unsaved review does not move on", last().text:find("disk full", 1, true) ~= nil and plugin.card_position == 1)
    log.full = nil
    button(answer, "Again").callback()
    check("sync: the last card, missed, does not come back at once", plugin.card_position == 2 and #plugin.cards == 2
        and last().blocks[1].lead == "Round finished")
    page_item(last(), "Look at the missed card again now").callback()
    check("sync: but can be looked at again", button(last(), "Show back") ~= nil)
    log.sent = true
    button(last(), "Undo rating").callback()
    check("sync: a review already sent cannot be undone", last().text:find("already sent", 1, true) ~= nil
        and plugin.card_position == 2)
    log.sent = nil
    plugin:show_card()
    button(last(), "Undo rating").callback()
    check("sync: undo takes the review and the repeat back", log.undone == "uid1" and #log.reviews == 0
        and plugin.card_position == 1 and #plugin.cards == 1)
    button(last(), "Again").callback()
    page_item(last(), "Look at the missed card again now").callback()
    button(last(), "Show back").callback()
    button(last(), "Good").callback()
    check("sync: the end of the round", page_text(last()):find("Again 1|Hard 0|Good 1", 1, true) ~= nil
        and log.took ~= nil and page_item(last(), "Back to the list").primary and last().blocks[1].lead == "All done")
    log.pending = 2
    plugin:show_round_done()
    check("sync: with ratings to send, that comes first", page_item(last(), "Send ratings to Anki").primary
        and page_item(last(), "Send ratings to Anki").count == 2)
    log.pending = 0
    -- Another deck with cards for today, but not one with the same cards in it.
    local list, summary = fake.list, fake.summary
    local other = { sync = true, title = "Law::Contracts", decks = { { id = 1, name = "Law::Contracts" } }, cards = { card } }
    fake.list = function() return { { sync = true, title = "Exam::Part", decks = pack.decks, cards = { card } }, pack, other } end
    fake.summary = function(_, which) return which == pack and summary() or { total = 1, today = 7, new_today = 3, daily_new = 0,
        waiting = 0, lacking = 0 } end
    plugin:show_round_done()
    check("sync: the next deck is offered first", page_item(last(), "Go on with Contracts").primary
        and page_item(last(), "Go on with Contracts").count == 7 and page_item(last(), "Go on with Part") == nil)
    page_item(last(), "Go on with Contracts").callback()
    check("sync: and starts at a tap", last() == last_viewer() and plugin.pack == other)
    plugin.pack = pack
    plugin:open_library()
    check("sync: a deck inside another is not counted twice", library.blocks[1].lead == "7 cards"
        and page_item(library, "Contracts").note == "Law　4 reviews, 3 new")
    fake.list, fake.summary = list, summary
    log.waiting = 2
    plugin:show_round_done()
    check("sync: cards still to come today are named", last().blocks[1].lead == "Round finished"
        and page_text(last()):find("2 cards come back later today", 1, true) ~= nil)
    plugin:open_library()
    check("sync: also in the library", library.blocks[1].lead == "Take a break"
        and page_item(library, "Exam").note == "2 later today")
    log.waiting, log.lacking = nil, 3
    plugin:open_sync_deck(pack)
    check("sync: missing texts are said", last().text:find("3 cards for today are not here yet", 1, true) ~= nil)
    log.lacking = nil
    -- A deck scheduled on the Kindle has no labels from Anki, only the outcome.
    fake.button_label = function(_, _, _, rating)
        return nil, rating == "again" and { secs = 60 } or rating == "hard" and { secs = 5400 * 4 } or { days = 9 }
    end
    plugin:begin_sync_session(pack)
    button(last(), "Show back").callback()
    check("sync: the Kindle's own times on the buttons", button(last(), "Again").note == "1 min"
        and button(last(), "Hard").note == "6 hours" and button(last(), "Good").note == "9 days")
    fake.button_label = function() end
    plugin:open_sync_deck(pack)
    log.reply = { ok = true, ankiweb = "failed", cards = 0, results = { applied = 2, reviewed_elsewhere = 1 } }
    last().ok_callback()
    check("sync: a missing AnkiWeb step is not called done", last().text:find("2 reviews entered", 1, true) ~= nil
        and last().text:find("counted once", 1, true) ~= nil and last().text:find("could not reach AnkiWeb", 1, true) ~= nil)
    log.reply = { ok = true, ankiweb = "later", cards = 0, results = { applied = 1 } }
    plugin:run_anki_sync()
    check("sync: with the phone, other devices follow later", last().text:find("Your phone is up to date", 1, true) ~= nil
        and last().text:find("AnkiWeb", 1, true) == nil)
    -- Texts of whole decks follow in steps; stopping in between keeps them.
    fake.ready_count = function() return 40 end
    log.reply = { ok = true, ankiweb = "ok", cards = 50, results = {}, whole = true }
    local steps = { { ok = true, total = 50, cards_left = 30 }, { ok = true, total = 50, cards_left = 0, images_total = 8, images_left = 3 },
        { ok = true, done = true, skipped = 2, images_failed = 1 } }
    local given = {}
    fake.fetch_more = function(_, progress) table.insert(given, progress or "start") return steps[#given] end
    local before = #shown
    plugin:run_anki_sync()
    local texts = {}
    for index = before + 1, #shown do table.insert(texts, tostring(shown[index].text)) end
    texts = table.concat(texts, "|")
    check("sync: fetching goes on until all is here", #given == 3 and given[2] == steps[1] and given[3] == steps[2])
    check("sync: and says how far it is", texts:find("Fetching cards: 20 of 50", 1, true) ~= nil
        and texts:find("Fetching images: 5 of 8", 1, true) ~= nil and last().text:find("40 cards ready", 1, true) ~= nil
        and last().text:find("2 cards cannot", 1, true) ~= nil and last().text:find("1 images did not", 1, true) ~= nil)
    check("sync: with a bar", texts:find("████░░░░░░ 40%", 1, true) ~= nil
        and texts:find(" 62%", 1, true) ~= nil and texts:find("min left, then the images", 1, true) ~= nil)
    check("sync: all of it is here", log.unfinished == false)
    given, steps = {}, { { ok = false, error = "unreachable" } }
    plugin:run_anki_sync()
    check("sync: a lost connection is not called done", last().text:find("connection broke off", 1, true) ~= nil
        and log.unfinished == true)

    -- The time left counts from what this part has fetched so far.
    local real_time, clock = os.time, 1000
    os.time = function(...) if ... then return real_time(...) end return clock end
    steps = { { ok = true, total = 100, cards_left = 80 }, { ok = true, total = 100, cards_left = 0, images_total = 10, images_left = 10 },
        { ok = true, total = 100, cards_left = 0, images_total = 10, images_left = 5 }, { ok = true, done = true, skipped = 0, images_failed = 0 } }
    given, before = {}, #shown
    fake.fetch_more = function(_, progress) table.insert(given, progress or "start") clock = clock + 60 return steps[#given] end
    plugin:run_anki_sync()
    os.time = real_time
    texts = {}
    for index = before + 1, #shown do table.insert(texts, tostring(shown[index].text)) end
    check("sync: the time left", texts[3]:find("About 4 min left, then the images", 1, true) ~= nil
        and texts[4]:find("min left", 1, true) == nil and texts[5]:find("About 1 min left\n", 1, true) ~= nil)

    -- A Kindle that falls asleep breaks a sync off.
    scheduled = {}
    fake.fetch_more = function()
        sleep.paused, sleep.before = PluginShare.pause_auto_suspend, sleep.resets
        scheduled[1]()
        sleep.again = sleep.resets - sleep.before
        return { ok = true, done = true, skipped = 0, images_failed = 0 }
    end
    plugin:run_anki_sync()
    check("sync: the Kindle stays awake", sleep.paused == true and sleep.before > 0 and sleep.again == 1)
    check("sync: and may sleep afterwards", PluginShare.pause_auto_suspend == nil and #scheduled == 0)
    scheduled = {}
    PluginShare.keepalive, sleep.resets = true, 0
    plugin:run_anki_sync()
    check("sync: KeepAlive is left alone", sleep.resets == 0)
    PluginShare.keepalive, scheduled = nil, {}
    local working = fake.sync
    fake.sync = function() error("broken") end
    pcall(function() plugin:run_anki_sync() end)
    check("sync: a sync that breaks lets it sleep, too", PluginShare.pause_auto_suspend == nil and #scheduled == 0)
    fake.sync = working

    log.status = { here = 600, total = 1536, synced = 1000, unfinished = true }
    plugin:open_anki_sync()
    check("sync: the menu says what is still to come", last().title:find("600 of 1536 cards are here", 1, true) ~= nil)
    log.status.here = 1536
    plugin:open_anki_sync()
    check("sync: also images", last().title:find("Some images are not here", 1, true) ~= nil)
    log.status.unfinished = false
    plugin:open_anki_sync()
    check("sync: or that all is here", last().title:find("1536 cards ready", 1, true) ~= nil and last().title:find("Last sync", 1, true) ~= nil)
    log.status = nil

    log.reply = { ok = false, error = "phone_not_ready", detail = "AnkiDroid is not installed" }
    plugin:run_anki_sync()
    check("sync: a phone that needs attention is explained", last().text:find("on the phone", 1, true) ~= nil)
    log.reply = { ok = false, error = "unreachable" }
    plugin:run_anki_sync()
    check("sync: unreachable Anki is explained", last().text:find("Could not reach Anki", 1, true) ~= nil)
    last().ok_callback()
    check("sync: and leads to the address", last().title == "Connect to Anki")
    Trapper.dismissableRunInSubprocess = function() return false end
    plugin:run_anki_sync()
    check("sync: cancelling says the reviews are safe", last().text:find("still on this Kindle", 1, true) ~= nil)
    log.pending = 4
    plugin:confirm_anki_disconnect()
    check("sync: disconnecting warns about unsent reviews", last().text:find("4 reviews have not been sent", 1, true) ~= nil)

    -- Without Anki elsewhere: AnkiWeb only after the warning, and the engine
    -- runs only while it is needed.
    Trapper.dismissableRunInSubprocess = function(_, fn) return true, fn() end
    local engine = { running = false, installed = false, starts = 0 }
    plugin.anki_engine = {
        is_installed = function() return engine.installed end,
        address = function() return "127.0.0.1:8769" end,
        start = function()
            if engine.broken then return nil, "engine_failed" end
            engine.running, engine.starts = true, engine.starts + 1
            return "token" .. engine.starts
        end,
        stop = function() engine.running = false end,
        wipe = function() engine.wiped = true end,
    }
    log.pending, log.paired, log.login = 0, false, nil
    plugin:open_anki_sync()
    button(last(), "Log in to AnkiWeb").callback()
    check("direct: the risk is named before anything is asked", last().text:find("not an official way", 1, true) ~= nil
        and last().text:find("may be suspended or deleted", 1, true) ~= nil and last().text:find("safe way", 1, true) ~= nil)
    last().cancel_callback()
    check("direct: no leads back to the other ways", button(last(), "Anki on a computer") ~= nil)
    button(last(), "Log in to AnkiWeb").callback()
    last().ok_callback()
    check("direct: a missing program is explained", last().text:find("one more program", 1, true) ~= nil)
    engine.installed = true
    plugin:ask_login(false)
    check("direct: the form asks for a name and a password only", #last().fields == 2 and last().fields[2].text_type == "password")
    local form = last()
    MultiInputDialog.fields_typed = { " me@example.com ", "" }
    button(form, "Log in").callback()
    check("direct: an empty password is said, not passed over", last().text == "Fill in the name and the password."
        and log.login == nil)
    MultiInputDialog.fields_typed = { " me@example.com ", "wrong" }
    button(form, "Log in").callback()
    check("direct: a wrong password", last().text:find("did not accept", 1, true) ~= nil and not engine.running and not log.paired)
    last().dismiss_callback()
    check("direct: the name is still there, the password is not", last().fields[1].text == "me@example.com" and last().fields[2].text == "")
    MultiInputDialog.fields_typed = { "me@example.com", "right" }
    button(last(), "Log in").callback()
    check("direct: a login leads to the decks", last().title == "Choose decks" and not engine.running
        and log.login[3] == "-" and log.login[4] == "me@example.com")
    log.chosen = { "7" }
    fake.sync = function() log.ran = engine.running return log.reply end
    steps, given = { { ok = true, done = true, skipped = 0, images_failed = 0 } }, {}
    log.reply = { ok = true, ankiweb = "ok", cards = 3, results = {}, whole = true }
    plugin:run_anki_sync()
    check("direct: the engine runs for the sync and ends with it", log.ran and not engine.running
        and log.used == "127.0.0.1:8769 token" .. engine.starts and log.unsent == false)
    log.reply = { ok = true, ankiweb = "failed", cards = 0, results = { applied = 1 } }
    plugin:run_anki_sync()
    check("direct: reviews not sent on yet are said", last().text:find("next sync sends them", 1, true) ~= nil and log.unsent == true)
    log.reply = { ok = false, error = "ankiweb_unreachable" }
    plugin:run_anki_sync()
    check("direct: no internet", last().text:find("Could not reach the sync server", 1, true) ~= nil and not engine.running)
    log.reply = { ok = false, error = "login_failed" }
    plugin:run_anki_sync()
    check("direct: a login that expired", last().text:find("no longer holds", 1, true) ~= nil)
    last().ok_callback()
    check("direct: leads past the notice", last().text:find("not an official way", 1, true) ~= nil)
    last().ok_callback()
    check("direct: to the form", last().title == "Log in to AnkiWeb" and last().fields[1].text == "me@example.com")
    engine.broken = true
    plugin:run_anki_sync()
    check("direct: an engine that does not start", last().text:find("could not start", 1, true) ~= nil)
    engine.broken = nil
    plugin:open_anki_sync()
    check("direct: the menu says which account", last().title:find("AnkiWeb · me@example.com", 1, true) ~= nil)
    plugin:ask_login(true)
    check("direct: a server of one's own is asked for, too", #last().fields == 3)
    form, log.login = last(), nil
    MultiInputDialog.fields_typed = { "", "me", "right" }
    button(form, "Log in").callback()
    check("direct: and its address, when it is missing", last().text == "Fill in the address of the sync server."
        and log.login == nil)
    MultiInputDialog.fields_typed = { "192.168.1.5:8080", "me", "right" }
    button(form, "Log in").callback()
    check("direct: and used", log.login[3] == "192.168.1.5:8080" and log.login[4] == "me")
    MultiInputDialog.fields_typed = { "https://sync.AnkiWeb.net/", "me", "right" }
    log.login = nil
    plugin:ask_login(true)
    button(last(), "Log in").callback()
    check("direct: a server of one's own is no way around the notice", log.login == nil
        and last().text:find("AnkiWeb's own address", 1, true) ~= nil)

    -- One at a time, also when a tap comes while an order waits.
    require("ankisync").busy = true
    log.ran, engine.starts = nil, 0
    plugin:run_anki_sync()
    check("busy: a tap is told so", last().text:find("is syncing", 1, true) ~= nil and log.ran == nil and engine.starts == 0)
    plugin:log_in(nil, "me@example.com", "right")
    plugin:choose_anki_decks()
    plugin:pair_with_anki("192.168.1.9", "123456")
    check("busy: nor does anything else begin", log.login == nil and engine.starts == 0 and require("ankisync").busy)
    require("ankisync").busy = false

    -- What the owner has to know before leaving: reviews the server lacks.
    log.unsent, log.config = true, { direct = true, user = "me@example.com", unsent = true }
    plugin:open_anki_sync()
    check("direct: the menu says what has not arrived", last().title:find("have not reached the sync server", 1, true) ~= nil)
    log.unsent, log.config = false, { direct = true, user = "me@example.com" }

    -- Noted before the reviews leave this Kindle's own list.
    log.pending, log.unsent = 2, false
    fake.sync = function() log.noted = log.unsent return { ok = false, error = "ankiweb_unreachable" } end
    plugin:run_anki_sync()
    check("direct: reviews on their way are noted as unsent", log.noted == true and log.unsent == true)
    log.pending, log.unsent = 0, false
    fake.sync = function() log.ran = engine.running return log.reply end

    fake.disconnect = function() log.paired = false end
    plugin:confirm_anki_disconnect()
    last().ok_callback()
    check("direct: disconnecting forgets the login", engine.wiped == true)

    -- The same from the browser page: orders in, the state out, and no form or
    -- list on this screen.
    local AnkiPage, AnkiSyncStub = require("ankipage"), require("ankisync")
    fake.disconnect = function() log.paired, log.config = false, nil end
    log.paired, log.config, log.chosen, log.login = false, nil, {}, nil
    plugin.pack, plugin.card_view, plugin.done_dialog, plugin.deck_action_dialog, plugin.library_dialog = nil, nil, nil, nil, nil
    scheduled = {}
    local function run_job()
        local work = table.remove(scheduled)
        if work then work() end
        return AnkiPage.answer(plugin, { action = "state" })
    end
    local state = AnkiPage.answer(plugin, { action = "state" })
    check("page: before a login", state.ok and state.engine and not state.paired and state.user == nil)
    check("page: unknown orders are refused", not AnkiPage.answer(plugin, { action = "wipe" }).ok and not AnkiPage.answer(plugin, {}).ok)
    local login = { action = "login", user = " me@example.com ", password = "right" }
    check("page: no login before the risk is accepted", AnkiPage.answer(plugin, login).error:find("accept the risk", 1, true) ~= nil
        and #scheduled == 0)
    login.accept_risk = true
    login.password = ""
    check("page: nor without a password", not AnkiPage.answer(plugin, login).ok and #scheduled == 0)
    login.password = "wrong"
    state = AnkiPage.answer(plugin, login)
    check("page: a login is a job, begun after the answer", state.ok and state.job.running and state.job.kind == "login" and log.login == nil)
    check("page: one job at a time", AnkiPage.answer(plugin, login).error:find("is syncing", 1, true) ~= nil)
    state = run_job()
    check("page: a wrong password is told there", not state.job.running and not state.job.ok and state.job.error == "login_failed"
        and state.job.text:find("did not accept", 1, true) ~= nil and not engine.running and not state.paired)
    check("page: and here without a form", last().text == state.job.text and last().dismiss_callback == nil)
    login.password = "right"
    AnkiPage.answer(plugin, login)
    state = run_job()
    check("page: a login brings the decks", state.job.ok and state.way == "ankiweb" and state.user == "me@example.com"
        and #state.decks == 1 and state.decks[1].id == "7" and not state.decks[1].chosen and last().title == nil)
    check("page: nothing gives the password away", (function()
        local function find(value)
            if type(value) ~= "table" then return tostring(value):find("right", 1, true) ~= nil end
            for _, item_ in pairs(value) do if find(item_) then return true end end
        end
        return not find(state) and not find(AnkiPage.job)
    end)())
    check("page: a sync needs a deck", AnkiPage.answer(plugin, { action = "sync" }).error:find("at least one deck", 1, true) ~= nil
        and not AnkiPage.answer(plugin, { action = "sync", decks = { "7; rm", 8 } }).ok)
    log.reply = { ok = true, ankiweb = "ok", cards = 3, results = {}, whole = true }
    given, steps = {}, { { ok = true, total = 50, cards_left = 30 }, { ok = true, done = true, skipped = 0, images_failed = 0 } }
    local heard = {}
    fake.fetch_more = function(_, progress)
        table.insert(given, progress or "start")
        local job = AnkiPage.answer(plugin, { action = "state" }).job
        table.insert(heard, job.text .. " = " .. tostring(job.percent))
        return steps[#given]
    end
    AnkiPage.answer(plugin, { action = "sync", decks = { "7" } })
    state = run_job()
    check("page: the chosen decks are fetched", state.job.ok and log.chosen[1] == "7" and #log.chosen == 1 and not engine.running
        and state.job.text:find("cards ready", 1, true) ~= nil and state.decks[1].chosen and state.here[1].name == "Exam")
    check("page: it hears how far it is", (heard[2] or ""):find("Fetching cards: 20 of 50", 1, true) ~= nil
        and heard[1]:find("= nil", 1, true) ~= nil and heard[2]:find("= 40", 1, true) ~= nil and state.job.percent == nil)
    check("page: the library opens later, not over its screen", plugin.web_imported == true and plugin.library_dialog == nil)
    plugin:begin_sync_session(pack)
    check("page: a reader is not interrupted", AnkiPage.answer(plugin, { action = "sync" }).error:find("studying", 1, true) ~= nil
        and AnkiPage.answer(plugin, { action = "state" }).ok and #scheduled == 0)
    plugin.card_view.closed = true
    plugin:show_round_done()
    local menu = plugin.done_dialog
    log.reply = { ok = false, error = "login_needed" }
    AnkiPage.answer(plugin, { action = "sync" })
    check("page: the end of a round is closed", menu.closed and plugin.pack == nil and last()._class == Page and last() ~= menu)
    state = run_job()
    check("page: an expired login is told there", state.job.error == "login_needed" and last().ok_callback == nil)
    fake.list_decks = function() return { { id = "7", name = "Exam", total = 3 }, { id = "8", name = "Other", total = 1 } } end
    AnkiPage.answer(plugin, { action = "decks" })
    state = run_job()
    check("page: the decks anew", state.job.ok and #state.decks == 2 and state.decks[1].chosen and not state.decks[2].chosen
        and not engine.running)
    engine.broken = true
    AnkiPage.answer(plugin, { action = "decks" })
    state = run_job()
    check("page: an engine that does not start is told there", state.job.error == "engine_failed" and not state.job.running)
    engine.broken = nil
    AnkiPage.answer(plugin, { action = "sync" })
    plugin:begin_sync_session(pack)
    state = run_job()
    check("page: a deck opened before it begins", state.job.error == "studying" and not AnkiSyncStub.busy)
    plugin.card_view.closed = true
    fake.sync = function() error("broken") end
    AnkiPage.answer(plugin, { action = "sync" })
    state = run_job()
    check("page: a job that breaks ends, too", not state.job.running and not state.job.ok and not AnkiSyncStub.busy)
    AnkiSyncStub.busy = true
    check("page: a sync begun on the Kindle comes first", not AnkiPage.answer(plugin, { action = "sync" }).ok)
    AnkiSyncStub.progress = { text = "Fetching cards: 20 of 50", percent = 40 }
    state = AnkiPage.answer(plugin, { action = "state" })
    check("page: and is shown there, too", state.job.id == "kindle" and state.job.running and state.job.percent == 40
        and state.job.text:find("20 of 50", 1, true) ~= nil and state.here == nil)
    AnkiSyncStub.busy, AnkiSyncStub.progress = false, nil
    state = AnkiPage.answer(plugin, { action = "state" })
    check("page: until it is over", state.job.id ~= "kindle" and state.here ~= nil)
    Trapper.dismissableRunInSubprocess = function() return false end
    AnkiPage.answer(plugin, login)
    state = run_job()
    check("page: cancelled on the Kindle", state.job.error == "cancelled" and state.job.text:find("Cancelled", 1, true) ~= nil)
    Trapper.dismissableRunInSubprocess = function(_, fn) return true, fn() end
    check("page: an Anki needs its address and, at first, a code", not AnkiPage.answer(plugin, { action = "pair", code = "123456" }).ok
        and AnkiPage.answer(plugin, { action = "pair", host = "192.168.1.9" }).error:find("pairing code", 1, true) ~= nil and #scheduled == 0)
    AnkiPage.answer(plugin, { action = "pair", host = " 192.168.1.9 ", code = "999" })
    state = run_job()
    check("page: a wrong pairing code is told there", state.job.error == "wrong_code" and last().dismiss_callback == nil
        and state.way == "ankiweb")
    fake.pair = function(_, host, code)
        log.paired, log.host, log.config = true, host, { host = host, token = "t" }
        return { { id = "7", name = "Exam", total = 3 } }
    end
    engine.wiped = nil
    AnkiPage.answer(plugin, { action = "pair", host = " 192.168.1.9 ", code = "123456" })
    state = run_job()
    check("page: connected to the owner's Anki", state.job.ok and state.way == "anki" and state.host == "192.168.1.9"
        and #state.decks == 1 and last().title == nil and engine.wiped == true)
    log.moved_to = nil
    AnkiPage.answer(plugin, { action = "pair", host = "192.168.1.30", code = "" })
    state = run_job()
    check("page: only the address changed", state.job.ok and log.moved_to == "192.168.1.30")
    log.config = { direct = true, user = "me@example.com" }
    engine.wiped = nil
    log.pending = 3
    check("page: what is lost must be what was agreed to", not AnkiPage.answer(plugin, { action = "disconnect", pending = 0 }).ok
        and engine.wiped == nil and log.paired)
    log.pending = 0
    log.config = { direct = true, user = "me@example.com", collection = "c1", unsent = true }
    check("page: also on the way to the server", not AnkiPage.answer(plugin, { action = "disconnect", pending = 0, account = "c1" }).ok
        and engine.wiped == nil)
    log.config.unsent = nil
    check("page: and for the same Anki", not AnkiPage.answer(plugin, { action = "disconnect", pending = 0, account = "c0" }).ok
        and AnkiPage.answer(plugin, { action = "sync", decks = { "7" }, account = "c0" }).error:find("another Anki", 1, true) ~= nil
        and engine.wiped == nil and #scheduled == 0)
    state = AnkiPage.answer(plugin, { action = "disconnect", pending = 0, account = "c1", unsent = false })
    check("page: disconnecting forgets the login and the decks", state.ok and engine.wiped and not state.paired
        and state.decks == nil and state.user == nil)
    engine.installed = false
    check("page: a missing program is told there", AnkiPage.answer(plugin, login).error:find("one more program", 1, true) ~= nil)
    I18N_.set_locale("zh_CN")
end

if failures > 0 then
    print(failures .. " FAILED")
    os.exit(1)
end
print("ALL OK")
