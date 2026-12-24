-- Study decks served by the Kindle Anki Sync add-on inside the owner's Anki.
--
-- From Anki on a computer or NAS come all cards of a deck with their schedule,
-- and the Kindle works out by itself what is due (ankideck.lua) for as long as
-- it is offline. The phone app can only send the cards of the next days, with
-- what each button would do. Either way every review is handed back at the
-- next sync, and Anki's own result then replaces the one from here.
-- Protocol: docs/SYNC_PROTOCOL.md.
--
-- On disk, under DIR:
--   all-<id>.json    a whole deck: a line naming the sync, then all schedules
--   cards-<n>.*      the texts of its cards (cardstore.lua)
--   deck-<id>.json   the next days of a deck, from the phone
--   outbox.jsonl     one line per review, appended at once; a line goes away
--                    only after Anki has answered for it
--   media/           images, named by content
local AnkiDeck = require("ankideck")
local AnkiSchedule = require("ankischedule")
local CardStore = require("cardstore")
local FastJSON = require("fastjson")
local JSON = require("json")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")

local AnkiSync = {}
AnkiSync.__index = AnkiSync

AnkiSync.DIR = "/mnt/us/kindle-anki/sync"
AnkiSync.DEFAULT_PORT = 8768
AnkiSync.PROTOCOL = 1
-- Ask for whole decks. The phone app cannot, and sends AHEAD_DAYS instead.
AnkiSync.FULL = true
AnkiSync.AHEAD_DAYS = 2
AnkiSync.MAX_IMAGE_BYTES = 8 * 1024 * 1024
AnkiSync.CARDS_PER_REQUEST = 200
-- How long one step of fetching texts and images may take before the screen
-- hears how far it is.
AnkiSync.FETCH_SECONDS = 12
-- A Kindle that prepares the cards itself takes minutes for 200 of them. So ask
-- for a few first, then for as many as arrive in one step.
AnkiSync.FIRST_CARDS, AnkiSync.FEWEST_CARDS = 50, 20

local DAY = 86400
-- Like Anki, show a card a little early rather than make the reader wait.
local LEARN_AHEAD_SECONDS = 20 * 60
local RATING_NUMBERS = { again = 1, hard = 2, good = 3, easy = 4 }

local function read_file(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local contents = file:read("*a")
    file:close()
    return contents
end

-- Write beside the target and rename, so a crash or a cancelled sync leaves
-- either the old file or the new one.
local function write_file(path, contents)
    local temporary = path .. ".tmp"
    local file, err = io.open(temporary, "wb")
    if not file then return nil, err end
    local ok, write_err = file:write(contents)
    local closed, close_err = file:close()
    if not ok or not closed then
        os.remove(temporary)
        return nil, write_err or close_err or "write failed"
    end
    local renamed, rename_err = os.rename(temporary, path)
    if not renamed then
        os.remove(temporary)
        return nil, rename_err
    end
    return true
end

local function ensure_directory(path)
    if lfs.attributes(path, "mode") == "directory" then return end
    local parent = path:match("^(.*)/[^/]+$")
    if parent and parent ~= "" then ensure_directory(parent) end
    lfs.mkdir(path)
end

local function files_in(directory)
    local names = {}
    if lfs.attributes(directory, "mode") ~= "directory" then return names end
    for name in lfs.dir(directory) do
        if name ~= "." and name ~= ".." then table.insert(names, name) end
    end
    table.sort(names)
    return names
end

local function now_ms()
    return math.floor(socket.gettime() * 1000)
end

local function new_uid()
    local random = io.open("/dev/urandom", "rb")
    if random then
        local bytes = random:read(9)
        random:close()
        if bytes and #bytes == 9 then
            return (bytes:gsub(".", function(char) return string.format("%02x", char:byte()) end))
        end
    end
    return string.format("%.0f-%d", now_ms(), math.random(1, 1000000000))
end

-- `settings` is the plugin's LuaSettings; `validate` is Store.validate_pack.
function AnkiSync:new(settings, validate)
    return setmetatable({ settings = settings, validate = validate }, self)
end

-- ----------------------------------------------------------------------
-- Settings
-- ----------------------------------------------------------------------

function AnkiSync:config()
    local saved = self.settings:readSetting("anki_sync", {})
    return type(saved) == "table" and saved or {}
end

function AnkiSync:save_config(config)
    self.settings:saveSetting("anki_sync", config):flush()
end

function AnkiSync:is_paired()
    local config = self:config()
    return type(config.host) == "string" and type(config.token) == "string"
end

function AnkiSync:chosen_decks()
    local decks = self:config().decks
    return type(decks) == "table" and decks or {}
end

function AnkiSync:set_chosen_decks(ids)
    local config = self:config()
    config.decks = ids
    self:save_config(config)
end

-- ----------------------------------------------------------------------
-- HTTP
-- ----------------------------------------------------------------------

local function base_url(host)
    host = tostring(host or ""):gsub("^%s+", ""):gsub("%s+$", "")
        :gsub("^https?://", ""):gsub("/.*$", "")
    if host == "" or host:find("[%s@?#]") then return nil end
    if not host:match(":%d+$") then host = host .. ":" .. AnkiSync.DEFAULT_PORT end
    return "http://" .. host, host
end

-- Where our own engine listens, once it was started (ankiengine.lua).
local engine_address

-- Returns the decoded reply, or nil plus an error code: one from the add-on
-- ("not_paired", "wrong_code", …), or "unreachable" / "bad_reply".
local function request(host, method, path, token, body)
    local url = base_url(host)
    if not url then return nil, "bad_address" end
    local headers = { ["Accept"] = "application/json" }
    local source
    if token then headers["Authorization"] = "Bearer " .. token end
    if body then
        local text = JSON.encode(body)
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#text)
        source = ltn12.source.string(text)
    end
    local chunks = {}
    -- Anki does its own online sync before it answers, which takes a while. It
    -- also saves every review to disk by itself: weeks of them add up on a NAS.
    local seconds = path == "/v1/sync" and 180 + #(body.reviews or {})
        or path == "/v1/cards" and 60 or path == "/v1/info" and 10 or 15
    -- Our own engine fetches from the internet, at first the whole collection.
    -- It notices by itself when the server stops answering.
    if host == engine_address then seconds = path == "/v1/decks" and 60 or 900 end
    socketutil:set_timeout(seconds, math.max(300, seconds + 120))
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url .. path, method = method, headers = headers,
            source = source, sink = ltn12.sink.table(chunks),
        })
    end)
    socketutil:reset_timeout()
    if not ok or type(code) ~= "number" then return nil, "unreachable" end
    local decoded, reply = pcall(FastJSON.decode, table.concat(chunks))
    if not decoded or type(reply) ~= "table" then return nil, "bad_reply" end
    if code ~= 200 then
        return nil, type(reply.error) == "string" and reply.error or "failed", reply.message
    end
    return reply
end

-- What the list of paired devices calls this one: "Kindle Paperwhite 5" says
-- more than "Kindle" to an owner of two.
local function device_name()
    local found, device = pcall(require, "device")
    local model = found and type(device) == "table" and device.model
    if type(model) ~= "string" or not model:find("^%a") then return "Kindle" end
    return (model:gsub("PaperWhite", "Paperwhite"):gsub("ColorSoft", "Colorsoft"):gsub("_", " ")
        :gsub("(%l)(%u)", "%1 %2"):gsub("(%a)(%d)", "%1 %2"))
end

function AnkiSync:pair(host, code)
    local url, address = base_url(host)
    if not url then return nil, "bad_address" end
    local reply, err = request(address, "POST", "/v1/pair", nil, { code = tostring(code or ""), name = device_name() })
    if not reply then return nil, err end
    if type(reply.token) ~= "string" then return nil, "bad_reply" end
    local listing, list_err = request(address, "GET", "/v1/decks", reply.token)
    if not listing or type(listing.decks) ~= "table" then return nil, list_err or "bad_reply" end
    local config = self:config()
    if config.collection ~= listing.collection then
        -- Unsent reviews belong to the Anki profile they came from.
        if self:has_unsent() then return nil, "unsent_reviews" end
        config.decks = {}
        -- Its cards must not be answered into the new one.
        self:remove_decks()
    end
    config.host, config.token, config.collection = address, reply.token, listing.collection
    config.direct, config.user, config.server, config.unsent = nil, nil, nil, nil
    self:save_config(config)
    return listing.decks
end

-- Without Anki on another machine: ankiengine.lua runs a program here that
-- logs in to AnkiWeb, or to a sync server of the owner's.
function AnkiSync:is_direct()
    return self:config().direct == true
end

-- The engine has a new token each time it is started.
function AnkiSync:use_engine(address, token)
    engine_address = address
    local config = self:config()
    config.host, config.token = address, token
    self:save_config(config)
end

-- Reviews that would be lost with this connection: still here, or entered by our
-- engine but not at the sync server yet.
function AnkiSync:has_unsent()
    return self:config().unsent == true or self:pending_count() > 0
end

-- Whether the engine has entered reviews that it could not send on yet.
function AnkiSync:note_unsent(unsent)
    local config = self:config()
    config.unsent = unsent or nil
    self:save_config(config)
end

-- Fetching texts and images has begun and is not through.
function AnkiSync:note_unfinished(unfinished)
    local config = self:config()
    config.unfinished = unfinished or nil
    self:save_config(config)
end

-- How many cards of the synced decks are on this Kindle. With `unfinished` and
-- all of them here, images are missing.
function AnkiSync:status()
    local status = { here = 0, total = 0, synced = 0 }
    for _, pack in ipairs(self:list()) do
        status.here = status.here + self:ready_count(pack)
        status.total = status.total + (pack.whole and #pack.rows or #pack.cards)
        status.synced = math.max(status.synced, pack.synced)
    end
    status.unfinished = self:config().unfinished == true
    return status
end

-- Reviews not handed back belong to the account they came from.
function AnkiSync:may_log_in(server, user)
    local config = self:config()
    return not self:has_unsent()
        or config.direct == true and config.user == user and (config.server or "") == (server or "")
end

-- Takes a while: the engine fetches the whole collection. Only asks, so it can
-- run in a subprocess; finish_login keeps the answer.
function AnkiSync:request_login(address, token, server, user, password)
    engine_address = address
    local reply, err, detail = request(address, "POST", "/v1/login", token,
        { server = server or "", user = user, password = password })
    if not reply then return { ok = false, error = err, detail = detail } end
    if type(reply.decks) ~= "table" then return { ok = false, error = "bad_reply" } end
    return { ok = true, decks = reply.decks, collection = reply.collection }
end

function AnkiSync:finish_login(result, address, server, user)
    local config = self:config()
    if config.collection ~= result.collection then
        config.decks = {}
        self:remove_decks()
    end
    config.host, config.token, config.collection = address, "", result.collection
    config.direct, config.user, config.server = true, user, server
    self:save_config(config)
    return result.decks
end

-- The same Anki at a new address: routers hand out new ones now and then.
-- The address is kept only when that Anki knows this Kindle's token.
function AnkiSync:change_address(host)
    local url, address = base_url(host)
    if not url then return nil, "bad_address" end
    local config = self:config()
    local reply, err = request(address, "GET", "/v1/decks", config.token)
    if not reply then return nil, err end
    if type(reply.decks) ~= "table" then return nil, "bad_reply" end
    if reply.collection ~= config.collection then return nil, "other_profile" end
    config.host = address
    self:save_config(config)
    return reply.decks
end

function AnkiSync:list_decks()
    local config = self:config()
    local reply, err = request(config.host, "GET", "/v1/decks", config.token)
    if not reply then return nil, err end
    if type(reply.decks) ~= "table" then return nil, "bad_reply" end
    if reply.collection ~= config.collection then return nil, "other_profile" end
    return reply.decks
end

function AnkiSync:remove_decks()
    for _, name in ipairs(files_in(self.DIR)) do
        if self.is_deck_file(name) then os.remove(self.DIR .. "/" .. name) end
    end
    self.whole = nil
    self:card_store():remove()
    self:clean_media({})
end

-- Forget the Anki, the downloaded cards, and any reviews not handed back.
function AnkiSync:disconnect()
    self.settings:delSetting("anki_sync"):flush()
    os.remove(self.DIR .. "/outbox.jsonl")
    self:remove_decks()
end

-- ----------------------------------------------------------------------
-- Reviews waiting to be handed back
-- ----------------------------------------------------------------------

function AnkiSync:outbox()
    local entries = {}
    for line in (read_file(self.DIR .. "/outbox.jsonl") or ""):gmatch("[^\n]+") do
        -- A line cut short by a crash is not a review; skip it.
        local ok, entry = pcall(JSON.decode, line)
        if ok and type(entry) == "table" and type(entry.uid) == "string" then
            table.insert(entries, entry)
        end
    end
    return entries
end

function AnkiSync:pending_count()
    return #self:outbox()
end

local function append_line(path, line)
    -- After a line cut short by a crash, start on a fresh one.
    local prefix = ""
    local before = io.open(path, "rb")
    if before then
        if before:seek("end", -1) and before:read(1) ~= "\n" then prefix = "\n" end
        before:close()
    end
    local file, err = io.open(path, "ab")
    if not file then return nil, err end
    local ok, write_err = file:write(prefix .. line .. "\n")
    local closed, close_err = file:close()
    if not ok or not closed then return nil, write_err or close_err or "write failed" end
    return true
end

function AnkiSync:remove_answered(results)
    local answered = {}
    for _, item in ipairs(results) do
        if type(item) == "table" and item.uid then answered[item.uid] = true end
    end
    local left = {}
    for _, entry in ipairs(self:outbox()) do
        if not answered[entry.uid] then table.insert(left, entry) end
    end
    return self:write_outbox(left)
end

function AnkiSync:write_outbox(entries)
    local lines = {}
    for _, entry in ipairs(entries) do table.insert(lines, JSON.encode(entry) .. "\n") end
    local path = self.DIR .. "/outbox.jsonl"
    if #lines == 0 then
        os.remove(path)
        return true
    end
    return write_file(path, table.concat(lines))
end

-- ----------------------------------------------------------------------
-- Sync
-- ----------------------------------------------------------------------

function AnkiSync.is_deck_file(name)
    return name:match("^deck%-%d+%.json$") ~= nil or name:match("^all%-%d+%.json$") ~= nil
end

function AnkiSync:card_store()
    if not self.cards then self.cards = CardStore:new(self.DIR) end
    return self.cards:refresh()
end

-- Returns whether the image is here now, and the server's status if it answered,
-- or "storage" when it could not be saved.
function AnkiSync:download_image(config, name)
    local url = base_url(config.host)
    local path = self.DIR .. "/media/" .. name
    local file = io.open(path .. ".tmp", "wb")
    if not file then return false, "storage" end
    local received, saved, too_large = 0, true, false
    socketutil:set_timeout(15, 60)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url .. "/v1/media/" .. name,
            headers = { ["Authorization"] = "Bearer " .. config.token },
            sink = function(chunk, err)
                if not chunk then return err == nil or nil, err end
                received = received + #chunk
                too_large = received > self.MAX_IMAGE_BYTES
                if too_large then return nil, "image is too large" end
                saved = file:write(chunk) and saved
                return saved or nil, "disk full"
            end,
        })
    end)
    socketutil:reset_timeout()
    -- A full disk may only show when the file is closed.
    saved = file:close() and saved
    if ok and code == 200 and saved and received > 0 and os.rename(path .. ".tmp", path) then return true end
    os.remove(path .. ".tmp")
    if too_large then return false, 413 end
    if not saved or ok and code == 200 and received > 0 then return false, "storage" end
    return false, ok and type(code) == "number" and code or nil
end

-- An empty file is what a power cut may leave of an image.
function AnkiSync:has_image(name)
    return (lfs.attributes(self.DIR .. "/media/" .. name, "size") or 0) > 0
end

local function image_names(card)
    local names, known = {}, {}
    for _, side in ipairs({ "front_images", "back_images" }) do
        for _, image in ipairs(type(card[side]) == "table" and card[side] or {}) do
            local name = tostring(type(image) == "table" and image.name)
            if name:match("^%x+[%w.]*$") and not known[name] then
                known[name] = true
                table.insert(names, name)
            end
        end
    end
    return names
end

function AnkiSync:clean_media(wanted)
    for _, name in ipairs(files_in(self.DIR .. "/media")) do
        if not wanted[name] then os.remove(self.DIR .. "/media/" .. name) end
    end
end

-- Hand the reviews back and fetch the decks anew. Texts of whole decks come
-- afterwards, with fetch_more. Runs in a subprocess so the
-- reader can cancel it: it only touches files, each replaced whole, and
-- returns a plain table for the screen.
function AnkiSync:sync()
    local config = self:config()
    ensure_directory(self.DIR .. "/media")
    -- The answer to a sync may take minutes. Whether anyone is there at all shows
    -- in seconds: a computer that sleeps, or has a new address, stays silent.
    if config.host ~= engine_address then
        local _info, err = request(config.host, "GET", "/v1/info")
        if err == "unreachable" then return { ok = false, error = err } end
    end
    local reply, err, detail = request(config.host, "POST", "/v1/sync", config.token, {
        protocol = self.PROTOCOL,
        collection = config.collection,
        reviews = self:outbox(),
        decks = self:chosen_decks(),
        full = self.FULL,
        ahead_days = self.AHEAD_DAYS,
    })
    if not reply then return { ok = false, error = err, detail = detail } end
    if type(reply.decks) ~= "table" or type(reply.results) ~= "table" then
        return { ok = false, error = "bad_reply" }
    end
    local summary = { ok = true, ankiweb = reply.ankiweb, cards = 0, skipped = 0, images_failed = 0, results = {} }
    local stops = {}
    for _, entry in ipairs(self:outbox()) do stops[entry.uid] = entry.action ~= nil end
    for _, item in ipairs(reply.results) do
        local result = tostring(item.result)
        if stops[item.uid] and (result == "applied" or result == "duplicate") then result = "stopped" end
        summary.results[result] = (summary.results[result] or 0) + 1
    end

    -- Cards first, then the outbox: if this stops in between, the reviews
    -- are sent again and Anki recognises them.
    local kept, images = {}, {}
    local snapshot = new_uid()
    for _, deck in ipairs(reply.decks) do
        local id = tostring(deck.id)
        if not id:match("^%d+$") then return { ok = false, error = "bad_reply" } end
        deck.snapshot, deck.day_end, deck.synced = snapshot, reply.day_end, reply.now
        local name = (deck.all and "all-" or "deck-") .. id .. ".json"
        local written, write_err = write_file(self.DIR .. "/" .. name,
            (deck.all and snapshot .. "\n" or "") .. FastJSON.encode(deck))
        if not written then return { ok = false, error = "storage", detail = write_err } end
        kept[name] = true
        summary.cards = summary.cards + #(deck.cards or {})
        if deck.all then
            summary.whole = true
        else
            for _, count in pairs(deck.skipped or {}) do summary.skipped = summary.skipped + count end
            for _, card in ipairs(deck.cards or {}) do
                for _, image in ipairs(image_names(card)) do images[image] = true end
            end
        end
    end
    local trimmed, trim_err = self:remove_answered(reply.results)
    if not trimmed then return { ok = false, error = "storage", detail = trim_err } end
    for _, name in ipairs(files_in(self.DIR)) do
        if self.is_deck_file(name) and not kept[name] then os.remove(self.DIR .. "/" .. name) end
    end
    if summary.whole then return summary end
    self:card_store():remove()
    for name in pairs(images) do
        if not self:has_image(name)
                and not self:download_image(config, name) then
            summary.images_failed = summary.images_failed + 1
        end
    end
    self:clean_media(images)
    return summary
end

-- Every card of the whole decks, the ones needed first in front.
function AnkiSync:cards_by_need()
    local cards = {}
    for _, name in ipairs(files_in(self.DIR)) do
        local pack = name:match("^all%-%d+%.json$") and self:load_whole(name)
        local new_before = 0
        for index, row in ipairs(pack and pack.rows or {}) do
            table.insert(cards, {
                id = row[pack.columns.id], v = row[pack.columns.v], media = pack.media,
                need = AnkiDeck.needed(pack, index, new_before), order = #cards,
            })
            if row[pack.columns.kind] == AnkiSchedule.NEW then new_before = new_before + 1 end
        end
    end
    table.sort(cards, function(left, right)
        if left.need ~= right.need then return left.need < right.need end
        return left.order < right.order
    end)
    return cards
end

-- Ask for the texts of these cards and store them. Returns nil and an error
-- when the server does not answer.
function AnkiSync:fetch_cards(config, cards)
    local ids, wanted = {}, {}
    for _, card in ipairs(cards) do
        table.insert(ids, card.id)
        wanted[card.id] = card
    end
    local reply, err, detail = request(config.host, "POST", "/v1/cards", config.token, {
        protocol = self.PROTOCOL, collection = config.collection, cards = ids,
    })
    if not reply then return nil, err, detail end
    if type(reply.cards) ~= "table" then return nil, "bad_reply" end
    local function valid(list)
        return self.validate({
            format = "kindle-anki", version = 1, title = "Anki", cards = list,
            decks = { { id = 1, name = "Anki" } },
        })
    end
    local good, entries = {}, {}
    for _, card in ipairs(reply.cards) do
        local asked = type(card) == "table" and wanted[card.id]
        if asked then
            wanted[card.id] = nil
            -- The version is the one the last sync told of, even if the card
            -- was edited since: the next sync tells of the new one.
            -- A card with images also names the state of Anki's images, so that
            -- it is fetched again when one of them was replaced.
            local images = card.skip and {} or image_names(card)
            local entry = { id = card.id,
                v = asked.v .. ((card.images_missing or #images > 0) and "~" .. asked.media or "") }
            table.insert(entries, entry)
            if card.skip then
                entry.skip = card.skip
            else
                entry.card, entry.images = card, images
                card.id, card.deck_id, card.images_missing = #entries, 1, nil
                table.insert(good, card)
            end
        end
    end
    local all_valid = #good == 0 or valid(good)
    for _, entry in ipairs(entries) do
        if entry.card then
            if not all_valid and not valid({ entry.card }) then entry.card, entry.skip = nil, "invalid" end
            if entry.card then entry.card.id, entry.card.deck_id = nil, nil end
        end
    end
    for id, asked in pairs(wanted) do table.insert(entries, { id = id, v = asked.v, skip = "missing" }) end
    local stored, store_err = self:card_store():add(entries)
    if not stored then return nil, "storage", store_err end
    return true
end

-- Fetch texts and images that are not here yet, for some seconds. Stopping
-- in between loses nothing: what arrived is kept, and the next sync goes on
-- from there. `progress` is what the step before returned.
function AnkiSync:fetch_more(progress)
    local config, store = self:config(), self:card_store()
    local failed, asked = progress and progress.failed or {}, progress and progress.asked or {}
    ensure_directory(self.DIR .. "/media")

    local cards = self:cards_by_need()
    local lacking = {}
    for _, card in ipairs(cards) do
        if not store:is_current(card.id, card.v, card.media) then table.insert(lacking, card) end
    end
    local result = { ok = true, total = progress and progress.total or #lacking, failed = failed, asked = asked,
        batch = progress and progress.batch or math.min(self.FIRST_CARDS, self.CARDS_PER_REQUEST) }
    -- The time counts from here, and every step gets something done: on a slow
    -- Kindle even making this list takes a while.
    local started = socket.gettime()
    local function in_time(done) return done == 0 or socket.gettime() - started < self.FETCH_SECONDS end
    local position, requests = 1, 0
    while position <= #lacking and in_time(requests) do
        requests = requests + 1
        local batch = {}
        while #batch < result.batch and lacking[position] do
            table.insert(batch, lacking[position])
            position = position + 1
        end
        local asked_at = socket.gettime()
        local ok, err, detail = self:fetch_cards(config, batch)
        if not ok then return { ok = false, error = err, detail = detail } end
        local seconds = math.max(0.1, socket.gettime() - asked_at)
        result.batch = math.min(self.CARDS_PER_REQUEST,
            math.max(self.FEWEST_CARDS, math.floor(#batch * self.FETCH_SECONDS / seconds)))
    end
    result.cards_left = #lacking - position + 1
    if result.cards_left > 0 then return result end

    local here, wanted, absent = {}, {}, {}
    for _, name in ipairs(files_in(self.DIR .. "/media")) do here[name] = self:has_image(name) end
    for _, card in ipairs(cards) do
        for _, name in ipairs(store:image_names(card.id)) do
            if not wanted[name] and not here[name] and not failed[name] then
                table.insert(absent, { name = name, card = card })
            end
            wanted[name] = true
        end
    end
    result.images_total = progress and progress.images_total or #absent
    position = 1
    while position <= #absent and in_time(requests) do
        requests = requests + 1
        local image = absent[position]
        local ok, status = self:download_image(config, image.name)
        if not ok and not status then return { ok = false, error = "unreachable" } end
        if status == "storage" then return { ok = false, error = "storage" } end
        if not ok and status == 404 and not asked[image.card.id] then
            -- Anki was restarted and gives out only images of cards it was
            -- asked for since. Ask, and look again in the next step.
            local batch, listed = {}, {}
            for index = position, #absent do
                local card = absent[index].card
                if #batch < self.CARDS_PER_REQUEST and not listed[card.id] then
                    listed[card.id], asked[card.id] = true, true
                    table.insert(batch, card)
                end
            end
            local fetched, err, detail = self:fetch_cards(config, batch)
            if not fetched then return { ok = false, error = err, detail = detail } end
            result.images_left = #absent - position + 1
            return result
        end
        if not ok then failed[image.name] = true end
        position = position + 1
    end
    result.images_left = #absent - position + 1
    if result.images_left > 0 then return result end

    result.done, result.images_failed, result.skipped = true, 0, 0
    for _ in pairs(failed) do result.images_failed = result.images_failed + 1 end
    local ids = {}
    for _, card in ipairs(cards) do
        ids[card.id] = true
        if not store:usable(card.id, card.v) then result.skipped = result.skipped + 1 end
    end
    store:compact(ids)
    self:clean_media(wanted)
    return result
end

-- ----------------------------------------------------------------------
-- Decks on the Kindle, in the shape the review screens use
-- ----------------------------------------------------------------------

-- A whole deck, read again only after a sync.
function AnkiSync:load_whole(name)
    local path = self.DIR .. "/" .. name
    local file = io.open(path, "rb")
    if not file then return nil end
    local snapshot = file:read("*l")
    self.whole = self.whole or {}
    local pack = self.whole[name]
    if pack and pack.snapshot == snapshot then
        file:close()
        return pack
    end
    local contents = file:read("*a")
    file:close()
    self.whole[name] = nil
    local ok, deck = pcall(FastJSON.decode, contents or "")
    if not ok or type(deck) ~= "table" or type(deck.cards) ~= "table" then return nil end
    pack = {
        format = "kindle-anki", version = 1, sync = true, whole = true,
        title = tostring(deck.name or ""), _path = path, media_dir = "media",
        decks = { { id = 1, name = tostring(deck.name or "") } }, cards = {},
        snapshot = snapshot, day_end = tonumber(deck.day_end) or 0, synced = tonumber(deck.synced) or 0,
    }
    local fine, prepared = pcall(AnkiDeck.prepare, pack, deck)
    if not fine or not prepared then return nil end
    self.whole[name] = pack
    return pack
end

function AnkiSync:replay_whole(pack)
    AnkiDeck.reset(pack)
    for _, entry in ipairs(self:outbox()) do AnkiDeck.replay(pack, entry) end
end

-- A card of a whole deck. Its text is read when the screen first asks.
function AnkiSync:whole_card(pack, id)
    local row = pack.rows[pack.index[id]]
    local card = { anki_id = id, id = tonumber(id), deck_id = 1, base = row[pack.columns.base] }
    return setmetatable(card, { __index = function(this, key)
        setmetatable(this, nil)
        local text = self:card_store():read(id)
            or { type = "short_answer", front = "?", back = "?" }
        for name, value in pairs(text) do this[name] = value end
        return this[key]
    end })
end

function AnkiSync:load_deck(name)
    if name:match("^all%-") then
        local pack = self:load_whole(name)
        if pack then self:replay_whole(pack) end
        return pack
    end
    local path = self.DIR .. "/" .. name
    local ok, deck = pcall(JSON.decode, read_file(path) or "")
    if not ok or type(deck) ~= "table" or type(deck.cards) ~= "table" then return nil end
    local pack = {
        format = "kindle-anki", version = 1, sync = true,
        title = tostring(deck.name or ""), _path = path, media_dir = "media",
        decks = { { id = 1, name = tostring(deck.name or "") } },
        cards = deck.cards,
        snapshot = deck.snapshot, day_end = tonumber(deck.day_end) or 0,
        synced = tonumber(deck.synced) or 0,
    }
    for _, card in ipairs(pack.cards) do
        card.anki_id, card.id, card.deck_id = card.id, tonumber(card.id), 1
    end
    if not self.validate(pack) then return nil end
    pack.states = {}
    for _, entry in ipairs(self:outbox()) do
        if entry.snapshot == pack.snapshot then
            self:replay(pack, entry)
        else
            -- Answered before the last sync, but Anki could not take it yet.
            -- It is sent again; showing the card now would count it twice.
            pack.states[tostring(entry.card)] = { count = 1 }
        end
    end
    return pack
end

function AnkiSync:list()
    local packs = {}
    for _, name in ipairs(files_in(self.DIR)) do
        if self.is_deck_file(name) then
            local pack = self:load_deck(name)
            if pack then table.insert(packs, pack) end
        end
    end
    table.sort(packs, function(left, right) return left.title < right.title end)
    return packs
end

-- What this Kindle did with a card from the phone since the last sync. The
-- phone has the real schedule; here a card is finished, or back in minutes.
function AnkiSync:replay(pack, entry)
    local card_id, rating = tostring(entry.card), tonumber(entry.rating)
    local state = pack.states[card_id] or { count = 0 }
    pack.states[card_id] = state
    if entry.action then
        state.count, state.back_at = state.count + 1, nil
        return state
    end
    local card = self:find_card(pack, card_id)
    local button = card and type(card.buttons) == "table" and card.buttons[rating]
    local delay = button and tonumber(button.secs) or DAY
    -- The buttons describe the first answer only. After that, Again and Hard
    -- come back once more, and Good and Easy finish the card for now.
    if state.count > 0 and rating >= RATING_NUMBERS.good then delay = DAY end
    state.count = state.count + 1
    state.back_at = delay < DAY and math.floor(tonumber(entry.at) / 1000) + delay or nil
    return state
end

function AnkiSync:find_card(pack, anki_id)
    if not pack.by_id then
        pack.by_id = {}
        for _, card in ipairs(pack.cards) do pack.by_id[tostring(card.anki_id)] = card end
    end
    return pack.by_id[anki_id]
end

-- When a card would come back after this answer: Anki's own label, or nil and
-- the outcome (`secs` or `days`) for the screen to put into words, or nothing
-- once the phone's labels no longer apply.
function AnkiSync:button_label(pack, card, rating)
    if pack.whole then
        local answers = AnkiDeck.answers(pack, card.anki_id, os.time())
        return nil, answers and answers[RATING_NUMBERS[rating]]
    end
    if pack.states[tostring(card.anki_id)] or type(card.buttons) ~= "table" then return nil end
    local button = card.buttons[RATING_NUMBERS[rating]]
    local label = button and button.label
    return type(label) == "string" and label ~= "" and label or nil
end

-- Saves the review at once. Returns "again" when the card comes back in
-- this round or true when it is done, plus the review's uid for undo; or nil
-- plus an error.
function AnkiSync:record_review(pack, card, rating, options)
    local number = RATING_NUMBERS[rating]
    if not number then return true end
    ensure_directory(self.DIR)
    local entry = {
        uid = new_uid(),
        card = tostring(card.anki_id),
        rating = number,
        -- As text: 13 digits do not survive every JSON encoder.
        at = string.format("%.0f", now_ms()),
        took = math.floor(options and options.took_ms or 0),
        base = tostring(card.base or "0"),
        snapshot = pack.snapshot,
        spent = pack.whole and AnkiDeck.spends(pack, tostring(card.anki_id)) or nil,
    }
    local ok, err = append_line(self.DIR .. "/outbox.jsonl", JSON.encode(entry))
    if not ok then return nil, err end
    if pack.whole then
        -- Back at the end of this round if it is due by then; a longer step
        -- waits for a later round.
        local after = AnkiDeck.replay(pack, entry)
        local soon = after and not after.gone and AnkiSchedule.is_time(after.due)
            and after.due <= os.time() + pack.learn_ahead
        return soon and "again" or true, entry.uid
    end
    return self:replay(pack, entry).back_at and "again" or true, entry.uid
end

-- Never show this card again: the next sync suspends it in Anki. Returns an id
-- for undo_review.
function AnkiSync:stop_card(pack, card)
    ensure_directory(self.DIR)
    local entry = {
        uid = new_uid(),
        card = tostring(card.anki_id),
        action = "suspend",
        at = string.format("%.0f", now_ms()),
        base = tostring(card.base or "0"),
        snapshot = pack.snapshot,
    }
    local ok, err = append_line(self.DIR .. "/outbox.jsonl", JSON.encode(entry))
    if not ok then return nil, err end
    if pack.whole then AnkiDeck.replay(pack, entry) else self:replay(pack, entry) end
    return entry.uid
end

-- Take back a review Anki has not been told about yet.
function AnkiSync:undo_review(pack, card, uid)
    local anki_id, found = tostring(card.anki_id), false
    local left, same_card = {}, {}
    for _, entry in ipairs(self:outbox()) do
        if entry.uid == uid then
            found = true
        else
            table.insert(left, entry)
            if tostring(entry.card) == anki_id and entry.snapshot == pack.snapshot then
                table.insert(same_card, entry)
            end
        end
    end
    if not found then return nil, "already sent" end
    local ok, err = self:write_outbox(left)
    if not ok then return nil, err end
    if pack.whole then
        self:replay_whole(pack)
        return true
    end
    pack.states[anki_id] = nil
    for _, entry in ipairs(same_card) do self:replay(pack, entry) end
    return true
end

function AnkiSync:build_whole_session(pack)
    local store, at = self:card_store(), pack.columns
    return AnkiDeck.session(pack, os.time(), function(row) return store:usable(row[at.id], row[at.v]) end)
end

-- The cards to study now, in order, and with them how many more come back
-- later today (`later`, the first at `first_later`).
function AnkiSync:build_session(pack)
    if pack.whole then
        local ids, more = self:build_whole_session(pack)
        local cards = {}
        for index, id in ipairs(ids) do cards[index] = self:whole_card(pack, id) end
        more.mode, more.as_extra = "study", false
        return cards, more
    end
    local now = os.time()
    local day = AnkiDeck.clock(pack, now).day
    local soon = now + LEARN_AHEAD_SECONDS
    local fresh, returning = {}, {}
    local later, first_later = 0, nil
    for _, card in ipairs(pack.cards) do
        local state = pack.states[tostring(card.anki_id)]
        local due
        if state then
            due = state.back_at
            if due and due <= soon then table.insert(returning, card) end
        elseif (tonumber(card.day) or 0) <= day then
            due = tonumber(card.due_at) or 0
            if due <= soon then table.insert(fresh, card) end
        end
        if due and due > soon then
            later = later + 1
            first_later = math.min(first_later or due, due)
        end
    end
    for _, card in ipairs(returning) do table.insert(fresh, card) end
    return fresh, { mode = "study", as_extra = false, later = later, first_later = first_later }
end

-- How many cards of a deck can be studied on this Kindle.
function AnkiSync:ready_count(pack)
    if not pack.whole then return #pack.cards end
    local store, count = self:card_store(), 0
    for _, row in ipairs(pack.rows) do
        if store:usable(row[pack.columns.id], row[pack.columns.v]) then count = count + 1 end
    end
    return count
end

function AnkiSync:summary(pack)
    local session, more
    if pack.whole then
        session, more = self:build_whole_session(pack)
    else
        session, more = self:build_session(pack)
    end
    -- daily_new marks the deck as started for the shared list labels.
    return {
        total = pack.whole and #pack.rows or #pack.cards, today = #session, daily_new = 0, missed = 0, new_today = more.new,
        waiting = more.later, first_waiting = more.first_later, lacking = more.lacking or 0,
    }
end

return AnkiSync
