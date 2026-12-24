#!/usr/bin/env lua
-- Whole decks on the Kindle, fetched from the real add-on and studied offline.
--   lua run_anki_whole.lua <dir> <host:port> <code> <deck> <a picture in Anki's folder>
-- Driven by tests/test_kindle_anki_addon.py, which then looks at Anki.
io.stdout:setvbuf("line")
local root = (arg[0]):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. root .. "/tests/lua_harness/?.lua;" .. package.path
local work, host, code, deck_id = arg[1], arg[2], arg[3], arg[4]
local H = require("sync_harness")(work)
local Store, AnkiSync, sync, check, write, read = H.Store, H.AnkiSync, H.sync, H.check, H.write, H.read

-- The Kindle's clock, to look at later days without waiting for them.
local real_time, later = os.time, 0
os.time = function(...) return ... and real_time(...) or real_time() + later end

local function names(pack, cards)
    local result = {}
    for _, card in ipairs(cards or sync:build_session(pack)) do table.insert(result, card.front) end
    table.sort(result)
    return table.concat(result, " ")
end
local function card_named(pack, name)
    for _, card in ipairs(sync:build_session(pack)) do if card.front == name then return card end end
    error("no card " .. name .. " now")
end
local function fetch_all()
    local progress, steps = nil, 0
    repeat
        progress = sync:fetch_more(progress)
        steps = steps + 1
        assert(progress.ok, progress.error)
        assert(steps < 50, "fetching does not end")
    until progress.done
    return progress, steps
end
local function restart()
    sync = AnkiSync:new(H.settings, Store.validate_pack)
    return sync:list()[1]
end

sync:pair(host, code)
sync:set_chosen_decks({ deck_id })
local first = sync:sync()
check("the first sync brings every card's schedule", first.ok and first.whole and first.cards == 9)
local pack = sync:list()[1]
local summary = sync:summary(pack)
check("without texts nothing can be studied yet, and it is said", summary.today == 0 and summary.lacking == 5
    and sync:ready_count(pack) == 0)

-- Stop after the first two cards: they are the ones due first.
AnkiSync.CARDS_PER_REQUEST, AnkiSync.FETCH_SECONDS = 2, 0
local step = sync:fetch_more()
check("a step says how far it got", step.ok and not step.done and step.total == 9 and step.cards_left == 7)
sync:note_unfinished(true)
pack = restart()
local status = sync:status()
check("and so does the status, also after a restart", status.here == 2 and status.total == 9 and status.unfinished
    and status.synced > 0)
check("what arrived can be studied, the most urgent first", names(pack) == "due1 due2")
local sent_before = sync:sync()
check("another sync in between keeps it", sent_before.ok and sync:ready_count(sync:list()[1]) == 2)
local done, steps = fetch_all()
check("the next sync goes on from there", steps >= 4 and done.skipped == 1 and done.images_failed == 0)
sync:note_unfinished(false)
pack = restart()
check("the status when all is here", not sync:status().unfinished and sync:status().here == 8)
local picture = card_named(pack, "图").front_images[1]
check("text and pictures arrive intact", (read(AnkiSync.DIR .. "/media/" .. picture.name) or ""):sub(2, 4) == "PNG"
    and names(pack) == "due1 due2 new1 图 强度 f_(ck)")
local choice = card_named(pack, "强度 f_(ck)")
check("so do options with subscripts", choice.type == "choice" and choice.options[2] == "f_(cd)"
    and choice.options_marks[2][1][3] == "sub" and choice.front_marks[1][3] == "sub")

-- A day's study.
local _, after = sync:button_label(pack, card_named(pack, "due1"), "good")
check("the Kindle knows when a card would come back", after.days and after.days > 10)
check("a review is planned by the Kindle", sync:record_review(pack, card_named(pack, "due1"), "good") == true
    and names(pack):find("due1") == nil)
check("Again brings a card back in this round", sync:record_review(pack, card_named(pack, "due2"), "again") == "again")
local _, uid = sync:record_review(pack, card_named(pack, "new1"), "easy")
check("undo", sync:undo_review(pack, { anki_id = "0" }, uid) and names(pack):find("new1") ~= nil)
check("a new card's first step is a time today", sync:record_review(pack, card_named(pack, "new1"), "good") == "again")
sync:stop_card(pack, card_named(pack, "图"))
check("a stopped card is gone", names(pack):find("图") == nil)
pack = restart()
check("a restart changes nothing", names(pack) == "due2 new1 new2 强度 f_(ck)" and sync:pending_count() == 4)

-- Days without a sync.
later = 3 * 86400
check("three days later, still offline: what was due since, and new cards", names(pack) == "due2 new1 new2 soon 强度 f_(ck)")
later = 40 * 86400
check("and weeks later", names(pack):find("due1") ~= nil and names(pack):find("far") == nil)
later = 0

-- Hand everything back; Anki's own schedule replaces the Kindle's.
AnkiSync.CARDS_PER_REQUEST, AnkiSync.FETCH_SECONDS = 200, 12
local waiting = #sync:outbox()
longest_wait = 0
local second = sync:sync()
check("more reviews, more time for Anki", waiting > 0 and longest_wait == 180 + waiting)
check("Anki takes the reviews", second.ok and second.results.applied == 3 and second.results.stopped == 1
    and sync:pending_count() == 0)
local before = read(AnkiSync.DIR .. "/cards-1.idx")
pack = restart()
check("until its text has come, a card edited in Anki is not shown", names(pack):find("new2") == nil
    and sync:summary(pack).lacking == 1)
done, steps = fetch_all()
check("only the edited card's text is fetched again", steps == 1 and #read(AnkiSync.DIR .. "/cards-1.idx") - #before < 200)
pack = sync:list()[1]
check("and shown", names(pack):find("new2 edited", 1, true) ~= nil)
check("the picture of the card stopped is removed", read(AnkiSync.DIR .. "/media/" .. picture.name) == nil)

-- A review Anki has not answered for keeps its card away after the next sync.
local waiting = card_named(pack, "强度 f_(ck)")
sync:record_review(pack, waiting, "good")
local line = read(AnkiSync.DIR .. "/outbox.jsonl")
sync:remove_answered({ { uid = sync:outbox()[1].uid } })
sync:sync()
write(AnkiSync.DIR .. "/outbox.jsonl", line)
check("a card whose review is still waiting is not shown", names(sync:list()[1]):find("强度") == nil)
os.remove(AnkiSync.DIR .. "/outbox.jsonl")

-- Power loss: half a line at the end of the index.
local index = read(AnkiSync.DIR .. "/cards-1.idx")
write(AnkiSync.DIR .. "/cards-1.idx", index .. "179802870860")
pack = restart()
check("a cut index line is ignored", sync:ready_count(pack) == 7)
write(AnkiSync.DIR .. "/all-" .. deck_id .. ".json", "cut\n{\"cards\":[[")
check("a damaged deck is left out, not a crash", #sync:list() == 0)
sync:sync()
check("and the next sync brings it back", #sync:list() == 1 and sync:ready_count(sync:list()[1]) == 7)

-- A picture replaced in Anki under its old name, and a Kindle that is full.
local function pictures()
    local handle = io.popen("ls '" .. AnkiSync.DIR .. "/media'")
    local listed = handle:read("*a")
    handle:close()
    return listed
end
sync:sync()
fetch_all()
local old = pictures()
write(arg[5], read(arg[5]) .. "new")
sync:sync()
local open_file = io.open
io.open = function(path, mode)
    if not path:find("/media/.*%.tmp$") then return open_file(path, mode) end
    return { write = function() return true end, close = function() return nil, "No space left on device" end }
end
step = sync:fetch_more()
while step.ok and not step.done do step = sync:fetch_more(step) end
check("a full Kindle is said, and no half picture is kept", not step.ok and step.error == "storage" and not pictures():find("tmp"))
io.open = open_file
sync:sync()
fetch_all()
local new = pictures()
check("a replaced picture is fetched again, and the old one goes", new ~= old and new:match("^%S+\n$") ~= nil
    and read(AnkiSync.DIR .. "/media/" .. new:sub(1, -2)):sub(-3) == "new")
write(AnkiSync.DIR .. "/media/" .. new:sub(1, -2), "")
sync:sync()
fetch_all()
check("so is one a power cut emptied", #read(AnkiSync.DIR .. "/media/" .. new:sub(1, -2)) > 0)

sync:disconnect()
check("disconnecting removes all of it", #sync:list() == 0 and read(AnkiSync.DIR .. "/cards-1.idx") == nil
    and read(AnkiSync.DIR .. "/cards-1.jsonl") == nil)
H.finish()
