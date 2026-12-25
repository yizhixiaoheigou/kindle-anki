-- Setting up the AI: choose a service, fill in its key, choose one of its
-- models. Here for the Kindle's own screen and for the browser page.
local AI = require("ai")
local I18N = require("i18n")
local InfoMessage = require("ui/widget/infomessage")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local PROVIDERS = require("aiproviders")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local _ = I18N.t

local AiSettings = {}

local FIELDS = { "endpoint", "model", "api_key", "system_prompt" }

local function trimmed(value)
    return type(value) == "string" and value:match("^%s*(.-)%s*$") or ""
end

local function same_service(one, other)
    local a, b = AI.service(one), AI.service(other)
    return a ~= nil and b ~= nil and a.chat == b.chat
end

-- The saved settings with what was filled in now; empty fields stay as they
-- are. A saved key never goes to another service than its own.
local function merged(saved, given)
    local config, incoming = {}, {}
    for _index, field in ipairs(FIELDS) do
        config[field] = trimmed(saved[field])
        incoming[field] = trimmed(given[field])
    end
    local moved = false
    if incoming.endpoint ~= "" then
        if not AI.service(incoming.endpoint) then
            return nil, _("AI endpoint must be an http:// or https:// URL")
        end
        incoming.endpoint = AI.endpoint_with_format(incoming.endpoint, given.format)
        moved = not same_service(incoming.endpoint, config.endpoint)
    end
    if moved then
        if config.api_key ~= "" and incoming.api_key == "" then
            return nil, _("This is another AI service. Fill in its API key.")
        end
        config.model = ""
    end
    for _index, field in ipairs(FIELDS) do
        if incoming[field] ~= "" then config[field] = incoming[field] end
    end
    return config
end

-- Saves what was filled in. Returns the new settings, or nil and the reason.
function AiSettings.save(plugin, given)
    local filled = false
    for _index, field in ipairs(FIELDS) do filled = filled or trimmed(given[field]) ~= "" end
    if not filled then return nil, _("Nothing is filled in.") end
    local config, err = merged(plugin:ai_config(), given)
    if not config then return nil, err end
    if config.endpoint ~= "" and config.model == "" then return nil, _("Choose a model, or type its name.") end
    plugin.settings:saveSetting("ai", config):flush()
    return config
end

local function saved_message(config)
    return _("AI settings saved locally") .. "\n\n" .. config.model
end

-- For the browser page --------------------------------------------------

function AiSettings.from_page(plugin, payload)
    local config, err = AiSettings.save(plugin, payload)
    if not config then return { ok = false, error = err } end
    UIManager:show(InfoMessage:new{ text = saved_message(config) })
    -- The page only hears back what it sent; the key not even then.
    local key = trimmed(payload.api_key)
    return {
        ok = true,
        endpoint = trimmed(payload.endpoint),
        model = trimmed(payload.model),
        key_masked = key ~= "" and string.rep("•", math.max(#key - 4, 0)) .. key:sub(-4) or "",
    }
end

function AiSettings.models_for_page(plugin, payload)
    local config, err = merged(plugin:ai_config(), payload)
    if not config then return { ok = false, error = err } end
    return AI:list_models(config)
end

-- The services with their names in the reader's language.
function AiSettings.providers()
    local list = {}
    for _index, provider in ipairs(PROVIDERS) do
        table.insert(list, { id = provider.id, name = _(provider.name), endpoint = provider.endpoint, format = provider.format })
    end
    return list
end

-- On the Kindle ---------------------------------------------------------

local function close(widget)
    if widget then UIManager:close(widget) end
end

local function say(text)
    UIManager:show(InfoMessage:new{ text = text })
end

function AiSettings.provider_of(endpoint)
    local service = AI.service(endpoint)
    if not service then return nil end
    for _index, provider in ipairs(PROVIDERS) do
        if provider.endpoint and same_service(provider.endpoint, endpoint) then return provider end
    end
    for _index, provider in ipairs(PROVIDERS) do
        if provider.format == service.format then return provider end
    end
end

local function open_form(plugin, provider)
    local saved = plugin:ai_config()
    local current = AiSettings.provider_of(saved.endpoint) == provider
    local dialog
    local function given()
        local fields = dialog:getFields()
        local first = provider.endpoint and 0 or 1
        return {
            endpoint = provider.endpoint or fields[1], format = provider.format,
            api_key = fields[first + 1], model = fields[first + 2],
        }
    end
    local function save(values)
        local config, err = AiSettings.save(plugin, values)
        if not config then return say(err) end
        close(dialog)
        say(saved_message(config))
    end
    local function choose_model()
        local values = given()
        local config, err = merged(saved, values)
        if not config then return say(err) end
        dialog:onCloseKeyboard()
        Trapper:wrap(function()
            local waiting = InfoMessage:new{ text = _("Asking for the models…") }
            UIManager:show(waiting)
            local completed, result = Trapper:dismissableRunInSubprocess(function() return AI:list_models(config) end, waiting)
            close(waiting)
            if not completed or type(result) ~= "table" then return end
            if not result.ok then return say(result.error) end
            local items = {}
            for _index, model in ipairs(result.models) do
                table.insert(items, {
                    text = model, bold = model == config.model,
                    callback = function()
                        values.model = model
                        save(values)
                    end,
                })
            end
            plugin:show_list("ai_model_list", { title = _("Choose a model"), items = items, back = function() end })
        end)
    end
    local fields = {}
    if not provider.endpoint then
        table.insert(fields, {
            text = current and saved.endpoint or "", hint = "https://api.example.com/v1", description = _("Address of the service"),
        })
    end
    table.insert(fields, {
        text = current and saved.api_key or "", hint = "sk-…", text_type = "password",
        description = provider.endpoint and _("API key") or _("API key. Plain http:// sends it unencrypted"),
    })
    table.insert(fields, { text = current and saved.model or "", hint = _("Choose with Get models, or type it"), description = _("Model") })
    dialog = MultiInputDialog:new{
        title = _(provider.name),
        fields = fields,
        -- No system prompt here: with another field the keyboard covers Save.
        -- The browser page has it.
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() close(dialog) end },
            { text = _("Get models"), callback = choose_model },
            { text = _("Save"), is_enter_default = true, callback = function() save(given()) end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function AiSettings.open(plugin)
    local current, items = AiSettings.provider_of(plugin:ai_config().endpoint), {}
    for _index, provider in ipairs(PROVIDERS) do
        table.insert(items, {
            text = _(provider.name), bold = provider == current, mandatory = provider == current and _("In use") or nil,
            callback = function() open_form(plugin, provider) end,
        })
    end
    plugin:show_list("ai_provider_list", { title = _("Choose an AI service"), items = items, back = function() end })
end

return AiSettings
