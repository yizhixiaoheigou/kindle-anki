#!/usr/bin/env lua
-- Store:deck_summary / Store:pack_summary, the counts the library and deck
-- screens show, with KOReader modules stubbed out.
--   lua run_store_summary.lua
-- Exits 0 and prints ALL OK when every scenario passes.

io.stdout:setvbuf("line")

local root = (arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. package.path

local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end

package.preload["json"] = function() return {} end
package.preload["datastorage"] = function()
    return { getDataDir = function() return "/tmp" end, getSettingsDir = function() return "/tmp" end }
end
package.preload["luasettings"] = function() return {} end
package.preload["libs/libkoreader-lfs"] = function() return { attributes = function() return nil end } end
for _, name in ipairs({ "socket.http", "ltn12", "socket", "socketutil" }) do
    package.preload[name] = function() return {} end
end

local Store = dofile(root .. "/plugin/kindleanki.koplugin/store.lua")
local Schedule = require("schedule")

local saved = {}
local settings = {
    readSetting = function(_, key, default) if saved[key] ~= nil then return saved[key] end return default end,
    saveSetting = function(self, key, value) saved[key] = value return self end,
    flush = function() end,
}
local store = Store:new(settings)

-- Two decks: deck 1 has 30 cards, deck 2 has 10.
local pack = { _path = "/packs/demo.kindle-anki.json", title = "Demo", decks = {
    { id = 1, name = "One" }, { id = 2, name = "Two" } }, cards = {} }
for id = 1, 40 do
    table.insert(pack.cards, { id = id, deck_id = id <= 30 and 1 or 2, type = "short_answer", front = "q", back = "a" })
end

local summary = store:deck_summary(pack, pack.decks[1])
check("unset quota offers no new cards today", summary.new == 30 and summary.new_today == 0 and summary.today == 0)
check("unset quota is reported as nil", summary.daily_new == nil)

store:set_daily_new(pack, 20)
summary = store:deck_summary(pack, pack.decks[1])
check("quota caps new cards for today", summary.new_today == 20 and summary.today == 20)
check("deck counts its own cards", summary.total == 30)

-- Review 5 new cards in deck 1: they leave "new", and the quota shrinks.
local today = Schedule.today()
for id = 1, 5 do store:record_review(pack, pack.cards[id], "good") end
store:record_review(pack, pack.cards[6], "again")
store:toggle_star(pack, pack.cards[7])
summary = store:deck_summary(pack, pack.decks[1])
check("reviewed cards are no longer new", summary.new == 24)
check("quota left after 6 new cards", summary.new_today == 14)
check("an Again card waits 10 minutes before it is due", summary.due == 0)
check("missed and starred are counted", summary.missed == 1 and summary.starred == 1)
check("today is due plus new", summary.today == 14)

-- A card due yesterday counts as due.
local stored = 0
for _ in pairs(store.progress[pack._path].cards) do stored = stored + 1 end
check("only touched cards are stored", stored == 7)
local state = store:stored_state(pack, pack.cards[2])
state.due = today - 1
summary = store:deck_summary(pack, pack.decks[1])
check("overdue card is due", summary.due == 1)

local whole = store:pack_summary(pack)
check("pack totals both decks", whole.total == 40 and whole.new == 34)
check("pack applies the shared quota once", whole.new_today == 14)
check("pack today is due plus new", whole.today == 15)

-- "Study more" goes on with new cards, not with those just studied.
do
    local extra = store:build_session(pack, pack.decks[1], "extra", 3)
    check("study more starts with new cards", #extra == 3 and extra[1].id == 7 and extra[3].id == 9)
    store:stored_state(pack, pack.cards[1]).due = today + 9
    local all = store:build_session(pack, pack.decks[1], "extra", 999)
    check("then the soonest due", all[24].id == 30 and all[#all].id == 1)
end

-- Undo puts the card and the day's counts back exactly.
do
    local function numbers() local s = store:deck_summary(pack, pack.decks[2]) return s.new, s.new_today, s.due, s.missed end
    local card = pack.cards[35]
    local new, new_today, due, missed = numbers()
    local undo = store:undo_point(pack, card)
    store:record_review(pack, card, "again")
    check("the review changed the counts", store:card_state(pack, card).lapses == 1)
    undo()
    local a, b, c, d = numbers()
    check("undo restores the counts", a == new and b == new_today and c == due and d == missed)
    check("an untouched card is untouched again", store.progress[pack._path].cards["35"] == nil)
    store:record_review(pack, card, "good")
    local second = store:undo_point(pack, card)
    store:record_review(pack, card, "easy")
    second()
    check("undo restores the earlier schedule", store:card_state(pack, card).interval == 2
        and store:card_state(pack, card).last_rating == "good")
end

-- "Never show this card again": out of every count and round but its own list.
do
    local deck, card = pack.decks[2], pack.cards[40]
    store:record_review(pack, card, "good")
    store:stored_state(pack, card).due = today - 1
    store:toggle_star(pack, card)
    local before = store:deck_summary(pack, deck)
    local undo = store:undo_point(pack, card)
    store:stop_card(pack, card, true)
    local after = store:deck_summary(pack, deck)
    check("a stopped card is not counted", after.total == before.total - 1 and after.due == before.due - 1
        and after.starred == before.starred - 1 and after.stopped == 1 and store:pack_summary(pack).stopped == 1)
    local seen = false
    for _, mode in ipairs({ "study", "browse", "starred", "errors", "extra" }) do
        for _, other in ipairs(store:build_session(pack, deck, mode, 999)) do seen = seen or other == card end
    end
    local list = store:build_session(pack, deck, "stopped")
    check("nor shown, except in its own list", not seen and #list == 1 and list[1] == card)
    undo()
    check("undo puts it back", store:deck_summary(pack, deck).due == before.due)
    store:stop_card(pack, card, true)
    store:stop_card(pack, card, false)
    check("back in study with the schedule it had", store:deck_summary(pack, deck).due == before.due
        and store:card_state(pack, card).interval == 2)
end

-- Due cards come in another order every day, new ones in the pack's.
do
    local mixed = { _path = "/packs/mixed.json", decks = { { id = 1, name = "M" } }, cards = {} }
    for id = 1, 30 do table.insert(mixed.cards, { id = id, deck_id = 1, type = "short_answer", front = "q", back = "a" }) end
    store:set_daily_new(mixed, 40)
    for id = 1, 20 do
        store:record_review(mixed, mixed.cards[id], "good")
        store:stored_state(mixed, mixed.cards[id]).due = today
    end
    local first, in_order, all = store:build_session(mixed, mixed.decks[1], "study"), true, {}
    local again = store:build_session(mixed, mixed.decks[1], "study")
    local same = true
    for index = 1, 20 do
        in_order = in_order and first[index].id == index
        same = same and first[index] == again[index]
        all[first[index].id] = true
    end
    check("reviews are shuffled, all of them there", not in_order and #all == 20)
    check("the order holds for the day", same)
    check("new cards follow in the pack's order", first[21].id == 21 and first[30].id == 30)
end

-- Marks that make no sense are dropped; the pack is still good.
do
    local marked = { format = "kindle-anki", version = 1, title = "T", decks = { { id = 1, name = "D" } }, cards = {
        { id = 1, deck_id = 1, type = "short_answer", front = "m²", back = "x",
          front_marks = { { 0, 1, "b" }, { 0, 1, "i" }, { -1, 1, "b" }, "x", { 0, 0.5, "sup" } }, back_marks = 7 },
    } }
    local ok, err = Store.validate_pack(marked)
    check("a pack with odd marks is accepted", ok ~= false and ok ~= nil or print(err))
    check("only sound marks stay", #marked.cards[1].front_marks == 1 and #marked.cards[1].back_marks == 0)
end

-- Deleting a pack during a session must not bring its progress back.
os.remove = function() return true end
local path = "/mnt/us/kindle-anki/packs/gone.kindle-anki.json"
local gone = { _path = path, title = "Gone", decks = pack.decks, cards = pack.cards }
store:set_daily_new(gone, 20)
store:record_review(gone, gone.cards[1], "good")
do
    -- Progress as versions up to 0.2.0 wrote it: a state for every card.
    local starred, studied, first = Schedule.default_state(), Schedule.default_state(), { last_rating = "good" }
    starred.starred, studied.reps, studied.due = true, 1, 20000
    local old = { ["/p.json"] = { daily_new = 7, days = {}, decks = {},
        cards = { ["1"] = Schedule.default_state(), ["2"] = starred, ["3"] = studied, ["4"] = first, ["5"] = Schedule.default_state() } },
        ["/q.json"] = {} }
    local opened = Store:new({ readSetting = function(_, key) return key == "progress" and old or 2 end })
    local cards = opened.progress["/p.json"].cards
    check("cards never touched leave the old progress", cards["1"] == nil and cards["5"] == nil)
    check("everything else in it stays", cards["2"] == starred and cards["3"] == studied and cards["4"] == first
        and opened:daily_new_for({ _path = "/p.json" }) == 7)
end
check("the pack has progress", store.progress[path] ~= nil)
check("the pack is deleted", store:delete_pack(gone) == true)
store:record_review(gone, gone.cards[2], "good")
store:save_progress(true)
check("a review after the deletion is not saved", saved.progress[path] == nil)
check("the open session still works", store:card_state(gone, gone.cards[2]).reps == 1)

if failures > 0 then
    print(failures .. " FAILED")
    os.exit(1)
end
print("ALL OK")
