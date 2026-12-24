#!/usr/bin/env lua
-- The Kindle's half of the Anki sync, with files and HTTP for real.
--   lua run_anki_sync.lua <empty dir>                      offline checks
--   lua run_anki_sync.lua <dir> <host:port> <code> <deck>  against the add-on
-- The second form is driven by tests/test_kindle_anki_addon.py, which then
-- looks at what arrived in Anki.
io.stdout:setvbuf("line")
local root = (arg[0]):match("^(.*)/tests/lua_harness/[^/]+$") or "."
local plugin = root .. "/plugin/kindleanki.koplugin"
package.path = plugin .. "/?.lua;" .. root .. "/tests/lua_harness/?.lua;" .. package.path
local work, host, code, deck_id = arg[1], arg[2], arg[3], arg[4]

local H = require("sync_harness")(work)
local JSON, Store, AnkiSync, settings, sync = H.JSON, H.Store, H.AnkiSync, H.settings, H.sync
local check, write, read, finish = H.check, H.write, H.read, H.finish

if not host then
    -- A deck as the add-on sends it, without any network.
    os.execute("mkdir -p '" .. AnkiSync.DIR .. "/media'")
    local function buttons(a, h, g, e) return { { secs = a, label = "1分" }, { secs = h, label = "h" }, { secs = g, label = "g" }, { secs = e, label = "e" } } end
    local function card(id, extra)
        local item = { id = tostring(id), type = "short_answer", front = "q" .. id, back = "a", base = "0",
            day = 0, due_at = 0, buttons = buttons(60, 360, 600, 4 * 86400) }
        for key, value in pairs(extra or {}) do item[key] = value end
        return item
    end
    local deck = { id = "7", name = "Exam", snapshot = "s1", day_end = os.time() + 3600, synced = os.time(), cards = {
        card(1798028708601), card(1798028708602, { buttons = buttons(600, 5 * 86400, 9 * 86400, 20 * 86400) }),
        card(1798028708603, { day = 1 }), card(1798028708604, { due_at = os.time() + 7200 }),
    } }
    local path = AnkiSync.DIR .. "/deck-7.json"
    write(path, JSON.encode(deck))
    write(AnkiSync.DIR .. "/deck-8.json", '{"id":"8","name":"broken","cards":[{"id":"x"}]}')
    write(AnkiSync.DIR .. "/deck-9.json", "{cut")

    local packs = sync:list()
    check("a damaged deck file is left out, not a crash", #packs == 1 and packs[1].title == "Exam")
    local pack = packs[1]
    local cards = sync:build_session(pack)
    check("today holds neither tomorrow's nor the later learning card", #cards == 2 and cards[1].front == "q1798028708601")
    check("Anki's labels are shown", sync:button_label(pack, cards[1], "again") == "1分")
    check("Again brings the card back this round", sync:record_review(pack, cards[1], "again", { took_ms = 2500 }) == "again")
    check("no stale label on the second look", sync:button_label(pack, cards[1], "good") == nil)
    check("Good then finishes it", sync:record_review(pack, cards[1], "good") == true)
    check("a long interval finishes a card at once", sync:record_review(pack, cards[2], "good") == true)
    check("three reviews wait to be sent", sync:pending_count() == 3)
    local _, uid = sync:record_review(pack, cards[2], "again")
    check("undo takes back that review only", sync:undo_review(pack, cards[2], uid) == true and sync:pending_count() == 3)
    check("and the card is finished as before", #sync:build_session(pack) == 0)
    check("a review no longer here cannot be undone", sync:undo_review(pack, cards[2], uid) == nil)
    local first = sync:outbox()[1]
    check("a review keeps exact ids and time", first.card == "1798028708601" and first.at:match("^%d%d%d%d%d%d%d%d%d%d%d%d%d$") ~= nil
        and first.base == "0" and first.rating == 1 and first.took == 2500)

    -- "Never show this card again" travels like a review, and can be taken back.
    local other_path = AnkiSync.DIR .. "/deck-6.json"
    write(other_path, (JSON.encode(deck):gsub('"7"', '"6"'):gsub('"17980287086', '"27980287086')))
    local function deck_six()
        for _, item in ipairs(sync:list()) do if item._path:find("deck-6", 1, true) then return item end end
    end
    local stopping = deck_six()
    local stopped_card = sync:build_session(stopping)[1]
    local stop_uid = sync:stop_card(stopping, stopped_card)
    local entry = sync:outbox()[4]
    check("a stopped card waits to be told to Anki", entry.uid == stop_uid and entry.action == "suspend"
        and entry.rating == nil and entry.card == stopped_card.anki_id)
    check("and is not shown again", #sync:build_session(stopping) == 1)
    stopping = deck_six()
    check("nor after a restart", #sync:build_session(stopping) == 1)
    check("undo brings it back", sync:undo_review(stopping, stopped_card, stop_uid) == true
        and #sync:build_session(stopping) == 2 and sync:pending_count() == 3)
    os.remove(other_path)

    -- KOReader restarts: everything comes back from the files.
    pack = AnkiSync:new(settings, Store.validate_pack):list()[1]
    check("progress survives a restart", #sync:build_session(pack) == 0)
    deck.day_end = os.time() - 60
    write(path, JSON.encode(deck))
    pack = sync:list()[1]
    check("tomorrow's cards open tomorrow, offline", #sync:build_session(pack) == 1 and sync:build_session(pack)[1].day == 1)

    -- Power loss in the middle of a line.
    local file = io.open(AnkiSync.DIR .. "/outbox.jsonl", "ab") file:write('{"uid":"cut') file:close()
    check("a line cut short is ignored", sync:pending_count() == 3)
    check("and does not spoil the next review", sync:record_review(pack, sync:build_session(pack)[1], "easy") == true
        and sync:pending_count() == 4)
    local entries = sync:outbox()
    sync:remove_answered({ { uid = entries[1].uid }, { uid = entries[3].uid } })
    local left = sync:outbox()
    -- The deck a sync brings while a review is still waiting: the card stays away.
    local again = { id = "7", name = "Exam", snapshot = "s2", day_end = os.time() + 3600, synced = os.time(), cards = {
        { id = left[1].card, base = "0", day = 0, due_at = 0, type = "short_answer", front = "q", back = "a" },
        { id = "999", base = "0", day = 0, due_at = 0, type = "short_answer", front = "q", back = "a" },
    } }
    local first_deck = read(AnkiSync.DIR .. "/deck-7.json")
    write(AnkiSync.DIR .. "/deck-7.json", JSON.encode(again))
    local session = sync:build_session(sync:list()[1])
    check("a card whose review is still waiting is not shown again", #session == 1 and session[1].anki_id == "999")
    write(AnkiSync.DIR .. "/deck-7.json", first_deck)
    check("only answered reviews leave the outbox", #left == 2 and left[1].uid == entries[2].uid and left[2].uid == entries[4].uid)

    settings.data.anki_sync = { host = "127.0.0.1:1", token = "t", collection = "c", decks = { "7" } }
    local before = read(AnkiSync.DIR .. "/outbox.jsonl")
    local result = sync:sync()
    check("no Anki: an error, and nothing is lost", result.ok == false and result.error == "unreachable"
        and read(AnkiSync.DIR .. "/outbox.jsonl") == before and #sync:list() == 1)
    AnkiSync.DIR = "/proc/kindle-anki"
    local saved, err = sync:record_review(pack, pack.cards[1], "good")
    check("a review that cannot be written is reported", saved == nil and err ~= nil)
    AnkiSync.DIR = work .. "/sync"
    sync:disconnect()
    check("disconnect removes decks and settings", not sync:is_paired() and sync:pending_count() == 0 and #sync:list() == 0)
    local _, bad = sync:pair("not an address", "1")
    check("a bad address is caught early", bad == "bad_address")

    -- Two whole decks below one parent, whose limit holds for both.
    local fields = { "id", "v", "kind", "due", "ivl", "s", "d", "ease", "left", "lapses", "seen", "base", "note",
        "group", "held" }
    local function whole(id, first_card)
        local function options(deck, parent, above, new)
            return { deck = deck, parent = parent, above = above, new_limit = new, new_limit_today = new, new_done = 0,
                review_limit = 100, review_limit_today = 100, review_done = 0, learn = { 60 }, relearn = { 600 },
                graduate = 1, easy_days = 4, ease = 2.5, hard = 1.2, easy = 1.3, factor = 1, max = 36500 }
        end
        local rows = {}
        for index = 0, 3 do
            rows[index + 1] = { tostring(first_card + index), "note1-code1", 0, index, 0, 0, 0, 0, 0, 0, 0, "0",
                first_card + index, 0, 0 }
        end
        return "s1\n" .. JSON.encode({ id = id, name = "Deck " .. id, all = true, day_end = os.time() + 3600,
            synced = os.time(), fields = fields, cards = rows,
            groups = { options(id, 1, false, 10), options("1", -1, true, 2) } })
    end
    write(AnkiSync.DIR .. "/all-2.json", whole("2", 20))
    write(AnkiSync.DIR .. "/all-3.json", whole("3", 30))
    local texts = {}
    for id = 20, 33 do
        table.insert(texts, { id = tostring(id), v = "note1-code1", card = { type = "short_answer", front = "q", back = "a" } })
    end
    sync:card_store():add(texts)
    local function today(index) return sync:summary(sync:list()[index]).today end
    check("each may show what the parent allows", today(1) == 2 and today(2) == 2)
    local below = sync:list()[1]
    local _, spent_uid = sync:record_review(below, sync:build_session(below)[1], "easy")
    check("a new card of one leaves fewer for the other", today(1) == 1 and today(2) == 1)
    sync:undo_review(below, { anki_id = "20" }, spent_uid)
    check("and undo gives it back", today(1) == 2 and today(2) == 2)

    -- Texts and versions: the note's part and that of our own converter.
    local store = sync:card_store()
    check("a text from before an edit is not shown", store:usable("20", "note2-code1") == nil)
    check("one from before an update of the add-on still is", store:usable("20", "note1-code2") == true
        and not store:is_current("20", "note1-code2", "0"))
    store:add({ { id = "20", v = "note1-code1~5", card = texts[1].card }, { id = "21", v = "note1-code1", skip = "sound" } })
    check("so is one that lacks a picture", store:usable("20", "note1-code1") == true)
    check("a card no screen can show stays out until it is edited", store:usable("21", "note1-code2") == false
        and store:usable("21", "note2-code2") == nil)

    -- Paired with another Anki: nothing of the first may be answered into it.
    settings.data.anki_sync = { host = "h:1", token = "t", collection = "first", decks = { "2" } }
    local http, collection = require("socket.http"), "first"
    local real_request = http.request
    http.request = function(options)
        options.sink(JSON.encode({ token = "new", collection = collection, decks = { { id = "9", name = "Other" } } }))
        return 1, 200
    end
    check("pairing with the same Anki again keeps the decks", sync:pair("h:1", "1") and #sync:list() == 2
        and #sync:chosen_decks() == 1)
    collection = "second"
    check("pairing with another removes them", sync:pair("h:1", "1") and #sync:list() == 0
        and #sync:chosen_decks() == 0 and read(AnkiSync.DIR .. "/cards-1.idx") == nil
        and sync:config().collection == "second")

    -- A computer that sleeps stays silent: known in seconds, not after the
    -- minutes a sync may take.
    local socketutil, waits, asked = require("socketutil"), {}, {}
    local real_timeout = socketutil.set_timeout
    socketutil.set_timeout = function(_, seconds) table.insert(waits, seconds) end
    http.request = function(options)
        table.insert(asked, options.url:match("/v1/.*"))
        return nil, "timeout"
    end
    local silent = sync:sync()
    check("a silent computer is given up soon", silent.error == "unreachable" and #asked == 1
        and asked[1] == "/v1/info" and waits[1] <= 15)

    -- The list in Anki tells this Kindle from another model.
    local real_device, sent_name = package.loaded["device"], nil
    http.request = function(options)
        if options.source then sent_name = JSON.decode(options.source()).name end
        options.sink(JSON.encode({ token = "new", collection = collection, decks = { { id = "9", name = "Other" } } }))
        return 1, 200
    end
    for model, name in pairs({ KindlePaperWhite5 = "Kindle Paperwhite 5", KindleOasis3 = "Kindle Oasis 3",
            KindleBasic = "Kindle Basic", KindleColorSoft = "Kindle Colorsoft", Kindle4 = "Kindle 4" }) do
        package.loaded["device"] = { model = model }
        sync:pair("h:1", "1")
        check(model .. " has a readable name", sent_name == name)
    end
    package.loaded["device"] = {}
    sync:pair("h:1", "1")
    check("an unknown device is a Kindle", sent_name == "Kindle")
    package.loaded["device"], socketutil.set_timeout, http.request = real_device, real_timeout, real_request

    -- A sync fetches the texts in a process of its own. This one must see that
    -- the file is another, even when it is exactly as long as the removed one.
    local CardStore = require("cardstore")
    local function fetched_elsewhere(ids)
        local cards = {}
        for _, id in ipairs(ids) do table.insert(cards, { id = id, v = "note-code", card = { front = id } }) end
        CardStore:new(AnkiSync.DIR):add(cards)
    end
    local function front(id) return (sync:card_store():read(id) or {}).front end
    fetched_elsewhere({ "40", "41" })
    local before_removal = front("40")
    sync:remove_decks()
    fetched_elsewhere({ "41", "40" })
    check("no text of a removed deck stands for a new one", before_removal == "40" and front("40") == "40"
        and front("41") == "41")
    finish()
end

-- Against the real add-on, with the next days' cards only, as from the phone --
AnkiSync.FULL = false
local _, wrong = sync:pair(host, "000000x")
check("a wrong code is named as such", wrong == "wrong_code")
local decks = sync:pair("http://" .. host .. "/", code)
check("paired and got the deck list", type(decks) == "table" and decks[1].name == "Exam" and sync:is_paired())
local port = host:match(":(%d+)$")
local token = sync:config().token
local _, unreachable = sync:change_address("127.0.0.1:9")
check("a wrong new address changes nothing", unreachable == "unreachable" and sync:config().host == host)
check("a new address needs no new code", type(sync:change_address("localhost:" .. port)) == "table"
    and sync:config().host == "localhost:" .. port and sync:config().token == token)
sync:change_address(host)
sync:set_chosen_decks({ deck_id })
local first = sync:sync()
check("first sync brings the cards", first.ok and first.cards == 4 and first.images_failed == 0 and first.ankiweb == "ok")
local pack = sync:list()[1]
local by_front = {}
for _, card in ipairs(pack.cards) do by_front[card.front] = card end
check("text arrives intact", by_front["法国首都 \"引号\" \\ 反斜杠"] ~= nil)
local picture = by_front["图"].front_images[1]
check("the image is on the Kindle", (read(AnkiSync.DIR .. "/media/" .. picture.name) or ""):sub(2, 4) == "PNG")

-- Offline: study, with one card answered twice.
check("Again returns", sync:record_review(pack, by_front["图"], "again") == "again")
sync:record_review(pack, by_front["图"], "good")
sync:record_review(pack, by_front["due"], "good", { took_ms = 3000 })
sync:record_review(pack, by_front["phone"], "good")
local sent = read(AnkiSync.DIR .. "/outbox.jsonl")

local second = sync:sync()
check("reviews were answered for", second.ok and second.results.applied == 3 and second.results.reviewed_elsewhere == 1)
check("outbox is empty and studied cards are gone", sync:pending_count() == 0 and #sync:build_session(sync:list()[1]) <= 2)

-- The reply got lost last time: the same reviews are sent again.
write(AnkiSync.DIR .. "/outbox.jsonl", sent)
local third = sync:sync()
check("a resend is recognised", third.ok and third.results.duplicate == 3
    and third.results.reviewed_elsewhere == 1 and third.results.applied == nil)

write(AnkiSync.DIR .. "/media/old.png", "x")
sync:set_chosen_decks({})
local fourth = sync:sync()
check("decks no longer chosen and old images are removed", fourth.ok and #sync:list() == 0
    and read(AnkiSync.DIR .. "/media/old.png") == nil)
finish()
