#!/usr/bin/env lua
-- Importing a newer version of a pack: progress follows the cards.
--   lua run_pack_update.lua <scratch-dir>
-- Runs store.lua on real files, with /mnt/us moved to the scratch dir and
-- lfs done by the shell. Exits 0 and prints ALL OK when every check passes.

io.stdout:setvbuf("line")

local scratch = arg[1] or error("usage: run_pack_update.lua <scratch-dir>")
local root = (arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. root .. "/tests/lua_harness/?.lua;" .. package.path

local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end

local us = scratch .. "/us"
local function moved(path) return (path:gsub("/mnt/us", us)) end
local function quote(value) return "'" .. moved(value):gsub("'", "'\\''") .. "'" end
local real = { open = io.open, rename = os.rename, remove = os.remove, execute = os.execute }
local function shell(command) local status = real.execute(command) return status == true or status == 0 end
local refuse
io.open = function(path, mode)
    if refuse and mode == "wb" and path:find(refuse, 1, true) then return nil, "No space left on device" end
    return real.open(moved(path), mode)
end
os.rename = function(from, to) return real.rename(moved(from), moved(to)) end
os.remove = function(path) return real.remove(moved(path)) end
os.execute = function(command) return real.execute(moved(command)) end

package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function(path, key)
            local mode = shell("test -d " .. quote(path)) and "directory" or shell("test -f " .. quote(path)) and "file" or nil
            return key == "mode" and mode or nil
        end,
        mkdir = function(path) return shell("mkdir -p " .. quote(path)) end,
        rmdir = function(path) return shell("rmdir " .. quote(path)) end,
        dir = function(path)
            local handle, names, index = io.popen("ls -a " .. quote(path)), {}, 0
            for line in handle:lines() do table.insert(names, line) end
            handle:close()
            return function() index = index + 1 return names[index] end
        end,
    }
end
package.preload["json"] = function() return require("json_min") end
package.preload["datastorage"] = function()
    return { getDataDir = function() return scratch .. "/data" end, getSettingsDir = function() return scratch end }
end
package.preload["luasettings"] = function() return {} end
for _, name in ipairs({ "socket.http", "ltn12", "socket", "socketutil" }) do
    package.preload[name] = function() return {} end
end

local JSON = require("json")
local Store = require("store")
local saved = {}
-- What a restart would find: the settings as of the last flush.
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = copy(item) end
    return result
end
local disk = {}
local settings = {
    readSetting = function(_, key, default) if saved[key] ~= nil then return saved[key] end return default end,
    saveSetting = function(self, key, value) saved[key] = value return self end,
    flush = function() disk = copy(saved) end,
}
local store = Store:new(settings)
local function restart()
    saved = copy(disk)
    store = Store:new(settings)
end
local library = "/mnt/us/kindle-anki/packs"

local function exists(path) return shell("test -e " .. quote(path)) end
local function put(path, text)
    shell("mkdir -p " .. quote(path:match("^(.*)/")))
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

-- cards: { source id or nil, front, back }; ids are 1, 2, 3 … as converted.
local function write_pack(folder, title, cards, image)
    local list = {}
    for index, card in ipairs(cards) do
        table.insert(list, { id = index, deck_id = 1, type = "short_answer", source_card_id = card[1] or nil,
            front = card[2], back = card[3] })
    end
    local stem = "/mnt/us/new/" .. folder .. "/demo"
    put(stem .. ".kindle-anki.json", JSON.encode({ format = "kindle-anki", version = 1, title = title,
        media_dir = "demo.kindle-anki.media", decks = { { id = 1, name = "One" } }, cards = list }))
    put(stem .. ".kindle-anki.media/a.png", image)
    return stem .. ".kindle-anki.json"
end
local function only_pack()
    local packs = store:list()
    return #packs == 1 and packs[1] or nil
end
local function by_front(pack, front)
    for _, card in ipairs(pack.cards) do if card.front == front then return card end end
end

local A, B, C, D = 1766480000001, 1766480000002, 1766480000003, 1766480000004
local first = store:import_from_path(write_pack("one", "Demo", {
    { A, "qa", "a" }, { B, "qb", 'say "media_dir": "x"' }, { C, "qc", "c" } }, "old image"))
check("a first import is a plain import", first ~= nil and first._path == library .. "/demo.kindle-anki.json")
store:set_daily_new(first, 30)
store:record_review(first, first.cards[2], "easy")
store:record_review(first, first.cards[3], "again")
store:toggle_star(first, first.cards[3])
store:save_ai_history(first, first.cards[3], { { role = "user", content = "why c" } })

-- A new first card shifts every id; one text was edited.
local next_version = write_pack("two", "Demo", {
    { D, "qd", "d" }, { A, "qa", "a" }, { B, "qb edited", 'say "media_dir": "x"' }, { C, "qc", "c" } }, "new image")

refuse = "demo.r2.kindle-anki.json"
local failed, err = store:import_from_path(next_version)
check("a full disk is reported", failed == nil and tostring(err):find("No space", 1, true) ~= nil)
local current = only_pack()
check("and the old version is untouched", current ~= nil and #current.cards == 3
    and store:card_state(current, current.cards[2]).last_rating == "easy"
    and not exists(library .. "/demo.r2.kindle-anki.media"))
refuse = nil

local pack, _, existing, update = store:import_from_path(next_version)
check("the update is counted", pack ~= nil and not existing and update and update.kept == 3 and update.added == 1
    and update.removed == 0)
current = only_pack()
check("only the new version is listed", current ~= nil and #current.cards == 4)
check("progress follows the card, not its number",
    store:card_state(current, by_front(current, "qb edited")).last_rating == "easy"
    and store:card_state(current, by_front(current, "qc")).lapses == 1
    and Store.Schedule.is_new(store:card_state(current, by_front(current, "qa")))
    and Store.Schedule.is_new(store:card_state(current, by_front(current, "qd"))))
check("the star follows", store:is_starred(current, by_front(current, "qc")))
check("AI chats follow", (store:load_ai_history(current, by_front(current, "qc"))[1] or {}).content == "why c")
check("the daily number and today's count stay", store:daily_new_for(current) == 30
    and store:day_stats(current).new_done == 2)
check("the images are the new ones", current.media_dir == "demo.r2.kindle-anki.media"
    and exists(library .. "/demo.r2.kindle-anki.media/a.png"))
check("card text that looks like a setting is unharmed", by_front(current, "qb edited").back == 'say "media_dir": "x"')
check("the old files and progress are gone", not exists(library .. "/demo.kindle-anki.json")
    and not exists(library .. "/demo.kindle-anki.media") and saved.progress[library .. "/demo.kindle-anki.json"] == nil)

-- A version without some cards: nothing changes until it is confirmed.
local smaller = write_pack("three", "Demo", { { C, "qc", "c" }, { B, "qb edited", "b" } }, "third image")
local kept, _, kept_existing, question = store:import_from_path(smaller)
check("losing cards needs a yes", kept ~= nil and kept_existing and question and question.confirm and question.removed == 2)
check("and nothing changed so far", #only_pack().cards == 4)
pack, _, existing, update = store:import_from_path(smaller, { allow_removal = true })
current = only_pack()
check("after a yes it is replaced", current ~= nil and #current.cards == 2 and not existing and update.removed == 2)
check("with the progress of what is left", store:card_state(current, by_front(current, "qc")).lapses == 1
    and store:is_starred(current, by_front(current, "qc")))

-- The same name on another deck is not a new version.
local other = write_pack("four", "Demo", { { 1766480009999, "zz", "z" } }, "x")
local refused, _, refused_existing, no_update = store:import_from_path(other, { allow_removal = true })
check("another deck never replaces this one", refused ~= nil and refused_existing and no_update == nil
    and #only_pack().cards == 2)

-- Cards added to Anki anew have new ids but the same text.
local anew = write_pack("five", "Demo", { { 1766490000001, "qb edited", "b" }, { 1766490000002, "qc", "c" } }, "x")
pack = store:import_from_path(anew)
check("the same text keeps its progress under a new id",
    pack ~= nil and store:card_state(pack, by_front(pack, "qc")).lapses == 1)

-- A question that is nothing but a picture is told apart by the picture.
local function delete_all() for _, item in ipairs(store:list()) do assert(store:delete_pack(item)) end end
local function picture_pack(folder, id, picture)
    local path = write_pack(folder, "Atlas", { { id, "", "river" } }, "x")
    local file = io.open(path, "rb")
    local text = file:read("*a")
    file:close()
    put(path, (text:gsub('"front":""', '"front":"","front_images":[{"name":"' .. picture .. '","width":8,"height":8}]')))
    return path
end
delete_all()
pack = store:import_from_path(picture_pack("six", 21, "nile.png"))
store:record_review(pack, pack.cards[1], "easy")
store:stop_card(pack, pack.cards[1], true)
local other_picture, _, _, no_match = store:import_from_path(picture_pack("seven", 22, "rhine.png"))
check("another picture is another question", no_match == nil and other_picture._path == pack._path)
pack, _, _, update = store:import_from_path(picture_pack("eight", 23, "nile.png"))
check("the same picture is the same one", update and update.kept == 1 and store:card_state(pack, pack.cards[1]).stopped)

-- Power cuts and files that cannot be removed.
local remove, rename = os.remove, os.rename
local function studied()
    delete_all()
    local item = store:import_from_path(write_pack("nine", "Demo", { { A, "original", "a" } }, "old"))
    store:record_review(item, item.cards[1], "easy")
    store:save_ai_history(item, item.cards[1], { { role = "user", content = "chat" } })
    store:flush_progress()
    return item
end
local edited = write_pack("ten", "Demo", { { D, "new one", "d" }, { A, "edited", "a" } }, "new")
local function cut_during_update(stop)
    stop()
    local ok = pcall(function() store:import_from_path(edited) end)
    os.remove, os.rename = remove, rename
    restart()
    return not ok
end
local function whole_version(front, count)
    local item = only_pack()
    local card = item and #item.cards == count and by_front(item, front)
    return card and store:card_state(item, card).last_rating == "easy"
        and (store:load_ai_history(item, card)[1] or {}).content == "chat"
        and exists(library .. "/" .. item.media_dir .. "/a.png") and not saved.pack_update
end
local old = studied()
check("power cut before the old version is removed", cut_during_update(function()
    os.remove = function(path) if path == old._path then error("power cut") end return remove(path) end
end) and whole_version("edited", 2) and not exists(old._path))
old = studied()
check("power cut while the chats move", cut_during_update(function()
    os.rename = function(from, to) if from:find("/ai/", 1, true) and to:find("/2.json", 1, true) then error("power cut") end return rename(from, to) end
end) and whole_version("edited", 2))
old = studied()
check("power cut once the new files are there", cut_during_update(function()
    os.rename = function(from, to)
        rename(from, to)
        if to:find(".r2.kindle-anki.json", 1, true) then error("power cut") end
        return true
    end
end) and whole_version("original", 1) and not exists(library .. "/demo.r2.kindle-anki.media"))
old = studied()
os.remove = function(path) if path == old._path then return nil, "I/O error" end return remove(path) end
store:import_from_path(edited)
check("an old file that stays is not listed again", only_pack() ~= nil and #only_pack().cards == 2)
check("nor does another update lose track of it", store:import_from_path(write_pack("eleven", "Demo",
    { { A, "third", "a" }, { D, "new one", "d" } }, "x")) == nil)
os.remove = remove
check("and goes as soon as it can", whole_version("edited", 2) and not exists(old._path))

old = studied()
os.remove = function(path) if path == old._path then return nil, "I/O error" end return remove(path) end
local gone, why = store:delete_pack(old)
os.remove = remove
restart()
check("a pack that cannot be deleted keeps everything", gone == nil and why == "I/O error" and whole_version("original", 1))
store:delete_pack(only_pack())
restart()
pack = store:import_from_path(write_pack("twelve", "Demo", { { B, "unrelated", "b" } }, "x"))
check("after a deletion and a power cut, the name starts afresh",
    Store.Schedule.is_new(store:card_state(pack, pack.cards[1])))

-- The new version is damaged by the power cut, the old one is still there.
old = studied()
os.rename = function(from, to) if from:find("/ai/", 1, true) then error("power cut") end return rename(from, to) end
check("the update stops while the chats move", not pcall(function() store:import_from_path(edited) end))
os.rename = rename
restart()
put(saved.pack_update.new, '{"title":"Demo",')
check("a damaged new version goes back to the old one", whole_version("original", 1) and exists(old._path)
    and not exists(library .. "/demo.r2.kindle-anki.json"))
-- A chat that cannot be moved is not deleted with the old version.
old = studied()
os.rename = function(from, to) if from:find("/ai/", 1, true) then return nil, "I/O error" end return rename(from, to) end
store:import_from_path(edited)
os.rename = rename
restart()
check("a chat that could not be moved comes later", whole_version("edited", 2) and not exists(old._path))

-- The file of a pack is damaged; its progress and chats are left.
local function damaged()
    delete_all()
    local item = store:import_from_path(write_pack("thirteen", "Demo", { { A, "qa", "a" }, { B, "qb", "b" } }, "x"))
    store:record_review(item, item.cards[1], "easy")
    store:save_ai_history(item, item.cards[1], { { role = "user", content = "about A" } })
    store:flush_progress()
    put(item._path, '{"title":"Demo",')
    restart()
    return item, #store:list() == 0
end
local broken, unlisted = damaged()
pack = store:import_from_path(write_pack("fourteen", "Demo", { { B, "qb", "b" }, { A, "qa", "a" } }, "x"))
check("other cards under the same numbers do not get its progress", unlisted and pack._path ~= broken._path
    and Store.Schedule.is_new(store:card_state(pack, pack.cards[1])) and #store:load_ai_history(pack, pack.cards[1]) == 0
    and saved.progress[broken._path].cards["1"].last_rating == "easy")
delete_all()
store:import_from_path(write_pack("fifteen", "Demo", { { A, "qa", "a" }, { B, "qb", "b" } }, "x"))
restart()
pack = only_pack()
check("the same file again brings it back", pack._path == broken._path
    and store:card_state(pack, pack.cards[1]).last_rating == "easy"
    and store:load_ai_history(pack, pack.cards[1])[1].content == "about A")

-- Chinese names leave nothing of themselves in a folder name.
delete_all()
local function named(name, front)
    local source = write_pack(name, name, { { false, front, "x" } }, "x")
    local path = library .. "/" .. name .. ".kindle-anki.json"
    os.rename(source, path)
    return path
end
local function find(title) for _, item in ipairs(store:list()) do if item.title == title then return item end end end
named("法语", "bonjour")
named("英语", "hello")
local french, english = find("法语"), find("英语")
store:save_ai_history(french, french.cards[1], { { role = "user", content = "French" } })
check("one pack's chat is not the other's", #store:load_ai_history(english, english.cards[1]) == 0)
store:save_ai_history(english, english.cards[1], { { role = "user", content = "English" } })
store:delete_pack(english)
check("nor deleted with it", store:load_ai_history(french, french.cards[1])[1].content == "French")

-- Chats from before: kept under the bare name.
store:delete_pack(french)
named("法语", "bonjour")
local before = "/mnt/us/kindle-anki/ai/_.kindle-anki/1.json"
local function earlier_version()
    put(before, '{"messages":[{"role":"user","content":"earlier"}]}')
    saved.ai_folders = nil
    store = Store:new(settings)
end
earlier_version()
french = find("法语")
check("chats of the only pack it can be are kept", store:load_ai_history(french, french.cards[1])[1].content == "earlier"
    and not exists(before))
store:clear_ai_history(french, french.cards[1])
named("英语", "hello")
earlier_version()
french = find("法语")
check("those of either of two are left alone", #store:load_ai_history(french, french.cards[1]) == 0 and exists(before))

if failures > 0 then
    print(failures .. " FAILED")
    os.exit(1)
end
print("ALL OK")
