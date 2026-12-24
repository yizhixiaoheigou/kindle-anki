#!/usr/bin/env lua
-- The Kindle syncing by itself: ankisync.lua and ankiengine.lua with the real
-- engine, against Anki's own sync server.
--   lua run_anki_direct.lua <dir> <engine program> <server> <deck>
-- Driven by tests/test_kindle_engine.py, which then looks at the server.
io.stdout:setvbuf("line")
local root = (arg[0]):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. root .. "/tests/lua_harness/?.lua;" .. package.path
local work, program, server, deck_id = arg[1], arg[2], arg[3], arg[4]
local H = require("sync_harness")(work)
local sync, check, read = H.sync, H.check, H.read
local AnkiEngine = require("ankiengine")
AnkiEngine.PROGRAM, AnkiEngine.DIR = program, work .. "/ankiweb"
AnkiEngine.PORT = tonumber(arg[5])
local engine = AnkiEngine:new()

local function log_in(user, password)
    local token = assert(engine:start())
    local result = sync:request_login(engine:address(), token, server, user, password)
    engine:stop()
    return result
end
local function sync_all()
    sync:use_engine(engine:address(), assert(engine:start()))
    local result = sync:sync()
    local progress
    while result.ok and not (progress and progress.done) do
        progress = sync:fetch_more(progress)
        assert(progress.ok, progress.error)
    end
    engine:stop()
    return result, progress
end

check("the program is found", engine:is_installed())
local refused = log_in("me", "wrong")
check("a wrong password is refused", not refused.ok and refused.error == "login_failed")
local result = log_in("me", "secret")
check("a login brings the decks", result.ok and result.decks[1].name == "Exam")
sync:finish_login(result, engine:address(), server, "me")
check("and is remembered", sync:is_paired() and sync:is_direct() and H.settings.data.anki_sync.password == nil)
sync:set_chosen_decks({ deck_id })
local first, fetched = sync_all()
check("all cards arrive", first.ok and first.whole and first.cards == 3 and fetched.skipped == 0 and fetched.images_failed == 0)
local pack = sync:list()[1]
local cards = {}
for _, card in ipairs(sync:build_session(pack)) do cards[card.front] = card end
check("with their pictures", (read(work .. "/sync/media/" .. cards["图"].front_images[1].name) or ""):sub(2, 4) == "PNG")
sync:record_review(pack, cards["due"], "good")
sync:record_review(pack, cards["new"], "easy")
check("another account has to wait for these", not sync:may_log_in(server, "you") and sync:may_log_in(server, "me"))
local second = sync_all()
check("the reviews go to the server", second.ok and second.results.applied == 2 and second.ankiweb == "ok"
    and sync:pending_count() == 0)
local left = {}
for _, card in ipairs(sync:build_session(sync:list()[1])) do table.insert(left, card.front) end
check("and what is done is done", table.concat(left) == "图")
check("nothing keeps running", (read(work .. "/ankiweb/engine.pid")) == nil)
sync:disconnect()
engine:wipe()
check("disconnecting leaves nothing", read(work .. "/ankiweb/ledger.db") == nil and read(work .. "/ankiweb/collection.anki2") == nil)
H.finish()
