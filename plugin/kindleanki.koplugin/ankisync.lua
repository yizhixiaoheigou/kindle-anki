-- Study decks served by the Kindle Anki Sync add-on inside the owner's Anki.
--
-- The add-on picks the cards and schedules the reviews; this module keeps
-- today's cards and a list of reviews not yet handed back, so studying works
-- without Wi-Fi. Protocol: docs/SYNC_PROTOCOL.md.
--
-- On disk, under DIR:
--   deck-<id>.json   one synced deck, replaced as a whole by each sync
--   outbox.jsonl     one line per review, appended at once; a line goes away
--                    only after Anki has answered for it
--   media/           images, named by content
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
AnkiSync.AHEAD_DAYS = 2
AnkiSync.MAX_IMAGE_BYTES = 8 * 1024 * 1024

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
    -- Anki does its own online sync before it answers, which takes a while.
    socketutil:set_timeout(path == "/v1/sync" and 180 or 15, 300)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url .. path, method = method, headers = headers,
            source = source, sink = ltn12.sink.table(chunks),
        })
    end)
    socketutil:reset_timeout()
    if not ok or type(code) ~= "number" then return nil, "unreachable" end
    local decoded, reply = pcall(JSON.decode, table.concat(chunks))
    if not decoded or type(reply) ~= "table" then return nil, "bad_reply" end
    if code ~= 200 then
        return nil, type(reply.error) == "string" and reply.error or "failed", reply.message
    end
    return reply
end

function AnkiSync:pair(host, code)
    local url, address = base_url(host)
    if not url then return nil, "bad_address" end
    local reply, err = request(address, "POST", "/v1/pair", nil, { code = tostring(code or ""), name = "Kindle" })
    if not reply then return nil, err end
    if type(reply.token) ~= "string" then return nil, "bad_reply" end
    local listing, list_err = request(address, "GET", "/v1/decks", reply.token)
    if not listing or type(listing.decks) ~= "table" then return nil, list_err or "bad_reply" end
    local config = self:config()
    if config.collection ~= listing.collection then
        -- Unsent reviews belong to the Anki profile they came from.
        if self:pending_count() > 0 then return nil, "unsent_reviews" end
        config.decks = {}
    end
    config.host, config.token, config.collection = address, reply.token, listing.collection
    self:save_config(config)
    return listing.decks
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

-- Forget the Anki, the downloaded cards, and any reviews not handed back.
function AnkiSync:disconnect()
    self.settings:delSetting("anki_sync"):flush()
    for _, name in ipairs(files_in(self.DIR)) do
        if name:match("^deck%-%d+%.json$") or name == "outbox.jsonl" then
            os.remove(self.DIR .. "/" .. name)
        end
    end
    self:clean_media({})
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
    local contents = read_file(path)
    local prefix = contents and contents ~= "" and contents:sub(-1) ~= "\n" and "\n" or ""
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

function AnkiSync:deck_path(id)
    return self.DIR .. "/deck-" .. id .. ".json"
end

function AnkiSync:download_image(config, name)
    local url = base_url(config.host)
    local path = self.DIR .. "/media/" .. name
    local file = io.open(path .. ".tmp", "wb")
    if not file then return false end
    local received = 0
    local sink = ltn12.sink.file(file)
    socketutil:set_timeout(15, 60)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url .. "/v1/media/" .. name,
            headers = { ["Authorization"] = "Bearer " .. config.token },
            sink = function(chunk, err)
                received = received + (chunk and #chunk or 0)
                if received > self.MAX_IMAGE_BYTES then return nil, "image is too large" end
                return sink(chunk, err)
            end,
        })
    end)
    socketutil:reset_timeout()
    pcall(function() file:close() end)
    if ok and code == 200 and os.rename(path .. ".tmp", path) then return true end
    os.remove(path .. ".tmp")
    return false
end

function AnkiSync:clean_media(wanted)
    for _, name in ipairs(files_in(self.DIR .. "/media")) do
        if not wanted[name] then os.remove(self.DIR .. "/media/" .. name) end
    end
end

-- Hand the reviews back and fetch fresh cards. Runs in a subprocess so the
-- reader can cancel it: it only touches files, each replaced whole, and
-- returns a plain table for the screen.
function AnkiSync:sync()
    local config = self:config()
    ensure_directory(self.DIR .. "/media")
    local reply, err, detail = request(config.host, "POST", "/v1/sync", config.token, {
        protocol = self.PROTOCOL,
        collection = config.collection,
        reviews = self:outbox(),
        decks = self:chosen_decks(),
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
        local written, write_err = write_file(self:deck_path(id), JSON.encode(deck))
        if not written then return { ok = false, error = "storage", detail = write_err } end
        kept["deck-" .. id .. ".json"] = true
        summary.cards = summary.cards + #(deck.cards or {})
        for _, count in pairs(deck.skipped or {}) do summary.skipped = summary.skipped + count end
        for _, card in ipairs(deck.cards or {}) do
            for _, side in ipairs({ "front_images", "back_images" }) do
                for _, image in ipairs(card[side] or {}) do
                    local name = tostring(image.name)
                    if name:match("^%x+[%w.]*$") then images[name] = true end
                end
            end
        end
    end
    local trimmed, trim_err = self:remove_answered(reply.results)
    if not trimmed then return { ok = false, error = "storage", detail = trim_err } end
    for _, name in ipairs(files_in(self.DIR)) do
        if name:match("^deck%-%d+%.json$") and not kept[name] then os.remove(self.DIR .. "/" .. name) end
    end
    for name in pairs(images) do
        if lfs.attributes(self.DIR .. "/media/" .. name, "mode") ~= "file"
                and not self:download_image(config, name) then
            summary.images_failed = summary.images_failed + 1
        end
    end
    self:clean_media(images)
    return summary
end

-- ----------------------------------------------------------------------
-- Decks on the Kindle, in the shape the review screens use
-- ----------------------------------------------------------------------

function AnkiSync:load_deck(name)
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
        if name:match("^deck%-%d+%.json$") then
            local pack = self:load_deck(name)
            if pack then table.insert(packs, pack) end
        end
    end
    table.sort(packs, function(left, right) return left.title < right.title end)
    return packs
end

-- What this Kindle did with a card since the last sync. Anki has the real
-- schedule; here a card is either finished, or back in some minutes.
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

-- The answer buttons' labels, or nil once Anki's labels no longer apply.
function AnkiSync:button_label(pack, card, rating)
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
    }
    local ok, err = append_line(self.DIR .. "/outbox.jsonl", JSON.encode(entry))
    if not ok then return nil, err end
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
    self:replay(pack, entry)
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
    pack.states[anki_id] = nil
    for _, entry in ipairs(same_card) do self:replay(pack, entry) end
    return true
end

function AnkiSync:build_session(pack)
    local now = os.time()
    local day = now < pack.day_end and 0 or 1 + math.floor((now - pack.day_end) / DAY)
    local fresh, returning = {}, {}
    for _, card in ipairs(pack.cards) do
        local state = pack.states[tostring(card.anki_id)]
        if state then
            if state.back_at and state.back_at <= now + LEARN_AHEAD_SECONDS then
                table.insert(returning, card)
            end
        elseif (tonumber(card.day) or 0) <= day
                and (tonumber(card.due_at) or 0) <= now + LEARN_AHEAD_SECONDS then
            table.insert(fresh, card)
        end
    end
    for _, card in ipairs(returning) do table.insert(fresh, card) end
    return fresh, { mode = "study", as_extra = false }
end

function AnkiSync:summary(pack)
    local today = #self:build_session(pack)
    -- daily_new marks the deck as started for the shared list labels.
    return { total = #pack.cards, today = today, daily_new = 0, missed = 0 }
end

return AnkiSync
