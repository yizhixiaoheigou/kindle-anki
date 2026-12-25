local AI = require("ai")
local AnkiEngine = require("ankiengine")
local AnkiPage = require("ankipage")
local AnkiSync = require("ankisync")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Store = require("store")
local Device = require("device")
local Screen = require("device").screen
local PluginShare = require("pluginshare")
local Screens = require("screens")
local WebServer = require("webserver")
local TextViewer = require("ui/widget/textviewer")
local Trapper = require("ui/trapper")
local TypedAnswer = require("typedanswer")
local UpdateScreen = require("updatescreen")
local Updater = require("updater")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local I18N = require("i18n")
local util = require("util")
local _ = I18N.t

local function open_settings()
    local new_path = DataStorage:getSettingsDir() .. "/kindle_anki.lua"
    local old_path = DataStorage:getSettingsDir() .. "/folo_anki.lua"
    local settings = LuaSettings:open(new_path)
    if settings and settings.data and next(settings.data) ~= nil then
        return settings
    end
    local legacy = LuaSettings:open(old_path)
    if legacy and legacy.data and next(legacy.data) ~= nil then
        legacy.file = new_path
        return legacy
    end
    return settings
end

-- A new installation follows KOReader's language. One used before that was so
-- was in Chinese unless told otherwise, and stays as its reader knows it.
local function chosen_locale(settings)
    local locale = settings:readSetting("locale")
    if locale == nil then
        locale = next(settings.data) ~= nil and "zh_CN" or "auto"
        settings:saveSetting("locale", locale)
        settings:flush()
    end
    return locale
end

local KindleAnki = WidgetContainer:extend{
    name = "kindleanki",
    is_doc_only = false,
    settings_file = DataStorage:getSettingsDir() .. "/kindle_anki.lua",
}

local function close_widget(widget)
    if widget then
        UIManager:close(widget)
    end
end

-- TextViewer renders HTML only from KOReader v2026.07 (koreader#15588).
-- Older builds ignore text_format and print the markup verbatim, so cards
-- fall back to plain text there and images open from a button instead.
local function textviewer_renders_html()
    local formats = TextViewer.html_text_formats
    return type(formats) == "table" and formats.html == true
end

-- Before v2026.07 the scroll widget was `scroll_text_w`, there was no
-- `box_widget`, and `onScrollOrNavigate` did not exist.
local function viewer_scroll_widget(viewer)
    return viewer and (viewer.scroll_widget or viewer.scroll_text_w)
end

local function viewer_text_box(viewer)
    if not viewer then return nil end
    if viewer.box_widget then return viewer.box_widget end
    local scroll = viewer_scroll_widget(viewer)
    return scroll and scroll.text_widget
end

local function scroll_viewer_page(viewer, direction)
    if viewer.onScrollOrNavigate then
        viewer:onScrollOrNavigate(direction)
        return
    end
    local scroll = viewer_scroll_widget(viewer)
    if scroll and scroll.scrollText then scroll:scrollText(direction) end
end

-- A message that is on screen before the blocking work after it starts.
local function show_busy(text)
    local message = InfoMessage:new{text = text}
    UIManager:show(message)
    UIManager:forceRePaint()
    return message
end

-- Store and network errors in the reader's language.
local function error_text(err)
    err = tostring(err)
    local reply = err:match("^computer returned (.*)$") or err:match("^download failed: (.*)$")
    if not reply then return _(err) end
    if reply == "403" then return _("the pairing code does not match") end
    if reply == "429" then return _("too many wrong pairing codes; save the AI settings on the computer again for a new code") end
    if tonumber(reply) then return string.format(_("the computer answered with error %s"), reply) end
    return _("no answer from the computer. Check that the converter window is open and both are on the same Wi-Fi.")
end

local function pack_directory(pack)
    local path = pack and pack._path
    return path and path:match("^(.*)/[^/]+$") or "/mnt/us/kindle-anki/packs"
end

local function display_deck_name(deck)
    local name = tostring(deck and deck.name or "")
    local leaf = name:match("::([^:]+)$") or name
    leaf = leaf:gsub("^%s+", ""):gsub("%s+$", "")
    return leaf:match("^(第%d+章)") or leaf
end

-- Anki writes a subdeck as "Parent::Child".
local function sync_deck_name(name)
    return (tostring(name or ""):gsub("::", " › "))
end

-- The same in two parts: the deck's own name, and the decks above it.
local function split_deck_name(name)
    local parents, leaf = tostring(name or ""):match("^(.+)::(.+)$")
    if not leaf then return sync_deck_name(name) end
    return leaf, sync_deck_name(parents)
end

-- The top of a card has room for one name.
local function study_title(pack, deck)
    if pack and pack.sync then return (split_deck_name(pack.title)) end
    local pack_title = tostring(pack and pack.title or "")
    local deck_title = display_deck_name(deck)
    local only_deck = #(pack and pack.decks or {}) < 2
    return (deck_title == "" or only_deck and pack_title ~= "") and pack_title or deck_title
end

local function option_letter(index)
    local label = ""
    while index > 0 do
        local remainder = (index - 1) % 26
        label = string.char(65 + remainder) .. label
        index = math.floor((index - 1) / 26)
    end
    return label
end

local function character_count(text)
    return select(2, text:gsub("[^\128-\191]", ""))
end

local function check_label(selected)
    return next(selected) and _("Check my choices") or _("Choose all that apply, or tap here for the answer")
end

function KindleAnki:init()
    self.settings = open_settings()
    I18N.set_locale(chosen_locale(self.settings))
    self.store = Store:new(self.settings)
    self.anki_sync = AnkiSync:new(self.settings, Store.validate_pack)
    self.anki_engine = AnkiEngine:new()
    self.updater = Updater:new(self.settings)
    self.ui.menu:registerToMainMenu(self)
    -- KOReader builds a fresh plugin instance for the file browser and for
    -- every opened book, but the import page outlives them: hand a running
    -- server to the newest instance so its callbacks and settings are live.
    if WebServer.active and WebServer.active:is_running() then
        self:attach_webserver(WebServer.active)
    end
    self:watch_dev_restart()
end

-- KOReader broadcasts FlushSettings on suspend and exit, SaveSettings when
-- the reader saves, Suspend before sleep, and CloseWidget when the reader or
-- file browser holding this instance closes. Progress is batched in memory,
-- so write it out on each instead of losing it. Return nothing, so the
-- event still reaches the other modules.
function KindleAnki:onFlushSettings()
    if self.store then self.store:flush_progress() end
end
KindleAnki.onSaveSettings = KindleAnki.onFlushSettings
KindleAnki.onSuspend = KindleAnki.onFlushSettings
KindleAnki.onCloseWidget = KindleAnki.onFlushSettings

-- Through KOReader's own menu path, which saves settings and progress first.
function KindleAnki:restart_koreader()
    if self.store then self.store:flush_progress() end
    local menu = self.ui and self.ui.menu
    if menu and menu.exitOrRestart then
        menu:exitOrRestart(function() UIManager:restartKOReader() end)
    else
        UIManager:flushSettings()
        UIManager:restartKOReader()
    end
end

-- Developer devices only: when DEV_RESTART_MARKER exists, the deploy script
-- (scripts/kindle-deploy.sh --restart) asks for a restart by creating
-- DEV_RESTART_REQUEST. Without the marker nothing runs.
local DEV_RESTART_MARKER = "/mnt/us/kindle-anki/dev-remote-restart"
local DEV_RESTART_REQUEST = "/tmp/kindle-anki-restart"
local DEV_RESTART_POLL_SECONDS = 2

function KindleAnki:watch_dev_restart()
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(DEV_RESTART_MARKER, "mode") ~= "file" then return end
    -- One watcher for all plugin instances; it acts through the newest one,
    -- whose UI (file browser or reader) is the one on screen.
    KindleAnki.dev_restart_owner = self
    if KindleAnki.dev_restart_watching then return end
    KindleAnki.dev_restart_watching = true
    local function check()
        if lfs.attributes(DEV_RESTART_REQUEST, "mode") then
            os.remove(DEV_RESTART_REQUEST)
            KindleAnki.dev_restart_watching = false
            KindleAnki.dev_restart_owner:restart_koreader()
            return
        end
        UIManager:scheduleIn(DEV_RESTART_POLL_SECONDS, check)
    end
    UIManager:scheduleIn(DEV_RESTART_POLL_SECONDS, check)
end

function KindleAnki:addToMainMenu(menu_items)
    menu_items.kindle_anki = {
        text = _("Kindle Anki"),
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Open packs"),
                callback = function() self:open_library() end,
            },
            {
                text = _("Sync with Anki"),
                callback = function() self:open_anki_sync() end,
            },
            {
                text = _("Import packs"),
                sub_item_table = {
                    { text = _("Phone or computer browser (recommended)"), callback = function() self:open_browser_import() end },
                    { text = _("A file already on this Kindle"), callback = function() self:import_pack() end },
                    { text = _("Computer converter over Wi-Fi"), callback = function() self:import_from_computer() end },
                },
            },
            {
                text = _("Manage packs"),
                callback = function() self:open_pack_manager() end,
            },
            {
                text = _("AI settings"),
                sub_item_table = {
                    { text = _("Phone or computer browser (recommended)"), callback = function() self:open_browser_import("ai") end },
                    { text = _("Type it on the Kindle"), callback = function() self:open_ai_settings() end },
                    { text = _("Computer converter over Wi-Fi"), callback = function() self:open_ai_share_import() end },
                    { text = _("Clean AI storage"), callback = function() self:clean_ai_storage() end },
                },
            },
            {
                text = _("Update"),
                sub_item_table_func = function() return UpdateScreen.menu(self) end,
            },
            {
                -- Bilingual on purpose: a reader who cannot read the
                -- current language still has to find the switch.
                text = "Language / 语言",
                sub_item_table = {
                    self:language_menu_item("zh_CN", "简体中文"),
                    self:language_menu_item("en", "English"),
                },
            },
        },
    }
end

function KindleAnki:language_menu_item(locale, label)
    return {
        text = label,
        radio = true,
        checked_func = function()
            return I18N.get_locale() == locale
        end,
        callback = function()
            self.settings:saveSetting("locale", locale):flush()
            I18N.set_locale(locale)
            UIManager:show(InfoMessage:new{
                text = _("Language changed. Menus already open update after you reopen them."),
            })
        end,
    }
end

function KindleAnki:open_ai_share_import()
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Import AI settings from computer"),
        fields = {
            { text = self.store:computer_host(), hint = "192.168.x.x", description = _("Computer IP (converter open)") },
            { text = "", hint = "1234", description = _("Pairing code shown in the converter") },
        },
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() close_widget(dialog) end },
            { text = _("Import"), is_enter_default = true, callback = function()
                local fields = dialog:getFields()
                local host = fields[1] or ""
                local code = fields[2] or ""
                close_widget(dialog)
                self.store:set_computer_host(host)
                self:fetch_ai_settings(host, code)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function KindleAnki:fetch_ai_settings(host, code)
    local busy = show_busy(_("Fetching AI settings…"))
    local payload, err = self.store:fetch_ai_settings(host, code)
    close_widget(busy)
    if not payload then
        UIManager:show(InfoMessage:new{
            text = string.format(_("Could not import AI settings: %s"), error_text(err)),
        })
        return
    end
    local key = tostring(payload.api_key or "")
    local masked = key ~= "" and (string.rep("•", math.max(#key - 4, 0)) .. key:sub(-4)) or _("(empty)")
    local summary = string.format(
        "%s\n%s\n%s",
        "endpoint: " .. tostring(payload.endpoint or ""),
        "model: " .. tostring(payload.model or ""),
        "key: " .. masked
    )
    UIManager:show(ConfirmBox:new{
        text = summary,
        ok_text = _("Save"),
        cancel_text = _("Cancel"),
        ok_callback = function()
            local saved = self.settings:readSetting("ai", {})
            if type(saved) ~= "table" then saved = {} end
            -- Only overwrite fields the computer actually filled in.
            for field, value in pairs{endpoint = payload.endpoint, model = payload.model,
                api_key = payload.api_key, system_prompt = payload.system_prompt} do
                if type(value) == "string" and value ~= "" then saved[field] = value end
            end
            self.settings:saveSetting("ai", saved):flush()
            self.ai_history = {}
            UIManager:show(InfoMessage:new{text = _("AI settings saved locally")})
        end,
    })
end

-- What studying a pack or deck today would hold, in words.
local function plan_note(summary)
    if summary.daily_new == nil then return string.format(_("%d cards, not started"), summary.total) end
    if summary.today == 0 then
        return (summary.waiting or 0) > 0 and string.format(_("%d later today"), summary.waiting) or _("Done today")
    end
    -- Anki on a phone does not say which cards are new.
    if not summary.new_today then return string.format(_("%d to study"), summary.today) end
    local parts = {}
    if summary.today > summary.new_today then
        table.insert(parts, string.format(_("%d reviews"), summary.today - summary.new_today))
    end
    if summary.new_today > 0 then table.insert(parts, string.format(_("%d new"), summary.new_today)) end
    return table.concat(parts, _(", "))
end

-- A deck's row in a list. `above`: the decks it is in.
local function deck_row(name, above, summary, callback)
    local started, finished = summary.daily_new ~= nil, summary.today == 0
    local note = plan_note(summary)
    return {
        row = name,
        note = above and above .. "　" .. note or note,
        value = not started and "›" or finished and ((summary.waiting or 0) > 0 and "…" or "✓") or tostring(summary.today),
        dim = started and finished,
        callback = callback,
    }
end

-- When a card comes back, in Anki's units. `after` has secs or days.
local function delay_label(after)
    if not after.secs then return string.format(_("%d days"), after.days) end
    if after.secs < 3600 then return string.format(_("%d min"), math.max(1, math.floor(after.secs / 60 + 0.5))) end
    if after.secs < 86400 then return string.format(_("%d hours"), math.floor(after.secs / 3600 + 0.5)) end
    return string.format(_("%d days"), math.floor(after.secs / 86400 + 0.5))
end

-- Full-screen list in KOReader's own file-browser style. `back` puts a
-- back arrow in the title bar; `actions` puts the menu icon there instead.
function KindleAnki:show_list(key, options)
    close_widget(self[key])
    local menu
    menu = Menu:new{
        title = options.title,
        subtitle = options.subtitle,
        item_table = options.items,
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        title_bar_fm_style = true,
        title_bar_left_icon = options.back and "chevron.left" or (options.actions and "appbar.menu") or nil,
        onLeftButtonTap = function()
            if options.back then
                close_widget(menu)
                options.back()
            elseif options.actions then
                options.actions()
            end
        end,
        -- Menu calls this after every selection as well as on close.
        close_callback = function() close_widget(menu) end,
    }
    self[key] = menu
    UIManager:show(menu)
end

-- "12:51", or with the date if that was another day. Nil for never.
local function sync_time(at)
    if not at or at <= 0 then return nil end
    return os.date(os.date("%x", at) == os.date("%x") and "%H:%M" or "%m-%d %H:%M", at)
end

function KindleAnki:library_page()
    self.packs = self.store:list()
    local paired = self.anki_sync:is_paired()
    local synced = paired and self.anki_sync:list() or {}
    local blocks, left, waiting = {}, 0, 0
    local function count(summary)
        if summary.daily_new == nil then return end
        left, waiting = left + summary.today, waiting + (summary.waiting or 0)
    end
    if paired then
        local at = 0
        for _index, pack in ipairs(synced) do at = math.max(at, tonumber(pack.synced) or 0) end
        local pending = self.anki_sync:pending_count()
        table.insert(blocks, {
            section = sync_time(at) and string.format(_("From Anki, synced %s"), sync_time(at)) or _("From Anki"),
            button = {
                text = pending > 0 and string.format(_("Sync %d"), pending) or _("Sync"),
                callback = function() self:run_anki_sync() end,
            },
        })
        if #synced == 0 then table.insert(blocks, { text = _("No decks from Anki here yet. Sync to choose and fetch them.") }) end
    end
    for _index, pack in ipairs(synced) do
        local current_pack = pack
        local summary = self.anki_sync:summary(current_pack)
        local inside = false
        for _other, parent in ipairs(synced) do
            inside = inside or parent.title .. "::" == tostring(pack.title):sub(1, #parent.title + 2)
        end
        -- A deck's cards are among those of the deck above it, too.
        if not inside then count(summary) end
        local name, above = split_deck_name(current_pack.title)
        table.insert(blocks, deck_row(name, above, summary, function() self:open_sync_deck(current_pack) end))
    end
    if #self.packs > 0 then table.insert(blocks, { section = _("Imported packs") }) end
    for _index, pack in ipairs(self.packs) do
        local current_pack = pack
        local summary = self.store:pack_summary(current_pack)
        count(summary)
        table.insert(blocks, deck_row(current_pack.title, nil, summary, function() self:open_decks(current_pack) end))
    end
    if #blocks == 0 then
        blocks = {
            { lead = _("No cards yet") },
            { text = _("Bring your decks from Anki, or import a pack you made from an .apkg file.") },
            { button = _("Sync with Anki"), primary = true, callback = function() self:open_anki_sync() end },
            { button = _("Import packs"), callback = function() self:open_import_hub() end },
        }
    elseif left > 0 then
        table.insert(blocks, 1, { small = _("Left for today"), lead = string.format(_("%d cards"), left) })
    else
        table.insert(blocks, 1, { small = waiting > 0 and string.format(_("%d later today"), waiting) or _("Today"),
            lead = waiting > 0 and _("Take a break") or _("All done") })
    end
    return blocks
end

-- Bring an open library to the front as it is now, or open one.
function KindleAnki:open_library()
    if self:refresh_library() then return end
    self.library_dialog = Screens.Page:new{
        blocks = self:library_page(),
        menu = function(anchor) self:open_library_actions(anchor) end,
        close = function()
            self:onFlushSettings()
            close_widget(self.library_dialog)
        end,
    }
    UIManager:show(self.library_dialog)
end

-- Bring an open library up to date where it is, below any dialog on top of
-- it. Returns false when it is not on screen.
function KindleAnki:refresh_library()
    local library = self.library_dialog
    if not library or not UIManager:isWidgetShown(library) then return false end
    library:update{ blocks = self:library_page() }
    return true
end

-- `anchor`: the menu icon it was opened with.
function KindleAnki:open_library_actions(anchor)
    local dialog
    -- The library stays open below, so Cancel and Back lead to it. Opened at
    -- the end of a round, the menu leaves that page first.
    local function run(action)
        return function()
            close_widget(dialog)
            if UIManager:isWidgetShown(self.done_dialog) then
                close_widget(self.done_dialog)
                self:open_library()
            end
            action()
        end
    end
    dialog = ButtonDialog:new{
        buttons = {
            {{ text = _("Sync with Anki"), align = "left", callback = run(function() self:open_anki_sync() end) }},
            {{ text = _("Import packs"), align = "left", callback = run(function() self:open_import_hub() end) }},
            {{ text = _("Manage packs"), align = "left", callback = run(function() self:open_pack_manager() end) }},
            {{ text = _("AI settings"), align = "left", callback = run(function() self:open_ai_hub() end) }},
            {{ text = _("Clean AI storage"), align = "left", callback = run(function() self:clean_ai_storage() end) }},
        },
        shrink_unneeded_width = true,
        anchor = anchor,
    }
    UIManager:show(dialog)
end

function KindleAnki:open_import_hub()
    local dialog
    local function run(action)
        return function()
            close_widget(dialog)
            action()
        end
    end
    dialog = ButtonDialog:new{
        title = _("Import packs"),
        buttons = {
            {{ text = _("Phone or computer browser (recommended)"), align = "left",
               callback = run(function() self:open_browser_import() end) }},
            {{ text = _("A file already on this Kindle"), align = "left",
               callback = run(function() self:import_pack() end) }},
            {{ text = _("Computer converter over Wi-Fi"), align = "left",
               callback = run(function() self:import_from_computer() end) }},
            {{ text = _("Cancel"), callback = function() close_widget(dialog) end }},
        },
    }
    UIManager:show(dialog)
end

function KindleAnki:open_ai_hub()
    local dialog
    local function run(action)
        return function()
            close_widget(dialog)
            action()
        end
    end
    dialog = ButtonDialog:new{
        title = _("AI settings"),
        buttons = {
            {{ text = _("Phone or computer browser (recommended)"), align = "left",
               callback = run(function() self:open_browser_import("ai") end) }},
            {{ text = _("Type it on the Kindle"), align = "left",
               callback = run(function() self:open_ai_settings() end) }},
            {{ text = _("Computer converter over Wi-Fi"), align = "left",
               callback = run(function() self:open_ai_share_import() end) }},
            {{ text = _("Cancel"), callback = function() close_widget(dialog) end }},
        },
    }
    UIManager:show(dialog)
end

function KindleAnki:clean_ai_storage()
    local removed, total = self.store:cleanup_ai_space()
    local used = math.floor(total / 1024)
    UIManager:show(InfoMessage:new{
        text = removed > 0 and string.format(_("Removed %d old AI chats. About %d KB remain."), removed, used)
            or string.format(_("Nothing to clean: AI chats use %d KB. The oldest go once they pass %d MB."),
                used, math.floor(Store.AI_MAX_TOTAL_BYTES / 1024 / 1024)),
    })
end

function KindleAnki:open_pack_manager()
    self.packs = self.store:list()
    if #self.packs == 0 then
        UIManager:show(InfoMessage:new{text = _("No packs to manage.")})
        self:open_library()
        return
    end
    local items = {}
    -- Not `for _, pack`: that would shadow the translation function `_`.
    for _index, pack in ipairs(self.packs) do
        local current_pack = pack
        table.insert(items, {
            text = current_pack.title,
            mandatory = _("Delete"),
            callback = function()
                self:confirm_delete_pack(current_pack, function() self:open_pack_manager() end)
            end,
        })
    end
    self:show_list("manage_dialog", {
        title = _("Manage packs"),
        subtitle = _("Tap a pack to delete it with its progress and AI chats."),
        items = items,
        back = function() self:open_library() end,
    })
end

function KindleAnki:confirm_delete_pack(pack, after)
    UIManager:show(ConfirmBox:new{
        text = string.format(
            _("Delete %s? Study progress and AI chats for this pack will be removed."),
            pack.title or _("this pack")
        ),
        ok_text = _("Delete"),
        ok_callback = function()
            local ok, err = self.store:delete_pack(pack)
            if not ok then
                UIManager:show(InfoMessage:new{
                    text = string.format(_("Could not delete pack: %s"), error_text(err)),
                })
            else
                UIManager:show(InfoMessage:new{
                    text = string.format(_("Deleted %s"), pack.title or _("this pack")),
                })
            end
            if after then after() end
        end,
        cancel_callback = function()
            if after then after() end
        end,
    })
end

local function generate_pairing_code()
    -- Four digits are only safe because the server locks after a few wrong
    -- tries (WebServer.MAX_AI_ATTEMPTS); the code itself must not be
    -- predictable, so prefer the kernel RNG over a clock seed.
    local urandom = io.open("/dev/urandom", "rb")
    if urandom then
        local bytes = urandom:read(4)
        urandom:close()
        if bytes and #bytes == 4 then
            local b1, b2, b3, b4 = bytes:byte(1, 4)
            return string.format("%04d", (((b1 * 256 + b2) * 256 + b3) * 256 + b4) % 10000)
        end
    end
    math.randomseed(os.time() * 1000 + math.floor((os.clock() % 1) * 1000))
    return string.format("%04d", math.random(0, 9999))
end

function KindleAnki:attach_webserver(server)
    server.store = self.store
    server.on_result = function(result, update) self:on_web_import_result(result, update) end
    server.on_ai_settings = function(payload) return self:on_web_ai_settings(payload) end
    server.ai_configured = function()
        local config = self:ai_config()
        return config.endpoint ~= "" or config.api_key ~= ""
    end
    server.on_delete_pack = function(pack) return self:on_web_delete_pack(pack) end
    server.on_update = function(path) return UpdateScreen.from_file(self, path, true) end
    server.on_anki = function(order) return AnkiPage.answer(self, order) end
    server.on_idle_stop = function()
        if WebServer.active == server then WebServer.active = nil end
        UIManager:show(InfoMessage:new{text = _("Import page closed after 30 minutes without visits.")})
    end
end

-- `focus` is "ai" when opened from AI settings, "anki" from syncing: the same
-- page, at that tab.
function KindleAnki:open_browser_import(focus)
    if WebServer.active and WebServer.active:is_running() then
        self:attach_webserver(WebServer.active)
        self:show_browser_import_dialog(focus)
        return
    end
    local function work()
        local server = WebServer:new{
            store = self.store,
            port = tonumber(self.settings:readSetting("web_port", WebServer.DEFAULT_PORT)) or WebServer.DEFAULT_PORT,
            upload_path = self.store:pack_dir() .. "/.upload.kindle-anki.zip",
            ai_code = generate_pairing_code(),
        }
        self:attach_webserver(server)
        local ok, err = server:start()
        if not ok then
            UIManager:show(InfoMessage:new{
                text = string.format(_("Could not open the import page: %s"), tostring(err)),
            })
            return
        end
        WebServer.active = server
        self:show_browser_import_dialog(focus)
    end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and NetworkMgr and NetworkMgr.runWhenOnline then
        NetworkMgr:runWhenOnline(work)
    else
        work()
    end
end

function KindleAnki:show_browser_import_dialog(focus)
    local url = WebServer.active:url()
    local code = WebServer.active.ai_code or ""
    local has_ip = not url:find("<kindle-ip>", 1, true)
    self.web_imported = false
    -- Opened from KOReader's menu there is no library below to go back to.
    local function show_imported()
        if self.web_imported and not self:refresh_library() then self:open_library() end
        self.web_imported = false
    end
    local function stop()
        if WebServer.active then
            WebServer.active:stop()
            WebServer.active = nil
        end
        show_imported()
        UIManager:show(InfoMessage:new{text = _("Import page closed.")})
    end
    local wifi_note = has_ip and _("Phone and Kindle must be on the same Wi-Fi. If you scan with WeChat, tap ··· at the top right and open the page in your browser; choosing files works better there.")
        or _("No Wi-Fi address found. Check that the Kindle is connected to Wi-Fi, then open this page again.")
    local code_note = string.format(_("Pairing code (for AI settings and Anki sync): %s"), code)
    local title, notes = _("Import via browser"), nil
    if focus == "anki" then
        title = _("Sync with Anki from a phone or computer")
        notes = { code_note, _("Open the page's Anki tab and enter this code. There you can connect to Anki, paste a password, choose decks and sync."), wifi_note }
    elseif focus == "ai" then
        title = _("Set up AI from a phone or computer")
        notes = { code_note, _("Fill in the page's AI tab and enter this code. The key is saved on this Kindle only."), wifi_note }
    else
        notes = { wifi_note, code_note }
    end
    table.insert(notes, _("The page keeps working until you tap Stop here, quit KOReader, or nobody visits it for 30 minutes. You can leave this screen and come back later."))
    local ok, dialog = pcall(function()
        local ImportDialog = require("importdialog")
        return ImportDialog:new{
            title = title,
            lead = _("Scan with your phone camera, or type this address in a browser:"),
            url = url,
            -- The page opens its AI tab for #ai, its Anki tab for #anki.
            qr_text = focus and (url .. "#" .. focus) or url,
            show_qr = has_ip,
            notes = notes,
            keep_text = _("Keep it running"),
            stop_text = _("Stop now"),
            on_keep = show_imported,
            on_stop = stop,
        }
    end)
    if ok and dialog then
        UIManager:show(dialog)
        return
    end
    -- Some KOReader build lacks a widget the QR screen uses: plain text.
    UIManager:show(ConfirmBox:new{
        title = title,
        text = _("Open this address in your phone or computer browser (same Wi-Fi):")
            .. "\n\n" .. url .. "\n\n"
            .. (focus and "" or (_("Pick the .apkg in the page, convert it there, and it lands on this Kindle.") .. "\n\n"))
            .. table.concat(notes, "\n\n"),
        ok_text = _("Keep it running"),
        cancel_text = _("Stop now"),
        ok_callback = show_imported,
        cancel_callback = stop,
    })
end

function KindleAnki:on_web_ai_settings(payload)
    if type(payload) ~= "table" then
        return { ok = false, error = "missing settings" }
    end
    local incoming = {}
    for _, field in ipairs({ "endpoint", "model", "api_key", "system_prompt" }) do
        local value = payload[field]
        if type(value) == "string" and value ~= "" then incoming[field] = value end
    end
    if incoming.endpoint and not incoming.endpoint:match("^https?://") then
        return { ok = false, error = _("AI endpoint must be an http:// or https:// URL") }
    end
    if next(incoming) == nil then
        return { ok = false, error = "nothing to save; fill at least one field" }
    end
    local saved = self.settings:readSetting("ai", {})
    if type(saved) ~= "table" then saved = {} end
    -- Same merge rule as the computer flow: only fields the sender actually
    -- filled in are overwritten; the key is stored on the Kindle only.
    for field, value in pairs(incoming) do saved[field] = value end
    self.settings:saveSetting("ai", saved):flush()
    local key = incoming.api_key or ""
    local masked = key ~= ""
        and (string.rep("•", math.max(#key - 4, 0)) .. key:sub(-4)) or ""
    UIManager:show(InfoMessage:new{text = _("AI settings saved locally")})
    return {
        ok = true,
        endpoint = incoming.endpoint or "",
        model = incoming.model or "",
        key_masked = masked,
    }
end

function KindleAnki:on_web_delete_pack(pack)
    -- Deletion itself is the store's job; its guards only ever touch packs
    -- inside the library folders and clean progress and AI chats with them.
    local ok, err = self.store:delete_pack(pack)
    if not ok then
        UIManager:show(InfoMessage:new{
            text = string.format(_("Could not delete pack: %s"), error_text(err)),
        })
        return { ok = false, error = error_text(err or "could not delete pack") }
    end
    self:leave_pack(pack._path)
    self:refresh_library()
    UIManager:show(InfoMessage:new{
        text = string.format(_("Deleted %s"), pack.title or _("this pack")),
    })
    return { ok = true, title = tostring(pack.title or "") }
end

local function imported_message(title, existing, update)
    if update and not existing then
        local text = string.format(_("Updated %s. Progress kept for %d cards, %d new."), title, update.kept, update.added)
        if update.removed > 0 then text = text .. string.format(_(" %d removed."), update.removed) end
        return text
    end
    if existing then
        return string.format(_("Another pack named %s is already on this Kindle. Delete it first, or give the new one another title."), title)
    end
    return string.format(_("Imported %s"), title)
end

-- End a session on a pack that was replaced or deleted from the browser page:
-- its cards would be saved to nothing, or to another pack of the same name.
function KindleAnki:leave_pack(path)
    if path and self.pack and self.pack._path == path then
        -- A window on top of the card would go on with it.
        if UIManager:isWidgetShown(self.over_card) then close_widget(self.over_card) end
        close_widget(self.card_view)
        close_widget(self.done_dialog)
        close_widget(self.deck_action_dialog)
        if UIManager:isWidgetShown(self.deck_dialog) then close_widget(self.deck_dialog) end
        close_widget(self.library_dialog)
        self.pack, self.steps, self.over_card = nil, {}, nil
        self:open_library()
    end
end

function KindleAnki:confirm_removal(pack, update, ok_callback)
    UIManager:show(ConfirmBox:new{
        text = string.format(_("The new version of %s lacks %d cards this Kindle has. Update anyway? Those cards and their progress will be removed; %d cards keep theirs."),
            tostring(pack.title or ""), update.removed, update.kept),
        ok_text = _("Update"),
        cancel_text = _("Cancel"),
        ok_callback = ok_callback,
        cancel_callback = function() self:open_library() end,
    })
end

-- Before a sync ordered from the browser page: close what shows synced cards.
-- Returns false while a card is being studied; the reader comes first.
function KindleAnki:leave_synced_decks()
    if UIManager:isWidgetShown(self.card_view) then return false end
    if self.pack and self.pack.sync then
        local shown = UIManager:isWidgetShown(self.done_dialog) or UIManager:isWidgetShown(self.deck_action_dialog)
        close_widget(self.done_dialog)
        close_widget(self.deck_action_dialog)
        self.pack, self.steps = nil, {}
        if shown then self:open_library() end
    end
    return true
end

function KindleAnki:on_web_import_result(result, update)
    self:leave_pack(update and update.old_path)
    if result.ok and not result.existing then
        self.web_imported = true
        self:refresh_library()
    end
    if result.ok and update then
        UIManager:show(InfoMessage:new{text = imported_message(tostring(result.title or ""), false, update)})
    elseif result.ok and result.existing then
        UIManager:show(InfoMessage:new{text = imported_message(tostring(result.title or ""), true)})
    elseif result.ok then
        UIManager:show(InfoMessage:new{
            text = string.format(_("Imported %s"), tostring(result.title or "")),
        })
    else
        UIManager:show(InfoMessage:new{
            text = string.format(_("Could not import pack: %s"), error_text(result.error or "")),
        })
    end
end

function KindleAnki:import_from_computer()
    local dialog
    dialog = InputDialog:new{
        title = _("Computer IP"),
        description = _("Open the converter on your computer first. Enter the IP shown in that window. Same Wi-Fi, no USB."),
        input = self.store:computer_host(),
        input_hint = "192.168.x.x",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function()
                close_widget(dialog)
                self:open_library()
            end },
            { text = _("Look up packs"), is_enter_default = true, callback = function()
                local host = dialog:getInputText()
                close_widget(dialog)
                self.store:set_computer_host(host)
                self:fetch_computer_packs(host)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function KindleAnki:fetch_computer_packs(host)
    local function work()
        local busy = show_busy(_("Looking up packs…"))
        local packs, err = self.store:list_computer_packs(host)
        close_widget(busy)
        if not packs then
            UIManager:show(InfoMessage:new{
                text = string.format(_("Could not reach computer: %s"), error_text(err)),
            })
            self:open_library()
            return
        end
        if #packs == 0 then
            UIManager:show(InfoMessage:new{text = _("No packs on the computer. Convert a deck first.")})
            self:open_library()
            return
        end
        local buttons = {}
        for index, item in ipairs(packs) do
            local name = item.name or tostring(index)
            local pack_id = tonumber(item.id)
            if pack_id == nil then pack_id = index - 1 end
            local display = name:gsub("%.kindle%-anki%.zip$", "")
            table.insert(buttons, {{
                text = display,
                align = "left",
                callback = function()
                    close_widget(self.computer_dialog)
                    self:download_computer_pack(host, name, pack_id)
                end,
            }})
        end
        table.insert(buttons, {{
            text = _("Back"),
            callback = function()
                close_widget(self.computer_dialog)
                self:open_library()
            end,
        }})
        self.computer_dialog = ButtonDialog:new{
            title = _("Import from computer"),
            buttons = buttons,
            rows_per_page = 8,
        }
        UIManager:show(self.computer_dialog)
    end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and NetworkMgr and NetworkMgr.runWhenOnline then
        NetworkMgr:runWhenOnline(work)
    else
        work()
    end
end

function KindleAnki:download_computer_pack(host, name, pack_id, options)
    local busy = show_busy(_("Downloading pack…"))
    local pack, err, existing, update = self.store:import_from_computer(host, name, nil, pack_id, options)
    close_widget(busy)
    if not pack then
        UIManager:show(InfoMessage:new{
            text = string.format(_("Could not import pack: %s"), error_text(err)),
        })
        self:open_library()
        return
    end
    if update and update.confirm then
        self:confirm_removal(pack, update, function()
            self:download_computer_pack(host, name, pack_id, { allow_removal = true })
        end)
        return
    end
    UIManager:show(InfoMessage:new{
        text = imported_message(pack.title or name, existing, update),
    })
    self:open_library()
end

function KindleAnki:import_pack()
    local ok, PathChooser = pcall(require, "ui/widget/pathchooser")
    if not ok then
        UIManager:show(InfoMessage:new{
            text = _("This KOReader build has no file picker. Copy the pack to /mnt/us/kindle-anki/packs/. The legacy folder /mnt/us/folo-anki/ still works."),
        })
        return
    end
    UIManager:show(PathChooser:new{
        title = _("Import pack"),
        path = "/mnt/us",
        select_file = true,
        select_directory = false,
        file_filter = function(filename)
            filename = tostring(filename or ""):lower()
            return filename:match("%.kindle%-anki%.json$")
                or filename:match("%.folo%-kindle%.json$")
                or filename:match("%.kindle%-anki%.zip$")
                or filename:match("%.folo%-kindle%.zip$")
                or filename:match("%.zip$")
        end,
        onConfirm = function(file_path)
            self:import_file(file_path)
        end,
    })
end

function KindleAnki:import_file(file_path, options)
    if UpdateScreen.is_update(file_path) then return UpdateScreen.from_file(self, file_path) end
    local busy = show_busy(_("Importing pack…"))
    local pack, err, existing, update = self.store:import_from_path(file_path, options)
    close_widget(busy)
    if not pack then
        UIManager:show(InfoMessage:new{
            text = string.format(_("Could not import pack: %s"), error_text(err)),
        })
        self:open_library()
        return
    end
    if update and update.confirm then
        self:confirm_removal(pack, update, function()
            self:import_file(file_path, { allow_removal = true })
        end)
        return
    end
    UIManager:show(InfoMessage:new{
        text = imported_message(pack.title or file_path, existing, update),
    })
    self:open_library()
end

function KindleAnki:decks_page(pack)
    local summary = self.store:pack_summary(pack)
    local blocks = {
        summary.daily_new == nil and { text = string.format(_("%d cards, not started"), summary.total) }
            or summary.today > 0 and { small = _("Left for today"), lead = string.format(_("%d cards"), summary.today) }
            or { small = _("Today"), lead = _("All done") },
        { section = _("Decks") },
    }
    for _index, deck in ipairs(pack.decks) do
        local current_deck = deck
        table.insert(blocks, deck_row(display_deck_name(current_deck), nil, self.store:deck_summary(pack, current_deck),
            function() self:open_deck_actions(current_deck) end))
    end
    return blocks
end

function KindleAnki:open_decks(pack)
    self.pack = pack
    close_widget(self.deck_dialog)
    -- One deck: its pack screen would be a list of one, so skip it.
    self.single_deck = #pack.decks == 1
    if self.single_deck then
        self:open_deck_actions(pack.decks[1])
        return
    end
    self.deck_dialog = Screens.Page:new{
        title = pack.title,
        blocks = self:decks_page(pack),
        back = function()
            close_widget(self.deck_dialog)
            self:open_library()
        end,
    }
    UIManager:show(self.deck_dialog)
end

function KindleAnki:open_deck_actions(deck)
    self.deck = deck
    close_widget(self.deck_action_dialog)
    if not self.store:daily_new_for(self.pack) then
        self:ask_daily_new(deck, false)
        return
    end
    local summary = self.store:deck_summary(self.pack, deck)
    local function go(action)
        return function()
            close_widget(self.deck_action_dialog)
            action()
        end
    end
    local study_button
    if summary.today > 0 then
        study_button = { text = string.format("%s (%d)", _("Start studying"), summary.today),
            callback = go(function() self:begin_session(deck, "study") end) }
    else
        study_button = { text = summary.waiting > 0 and _("Study more") or _("Done for today. Study more"),
            callback = go(function() self:ask_extra_count(deck) end) }
    end
    local buttons = {
        { study_button },
        {
            { text = string.format("%s (%d)", _("Retry missed"), summary.missed), enabled = summary.missed > 0,
              callback = go(function() self:begin_session(deck, "errors") end) },
            { text = string.format("%s (%d)", _("Starred cards"), summary.starred), enabled = summary.starred > 0,
              callback = go(function() self:begin_session(deck, "starred") end) },
        },
        {
            { text = string.format("%s (%d)", _("Browse cards"), summary.total),
              callback = go(function() self:begin_session(deck, "browse") end) },
            { text = string.format(_("Cards per day (%d)"), summary.daily_new),
              callback = go(function() self:ask_daily_new(deck, true) end) },
        },
        {
            { text = _("Back"), callback = go(function() self:leave_deck() end) },
        },
    }
    if (summary.stopped or 0) > 0 then
        table.insert(buttons, #buttons, {
            { text = string.format("%s (%d)", _("Cards taken out of study"), summary.stopped),
              callback = go(function() self:begin_session(deck, "stopped") end) },
        })
    end
    self.deck_action_dialog = ButtonDialog:new{
        title = display_deck_name(deck) .. "\n"
            .. string.format(_("Today: %d reviews, %d new"), summary.due, summary.new_today) .. "\n"
            .. (summary.waiting > 0 and string.format(_("%d missed cards come back in a few minutes"), summary.waiting) .. "\n" or "")
            .. string.format(_("%d cards, %d not started yet"), summary.total, summary.new),
        title_align = "center",
        buttons = buttons,
        -- A tap beside the window goes back, not out of Kindle Anki.
        tap_close_callback = function() self:leave_deck() end,
    }
    UIManager:show(self.deck_action_dialog)
end

-- Where "back" from a deck goes: the pack's deck list, or the library when
-- the pack has a single deck and its list was skipped.
function KindleAnki:leave_deck()
    self.store:flush_progress()
    if self.single_deck or not self.pack then
        self:open_library()
    else
        self:open_decks(self.pack)
    end
end

function KindleAnki:ask_count(title, description, default_value, confirm_label, on_ok, on_cancel)
    local dialog
    dialog = InputDialog:new{
        title = title,
        description = description,
        input = tostring(default_value or Store.DEFAULT_DAILY_NEW),
        input_hint = "1-999",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function()
                close_widget(dialog)
                if on_cancel then on_cancel() end
            end },
            { text = confirm_label or _("Save"), is_enter_default = true, callback = function()
                local count = Store.clamp_count(dialog:getInputText())
                if not count then
                    UIManager:show(InfoMessage:new{text = _("Enter a number from 1 to 999.")})
                    return
                end
                close_widget(dialog)
                on_ok(count)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function KindleAnki:ask_daily_new(deck, changing)
    local current = self.store:daily_new_for(self.pack) or Store.DEFAULT_DAILY_NEW
    self:ask_count(
        _("How many new cards per day?"),
        _("Cards due for review come on top. You can change this any time."),
        current,
        _("Save"),
        function(count)
            self.store:set_daily_new(self.pack, count)
            self:open_deck_actions(deck)
        end,
        function()
            if changing or self.store:daily_new_for(self.pack) then
                self:open_deck_actions(deck)
            else
                self:leave_deck()
            end
        end
    )
end

function KindleAnki:ask_extra_count(deck)
    self:ask_count(
        _("How many more cards today?"),
        _("New cards first, then early reviews. Only for today: tomorrow still uses your daily number."),
        10,
        _("Start studying"),
        function(count)
            self:begin_session(deck, "extra", count)
        end,
        function()
            self:open_deck_actions(deck)
        end
    )
end

function KindleAnki:start_studying(deck)
    local cards = self.store:build_session(self.pack, deck, "study")
    if #cards > 0 then
        self:begin_session(deck, "study")
        return
    end
    self:ask_extra_count(deck)
end

function KindleAnki:begin_session(deck, mode, extra_count)
    self.deck = deck
    self.session_mode = mode or "study"
    self.cards, self.session_meta = self.store:build_session(self.pack, deck, self.session_mode, extra_count)
    self.card_position = 1
    self.steps = {}
    self.selected = {}
    self._browse_rate_unlocked = false
    self.ai_history = {}
    self.session_tally = { again = 0, hard = 0, good = 0, easy = 0 }
    if #self.cards == 0 then
        local message = self.session_mode == "extra" and _("No more cards left to study.")
            or self.session_mode == "starred" and _("No starred cards in this deck.")
            or self.session_mode == "errors" and _("No missed cards to retry.")
            or _("No cards available for this mode.")
        UIManager:show(InfoMessage:new{text = message})
        self:open_deck_actions(deck)
        return
    end
    self:show_card()
end

function KindleAnki:begin_deck(deck)
    self:start_studying(deck)
end

function KindleAnki:exit_session()
    close_widget(self.card_view)
    self:leave_round()
end

-- After a round: a synced deck was opened from the library, a pack's deck has
-- a screen of its own.
function KindleAnki:leave_round()
    if self.pack.sync then return self:open_library() end
    self.store:flush_progress()
    -- The lists below the deck's window show what is left now.
    self:refresh_library()
    if UIManager:isWidgetShown(self.deck_dialog) then self.deck_dialog:update{ blocks = self:decks_page(self.pack) } end
    self:open_deck_actions(self.deck)
end

local IMAGE_MAX_WIDTH_RATIO = 0.90
local IMAGE_MAX_HEIGHT_RATIO = 0.50

local function html_escape(value)
    return util.htmlEscape(tostring(value or "")):gsub("\n", "<br/>")
end

local function html_attribute(value)
    -- util.htmlEscape also encodes '/', which KOReader's MuPDF resource
    -- loader may keep literally when it resolves an image src. Only encode
    -- characters that are meaningful inside a quoted HTML attribute here.
    return tostring(value or "")
        :gsub("&", "&amp;")
        :gsub('"', "&quot;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
end

local function image_reference_size(reference)
    if type(reference) ~= "table" then return 600, 400 end
    return tonumber(reference.width) or 600, tonumber(reference.height) or 400
end

local function image_display_size(width, height)
    width = math.max(1, tonumber(width) or 1)
    height = math.max(1, tonumber(height) or 1)
    local page_width = math.max(1, Screen:getWidth() - Screen:scaleBySize(48))
    local page_height = math.max(1, Screen:getHeight() - Screen:scaleBySize(120))
    local max_width = math.max(1, math.floor(page_width * IMAGE_MAX_WIDTH_RATIO))
    local max_height = math.max(1, math.floor(page_height * IMAGE_MAX_HEIGHT_RATIO))
    -- Fit inside both caps and keep the smaller result so a tall image is
    -- limited by height and a wide image is limited by width.
    local scale = math.min(max_width / width, max_height / height)
    return math.max(1, math.floor(width * scale)), math.max(1, math.floor(height * scale))
end

function KindleAnki:card_image_html(card, fields)
    local images = {}
    local media_dir = self.pack and self.pack.media_dir
    if type(media_dir) ~= "string" then return "" end
    for _, field in ipairs(fields or { "front_images" }) do
        for _, reference in ipairs(card[field] or {}) do
            local name = type(reference) == "table" and reference.name or reference
            local width, height = image_reference_size(reference)
            if type(name) == "string" and name ~= "" then
                local display_width, display_height = image_display_size(width, height)
                -- Relative to "/", where screens.lua lets MuPDF look.
                local source = pack_directory(self.pack):sub(2) .. "/" .. media_dir .. "/" .. name
                table.insert(images, string.format(
                    '<div style="text-align:center;margin-top:8px;margin-bottom:12px">'
                        .. '<img src="%s" width="%d" height="%d" '
                        .. 'style="display:block;margin-left:auto;margin-right:auto;width:%dpx;height:%dpx" alt="%s"/></div>',
                    html_attribute(source), display_width, display_height,
                    display_width, display_height, html_attribute(name)
                ))
            end
        end
    end
    return table.concat(images, "\n")
end

local function html_wants_field(fields, name)
    if not fields then return false end
    for _, field in ipairs(fields) do
        if field == name then return true end
    end
    return false
end

-- Text sizes for cards; 20 is KOReader's own for such windows.
local TEXT_SIZES = { 14, 16, 18, 20, 22, 25, 28, 32 }
local STANDARD_SIZE = 4

function KindleAnki:text_size_step()
    local saved = self.settings and tonumber(self.settings:readSetting("card_text_size"))
    for step, size in ipairs(TEXT_SIZES) do
        if size == saved then return step end
    end
    return STANDARD_SIZE
end

-- Whether the question, repeated above the answer, would take so much of the
-- screen that the answer is hard to see. An estimate: a Chinese character is as
-- wide as the text is high, others half of that.
function KindleAnki:question_fills_screen(text)
    local em = Screen:scaleBySize(TEXT_SIZES[self:text_size_step()]) * 0.9
    local per_line = math.max(1, (Screen:getWidth() - Screen:scaleBySize(48)) / em)
    local lines = 0
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        local all = character_count(line)
        local narrow = select(2, line:gsub("[%z\1-\127\194-\223]", ""))
        lines = lines + math.max(1, math.ceil((all - narrow / 2) / per_line))
    end
    return lines * em * 1.3 > (Screen:getHeight() - Screen:scaleBySize(120)) / 2
end

-- A text and its marks without the first `bytes` and the space after them.
local function cut_start(text, marks, bytes)
    local rest = text:sub(bytes + 1)
    local blank = #rest:match("^%s*")
    local gone, kept = character_count(text:sub(1, bytes + blank)), {}
    for _index, mark in ipairs(type(marks) == "table" and marks or {}) do
        local first, last = math.max(mark[1], gone), mark[1] + mark[2]
        if last > first then table.insert(kept, { first - gone, last - first, mark[3] }) end
    end
    return rest:sub(blank + 1), kept
end

-- The characters of a text that can be seen: { char, last byte, whether it is
-- the first of its line }.
local function visible_characters(text)
    local chars, line_start = {}, true
    for char, after in text:gmatch("([%z\1-\127\194-\244][\128-\191]*)()") do
        if char == "\n" then
            line_start = true
        elseif not char:find("^%s$") and char ~= "\194\160" and char ~= "\227\128\128" then
            table.insert(chars, { char, after - 1, line_start })
            line_start = false
        end
    end
    return chars
end

-- How many bytes at the start of `back` say the question again, or nil. Only
-- whole lines count, so "Ode (by Keats)" after "Ode" stays. With `hint` the
-- question may have one short last line that the back lacks, such as "Think,
-- then turn the card"; a gap to fill in is no such line.
local function repeated_question(question, back, hint)
    local asked, answered = visible_characters(question), visible_characters(back)
    local same = 0
    while asked[same + 1] and answered[same + 1] and asked[same + 1][1] == answered[same + 1][1] do same = same + 1 end
    -- A shorter one may as well be the first item of a list.
    if same < 4 or answered[same + 1] and not answered[same + 1][3] then return nil end
    local left = #asked - same
    if left > 0 then
        if not hint or not asked[same + 1][3] or left > 30 or same < 10 or same < 2 * left then return nil end
        local line = {}
        for index = same + 1, #asked do
            if index > same + 1 and asked[index][3] then return nil end
            table.insert(line, asked[index][1])
        end
        line = table.concat(line)
        if line:find("[%[_]") or line:find("()", 1, true) or line:find("（）", 1, true) then return nil end
        -- "____ is the capital" and "Paris is the capital" end the same.
        local last = same + 1
        while answered[last + 1] and not answered[last + 1][3] do last = last + 1 end
        local alike = 0
        while alike < left and last - alike > same and answered[last - alike]
                and asked[#asked - alike][1] == answered[last - alike][1] do alike = alike + 1 end
        if alike * 3 >= left then return nil end
    end
    return answered[same][2]
end

-- The back as the answer page shows it, and its marks: without the question,
-- which stands above it anyway, and for a choice without a first line of just
-- the right letters, which the page shows larger.
local function answer_text(card)
    local back, marks = tostring(card.back or ""), card.back_marks
    local front = tostring(card.front or "")
    local bytes
    if card.type == "choice" then
        for _index, separator in ipairs({ ".", "、", "．" }) do
            local lines = { front }
            for index, option in ipairs(card.options) do table.insert(lines, option_letter(index) .. separator .. option) end
            bytes = bytes or repeated_question(table.concat(lines, "\n"), back)
        end
    end
    bytes = bytes or repeated_question(front, back, true)
    if bytes then
        local rest, rest_marks = cut_start(back, marks, bytes)
        -- A back that has nothing else stays, unless its pictures are drawn.
        if rest ~= "" or textviewer_renders_html() and #(card.back_images or {}) > 0 then back, marks = rest, rest_marks end
    end
    if card.type ~= "choice" then return back, marks end
    local first = back:match("^[^\n]*")
    if first:find("[^%a%s,，、.。]") or not first:find("%a") then return back, marks end
    local letters, seen = {}, first:gsub("[^%a]", "")
    for _index, index in ipairs(card.correct_indices) do table.insert(letters, option_letter(index + 1)) end
    table.sort(letters)
    if seen:upper() ~= table.concat(letters) then return back, marks end
    return cut_start(back, marks, #first)
end

-- The whole card as role-tagged blocks, shared by the HTML view and the
-- plain-text fallback. Roles: "status" (what was typed), "question", "muted"
-- (the question, repeated above the answer), "main" (the answer), "options",
-- and "rule" (the line between question and answer). `picked` are the options
-- chosen. The second result says that the answer comes first, because the
-- question is long.
function KindleAnki:card_text_blocks(card, prefix, include_back, picked)
    local blocks = {}
    if prefix and prefix ~= "" then table.insert(blocks, { role = "status", text = prefix }) end
    local options, options_marks
    if card.type == "choice" then
        local lines, correct = {}, {}
        local position = 0
        for _index, option in ipairs(include_back and card.correct_indices or {}) do correct[option + 1] = true end
        for index, option in ipairs(card.options) do
            local label = option_letter(index) .. ". "
            local line = label .. option .. (correct[index] and "  ✓" or include_back and picked and picked[index] and "  ✗" or "")
            table.insert(lines, line)
            for _mark, mark in ipairs(card.options_marks and card.options_marks[index] or {}) do
                options_marks = options_marks or {}
                table.insert(options_marks, { position + #label + mark[1], mark[2], mark[3] })
            end
            position = position + character_count(line) + 1
        end
        options = table.concat(lines, "\n")
    end
    -- A side that is only images has empty text; leave its block out.
    local front = tostring(card.front or "")
    if include_back then
        local back, back_marks = answer_text(card)
        local question, answer = {}, {}
        if front ~= "" then table.insert(question, { role = "muted", text = front, marks = card.front_marks }) end
        if options then table.insert(question, { role = "muted", text = options, marks = options_marks }) end
        if back ~= "" then table.insert(answer, { role = "main", text = back, marks = back_marks }) end
        -- Images of the back count only where they are drawn with the text.
        local has_answer = back ~= "" or textviewer_renders_html() and #(card.back_images or {}) > 0
        local answer_first = has_answer and front ~= ""
            and self:question_fills_screen(front .. (options and "\n" .. options or ""))
        for _index, block in ipairs(answer_first and answer or question) do table.insert(blocks, block) end
        table.insert(blocks, { role = "rule", text = "" })
        for _index, block in ipairs(answer_first and question or answer) do table.insert(blocks, block) end
        return blocks, answer_first
    end
    if front ~= "" then table.insert(blocks, { role = "question", text = front, marks = card.front_marks }) end
    if options then table.insert(blocks, { role = "options", text = options, marks = options_marks }) end
    return blocks
end

-- The card's font lacks most raised and lowered characters, so they are drawn
-- as ordinary ones, raised or lowered.
local RAISED, LOWERED = TypedAnswer.RAISED, TypedAnswer.LOWERED

-- A side's text as HTML, with what the pack marks in it: [start, length,
-- kind] in characters, kind "b" for bold, "sup" or "sub". Text written
-- "f_(ck)" for screens without HTML is drawn as a real subscript here.
-- KOReader's Chinese font has no bold face: those characters get a thicker
-- stroke, in the text's `colour`.
local function marked_html(text, marks, colour)
    local chars = {}
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do table.insert(chars, char) end
    local bold, script, group = {}, {}, {}
    for number, mark in ipairs(type(marks) == "table" and marks or {}) do
        for index = math.max(1, mark[1] + 1), math.min(#chars, mark[1] + mark[2]) do
            if mark[3] == "b" then
                bold[index] = chars[index]:byte() >= 0xE2 and "thick" or "b"
            else
                script[index], group[index] = mark[3], number
            end
        end
    end
    for index, char in ipairs(chars) do
        if not script[index] and (RAISED[char] or LOWERED[char]) then
            chars[index] = RAISED[char] or LOWERED[char]
            script[index] = RAISED[char] and "sup" or "sub"
        end
    end
    local html, first = {}, 1
    for index = 1, #chars do
        if index == #chars or bold[index + 1] ~= bold[index] or script[index + 1] ~= script[index]
                or group[index + 1] ~= group[index] then
            local run, kind = table.concat(chars, "", first, index), script[first]
            if group[first] then
                run = run:match("^[%^_]%((.*)%)$") or run:match("^[%^_](.+)$") or run
            end
            run = html_escape(run)
            if kind then run = string.format('<%s style="font-size:0.7em">%s</%s>', kind, run, kind) end
            if bold[first] == "thick" then
                run = string.format('<span style="-webkit-text-stroke-width:0.04em;-webkit-text-stroke-color:%s">%s</span>',
                    colour or "#000000", run)
            elseif bold[first] then
                run = "<b>" .. run .. "</b>"
            end
            table.insert(html, run)
            first = index + 1
        end
    end
    return table.concat(html)
end

local BLOCK_STYLES = {
    status = "margin-bottom:0.9em;font-weight:bold",
    muted = "margin-bottom:0.6em;font-size:0.95em;color:#555555",
    question = "margin-bottom:0.7em;font-size:1.4em;line-height:1.45",
    main = "margin-bottom:0.8em;font-size:1.25em;line-height:1.5",
    options = "margin-bottom:0.8em;font-size:1.15em;line-height:1.6",
}

local function block_html(role, text, marks)
    return string.format('<div style="%s">%s</div>', BLOCK_STYLES[role],
        marked_html(text, marks, role == "muted" and "#555555"))
end

local function plain_card_text(blocks)
    local parts = {}
    for _, block in ipairs(blocks) do
        table.insert(parts, block.role == "rule" and "────────" or block.text)
    end
    return table.concat(parts, "\n\n")
end

function KindleAnki:card_html(card, fields, prefix, include_back, picked)
    local blocks = {}
    local text_blocks, answer_first = self:card_text_blocks(card, prefix, include_back, picked)
    local back_images = include_back and html_wants_field(fields, "back_images")
        and self:card_image_html(card, { "back_images" }) or ""
    for _, block in ipairs(text_blocks) do
        if block.role == "rule" then
            if answer_first and back_images ~= "" then table.insert(blocks, back_images) end
            -- A question that is only images keeps them above the line, so
            -- the answer is not shown without its question.
            if tostring(card.front or "") == "" and html_wants_field(fields, "front_images") then
                local front_images = self:card_image_html(card, { "front_images" })
                if front_images ~= "" then table.insert(blocks, front_images) end
            end
            table.insert(blocks, '<div style="border-top:0.12em solid #000000;margin:0.4em 0 0.7em 0"></div>')
        else
            table.insert(blocks, block_html(block.role, block.text, block.marks))
        end
    end
    if include_back then
        if not answer_first and back_images ~= "" then table.insert(blocks, back_images) end
        return table.concat(blocks, "\n")
    end
    if html_wants_field(fields, "front_images") then
        local front_images = self:card_image_html(card, { "front_images" })
        -- After the question's text, but before the options.
        local after = text_blocks[#text_blocks] and text_blocks[#text_blocks].role == "options" and #blocks or #blocks + 1
        if front_images ~= "" then table.insert(blocks, after, front_images) end
    end
    return table.concat(blocks, "\n")
end

-- The texts of a card for Screens.Card: `whole`, and for a choice also its
-- parts. `answer` is nil for the question, or { status, picked }.
function KindleAnki:card_texts(card, answer)
    local fields = { "front_images", "back_images" }
    local status, picked = answer and answer.status, answer and answer.picked
    local with_html = textviewer_renders_html()
    local texts = {}
    if with_html then
        texts.whole = { html = self:card_html(card, fields, status, answer ~= nil, picked) }
    else
        texts.whole = { text = plain_card_text((self:card_text_blocks(card, status, answer ~= nil, picked))),
            scale = answer and 1.15 or 1.3 }
    end
    if card.type ~= "choice" then return texts end
    local function part(role, scale, text, marks, field, muted)
        text = tostring(text or "")
        if with_html then
            local html = text ~= "" and block_html(role, text, marks) or ""
            if field then html = html .. self:card_image_html(card, { field }) end
            return html ~= "" and { html = html } or nil
        end
        return text ~= "" and { text = text, scale = scale, color = muted and Screens.MUTED or nil } or nil
    end
    if answer then
        -- With its text the question is known well enough without its pictures.
        texts.lead = part("muted", 0.95, card.front, card.front_marks, tostring(card.front or "") == "" and "front_images", true)
        local back, back_marks = answer_text(card)
        texts.main = part("main", 1.25, back, back_marks, "back_images")
    else
        texts.lead = part("question", 1.4, card.front, card.front_marks, "front_images")
    end
    return texts
end

-- The options as rows. A row needs HTML only for raised and lowered text.
function KindleAnki:card_choices(card, answer)
    local correct, choices = {}, {}
    for _index, option in ipairs(answer and card.correct_indices or {}) do correct[option + 1] = true end
    for index, option in ipairs(card.options) do
        local option_index = index
        local picked = answer and answer.picked[index]
        local choice = { letter = option_letter(index), text = option }
        if answer then
            choice.mark = correct[index] and "right" or picked and "wrong" or "other"
            choice.note = picked and not correct[index] and _("Your choice")
                or correct[index] and (picked or not next(answer.picked) or card.mode == "single") and _("Right")
                or correct[index] and _("Missed") or nil
        else
            choice.ticked = self.selected[index] == true
            choice.callback = function()
                if card.mode == "single" then
                    self:show_answer({ [option_index] = true })
                else
                    self.selected[option_index] = not self.selected[option_index] or nil
                    self.card_view:tick(option_index, self.selected[option_index] == true, "check", check_label(self.selected))
                end
            end
        end
        local marks = card.options_marks and card.options_marks[index]
        if textviewer_renders_html() then
            local html = marked_html(option, marks, choice.mark == "other" and "#555555")
            if html ~= html_escape(option) then
                choice.html = string.format('<div style="font-size:%s;line-height:1.35%s">%s</div>', answer and "1em" or "1.15em",
                    choice.mark == "other" and ";color:#555555" or "", html)
            end
        end
        choices[index] = choice
    end
    return choices
end

-- Show a card. `view` has what Screens.Card takes; `again` draws the same
-- screen anew.
function KindleAnki:show_card_window(card, view, again)
    local previous = self.card_view
    view.title = string.format("%s　%d / %d", study_title(self.pack, self.deck), self.card_position, #self.cards)
    view.progress = self.card_position / math.max(1, #self.cards)
    view.font_size = TEXT_SIZES[self:text_size_step()]
    view.menu = function(anchor) self:open_card_menu(card, again, anchor) end
    -- The cross and the Back key. UIManager:close does not call this, so it
    -- never runs twice.
    view.close = function()
        self:onFlushSettings()
        self:exit_session()
    end
    self.card_view = Screens.Card:new(view)
    UIManager:show(self.card_view)
    close_widget(previous)
end

function KindleAnki:open_card_menu(card, again, anchor)
    local dialog
    local step = self:text_size_step()
    local function resize(change)
        return function()
            self.settings:saveSetting("card_text_size", TEXT_SIZES[step + change]):flush()
            close_widget(dialog)
            again()
            -- Stay open: the right size often takes a few taps.
            self:open_card_menu(card, again, anchor)
        end
    end
    local stopped = self.session_mode == "stopped"
    dialog = ButtonDialog:new{
        anchor = anchor,
        title = _("Card options"),
        title_align = "center",
        buttons = {
            {
                { text = _("Smaller text"), enabled = step > 1, callback = resize(-1) },
                { text = string.format(_("Size %d of %d"), step, #TEXT_SIZES), enabled = false },
                { text = _("Larger text"), enabled = step < #TEXT_SIZES, callback = resize(1) },
            },
            {{ text = stopped and _("Study this card again") or _("Never show this card again"), callback = function()
                close_widget(dialog)
                self:stop_card(card, not stopped)
            end }},
            {{ text = _("Close"), callback = function() close_widget(dialog) end }},
        },
    }
    self:show_over_card(dialog)
end

function KindleAnki:show_over_card(dialog)
    self.over_card = dialog
    UIManager:show(dialog)
end

-- Take a card out of study (or back in) and go on with the next one. A synced
-- card is suspended in Anki at the next sync.
function KindleAnki:stop_card(card, stop)
    local step = {
        position = self.card_position, rating = stop and "stopped" or "returned",
        answer = self.answer_shown, cards = self.cards,
    }
    if self.pack.sync then
        local uid, err = self.anki_sync:stop_card(self.pack, card)
        if not uid then
            UIManager:show(InfoMessage:new{ text = string.format(_("This review could not be saved: %s"), tostring(err)) })
            return
        end
        step.take_back = function() return self.anki_sync:undo_review(self.pack, card, uid) end
    else
        step.take_back = self.store:undo_point(self.pack, card)
        self.store:stop_card(self.pack, card, stop)
    end
    -- It may be waiting for another turn at the end of the round. The list for
    -- undo is only a second one if it differs: each can be thousands long.
    local left, waiting = {}, false
    for index, other in ipairs(self.cards) do
        local again = index > self.card_position and other == card
        waiting = waiting or again
        if not again then table.insert(left, other) end
    end
    if waiting then self.cards = left end
    self:next_card(step)
    UIManager:show(InfoMessage:new{
        timeout = 3,
        text = not stop and _("This card is back in study.")
            or self.pack.sync and _("This card will not come up again. The next sync suspends it in Anki.")
            or _("This card will not come up again. You can bring it back from the deck's screen."),
    })
end

-- Old KOReader cannot place images inside the card text, so offer them
-- in ImageViewer from a button. Returns nil when there is nothing to add.
-- `with_front` adds the question's images first, for an image-only front.
function KindleAnki:card_images_button(card, field, with_front)
    if textviewer_renders_html() then return nil end
    local paths = self:card_image_paths(card, with_front and { "front_images", field } or { field })
    if #paths == 0 then return nil end
    return {
        text = string.format(_("View images (%d)"), #paths),
        callback = function() self:show_card_images(paths) end,
    }
end

function KindleAnki:show_card_images(paths)
    local lfs = require("libs/libkoreader-lfs")
    local existing = {}
    for _, path in ipairs(paths) do
        if lfs.attributes(path, "mode") == "file" then table.insert(existing, path) end
    end
    if #existing == 0 then
        UIManager:show(InfoMessage:new{text = _("Image files are missing from this pack.")})
        return
    end
    local ImageViewer = require("ui/widget/imageviewer")
    if #existing == 1 then
        UIManager:show(ImageViewer:new{ file = existing[1], fullscreen = true })
        return
    end
    local RenderImage = require("ui/renderimage")
    local images = { image_disposable = true }
    for index, path in ipairs(existing) do
        images[index] = function() return RenderImage:renderImageFile(path, false) end
    end
    UIManager:show(ImageViewer:new{ image = images, fullscreen = true })
end

function KindleAnki:card_image_paths(card, fields)
    local paths = {}
    local seen = {}
    local media_dir = self.pack and self.pack.media_dir
    if type(media_dir) ~= "string" then return paths end
    local base = pack_directory(self.pack) .. "/" .. media_dir
    for _, field in ipairs(fields or { "front_images", "back_images" }) do
        for _, reference in ipairs(card[field] or {}) do
            local name = type(reference) == "table" and reference.name or reference
            if type(name) == "string" and name ~= "" and name ~= "." and name ~= ".."
                    and not name:match("[/\\\\]") then
                local path = base .. "/" .. name
                if not seen[path] then
                    seen[path] = true
                    table.insert(paths, path)
                end
            end
        end
    end
    return paths
end

function KindleAnki:show_card()
    local card = self.cards[self.card_position]
    if not card then
        close_widget(self.card_view)
        UIManager:show(InfoMessage:new{text = _("Deck complete")})
        return
    end
    -- Toggling an option redraws the same card; keep its first time.
    if self.shown_position ~= self.card_position then
        self.shown_position, self.shown_at = self.card_position, os.time()
    end
    self.selected = self.selected or {}
    self.answer_shown = nil
    local view = self:card_texts(card)
    view.buttons, view.footer = {}, {}
    if card.type == "choice" then
        view.choices = self:card_choices(card)
        if card.mode == "multiple" then
            view.buttons = {{{ id = "check", text = check_label(self.selected),
                callback = function() self:show_answer(self.selected) end }}}
        else
            table.insert(view.footer, { text = _("Show me the answer"), callback = function() self:show_answer({}) end })
        end
    elseif card.type == "short_answer" then
        view.buttons = {{{ text = _("Show back"), callback = function() self:show_answer(nil, nil) end }}}
        table.insert(view.footer, { text = _("Type answer"), callback = function() self:open_typing_dialog(card) end })
    end
    local images_button = self:card_images_button(card, "front_images")
    if images_button then table.insert(view.footer, images_button) end
    table.insert(view.footer, { text = _("AI explain"), callback = function() self:open_ai_question(card, false) end })
    -- A slip shows once the next card is up, so this is where to undo it.
    table.insert(view.footer, self:undo_button())
    self:show_card_window(card, view, function() self:show_card() end)
end

-- KOReader ships a Simplified Chinese Pinyin IME. `show` builds a window with
-- a keyboard, which starts in Pinyin if `wanted`; the keyboard's globe key still
-- switches to another enabled layout. The keyboard reads this setting when it is
-- built, so the reader's own layout goes back right after, instead of changing
-- every other keyboard in KOReader.
local function with_pinyin(wanted, show)
    if not wanted or I18N.get_locale() ~= "zh_CN" then return show() end
    local previous_layout = G_reader_settings:readSetting("keyboard_layout")
    G_reader_settings:saveSetting("keyboard_layout", "zh_CN")
    show()
    if previous_layout == nil then
        G_reader_settings:delSetting("keyboard_layout")
    else
        G_reader_settings:saveSetting("keyboard_layout", previous_layout)
    end
end

-- Chinese characters, and no kana: Pinyin is no help for Japanese.
local function is_chinese(text)
    return text:find("[\228-\233][\128-\191][\128-\191]") ~= nil
        and text:find("\227[\129-\131][\128-\191]") == nil
end

function KindleAnki:open_typing_dialog(card)
    local dialog
    local expected = type(card.expected_answers) == "table" and card.expected_answers[1] or card.back
    with_pinyin(is_chinese(tostring(expected or "")), function()
        dialog = InputDialog:new{
            title = _("Type your answer"),
            -- An image-only question has no text to repeat here; say so
            -- instead of showing nothing above the input.
            description = card.front ~= "" and card.front or _("This card's question is an image."),
            input = "",
            allow_newline = true,
            fullscreen = true,
            condensed = true,
            buttons = {{
                { text = _("Cancel"), id = "close", callback = function() close_widget(dialog) end },
                { text = _("Show back"), is_enter_default = true, callback = function()
                    local typed = dialog:getInputText()
                    close_widget(dialog)
                    -- Nothing typed: just the back, not an empty "Your answer".
                    self:show_answer(nil, typed:find("%S") and typed or nil)
                end },
            }},
        }
        self:show_over_card(dialog)
        dialog:onShowKeyboard()
    end)
end

-- What was chosen, as a set { [2] = true } for B. A list { 2 } means the same.
local function picked_options(selected)
    local picked = {}
    for key, value in pairs(type(selected) == "table" and selected or {}) do
        local index = value == true and key or tonumber(value)
        if index then picked[index] = true end
    end
    return picked
end

function KindleAnki:show_answer(selected, typed)
    local card = self.cards[self.card_position]
    if not card then return close_widget(self.card_view) end
    self.answer_shown = { selected = selected, typed = typed }
    local answer, verdict = { picked = picked_options(selected) }, nil
    -- The rating that suits how it went, if that is known.
    local likely
    if typed ~= nil then
        answer.status = _("Your answer:") .. "\n" .. typed
        if card.type == "short_answer" and card.expected_answers and #card.expected_answers > 0 then
            local matches = false
            for _, expected in ipairs(card.expected_answers) do
                if TypedAnswer.matches(expected, typed) then matches = true end
            end
            if matches then
                verdict, likely = { title = _("Correct") }, "good"
            else
                answer.status = answer.status .. "\n" .. _("Match: check the back")
            end
        end
    end
    if card.type == "choice" then
        local labels, right = {}, true
        local correct = {}
        for _, index in ipairs(card.correct_indices) do correct[index + 1] = true end
        for index in ipairs(card.options) do
            if correct[index] then table.insert(labels, option_letter(index)) end
            if (correct[index] or false) ~= (answer.picked[index] or false) then right = false end
        end
        local solution = string.format(_("Answer: %s"), table.concat(labels, ", "))
        verdict = right and { title = _("Correct") }
            or next(answer.picked) and { title = _("Not quite"), note = solution }
            or { title = solution }
        likely = right and "good" or "again"
    end
    local synced = self.pack.sync
    local state = synced and {} or self.store:card_state(self.pack, card)
    local Schedule = self.store.Schedule
    -- When the card comes back after that rating.
    local function rating_note(rating)
        if self:is_browsing() then return nil end
        if synced then
            local label, after = self.anki_sync:button_label(self.pack, card, rating)
            return after and delay_label(after) or label or nil
        end
        if rating == "again" then return _("soon") end
        return string.format(_("%d days"), Schedule.preview_days(state, rating))
    end
    local function rate(rating)
        return function() self:rate_and_next(rating) end
    end
    local view = self:card_texts(card, answer)
    view.verdict, view.compact = verdict, true
    if card.type == "choice" then view.choices = self:card_choices(card, answer) end
    view.footer = {
        { text = _("AI explain"), callback = function() self:open_ai_question(card, true) end },
    }
    if not synced then
        local starred = self.store:is_starred(self.pack, card)
        table.insert(view.footer, { text = starred and _("Unstar") or _("Star"), callback = function()
            self.store:toggle_star(self.pack, card)
            self:show_answer(selected, typed)
        end })
    end
    local images_button = self:card_images_button(card, "back_images", tostring(card.front or "") == "")
    if images_button then table.insert(view.footer, images_button) end
    if self:is_browsing() and not self._browse_rate_unlocked then
        -- Browsing does not touch the schedule unless asked to.
        if self.session_mode == "browse" then
            table.insert(view.footer, { text = _("Rate anyway"), callback = function()
                UIManager:show(InfoMessage:new{text = _("Rating in browse mode updates the study schedule.")})
                self._browse_rate_unlocked = true
                self:show_answer(selected, typed)
            end })
        else
            table.insert(view.footer, { text = _("Study this card again"), callback = function() self:stop_card(card, false) end })
        end
        view.buttons = {{{ text = _("Next"), callback = rate("skipped") }}}
    else
        table.insert(view.footer, { text = _("Skip"), callback = rate("skipped") })
        view.buttons = {{}}
        for _index, name in ipairs({ "Again", "Hard", "Good", "Easy" }) do
            local rating = name:lower()
            table.insert(view.buttons[1], { text = _(name), note = rating_note(rating), primary = rating == likely,
                callback = rate(rating) })
        end
    end
    self:show_card_window(card, view, function() self:show_answer(selected, typed) end)
end

function KindleAnki:rate_and_next(rating)
    local card = self.cards[self.card_position]
    if not card then return end
    local step = { position = self.card_position, rating = rating, answer = self.answer_shown }
    if self.pack.sync then
        if not self:rate_synced(card, rating, step) then return end
    elseif rating ~= "skipped" then
        step.take_back = self.store:undo_point(self.pack, card)
        local as_extra = self.session_mode == "extra"
            or (self.session_meta and self.session_meta.as_extra)
        self.store:record_review(self.pack, card, rating, { as_extra = as_extra })
        self.session_tally = self.session_tally or {}
        self.session_tally[rating] = (self.session_tally[rating] or 0) + 1
        if rating == "again" and not self:is_browsing() then
            -- Once more at the end of this round, until it is known.
            table.insert(self.cards, card)
            local restore = step.take_back
            step.take_back = function()
                table.remove(self.cards)
                return restore()
            end
        end
    end
    self:next_card(step)
end

-- Looking through cards; nothing is due and ratings are not asked for.
function KindleAnki:is_browsing()
    return self.session_mode == "browse" or self.session_mode == "stopped"
end

function KindleAnki:next_card(step)
    self.steps = self.steps or {}
    table.insert(self.steps, step)
    self.card_position = self.card_position + 1
    if not self.pack.sync then
        self.store:set_next_index(self.pack, self.deck.id, self.card_position)
    end
    self.selected = {}
    self._browse_rate_unlocked = false
    self.ai_history = {}
    local next_card = self.cards[self.card_position]
    -- The last card of the round, missed: asking it again right away would
    -- only test what is still on the reader's mind.
    if not next_card or step.rating == "again" and not self:is_browsing()
            and next_card == self.cards[step.position] then
        close_widget(self.card_view)
        self:show_round_done()
        return
    end
    self:show_card()
end

-- The way back to a card missed last, on the page at the end of the round.
function KindleAnki:missed_last()
    if self.card_position > #self.cards then return nil end
    return { button = _("Look at the missed card again now"), callback = function()
        close_widget(self.done_dialog)
        self:show_card()
    end }
end

-- Nil on the first card of a round.
function KindleAnki:undo_button()
    local step = self.steps and self.steps[#self.steps]
    if not step then return nil end
    return {
        text = step.rating == "skipped" and _("Previous card")
            or (step.rating == "stopped" or step.rating == "returned") and _("Undo")
            or _("Undo rating"),
        callback = function() self:undo_last() end,
    }
end

-- Back to the previous card's answer, with its rating taken back, so that it
-- can be rated again at once. Works back to the start of the round.
function KindleAnki:undo_last()
    local step = self.steps and self.steps[#self.steps]
    if not step then return end
    if step.take_back then
        local ok, err = step.take_back()
        if not ok then
            UIManager:show(InfoMessage:new{
                text = string.format(_("This rating could not be undone: %s"), _(tostring(err))),
            })
            return
        end
        local tally = self.session_tally or {}
        tally[step.rating] = math.max(0, (tally[step.rating] or 0) - 1)
    end
    if step.cards then self.cards = step.cards end
    table.remove(self.steps)
    close_widget(self.done_dialog)
    self.card_position = step.position
    if not self.pack.sync then
        self.store:set_next_index(self.pack, self.deck.id, self.card_position)
    end
    self.selected, self.ai_history = {}, {}
    self._browse_rate_unlocked = false
    self.shown_position, self.shown_at = self.card_position, os.time()
    -- A card can be taken out of study before its answer was looked at.
    if step.cards and not step.answer then return self:show_card() end
    local answer = step.answer or {}
    self:show_answer(answer.selected, answer.typed)
end

-- The next deck with cards for today, in the library's order: { name, count,
-- start }, or nil.
function KindleAnki:next_deck()
    local found
    local function offer(name, summary, start)
        if not found and summary.daily_new and summary.today > 0 then
            found = { name = name, count = summary.today, start = start }
        end
    end
    local here = self.pack
    if not here.sync then
        for _, deck in ipairs(here.decks or {}) do
            local other = deck
            if other.id ~= self.deck.id then
                offer(display_deck_name(other), self.store:deck_summary(here, other), function() self:begin_session(other, "study") end)
            end
        end
    end
    for _, pack in ipairs(not found and self.anki_sync:is_paired() and self.anki_sync:list() or {}) do
        local other = pack
        -- Not the decks this one is part of, or has in it: the same cards.
        local shared = here.sync and ((other.title .. "::"):find(here.title .. "::", 1, true) == 1
            or (here.title .. "::"):find(other.title .. "::", 1, true) == 1)
        if not found and not shared then
            offer((split_deck_name(other.title)), self.anki_sync:summary(other), function() self:begin_sync_session(other) end)
        end
    end
    for _, pack in ipairs(not found and self.store:list() or {}) do
        local other = pack
        if other._path ~= here._path then
            offer(other.title, self.store:pack_summary(other), function()
                self:open_decks(other)
                if not self.single_deck then return end
                close_widget(self.deck_action_dialog)
                self:begin_session(other.decks[1], "study")
            end)
        end
    end
    return found
end

-- The page at the end of a round: how it went, then what one can do next, the
-- likeliest first. `lines` are worth knowing, `choices` are its buttons.
function KindleAnki:show_done_page(title, lines, choices)
    local tally = self.session_tally or {}
    local blocks = { { small = study_title(self.pack, self.deck), lead = title } }
    if (tally.again or 0) + (tally.hard or 0) + (tally.good or 0) + (tally.easy or 0) > 0 then
        table.insert(blocks, { tally = {
            { text = _("Again"), count = tally.again or 0, shade = 0x00 }, { text = _("Hard"), count = tally.hard or 0, shade = 0x77 },
            { text = _("Good"), count = tally.good or 0, shade = 0xCC }, { text = _("Easy"), count = tally.easy or 0, shade = 0xFF },
        } })
    end
    for _, text in ipairs(lines) do table.insert(blocks, { text = text }) end
    for index, choice in ipairs(choices) do
        choice.primary = index == 1
        table.insert(blocks, choice)
    end
    self.done_dialog = Screens.Page:new{
        blocks = blocks,
        footer = { self:undo_button() },
        menu = function(anchor) self:open_library_actions(anchor) end,
        close = function()
            close_widget(self.done_dialog)
            if not self.pack.sync then self.store:flush_progress() end
            self:open_library()
        end,
    }
    UIManager:show(self.done_dialog)
end

-- A button of that page.
function KindleAnki:done_choice(text, count, action)
    return { button = text, count = count, callback = function()
        close_widget(self.done_dialog)
        action()
    end }
end

function KindleAnki:show_round_done()
    if self.pack.sync then return self:show_sync_round_done() end
    self.store:flush_progress()
    local summary = self.store:deck_summary(self.pack, self.deck)
    local title = self:is_browsing() and _("Browse complete")
        or self.session_mode == "extra" and _("Extra study complete")
        or (self.session_mode ~= "study" or summary.today + summary.waiting > 0) and _("Round finished")
        or _("All done")
    local lines, choices = {}, {}
    if summary.waiting > 0 and not self:is_browsing() then
        table.insert(lines, string.format(_("%d missed cards come back in a few minutes"), summary.waiting))
    end
    local next_deck, missed_last = self:next_deck(), self:missed_last()
    if missed_last then table.insert(choices, missed_last) end
    if summary.today > 0 then
        table.insert(choices, self:done_choice(_("Keep studying"), summary.today, function() self:begin_session(self.deck, "study") end))
    end
    if next_deck then
        table.insert(choices, self:done_choice(string.format(_("Go on with %s"), next_deck.name), next_deck.count, next_deck.start))
    end
    if not missed_last and self.session_mode ~= "errors" and summary.missed > 0 then
        table.insert(choices, self:done_choice(_("Retry missed"), summary.missed, function() self:begin_session(self.deck, "errors") end))
    end
    if summary.today == 0 then
        table.insert(choices, self:done_choice(_("Study more"), nil, function() self:ask_extra_count(self.deck) end))
    end
    table.insert(choices, self:done_choice(_("Back to deck"), nil, function() self:leave_round() end))
    self:show_done_page(title, lines, choices)
end

-- ----------------------------------------------------------------------
-- Decks synced with the owner's Anki (ankisync.lua)
-- ----------------------------------------------------------------------

-- Returns false when the review could not be saved; the card stays up.
-- `step` learns how to take the review back.
function KindleAnki:rate_synced(card, rating, step)
    if rating == "skipped" then return true end
    local seconds = math.max(0, os.time() - (self.shown_at or os.time()))
    local pack = self.pack
    local result, uid = self.anki_sync:record_review(pack, card, rating,
        { took_ms = math.min(seconds, 60) * 1000 })
    if not result then
        UIManager:show(InfoMessage:new{
            text = string.format(_("This review could not be saved: %s"), tostring(uid)),
        })
        return false
    end
    self.session_tally = self.session_tally or {}
    self.session_tally[rating] = (self.session_tally[rating] or 0) + 1
    -- Due again soon: once more at the end of this round.
    if result == "again" then table.insert(self.cards, card) end
    step.take_back = function()
        local ok, err = self.anki_sync:undo_review(pack, card, uid)
        if ok and result == "again" then table.remove(self.cards) end
        return ok, err
    end
    return true
end

function KindleAnki:sync_error_text(err, detail)
    local texts = {
        bad_address = _("That address does not look right. Enter the one shown in Anki."),
        unreachable = _("Could not reach Anki. Check that Anki is open on the computer or NAS, or that syncing is switched on in Kindle Anki on the phone, and that the Kindle is on the same Wi-Fi."),
        wrong_code = _("The pairing code does not match. Check the code shown in Anki."),
        pairing_closed = _("The pairing code has expired. In Anki, click Pair a new device for a new one."),
        not_paired = _("Anki no longer knows this Kindle. Connect again."),
        other_profile = _("Anki now holds other cards than this Kindle got. On a computer, switch back to the right user; on a phone, let AnkiDroid sync first. If you started anew, choose your decks again."),
        anki_busy = _("Anki is busy. Try again in a moment."),
        full_sync_needed = _("Anki has to sync with AnkiWeb by hand first: click Sync in Anki and choose which side to keep, then sync here again. Your reviews are still on this Kindle."),
        phone_not_ready = _("AnkiDroid did not answer. Open Kindle Anki on the phone and see what it asks for."),
        protocol = _("Update Kindle Anki on this Kindle and the add-on in Anki to the same version."),
        unsent_reviews = _("This Kindle still has reviews for the connection it has now. Sync first, or disconnect to give them up."),
        ankiweb_address = _("This is AnkiWeb's own address. Go back and choose to log in to AnkiWeb: read the notice there first."),
        busy = _("The Kindle is syncing. Wait until it is done."),
        storage = _("The Kindle could not save the cards. Check its free space."),
        login_failed = _("AnkiWeb did not accept this email and password."),
        login_needed = _("Log in to AnkiWeb again."),
        ankiweb_unreachable = _("Could not reach the sync server. Check that the Kindle is online. Your reviews are still on this Kindle."),
        ankiweb_empty = _("This account has no cards yet. Sync Anki on your phone or computer with it first."),
        ankiweb_busy = _("Another device is syncing with this account. Try again in a minute."),
        clock_wrong = _("The Kindle's clock is wrong, so the sync server refused. Set the time and try again."),
        engine_too_old = _("The sync server asks for a newer version. Update Kindle Anki."),
        engine_missing = _("Syncing without Anki needs one more program on this Kindle. Copy kindle-anki-engine to kindle-anki/engine; the user guide says how."),
        engine_failed = _("The sync program could not start on this Kindle."),
    }
    return texts[err] or string.format(_("Sync failed: %s"), tostring(detail or err or ""))
end

function KindleAnki:when_connected(work)
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and NetworkMgr and NetworkMgr.runWhenConnected then
        -- Only the home network is needed, not the internet.
        NetworkMgr:runWhenConnected(work)
    elseif ok and NetworkMgr and NetworkMgr.runWhenOnline then
        NetworkMgr:runWhenOnline(work)
    else
        work()
    end
end

-- With whom to sync. The way through the owner's own Anki comes first: it is
-- the one that AnkiWeb's terms allow.
function KindleAnki:choose_sync_way()
    local dialog
    local function run(action)
        return function()
            close_widget(dialog)
            action()
        end
    end
    dialog = ButtonDialog:new{
        title = _("Sync with Anki"),
        title_align = "center",
        buttons = {
            {{ text = _("Anki on a computer, NAS or phone (recommended)"), align = "left",
               callback = run(function() self:ask_anki_pairing() end) }},
            {{ text = _("Log in to AnkiWeb (unofficial)"), align = "left",
               callback = run(function() self:warn_before_ankiweb() end) }},
            {{ text = _("A sync server of my own"), align = "left",
               callback = run(function() self:ask_login(true) end) }},
            {{ text = _("Cancel"), callback = function() close_widget(dialog) end }},
        },
    }
    UIManager:show(dialog)
end

function KindleAnki:warn_before_ankiweb()
    UIManager:show(ConfirmBox:new{
        text = _("This is not an official way to log in. AnkiWeb's terms allow only Anki, AnkiMobile, AnkiDroid and AnkiUniversal to connect. If you log in here, your AnkiWeb account may be suspended or deleted, and this may stop working at any time.\n\nThe safe way is to sync through Anki on a computer or NAS.\n\nYour password is used once and not saved. A login key stays on this Kindle; whoever has the Kindle can use it to reach your cards."),
        ok_text = _("I accept the risk"),
        cancel_text = _("Cancel"),
        ok_callback = function() self:ask_login(false) end,
        cancel_callback = function() self:choose_sync_way() end,
    })
end

-- `typed` is what was entered before a failed try.
function KindleAnki:ask_login(own_server, typed)
    if not self.anki_engine:is_installed() then
        UIManager:show(InfoMessage:new{text = self:sync_error_text("engine_missing")})
        return
    end
    local config = self.anki_sync:config()
    typed = typed or config.direct and { user = config.user, server = config.server } or {}
    local fields = {
        { text = typed.user or "", hint = own_server and _("name") or "name@example.com",
          description = own_server and _("User name") or _("AnkiWeb email") },
        { text = typed.password or "", text_type = "password", description = _("Password. It is not saved") },
    }
    if own_server then
        table.insert(fields, 1, { text = typed.server or "", hint = "http://192.168.x.x:8080",
            description = _("Address of the sync server") })
    end
    local dialog
    dialog = MultiInputDialog:new{
        title = own_server and _("Log in to your sync server") or _("Log in to AnkiWeb"),
        fields = fields,
        buttons = {{
            { text = _("Fill it in on a phone or computer instead"), callback = function()
                close_widget(dialog)
                self:open_browser_import("anki")
            end },
        }, {
            { text = _("Cancel"), id = "close", callback = function() close_widget(dialog) end },
            { text = _("Log in"), is_enter_default = true, callback = function()
                local entered = dialog:getFields()
                local server = own_server and table.remove(entered, 1):match("^%s*(.-)%s*$") or nil
                local user, password = entered[1]:match("^%s*(.-)%s*$"), entered[2]
                local missing = server == "" and _("Fill in the address of the sync server.")
                    or (user == "" or password == "") and _("Fill in the name and the password.")
                if missing then
                    -- The form stays as it is below.
                    UIManager:show(InfoMessage:new{text = missing})
                    return
                end
                close_widget(dialog)
                self:when_connected(function() self:log_in(server, user, password) end)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- What the browser page ordered is over: say so here and there.
function KindleAnki:tell_page(page, ok, text, err, decks)
    page.done({ ok = ok, text = text, error = err, decks = decks })
    -- Nobody may be at the Kindle to tap: the next order takes this away.
    AnkiPage.message = InfoMessage:new{text = text}
    UIManager:show(AnkiPage.message)
end

-- How far a sync is, for the page: the one that ordered it, or one that is open
-- while the sync was begun here.
local function tell_progress(page, text, percent)
    AnkiSync.progress = { text = text, percent = percent }
    if page then page.progress(text, percent) end
end

-- Nobody touches the screen during a long sync, and a Kindle that falls asleep
-- breaks it off. Two timers count: KOReader's own, which can be paused, and the
-- Kindle's of ten minutes, which starts anew as after a touch. No setting
-- changes, so a crash cannot leave a Kindle that never sleeps. Returns the
-- function that ends it.
local AWAKE_SECONDS = 240

local function keep_awake()
    local paused = PluginShare.pause_auto_suspend
    PluginShare.pause_auto_suspend = true
    local function touch()
        -- With the KeepAlive plugin on, KOReader warns against this, and there
        -- is no need.
        if Device:isKindle() and not PluginShare.keepalive then
            local power = Device:getPowerDevice()
            -- Should this fail, the sync goes on and the Kindle may fall asleep.
            if power and power.resetT1Timeout then pcall(power.resetT1Timeout, power) end
        end
        UIManager:scheduleIn(AWAKE_SECONDS, touch)
    end
    touch()
    return function()
        UIManager:unschedule(touch)
        PluginShare.pause_auto_suspend = paused
    end
end

-- Two at a time would stop each other's engine. Whatever talks to Anki asks here
-- when it really begins: a tap and an order from the page may both be waiting
-- for their turn or for Wi-Fi. Says so and returns true if another one runs.
function KindleAnki:anki_is_busy(page)
    if not AnkiSync.busy then return false end
    if page then
        page.done({ ok = false, text = self:sync_error_text("busy"), error = "busy" })
    else
        UIManager:show(InfoMessage:new{text = self:sync_error_text("busy")})
    end
    return true
end

-- Work that waits for Anki while the screen lives on. `page` hears of it if it
-- breaks.
function KindleAnki:while_waiting(work, page)
    Trapper:wrap(function()
        AnkiSync.busy = true
        local let_sleep = keep_awake()
        local ok, err = xpcall(work, debug.traceback)
        let_sleep()
        if not ok then pcall(function() self.anki_engine:stop() end) end
        AnkiSync.busy, AnkiSync.progress = false, nil
        if ok then return end
        if page then self:tell_page(page, false, self:sync_error_text("failed"), "failed") end
        error(err, 0)
    end)
end

-- `page` is the browser page that ordered this (ankipage.lua), if one did. It
-- then goes on there, and not on this screen.
function KindleAnki:log_in(server, user, password, page)
    if self:anki_is_busy(page) then return end
    -- A server of one's own is no way around the notice.
    local refused = server and server:lower():find("ankiweb.net", 1, true) and "ankiweb_address"
        or not self.anki_sync:may_log_in(server, user) and "unsent_reviews"
    if refused then
        local text = self:sync_error_text(refused)
        if page then return self:tell_page(page, false, text, refused) end
        UIManager:show(InfoMessage:new{text = text})
        return
    end
    local waiting = InfoMessage:new{text = _("Logging in and fetching your cards. The first time takes a few minutes. Tap to cancel.")}
    UIManager:show(waiting)
    tell_progress(page, _("Logging in and fetching your cards. The first time takes a few minutes."))
    self:while_waiting(function()
        local address = self.anki_engine:address()
        local token, start_err, said = self.anki_engine:start()
        local completed, result = true, { ok = false, error = start_err, detail = said }
        if token then
            completed, result = Trapper:dismissableRunInSubprocess(function()
                return self.anki_sync:request_login(address, token, server, user, password)
            end, waiting)
        end
        self.anki_engine:stop()
        close_widget(waiting)
        if not self.anki_sync:is_direct() and not (completed and type(result) == "table" and result.ok) then
            -- Nothing of a login that came to nothing stays.
            self.anki_engine:wipe()
        end
        if not completed then
            if page then self:tell_page(page, false, _("Cancelled on the Kindle."), "cancelled") end
            return
        end
        if type(result) ~= "table" then result = { ok = false, error = "engine_failed" } end
        if page then
            if not result.ok then
                return self:tell_page(page, false, self:sync_error_text(result.error, result.detail), result.error)
            end
            local decks = self.anki_sync:finish_login(result, address, server, user)
            self:refresh_library()
            return self:tell_page(page, true, _("Logged in. Now choose your decks on the page."), nil, decks)
        end
        if not result.ok then
            local retry = result.error == "login_failed" or result.error == "ankiweb_unreachable"
            UIManager:show(InfoMessage:new{
                text = self:sync_error_text(result.error, result.detail),
                -- Back to the form as it was, but for a refused password.
                dismiss_callback = retry and function()
                    self:ask_login(server ~= nil, { server = server, user = user,
                        password = result.error ~= "login_failed" and password or nil })
                end or nil,
            })
            return
        end
        self:show_anki_decks(self.anki_sync:finish_login(result, address, server, user))
    end, page)
end

-- With direct sync, our engine has to run while ankisync.lua asks it things.
-- Returns true, or false after saying why not.
function KindleAnki:start_engine_if_needed(page)
    if not self.anki_sync:is_direct() then return true end
    local token, err, said = self.anki_engine:start()
    if not token then
        if page then
            self:tell_page(page, false, self:sync_error_text(err, said), err)
            return false
        end
        UIManager:show(InfoMessage:new{text = self:sync_error_text(err, said)})
        return false
    end
    self.anki_sync:use_engine(self.anki_engine:address(), token)
    return true
end

function KindleAnki:stop_engine()
    if self.anki_sync:is_direct() then self.anki_engine:stop() end
end

-- When the last sync was and whether all of it is here, for the sync menu.
function KindleAnki:sync_status_text()
    local status = self.anki_sync:status()
    if status.synced == 0 then return "" end
    local lines = { string.format(_("Last sync: %s"), os.date("%m-%d %H:%M", status.synced)) }
    if not status.unfinished then
        table.insert(lines, string.format(_("%d cards ready on this Kindle."), status.here))
    elseif status.here < status.total then
        table.insert(lines, string.format(_("%d of %d cards are here. Sync now fetches the rest."), status.here, status.total))
    else
        table.insert(lines, _("Some images are not here yet. Sync now fetches them."))
    end
    return table.concat(lines, "\n") .. "\n"
end

function KindleAnki:open_anki_sync()
    if not self.anki_sync:is_paired() then
        self:choose_sync_way()
        return
    end
    local dialog
    local function run(action)
        return function()
            close_widget(dialog)
            action()
        end
    end
    local pending, config = self.anki_sync:pending_count(), self.anki_sync:config()
    local direct = config.direct and (config.server or "AnkiWeb") .. " · " .. tostring(config.user) .. "\n" or ""
    local buttons = {
        {{ text = _("Sync now"), callback = run(function() self:run_anki_sync() end) }},
        {{ text = _("Choose decks"), callback = run(function() self:choose_anki_decks() end) }},
        {{ text = _("Manage it on a phone or computer"), callback = run(function() self:open_browser_import("anki") end) }},
        {{ text = _("Log in again or sync another way"), callback = run(function() self:choose_sync_way() end) }},
        {{ text = _("Disconnect"), callback = run(function() self:confirm_anki_disconnect() end) }},
        {{ text = _("Back"), callback = run(function() end) }},
    }
    if direct == "" then
        buttons[4][1].text = _("Sync another way")
        table.insert(buttons, 4, {{ text = _("Change address or connect again"),
            callback = run(function() self:ask_anki_pairing() end) }})
    end
    dialog = ButtonDialog:new{
        title = _("Sync with Anki") .. "\n" .. direct .. self:sync_status_text() .. (pending > 0
            and string.format(_("%d reviews waiting to be sent"), pending)
            or config.unsent and _("Reviews from the last sync have not reached the sync server yet. The next sync sends them.")
            or _("All reviews have been sent")),
        title_align = "center",
        buttons = buttons,
    }
    UIManager:show(dialog)
end

-- `host` and `code` are what was typed before a failed try.
function KindleAnki:ask_anki_pairing(host, code)
    local dialog
    dialog = MultiInputDialog:new{
        title = _("Connect to Anki"),
        fields = {
            { text = host or self.anki_sync:config().host or "", hint = "192.168.x.x",
              description = _("Address shown in Anki (Tools → Kindle Anki Sync) or in Kindle Anki on the phone") },
            { text = code or "", hint = "123456", description = self.anki_sync:is_paired()
                and _("Pairing code. Leave empty if only the address changed.")
                or _("Pairing code: click Pair a new device there") },
        },
        buttons = {{
            { text = _("Fill it in on a phone or computer instead"), callback = function()
                close_widget(dialog)
                self:open_browser_import("anki")
            end },
        }, {
            { text = _("Cancel"), id = "close", callback = function() close_widget(dialog) end },
            { text = _("Connect"), is_enter_default = true, callback = function()
                local fields = dialog:getFields()
                close_widget(dialog)
                self:when_connected(function() self:pair_with_anki(fields[1], fields[2]) end)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- `page`: as for log_in.
function KindleAnki:pair_with_anki(host, code, page)
    if self:anki_is_busy(page) then return end
    local busy = show_busy(_("Connecting to Anki…"))
    local decks, err
    if self.anki_sync:is_paired() and not tostring(code or ""):find("%S") then
        decks, err = self.anki_sync:change_address(host)
    else
        local direct = self.anki_sync:is_direct()
        decks, err = self.anki_sync:pair(host, code)
        -- The login to AnkiWeb is of no use any more.
        if decks and direct then self.anki_engine:wipe() end
    end
    close_widget(busy)
    if page then
        if not decks then return self:tell_page(page, false, self:sync_error_text(err), err) end
        self:refresh_library()
        return self:tell_page(page, true, _("Connected to Anki. Now choose your decks on the page."), nil, decks)
    end
    if not decks then
        -- Back to the form as it was: typing on a Kindle is slow.
        local refused = err == "wrong_code" or err == "pairing_closed"
        UIManager:show(InfoMessage:new{
            text = self:sync_error_text(err),
            dismiss_callback = function() self:ask_anki_pairing(host, not refused and code or nil) end,
        })
        return
    end
    self:show_anki_decks(decks)
end

function KindleAnki:choose_anki_decks(page)
    local function work()
        if self:anki_is_busy(page) then return end
        local busy = show_busy(_("Connecting to Anki…"))
        if not self:start_engine_if_needed(page) then return close_widget(busy) end
        local decks, err = self.anki_sync:list_decks()
        self:stop_engine()
        close_widget(busy)
        if page then
            if not decks then return self:tell_page(page, false, self:sync_error_text(err), err) end
            page.done({ ok = true, decks = decks })
            return
        end
        if not decks then
            UIManager:show(InfoMessage:new{text = self:sync_error_text(err)})
            return
        end
        self:show_anki_decks(decks)
    end
    -- The page has just reached this Kindle, so the network is there.
    if page then work() else self:when_connected(work) end
end

function KindleAnki:show_anki_decks(decks)
    local chosen = {}
    for _index, id in ipairs(self.anki_sync:chosen_decks()) do chosen[tostring(id)] = true end
    local show
    show = function()
        local items = {{
            text = _("Done: get these decks now"), bold = true,
            callback = function()
                local ids = {}
                for _index, deck in ipairs(decks) do
                    if chosen[tostring(deck.id)] then table.insert(ids, tostring(deck.id)) end
                end
                if #ids == 0 then
                    UIManager:show(InfoMessage:new{text = _("Choose at least one deck first.")})
                    return
                end
                self.anki_sync:set_chosen_decks(ids)
                self:run_anki_sync()
            end,
        }}
        for _index, deck in ipairs(decks) do
            local id = tostring(deck.id)
            table.insert(items, {
                text = (chosen[id] and "☑ " or "☐ ") .. sync_deck_name(deck.name),
                mandatory = string.format(_("%d cards"), tonumber(deck.total) or 0),
                callback = function()
                    chosen[id] = not chosen[id] or nil
                    local page = self.anki_decks_dialog and self.anki_decks_dialog.page
                    show()
                    -- Stay on the page of a long deck list.
                    local menu = self.anki_decks_dialog
                    if page and page > 1 and menu.onGotoPage then menu:onGotoPage(page) end
                end,
            })
        end
        self:show_list("anki_decks_dialog", {
            title = _("Choose decks"),
            subtitle = _("A deck includes its subdecks."),
            items = items,
            back = function() self:open_library() end,
        })
    end
    show()
end

-- `page`: as for log_in.
function KindleAnki:run_anki_sync(page)
    if not self.anki_sync:is_paired() then
        self:choose_sync_way()
        return
    end
    if #self.anki_sync:chosen_decks() == 0 then
        self:choose_anki_decks()
        return
    end
    -- Wherever this started, it ends in the library, also when the reader
    -- does not turn Wi-Fi on.
    if not page and not self:refresh_library() then self:open_library() end
    local function work()
        if self:anki_is_busy(page) then return end
        local waiting = InfoMessage:new{text = _("Syncing with Anki… Tap to cancel.")}
        UIManager:show(waiting)
        tell_progress(page, _("Syncing with Anki…"))
        self:while_waiting(function()
            if not self:start_engine_if_needed(page) then return close_widget(waiting) end
            local direct = self.anki_sync:is_direct()
            -- Known before they leave this Kindle's list: this may end anywhere.
            if direct and self.anki_sync:pending_count() > 0 then self.anki_sync:note_unsent(true) end
            local completed, result = Trapper:dismissableRunInSubprocess(function()
                return self.anki_sync:sync()
            end, waiting)
            close_widget(waiting)
            if not completed or type(result) ~= "table" then
                result = { ok = false, error = "cancelled", detail = _("cancelled. Your reviews are still on this Kindle.") }
            end
            if result.ok and direct then self.anki_sync:note_unsent(result.ankiweb ~= "ok") end
            if result.ok and result.whole then
                self:fetch_synced_cards(result, page)
            elseif result.ok then
                self.anki_sync:note_unfinished(false)
            end
            self:stop_engine()
            if page then
                -- Without a library on screen, one opens with the page's screen.
                if not self:refresh_library() then self.web_imported = true end
                return self:tell_page(page, result.ok, result.ok and self:sync_done_text(result)
                    or self:sync_error_text(result.error, result.detail), result.error)
            end
            if not self:refresh_library() then self:open_library() end
            if result.error == "login_failed" or result.error == "login_needed" then
                -- The key is refused after the password was changed.
                UIManager:show(ConfirmBox:new{
                    text = _("The login no longer holds. Log in again; your reviews are still on this Kindle."),
                    ok_text = _("Log in"),
                    cancel_text = _("Close"),
                    ok_callback = function()
                        if self.anki_sync:config().server then self:ask_login(true) else self:warn_before_ankiweb() end
                    end,
                })
                return
            end
            if not self.anki_sync:is_direct() and (result.error == "unreachable" or result.error == "not_paired") then
                -- Routers hand out new addresses, so offer the way to fix it.
                UIManager:show(ConfirmBox:new{
                    text = self:sync_error_text(result.error),
                    ok_text = _("Check the address"),
                    cancel_text = _("Close"),
                    ok_callback = function() self:ask_anki_pairing() end,
                })
                return
            end
            UIManager:show(InfoMessage:new{
                text = result.ok and self:sync_done_text(result) or self:sync_error_text(result.error, result.detail),
            })
        end, page)
    end
    if page then work() else self:when_connected(work) end
end

local function progress_bar(percent)
    -- Short enough for one line on the smallest Kindle.
    local full = math.floor(percent / 10)
    return string.rep("█", full) .. string.rep("░", 10 - full) .. " " .. percent .. "%"
end

-- How far fetching is: what is being fetched, how much of it is here in percent,
-- and about how long the rest takes. `pace` remembers when this part began.
local function fetch_status(progress, pace)
    if not progress then return _("Looking for new cards…") end
    local images = progress.cards_left == 0
    local total = images and progress.images_total or progress.total
    local left = images and progress.images_left or progress.cards_left
    local done = math.max(0, total - left)
    local text = string.format(images and _("Fetching images: %d of %d") or _("Fetching cards: %d of %d"), done, total)
    local now = os.time()
    if images and not pace.images then pace.images, pace.began, pace.left = true, now, left end
    pace.left = pace.left or total
    local fetched, minutes = pace.left - left, nil
    if fetched > 0 then minutes = math.max(1, math.ceil((now - pace.began) / fetched * left / 60)) end
    return text, total > 0 and math.floor(done * 100 / total) or nil, minutes, not images
end

-- After a sync of whole decks: the texts and images not on this Kindle yet, a
-- few at a time. Must run inside Trapper:wrap.
function KindleAnki:fetch_synced_cards(result, page)
    local progress
    local pace = { began = os.time() }
    self.anki_sync:note_unfinished(true)
    repeat
        local text, percent, minutes, images_follow = fetch_status(progress, pace)
        local more = {}
        if minutes then
            table.insert(more, string.format(images_follow and _("About %d min left, then the images")
                or _("About %d min left"), minutes))
        end
        tell_progress(page, table.concat({ text, more[1] }, "\n"), percent)
        if percent then table.insert(more, 1, progress_bar(percent)) end
        table.insert(more, "\n" .. _("The Kindle stays awake until this is done."))
        table.insert(more, _("Tap to stop here. The next sync goes on from there."))
        local waiting = InfoMessage:new{ text = text .. "\n" .. table.concat(more, "\n") }
        UIManager:show(waiting)
        local completed, step = Trapper:dismissableRunInSubprocess(function()
            return self.anki_sync:fetch_more(progress)
        end, waiting)
        close_widget(waiting)
        if not completed or type(step) ~= "table" or not step.ok then
            result.unfinished = true
            result.fetch_error = completed and type(step) == "table" and step.error or nil
            return
        end
        progress = step
    until step.done
    self.anki_sync:note_unfinished(false)
    result.skipped, result.images_failed = progress.skipped, progress.images_failed
end

function KindleAnki:sync_done_text(result)
    local counts = result.results or {}
    local ready = result.cards or 0
    if result.whole then
        -- Counted from what is here, wherever fetching stopped.
        ready = 0
        for _index, pack in ipairs(self.anki_sync:list()) do ready = ready + self.anki_sync:ready_count(pack) end
    end
    local lines = { string.format(_("%d cards ready on this Kindle."), ready) }
    if result.unfinished then
        table.insert(lines, result.fetch_error
            and _("The connection broke off before all cards were here. Sync again to fetch the rest.")
            or _("Not all cards are here yet. The next sync fetches the rest."))
    end
    local entered = (counts.applied or 0) + (counts.duplicate or 0)
    if entered > 0 then
        table.insert(lines, 1, string.format(_("%d reviews entered in Anki."), entered))
    end
    if (counts.stopped or 0) > 0 then
        table.insert(lines, string.format(_("%d cards suspended in Anki."), counts.stopped))
    end
    if (counts.reviewed_elsewhere or 0) > 0 then
        table.insert(lines, string.format(
            _("%d were already reviewed on another device and counted once."), counts.reviewed_elsewhere))
    end
    local unusable = (counts.missing or 0) + (counts.suspended or 0) + (counts.invalid or 0)
    if unusable > 0 then
        table.insert(lines, string.format(_("%d belonged to cards deleted or suspended in Anki."), unusable))
    end
    if (result.skipped or 0) > 0 then
        table.insert(lines, string.format(_("%d cards cannot be shown on a Kindle; review them in Anki."), result.skipped))
    end
    if (result.images_failed or 0) > 0 then
        table.insert(lines, string.format(_("%d images did not arrive; sync again to retry."), result.images_failed))
    end
    if result.ankiweb == "off" then
        table.insert(lines, _("Anki is not logged in to AnkiWeb, so your phone will not see these reviews yet."))
    elseif result.ankiweb == "full_sync_needed" then
        table.insert(lines, _("Anki needs you to click Sync there once and choose which side to keep. Until then your phone will not be up to date."))
    elseif result.ankiweb == "later" then
        -- The phone app: the reviews are in AnkiDroid already.
        if entered > 0 then
            table.insert(lines, _("Your phone is up to date. Other devices follow when AnkiDroid next syncs."))
        end
    elseif result.ankiweb ~= "ok" and self.anki_sync:is_direct() then
        table.insert(lines, _("The reviews are saved but could not be sent on. The next sync sends them."))
    elseif result.ankiweb ~= "ok" then
        table.insert(lines, _("Anki could not reach AnkiWeb. Your phone will be up to date after Anki's next sync."))
    end
    return table.concat(lines, "\n")
end

function KindleAnki:confirm_anki_disconnect()
    local pending = self.anki_sync:pending_count()
    UIManager:show(ConfirmBox:new{
        text = (pending > 0
            and string.format(_("%d reviews have not been sent to Anki and will be lost."), pending) .. "\n\n"
            or self.anki_sync:config().unsent
            and _("Reviews from the last sync have not reached the sync server and will be lost.") .. "\n\n" or "")
            .. _("Remove the synced decks from this Kindle? Your cards in Anki are not touched."),
        ok_text = _("Disconnect"),
        cancel_text = _("Cancel"),
        ok_callback = function() self:disconnect_anki() end,
    })
end

function KindleAnki:disconnect_anki()
    if self.anki_sync:is_direct() then self.anki_engine:wipe() end
    self.anki_sync:disconnect()
    self:refresh_library()
    UIManager:show(InfoMessage:new{text = _("Disconnected from Anki.")})
end

-- A tap on a synced deck studies it. With nothing to study now, say why.
function KindleAnki:open_sync_deck(pack)
    local summary = self.anki_sync:summary(pack)
    if summary.today > 0 then return self:begin_sync_session(pack) end
    local lines = {}
    if summary.waiting > 0 then
        table.insert(lines, string.format(_("%d cards come back later today, the first at %s"),
            summary.waiting, os.date("%H:%M", summary.first_waiting)))
    end
    if summary.lacking > 0 then
        table.insert(lines, string.format(_("%d cards for today are not here yet. Sync to fetch them."), summary.lacking))
    end
    if #lines == 0 then table.insert(lines, _("Nothing left to study in this deck today.")) end
    UIManager:show(ConfirmBox:new{
        text = (split_deck_name(pack.title)) .. "\n\n" .. table.concat(lines, "\n"),
        ok_text = _("Sync now"),
        cancel_text = _("Back"),
        ok_callback = function() self:run_anki_sync() end,
    })
end

function KindleAnki:begin_sync_session(pack)
    self.pack, self.deck = pack, pack.decks[1]
    self.session_mode = "study"
    self.cards, self.session_meta = self.anki_sync:build_session(pack)
    self.card_position, self.shown_position = 1, nil
    self.steps = {}
    self.selected, self.ai_history = {}, {}
    self.session_tally = { again = 0, hard = 0, good = 0, easy = 0 }
    if #self.cards == 0 then return self:open_library() end
    self:show_card()
end

function KindleAnki:show_sync_round_done()
    local summary, pending = self.anki_sync:summary(self.pack), self.anki_sync:pending_count()
    local lines, choices = {}, {}
    if summary.waiting > 0 then
        table.insert(lines, string.format(_("%d cards come back later today, the first at %s"),
            summary.waiting, os.date("%H:%M", summary.first_waiting)))
    end
    if summary.lacking > 0 then
        table.insert(lines, string.format(_("%d cards for today are not here yet. Sync to fetch them."), summary.lacking))
    end
    local next_deck, missed_last = self:next_deck(), self:missed_last()
    if missed_last then
        table.insert(choices, missed_last)
    elseif summary.today > 0 then
        table.insert(choices, self:done_choice(_("Keep studying"), summary.today, function() self:begin_sync_session(self.pack) end))
    end
    if next_deck then
        table.insert(choices, self:done_choice(string.format(_("Go on with %s"), next_deck.name), next_deck.count, next_deck.start))
    end
    if pending > 0 or summary.lacking > 0 then
        table.insert(choices, self:done_choice(pending > 0 and _("Send ratings to Anki") or _("Sync with Anki"),
            pending > 0 and pending or nil, function() self:run_anki_sync() end))
    end
    table.insert(choices, self:done_choice(_("Back to the list"), nil, function() self:open_library() end))
    self:show_done_page(summary.today + summary.waiting + summary.lacking > 0 and _("Round finished") or _("All done"),
        lines, choices)
end

-- The Kindle's own AI settings are the only source. Packs may still carry
-- an `ai` block from older converters; it is ignored, so a key never goes
-- to a server a pack names.
function KindleAnki:ai_config()
    local saved = self.settings:readSetting("ai", {})
    if type(saved) ~= "table" then saved = {} end
    local function text(value) return type(value) == "string" and value or "" end
    return {
        endpoint = text(saved.endpoint),
        model = text(saved.model),
        api_key = text(saved.api_key),
        system_prompt = text(saved.system_prompt),
    }
end

-- Suggested provider, filled in until the user sets their own. The browser
-- page uses the same pair (web/app.js AI_DEFAULTS).
local AI_DEFAULT_ENDPOINT = "https://api.deepseek.com"
local AI_DEFAULT_MODEL = "deepseek-flash"

function KindleAnki:open_ai_settings()
    local config = self:ai_config()
    if config.endpoint == "" and config.api_key == "" then
        config.endpoint = AI_DEFAULT_ENDPOINT
        if config.model == "" then config.model = AI_DEFAULT_MODEL end
    end
    local dialog
    dialog = MultiInputDialog:new{
        title = _("AI settings"),
        fields = {
            { text = config.endpoint, hint = "https://api.example.com/v1", description = _("OpenAI-compatible endpoint") },
            { text = config.model, hint = "model-name", description = _("Model name") },
            { text = config.api_key, hint = "sk-…", text_type = "password", description = _("API key. Plain http:// sends it unencrypted") },
            -- No system prompt here: with a fourth field the keyboard covers
            -- Save. The browser page has it.
        },
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() close_widget(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local fields = dialog:getFields()
                self.settings:saveSetting("ai", {
                    endpoint = fields[1], model = fields[2], api_key = fields[3], system_prompt = config.system_prompt,
                }):flush()
                close_widget(dialog)
                UIManager:show(InfoMessage:new{text = _("AI settings saved locally")})
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function KindleAnki:ai_transcript()
    local history = self.ai_history or {}
    local lines = {}
    local latest_user_index
    for message_index = #history, 1, -1 do
        if history[message_index].role == "user" then
            latest_user_index = message_index
            break
        end
    end

    local charpos = 1
    self.ai_latest_question_charpos = nil
    for message_index, message in ipairs(history) do
        local speaker = message.role == "user" and _("You: ") or _("AI: ")
        local line = speaker .. tostring(message.content or "")
        if message_index == latest_user_index then
            self.ai_latest_question_charpos = charpos
        end
        table.insert(lines, line)
        charpos = charpos + #util.splitToChars(line)
        if message_index < #history then
            charpos = charpos + 2 -- the two newlines inserted by table.concat
        end
    end
    return table.concat(lines, "\n\n")
end

function KindleAnki:scroll_ai_viewer_to_latest(viewer)
    local charpos = self.ai_latest_question_charpos
    local box = viewer_text_box(viewer)
    if not charpos or not box or not box.lines_per_page or box.lines_per_page < 1 then return end
    if not box.getCharPageTopLineNumber or not box.vertical_string_list then return end

    local top_line = box:getCharPageTopLineNumber(charpos)
    if not top_line or top_line < 1 then return end
    local page_count = math.max(1, 1 + math.floor((#box.vertical_string_list - 1) / box.lines_per_page))
    local page_number = 1 + math.floor((top_line - 1) / box.lines_per_page)
    if page_number < 1 then return end
    local ratio = page_count > 1 and (page_number - 1) / (page_count - 1) or 0
    if ratio < 0 or ratio > 1 then return end
    viewer_scroll_widget(viewer):scrollToRatio(ratio, true)
end

function KindleAnki:show_ai_conversation(card, revealed)
    local viewer
    viewer = TextViewer:new{
        title = _("AI explanation"),
        text = self:ai_transcript(),
        show_menu = false,
        buttons_table = {
            {
                { text = _("Previous page"), callback = function() scroll_viewer_page(viewer, -1) end },
                { text = _("Next page"), callback = function() scroll_viewer_page(viewer, 1) end },
            },
            {
                { text = _("Ask again"), callback = function() close_widget(viewer); self:open_ai_input(card, revealed) end },
                { text = _("Restart chat"), callback = function()
                    self.store:clear_ai_history(self.pack, card)
                    self.ai_history = {}
                    close_widget(viewer)
                    UIManager:show(InfoMessage:new{text = _("AI chat cleared for this card")})
                    self:open_ai_input(card, revealed)
                end },
            },
            {
                { text = _("Close"), callback = function() close_widget(viewer) end },
            },
        },
        text_type = "general",
    }
    self:show_over_card(viewer)
    self:scroll_ai_viewer_to_latest(viewer)
end

function KindleAnki:load_ai_history(card)
    self.ai_history = self.store:load_ai_history(self.pack, card) or {}
end

function KindleAnki:open_ai_question(card, revealed)
    self:load_ai_history(card)
    if #(self.ai_history or {}) > 0 then
        self:show_ai_conversation(card, revealed)
        return
    end
    self:open_ai_input(card, revealed)
end

function KindleAnki:open_ai_input(card, revealed)
    local config = self:ai_config()
    if config.api_key == "" then
        UIManager:show(ConfirmBox:new{
            text = _("AI is not set up yet. Set it up from your phone or computer now?"),
            ok_text = _("Set up AI"),
            cancel_text = _("Cancel"),
            ok_callback = function() self:open_ai_hub() end,
        })
        return
    end
    -- An English question is one tap on the keyboard's globe key away.
    local dialog
    with_pinyin(true, function()
        dialog = InputDialog:new{
            title = _("Ask AI about this card"),
            description = _("The previous AI conversation will appear after you send."),
            input_hint = _("Type what you do not understand"),
            input = "",
            allow_newline = true,
            fullscreen = false,
            condensed = true,
            buttons = {{
                { text = _("Cancel"), id = "close", callback = function() close_widget(dialog) end },
                { text = _("Send"), is_enter_default = true, callback = function()
                    local question = dialog:getInputText()
                    close_widget(dialog)
                    self:send_ai(card, config, question, revealed)
                end },
            }},
        }
        self:show_over_card(dialog)
        dialog:onShowKeyboard()
    end)
end

function KindleAnki:send_ai(card, config, question, revealed)
    local waiting = InfoMessage:new{text = _("Asking AI…")}
    UIManager:show(waiting)
    local image_paths, pack = self:card_image_paths(card), self.pack

    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            return AI:request(config, card, self.ai_history, question, revealed, image_paths)
        end, waiting)
        close_widget(waiting)
        -- Deleted or replaced from the browser page while the AI was thinking.
        if self.pack ~= pack then return end
        if not completed or type(result) ~= "table" then
            UIManager:show(InfoMessage:new{text = _("AI request was interrupted")})
            return
        end
        if not result.ok then
            UIManager:show(InfoMessage:new{text = result.error})
            return
        end
        local answer = result.text
        table.insert(self.ai_history, { role = "user", content = question })
        table.insert(self.ai_history, { role = "assistant", content = answer })
        if #self.ai_history > AI.MAX_HISTORY_MESSAGES then
            table.remove(self.ai_history, 1)
            table.remove(self.ai_history, 1)
        end
        self.store:save_ai_history(self.pack, card, self.ai_history)
        self.store:cleanup_ai_space()
        self:show_ai_conversation(card, revealed)
    end)
end

return KindleAnki
