-- The Update menu: asking for a new version, choosing where it comes from, and
-- installing it. updater.lua does the work.
local ConfirmBox = require("ui/widget/confirmbox")
local I18N = require("i18n")
local InfoMessage = require("ui/widget/infomessage")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local Updater = require("updater")
local _ = I18N.t

local UpdateScreen = {}

local function error_text(code)
    if code == "unreachable" then
        return _("Could not get the update. Check the Wi-Fi, or choose another source under Update. You can also download the plugin on a phone or computer and send it to this Kindle with the import page.")
    elseif code == "not_ours" then
        return _("This does not carry the signature of Kindle Anki, so it was not installed.")
    elseif code == "damaged" then
        return _("The file is damaged or incomplete, so it was not installed. Try again.")
    elseif code == "no_space" then
        return _("The Kindle could not save the update. Check its free space.")
    elseif code == "no_key" then
        return _("This copy of Kindle Anki was not made for updates. Install the released one from the website once.")
    end
    return string.format(_("Could not update: %s"), tostring(code))
end

local function say(text)
    UIManager:show(InfoMessage:new{ text = text })
end

local function size_text(bytes)
    return string.format("%.1f MB", math.max(0.1, bytes / 1024 / 1024))
end

-- What is new, as short lines in the reader's language.
local function notes_text(release)
    local notes = type(release.notes) == "table" and release.notes[I18N.get_locale() == "en" and "en" or "zh"]
    local lines = {}
    for _index, line in ipairs(type(notes) == "table" and notes or {}) do
        if #lines < 8 then table.insert(lines, "· " .. tostring(line)) end
    end
    return #lines > 0 and "\n\n" .. table.concat(lines, "\n") or ""
end

-- One update at a time: a second one would replace the files the first asks
-- about. True after saying so, or, for the page, with the words.
local question, waiting
local function is_taken(quiet)
    if not waiting and not (question and UIManager:isWidgetShown(question)) then return false end
    if not quiet then say(_("Another update is waiting for your answer.")) end
    return true
end

local function ask(options)
    question = ConfirmBox:new(options)
    UIManager:show(question)
end

-- Runs `work`, which may take long, in a process of its own. Returns its
-- results, or nothing when the reader tapped the message to cancel.
local function wait_for(text, work)
    local message = InfoMessage:new{ text = text .. "\n" .. _("Tap to cancel.") }
    UIManager:show(message)
    UIManager:forceRePaint()
    waiting = true
    local completed, result = Trapper:dismissableRunInSubprocess(function()
        local value, err = work()
        return { value = value, err = err }
    end, message)
    waiting = false
    UIManager:close(message)
    if not completed then return nil, "cancelled" end
    if type(result) ~= "table" then return nil, "failed" end
    return result.value, result.err
end

local function ask_restart(plugin, text)
    UIManager:show(ConfirmBox:new{
        text = text .. "\n\n" .. _("It works after KOReader restarts."),
        ok_text = _("Restart now"),
        cancel_text = _("Later"),
        ok_callback = function() plugin:restart_koreader() end,
    })
end

local function install(plugin, ready, version)
    if plugin:anki_is_busy() then return end
    if not plugin.updater:install(ready) then return say(error_text("no_space")) end
    ask_restart(plugin, version and string.format(_("Kindle Anki %s is installed."), version) or _("The sync engine is installed."))
end

function UpdateScreen.check(plugin)
    if plugin:anki_is_busy() or is_taken() then return end
    local updater = plugin.updater
    local function work()
        Trapper:wrap(function()
            local release, err = wait_for(_("Looking for a new version…"), function() return updater:check() end)
            if not release then
                if err ~= "cancelled" then say(error_text(err)) end
                return
            end
            updater:remember_mirrors(release)
            local version, installed = release.version, updater:version()
            local engine_only = not updater.newer(version, installed)
            if engine_only and not (version == installed and updater:needs_engine(release)) then
                return say(string.format(_("Kindle Anki %s is the newest version."), installed))
            end
            ask{
                text = (engine_only and _("There is a new sync engine.")
                        or string.format(_("Kindle Anki %s is out. This Kindle has %s."), version, installed))
                    .. notes_text(release) .. "\n\n"
                    .. string.format(_("Download: %s. Your cards, progress and settings stay."), size_text(updater:download_bytes(release))),
                ok_text = _("Update"),
                cancel_text = _("Not now"),
                ok_callback = function()
                    Trapper:wrap(function()
                        local ready, problem = wait_for(string.format(_("Downloading %s…"), size_text(updater:download_bytes(release))),
                            function() return updater:prepare(release) end)
                        if ready then return install(plugin, ready, version) end
                        updater:clean_up()
                        if problem ~= "cancelled" then say(error_text(problem)) end
                    end)
                end,
            }
        end)
    end
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if ok and NetworkMgr and NetworkMgr.runWhenOnline then
        NetworkMgr:runWhenOnline(work)
    else
        work()
    end
end

-- A release's zip and not a pack: known by its name here, by its signature
-- before it is installed.
function UpdateScreen.is_update(path)
    local name = tostring(path):match("([^/]+)$") or ""
    return name:match("^kindleanki%.koplugin.*%.zip$") ~= nil or name:match("^kindle%-anki%-engine.*%.zip$") ~= nil
end

-- Asks before installing what a file holds. Returns what it is, or nil and
-- why not, for the browser page.
function UpdateScreen.from_file(plugin, path, quiet)
    if plugin:anki_is_busy() then return nil, _("Anki is busy. Try again in a moment.") end
    if is_taken(quiet) then return nil, _("Another update is waiting for your answer.") end
    local updater = plugin.updater
    local message = InfoMessage:new{ text = _("Checking the file…") }
    UIManager:show(message)
    UIManager:forceRePaint()
    local ready, err = updater:prepare_file(path)
    UIManager:close(message)
    if not ready then
        if not quiet then say(error_text(err)) end
        return nil, error_text(err)
    end
    local part, installed = ready[1], updater:version()
    local text
    if part.kind == "engine" then
        text = string.format(_("Install the sync engine of version %s?"), part.version)
    elseif updater.newer(installed, part.version) then
        text = string.format(_("This file has version %s, older than the installed %s. Install it anyway?"), part.version, installed)
    else
        text = string.format(_("Install Kindle Anki %s? This Kindle has %s."), part.version, installed)
    end
    ask{
        text = text .. "\n\n" .. _("Your cards, progress and settings stay."),
        ok_text = _("Install"),
        cancel_text = _("Cancel"),
        ok_callback = function() install(plugin, ready, part.kind == "plugin" and part.version or nil) end,
        cancel_callback = function() updater:clean_up() end,
    }
    return part
end

function UpdateScreen.choose_file(plugin)
    local ok, PathChooser = pcall(require, "ui/widget/pathchooser")
    if not ok then return say(_("This KOReader build has no file picker.")) end
    UIManager:show(PathChooser:new{
        title = _("Choose the downloaded plugin (.zip)"),
        path = "/mnt/us",
        select_file = true,
        select_directory = false,
        file_filter = function(name) return tostring(name):lower():match("%.zip$") ~= nil end,
        onConfirm = function(path) UpdateScreen.from_file(plugin, path) end,
    })
end

function UpdateScreen.switch_back(plugin, version)
    if plugin:anki_is_busy() or is_taken() then return end
    UIManager:show(ConfirmBox:new{
        text = string.format(_("Use Kindle Anki %s again? You can come back the same way. Your cards, progress and settings stay."), version),
        ok_text = _("Switch"),
        cancel_text = _("Cancel"),
        ok_callback = function()
            if not plugin.updater:switch_back() then return say(error_text("no_space")) end
            ask_restart(plugin, string.format(_("Kindle Anki %s is installed."), version))
        end,
    })
end

local function source_item(plugin, source, text)
    return {
        text = text,
        radio = true,
        checked_func = function() return plugin.updater:source() == source end,
        callback = function() plugin.updater:set_source(source) end,
    }
end

function UpdateScreen.menu(plugin)
    local previous = plugin.updater:previous_version()
    return {
        {
            text = string.format(_("Check for updates (now %s)"), plugin.updater:version()),
            callback = function() UpdateScreen.check(plugin) end,
        },
        {
            text = _("Update from"),
            sub_item_table = {
                source_item(plugin, "auto", _("Automatic (recommended)")),
                source_item(plugin, "site", _("Our website")),
                source_item(plugin, "mirror", _("GitHub through the fastest mirror")),
                source_item(plugin, "github", _("GitHub")),
            },
        },
        {
            text = _("A plugin file already on this Kindle"),
            callback = function() UpdateScreen.choose_file(plugin) end,
        },
        {
            text = previous and string.format(_("Switch back to %s"), previous) or _("Switch back to the previous version"),
            enabled = previous ~= nil,
            callback = function() UpdateScreen.switch_back(plugin, previous) end,
        },
    }
end

return UpdateScreen
