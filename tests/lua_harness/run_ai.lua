#!/usr/bin/env lua
-- AI requests in ai.lua with the network and KOReader modules stubbed.
--   lua run_ai.lua
-- Covers card images that cannot be sent, the text-only retry for models
-- that refuse image parts, and the provider's error text in failures.
-- Exits 0 and prints ALL OK when every scenario passes.

io.stdout:setvbuf("line")

local root = (arg and arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
local plugin_dir = root .. "/plugin/kindleanki.koplugin"
package.path = plugin_dir .. "/?.lua;" .. package.path

local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end

-- ------------------------------------------------------------------
-- Stubs
-- ------------------------------------------------------------------

-- JSON without a parser: encode keeps the payload table and hands back a
-- token; decode maps canned body strings to tables.
local payloads = {}
local BODIES = {}
package.preload["json"] = function()
    return {
        encode = function(value)
            table.insert(payloads, value)
            return "payload-" .. #payloads
        end,
        decode = function(text)
            if BODIES[text] == nil then error("not JSON: " .. tostring(text)) end
            return BODIES[text]
        end,
    }
end

-- Each request takes the next scripted { code, body } reply.
local replies = {}
local last_request
local function fake_request(request)
    last_request = request
    local reply = table.remove(replies, 1) or { code = 500, body = "" }
    request.sink(reply.body)
    request.sink(nil)
    return 1, reply.code, {}, "HTTP/1.1 " .. reply.code
end
package.preload["socket.http"] = function() return { request = fake_request } end
package.preload["ssl.https"] = function() return { request = fake_request } end
package.preload["socket"] = function()
    return { skip = function(count, ...) return select(count + 1, ...) end }
end
package.preload["socketutil"] = function()
    return { set_timeout = function() end, reset_timeout = function() end }
end
package.preload["ltn12"] = function()
    return {
        source = { string = function(text) return text end },
        sink = {
            table = function(chunks)
                return function(chunk)
                    if chunk then table.insert(chunks, chunk) end
                    return 1
                end
            end,
        },
    }
end
package.preload["mime"] = function() return { b64 = function() return "QUJD" end } end
package.preload["util"] = function()
    return {
        splitToChars = function(text)
            local chars = {}
            for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do table.insert(chars, char) end
            return chars
        end,
    }
end
package.preload["ffi/util"] = function()
    return { utf8charcode = function(char) return char:byte(1) end }
end

require("i18n").set_locale("en")
local AI = dofile(plugin_dir .. "/ai.lua")

-- ------------------------------------------------------------------
-- Fixtures
-- ------------------------------------------------------------------

local dir = os.tmpname() .. "-kindle-ai"
os.execute("mkdir -p '" .. dir .. "'")
local function write(name, data)
    local file = assert(io.open(dir .. "/" .. name, "wb"))
    file:write(data)
    file:close()
    return dir .. "/" .. name
end
local PNG = "\137PNG\r\n\026\n"
local good = write("good.png", PNG .. "pixels")
local text_file = write("notes.txt", "not an image")
local big = write("big.png", PNG .. string.rep("x", 200))
local missing = dir .. "/missing.png"
AI.MAX_IMAGE_BYTES = 100

local config = { endpoint = "https://api.deepseek.com", model = "deepseek-chat", api_key = "sk-test" }
local card = { type = "short_answer", front = "Q", back = "A" }

BODIES["answer"] = { choices = { { message = { content = "the answer" } } } }
BODIES["no images"] = { error = { message = "unknown variant `image_url`, expected `text`", type = "invalid_request_error" } }
BODIES["long"] = { error = { message = string.rep("e", 300) } }
BODIES["string error"] = { error = "invalid api key" }

local function image_parts(payload)
    local content = payload.messages[2].content
    if type(content) ~= "table" then return 0 end
    return #content - 1
end

local function run(paths, script)
    payloads, replies = {}, script
    return AI:request(config, card, {}, "why?", true, paths)
end

-- ------------------------------------------------------------------
-- Scenarios
-- ------------------------------------------------------------------

local messages, count = AI.build_messages(config, card, {}, "why?", true, { good, text_file, missing, big })
check("unusable images are left out, not fatal", messages ~= nil and count == 1
    and type(messages[2].content) == "table" and #messages[2].content == 2
    and messages[2].content[2].image_url.url:find("^data:image/png;base64,") ~= nil)
messages, count = AI.build_messages(config, card, {}, "why?", true, { missing })
check("no usable image sends plain text", count == 0 and type(messages[2].content) == "string")

local result = run({ good }, { { code = 200, body = "answer" } })
check("a model with vision gets the image once", result.ok and result.text == "the answer"
    and #payloads == 1 and image_parts(payloads[1]) == 1)

result = run({ good }, { { code = 400, body = "no images" }, { code = 200, body = "answer" } })
check("a 400 with images retries once as text", result.ok and result.text == "the answer"
    and #payloads == 2 and image_parts(payloads[1]) == 1 and image_parts(payloads[2]) == 0)

result = run({ good }, { { code = 422, body = "no images" }, { code = 200, body = "answer" } })
check("a 422 with images retries too", result.ok and #payloads == 2)

result = run({ good }, { { code = 400, body = "no images" }, { code = 400, body = "no images" } })
check("a second refusal is not retried again", not result.ok and #payloads == 2)
check("the failure carries the provider's message", result.error
    == "AI request failed (HTTP 400): unknown variant `image_url`, expected `text`")

result = run(nil, { { code = 400, body = "no images" }, { code = 200, body = "answer" } })
check("a text-only request is not retried", not result.ok and #payloads == 1)

result = run({ good }, { { code = 500, body = "answer" } })
check("other errors are not retried", not result.ok and #payloads == 1)

result = run(nil, { { code = 400, body = "long" } })
check("a long provider message is cut to 200 characters", result.error
    == "AI request failed (HTTP 400): " .. string.rep("e", 200) .. "…")

result = run(nil, { { code = 401, body = "string error" } })
check("a plain-string error is shown", result.error == "AI request failed (HTTP 401): invalid api key")

result = run(nil, { { code = 502, body = "<html>Bad gateway</html>" } })
check("a non-JSON error body keeps the plain message", result.error == "AI request failed (HTTP 502)")

-- Addresses: base or full, with a version of their own or without.
for given, expected in pairs({
    ["https://api.deepseek.com"] = "openai https://api.deepseek.com/v1/chat/completions https://api.deepseek.com/v1/models",
    ["https://api.moonshot.cn/v1/"] = "openai https://api.moonshot.cn/v1/chat/completions https://api.moonshot.cn/v1/models",
    ["https://open.bigmodel.cn/api/paas/v4"] =
        "openai https://open.bigmodel.cn/api/paas/v4/chat/completions https://open.bigmodel.cn/api/paas/v4/models",
    ["https://generativelanguage.googleapis.com/v1beta/openai"] =
        "openai https://generativelanguage.googleapis.com/v1beta/openai/chat/completions https://generativelanguage.googleapis.com/v1beta/openai/models",
    ["http://192.168.1.5:3000"] = "openai http://192.168.1.5:3000/v1/chat/completions http://192.168.1.5:3000/v1/models",
    ["https://v1.example.com"] = "openai https://v1.example.com/v1/chat/completions https://v1.example.com/v1/models",
    ["https://x.example/api/chat/completions"] = "openai https://x.example/api/chat/completions https://x.example/api/models",
    ["https://api.anthropic.com"] = "anthropic https://api.anthropic.com/v1/messages https://api.anthropic.com/v1/models",
    ["https://api.deepseek.com/anthropic"] =
        "anthropic https://api.deepseek.com/anthropic/v1/messages https://api.deepseek.com/anthropic/v1/models",
    ["https://relay.example/v1/messages"] = "anthropic https://relay.example/v1/messages https://relay.example/v1/models",
}) do
    local service = AI.service(given)
    local got = service.format .. " " .. service.chat .. " " .. service.models
    check("address " .. given, got == expected)
    if got ~= expected then print("     " .. got) end
end
check("no address", AI.service("") == nil and AI.service("api.example.com") == nil and AI.service("ftp://x") == nil
    and AI.service("https://a b") == nil)
check("a typed address keeps the chosen format", AI.endpoint_with_format("https://relay.example", "anthropic") == "https://relay.example/v1/messages"
    and AI.endpoint_with_format("https://relay.example/v1", "openai") == "https://relay.example/v1")

run(nil, { { code = 200, body = "answer" } })
check("nothing newer models refuse", payloads[1].temperature == nil and payloads[1].max_tokens == nil
    and last_request.headers["Authorization"] == "Bearer sk-test")

-- The Anthropic format.
config = { endpoint = "https://api.anthropic.com", model = "claude", api_key = "sk-ant" }
BODIES["claude"] = { content = { { type = "thinking", thinking = "hidden" }, { type = "text", text = "one " }, { type = "text", text = "two" } },
    stop_reason = "end_turn" }
BODIES["refused"] = { content = {}, stop_reason = "refusal" }
result = run({ good }, { { code = 200, body = "claude" } })
local sent = payloads[1]
check("Anthropic: answer without the thinking", result.ok and result.text == "one two")
check("Anthropic: address and headers", last_request.url == "https://api.anthropic.com/v1/messages"
    and last_request.headers["x-api-key"] == "sk-ant" and last_request.headers["anthropic-version"] ~= nil
    and last_request.headers["Authorization"] == nil)
check("Anthropic: system apart, a limit, no temperature", type(sent.system) == "string" and sent.messages[1].role == "user"
    and sent.max_tokens == 16000 and sent.temperature == nil)
local image = sent.messages[1].content[2]
check("Anthropic: image", image.type == "image" and image.source.type == "base64" and image.source.media_type == "image/png"
    and image.source.data == "QUJD")
result = run(nil, { { code = 200, body = "refused" } })
check("Anthropic: a refusal is named", result.error == "The AI declined to answer this.")

-- Models to choose from.
BODIES["models"] = { data = { { id = "zeta" }, { id = "models/gemini-9" }, { id = "text-embedding-3" }, { id = "Alpha" }, { id = "zeta" } } }
BODIES["only pictures"] = { data = { { id = "flux-1" } } }
local function list(given, reply)
    replies = { reply }
    return AI:list_models(given)
end
result = list(config, { code = 200, body = "models" })
check("models are sorted, once each, only those that chat", result.ok and table.concat(result.models, " ") == "Alpha gemini-9 zeta")
check("models are asked for with the key", last_request.url == "https://api.anthropic.com/v1/models?limit=1000"
    and last_request.method == "GET" and last_request.headers["x-api-key"] == "sk-ant")
result = list(config, { code = 200, body = "only pictures" })
check("a list of nothing else is shown as it is", result.ok and result.models[1] == "flux-1")
result = list(config, { code = 401, body = "string error" })
check("a wrong key is named", not result.ok and result.error:find("does not accept this API key", 1, true) and result.error:find("invalid api key", 1, true))
for _index, reply in ipairs({ { code = 404, body = "" }, { code = 200, body = "<html>" }, { code = 200, body = "answer" } }) do
    result = list(config, reply)
    check("no list: type the name", not result.ok and result.error:find("Type the model's name yourself", 1, true) ~= nil)
end

-- Saving: one key never goes to another service.
for _index, name in ipairs({ "infomessage", "multiinputdialog" }) do
    package.preload["ui/widget/" .. name] = function() return { new = function(_self, options)
        options.onShowKeyboard = function() end
        return options
    end } end
end
package.preload["ui/trapper"] = function()
    return { wrap = function(_self, work) work() end, dismissableRunInSubprocess = function(_self, work) return true, work() end }
end
local shown = {}
package.preload["ui/uimanager"] = function()
    return { show = function(_self, widget) table.insert(shown, widget) end, close = function() end }
end
package.preload["ai"] = function() return AI end
local AiSettings = require("aisettings")
local saved = {}
local plugin = {
    settings = { saveSetting = function(self, _key, value) saved = value; return self end, flush = function() end },
    ai_config = function()
        return { endpoint = saved.endpoint or "", model = saved.model or "", api_key = saved.api_key or "", system_prompt = saved.system_prompt or "" }
    end,
}
local function save(given) return AiSettings.from_page(plugin, given) end
check("nothing filled in", not save({ endpoint = " " }).ok)
check("a service needs a model", not save({ endpoint = "https://api.deepseek.com", api_key = "sk-1234567" }).ok and next(saved) == nil)
result = save({ endpoint = "https://api.deepseek.com", api_key = "sk-1234567", model = "flash", system_prompt = "Be brief." })
check("saved, the key masked", result.ok and saved.api_key == "sk-1234567" and result.key_masked == "••••••4567")
check("only the model", save({ model = "pro" }).ok and saved.model == "pro" and saved.api_key == "sk-1234567")
check("the same service in other words keeps its key", save({ endpoint = "https://api.deepseek.com/v1" }).ok and saved.model == "pro")
check("another service needs its own key", not save({ endpoint = "https://evil.example", model = "x" }).ok
    and not AiSettings.models_for_page(plugin, { endpoint = "https://evil.example" }).ok and saved.model == "pro")
replies = { { code = 200, body = "models" } }
check("the saved key is good for a new list", AiSettings.models_for_page(plugin, {}).ok
    and last_request.headers["Authorization"] == "Bearer sk-1234567")
check("another service does not keep the old model", not save({ endpoint = "https://api.openai.com/v1", api_key = "k" }).ok)
check("a service of one's own in the Anthropic format", save({ endpoint = "https://relay.example", format = "anthropic", api_key = "k", model = "m" }).ok
    and saved.endpoint == "https://relay.example/v1/messages" and saved.system_prompt == "Be brief.")
check("and is found again", AiSettings.provider_of(saved.endpoint).id == "other-anthropic"
    and AiSettings.provider_of("https://api.anthropic.com/v1").id == "anthropic"
    and AiSettings.provider_of("https://api.deepseek.com/v1").id == "deepseek"
    and AiSettings.provider_of("http://192.168.1.5:3000").id == "other")
for _index, provider in ipairs(AiSettings.providers()) do
    check("service " .. provider.id, provider.endpoint == nil or AI.service(provider.endpoint) ~= nil)
end

-- On the Kindle: service, key, model.
local lists = {}
function plugin:show_list(key, options) lists[key] = options end
local function open_service(name)
    AiSettings.open(plugin)
    for _index, item in ipairs(lists.ai_provider_list.items) do
        if item.text == name then
            shown = {}
            item.callback()
            local dialog = shown[1]
            function dialog.getFields()
                local texts = {}
                for index, field in ipairs(dialog.fields) do texts[index] = field.text end
                return texts
            end
            dialog.onCloseKeyboard = function() end
            return dialog, item
        end
    end
end
saved = {}
local form = open_service("DeepSeek")
check("a known service asks for key and model only", #form.fields == 2 and form.fields[1].text == "" and form.fields[2].text == "")
form.buttons[1][2].callback()
check("models need the key", shown[#shown].text == "Fill in the API key first." and lists.ai_model_list == nil)
form.fields[1].text = "sk-1234567"
form.buttons[1][3].callback()
check("saving needs a model", next(saved) == nil)
replies = { { code = 200, body = "models" } }
form.buttons[1][2].callback()
check("the models to choose from", #lists.ai_model_list.items == 3)
lists.ai_model_list.items[1].callback()
check("choosing one saves it all", saved.endpoint == "https://api.deepseek.com" and saved.api_key == "sk-1234567" and saved.model == "Alpha")
local item
form, item = open_service("DeepSeek")
check("the service in use is marked and filled in", item.mandatory == "In use" and form.fields[1].text == "sk-1234567" and form.fields[2].text == "Alpha")
form = open_service("OpenAI")
check("another one starts empty", form.fields[1].text == "" and form.fields[2].text == "")
form = open_service("Other (Anthropic format)")
check("a service of one's own asks for the address, too", #form.fields == 3)
form.fields[1].text, form.fields[2].text, form.fields[3].text = "http://10.0.0.2:3000", "k", "m"
form.buttons[1][3].callback()
check("and is saved with its format", saved.endpoint == "http://10.0.0.2:3000/v1/messages" and saved.model == "m")

os.execute("rm -rf '" .. dir .. "'")
os.remove((dir:gsub("%-kindle%-ai$", "")))

if failures > 0 then
    print(failures .. " FAILED")
    os.exit(1)
end
print("ALL OK")
