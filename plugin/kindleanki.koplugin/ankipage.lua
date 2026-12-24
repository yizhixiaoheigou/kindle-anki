-- The "Anki" tab of the browser page (web/app.js): connect to the owner's Anki or
-- log in, choose decks, sync and disconnect from a phone or computer, where a
-- long password can be pasted.
--
-- It has no sync of its own. An order from the page runs the same steps as a
-- tap on the Kindle (main.lua), with a `page` object that hears how it goes.
-- The page asks for the state again and again until the job is over.
-- webserver.lua lets nobody in here without the code on the Kindle's screen.
local AnkiSync = require("ankisync")
local I18N = require("i18n")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = I18N.t

-- What the last order led to, what this screen says about it, and the decks to
-- choose from. They outlive a plugin instance, like the server.
local AnkiPage = { job = nil, message = nil, decks = nil }

-- Long enough for the answer to leave before the Kindle gets busy.
AnkiPage.START_DELAY = 0.3

local function studying()
    return _("Someone is studying on the Kindle. Go back to the list of decks there, then try again.")
end

local function trimmed(value)
    return type(value) == "string" and value:match("^%s*(.-)%s*$") or ""
end

local function refuse(text)
    return { ok = false, error = text }
end

function AnkiPage.state(plugin)
    local sync, job = plugin.anki_sync, AnkiPage.job
    local config = sync:config()
    local state = {
        ok = true,
        engine = plugin.anki_engine:is_installed(),
        paired = sync:is_paired(),
        job = job and { id = job.id, kind = job.kind, running = job.running, ok = job.ok, error = job.error, text = job.text,
            percent = job.percent },
    }
    if AnkiSync.busy and not (job and job.running) then
        -- Begun on the Kindle's own screen.
        local progress = AnkiSync.progress or {}
        state.job = { id = "kindle", kind = "sync", running = true, text = progress.text, percent = progress.percent }
        return state
    end
    -- Counting the cards takes a while, and a running sync changes them.
    if job and job.running or not state.paired then return state end
    state.way = not config.direct and "anki" or config.server and "server" or "ankiweb"
    -- What a later order was decided on: orders that lose something name it.
    state.account = config.collection
    state.user = config.user
    state.host = config.direct and config.server or not config.direct and config.host or nil
    state.pending, state.unsent = sync:pending_count(), config.unsent == true
    local chosen, synced = {}, 0
    for _index, id in ipairs(sync:chosen_decks()) do chosen[tostring(id)] = true end
    for _index, pack in ipairs(sync:list()) do
        local summary = sync:summary(pack)
        -- An empty table would become an object for the page.
        state.here = state.here or {}
        table.insert(state.here, { name = pack.title, cards = sync:ready_count(pack),
            total = summary.total, today = summary.today })
        synced = math.max(synced, pack.synced)
    end
    state.unfinished = config.unfinished == true
    if synced > 0 then state.synced = os.date("%m-%d %H:%M", synced) end
    local known = AnkiPage.decks
    if known and known.collection == config.collection then
        for _index, deck in ipairs(known.list) do
            state.decks = state.decks or {}
            table.insert(state.decks, {
                id = tostring(deck.id), name = tostring(deck.name), total = tonumber(deck.total) or 0,
                chosen = chosen[tostring(deck.id)] == true,
            })
        end
    end
    return state
end

-- Runs `work(page)` once the answer is on its way.
local function start(plugin, kind, work)
    local job = { id = string.format("%d-%d", os.time(), math.random(1, 1000000)), kind = kind, running = true, text = "" }
    AnkiPage.job = job
    local page = {}
    function page.progress(text, percent) job.text, job.percent = text, percent end
    function page.done(result)
        if not job.running then return end
        job.running, job.ok, job.error = false, result.ok == true, result.error
        job.text, job.percent = result.text or "", nil
        if result.decks then
            AnkiPage.decks = { collection = plugin.anki_sync:config().collection, list = result.decks }
        end
    end
    UIManager:scheduleIn(AnkiPage.START_DELAY, function()
        -- Somebody may have opened a deck in the meantime.
        if not plugin:leave_synced_decks() then
            return page.done({ ok = false, error = "studying", text = studying() })
        end
        local ok, err = pcall(work, page)
        if not ok then
            logger.warn("Kindle Anki: order from the page failed:", err)
            page.done({ ok = false, error = "failed", text = plugin:sync_error_text("failed") })
        end
    end)
    return AnkiPage.state(plugin)
end

local actions = {}

function actions.state(plugin) return AnkiPage.state(plugin) end

-- The owner's Anki on a computer, NAS or phone. Without a code only its address
-- changed.
function actions.pair(plugin, order)
    local host, code, sync = trimmed(order.host), trimmed(order.code), plugin.anki_sync
    if host == "" then return refuse(_("Fill in the address shown in Anki.")) end
    if code == "" and (not sync:is_paired() or sync:is_direct()) then
        return refuse(_("Fill in the pairing code shown in Anki."))
    end
    return start(plugin, "pair", function(page) plugin:pair_with_anki(host, code, page) end)
end

function actions.login(plugin, order)
    local user, server = trimmed(order.user), trimmed(order.server)
    local password = type(order.password) == "string" and order.password or ""
    if user == "" or password == "" then return refuse(_("Fill in the name and the password.")) end
    if order.own_server == true then
        if server == "" then return refuse(_("Fill in the address of the sync server.")) end
    else
        server = nil
        if order.accept_risk ~= true then return refuse(_("Read the notice and accept the risk first.")) end
    end
    if not plugin.anki_engine:is_installed() then return refuse(plugin:sync_error_text("engine_missing")) end
    return start(plugin, "login", function(page) plugin:log_in(server, user, password, page) end)
end

function actions.decks(plugin)
    if not plugin.anki_sync:is_paired() then return refuse(plugin:sync_error_text("not_paired")) end
    return start(plugin, "decks", function(page) plugin:choose_anki_decks(page) end)
end

-- `decks`, if there, are the decks to have on the Kindle from now on.
function actions.sync(plugin, order)
    if not plugin.anki_sync:is_paired() then return refuse(plugin:sync_error_text("not_paired")) end
    local ids
    if order.decks ~= nil then
        if order.account ~= plugin.anki_sync:config().collection then
            return refuse(_("The Kindle is connected to another Anki now. Choose the decks again."))
        end
        ids = {}
        for _index, id in ipairs(type(order.decks) == "table" and order.decks or {}) do
            if type(id) == "string" and id:match("^%d+$") then table.insert(ids, id) end
        end
    end
    if #(ids or plugin.anki_sync:chosen_decks()) == 0 then return refuse(_("Choose at least one deck first.")) end
    if ids then plugin.anki_sync:set_chosen_decks(ids) end
    return start(plugin, "sync", function(page) plugin:run_anki_sync(page) end)
end

-- The page may have been open for hours. What is lost must be what its reader
-- agreed to lose.
function actions.disconnect(plugin, order)
    local config = plugin.anki_sync:config()
    if order.account ~= config.collection or order.pending ~= plugin.anki_sync:pending_count()
            or (order.unsent == true) ~= (config.unsent == true) then
        return refuse(_("Something changed on the Kindle since. Look at the page again, then disconnect."))
    end
    AnkiPage.job, AnkiPage.decks = nil, nil
    plugin:disconnect_anki()
    return AnkiPage.state(plugin)
end

-- `order` is the page's JSON. Returns the table to answer with.
function AnkiPage.answer(plugin, order)
    local action = actions[order.action]
    if not action then return refuse("not found") end
    if order.action ~= "state" then
        if AnkiSync.busy or AnkiPage.job and AnkiPage.job.running then
            return refuse(_("The Kindle is syncing. Wait until it is done."))
        end
        -- A sync replaces the cards; nothing may be on screen that uses them.
        if not plugin:leave_synced_decks() then
            return refuse(studying())
        end
        if UIManager:isWidgetShown(AnkiPage.message) then UIManager:close(AnkiPage.message) end
        AnkiPage.message = nil
    end
    return action(plugin, order)
end

return AnkiPage
