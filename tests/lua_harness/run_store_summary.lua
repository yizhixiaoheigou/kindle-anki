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
    check("undo restores the earlier schedule", store:card_state(pack, card).interval == 1
        and store:card_state(pack, card).last_rating == "good")
end

-- Deleting a pack during a session must not bring its progress back.
os.remove = function() return true end
local path = "/mnt/us/kindle-anki/packs/gone.kindle-anki.json"
local gone = { _path = path, title = "Gone", decks = pack.decks, cards = pack.cards }
store:set_daily_new(gone, 20)
store:record_review(gone, gone.cards[1], "good")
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
