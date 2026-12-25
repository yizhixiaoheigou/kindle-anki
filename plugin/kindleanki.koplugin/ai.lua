local JSON = require("json")
local _ = require("i18n").t
local ltn12 = require("ltn12")
local mime = require("mime")
local socket = require("socket")
local http = require("socket.http")
local https = require("ssl.https")
local socketutil = require("socketutil")
local util = require("util")
local ffiutil = require("ffi/util")

local AI = {}
AI.MAX_HISTORY_MESSAGES = 12
AI.MAX_RESPONSE_CHARS = 8000
AI.MAX_IMAGE_BYTES = 4 * 1024 * 1024
AI.MAX_IMAGE_TOTAL_BYTES = 12 * 1024 * 1024
AI.MAX_PROVIDER_ERROR_CHARS = 200
-- Thinking counts, too. Only the Anthropic format wants a limit.
AI.MAX_ANSWER_TOKENS = 16000
local SKIP_CONTENT_TYPES = {
    reasoning = true,
    thinking = true,
    thought = true,
    reasoning_content = true,
}

local function option_letter(index)
    local label = ""
    while index > 0 do
        local remainder = (index - 1) % 26
        label = string.char(65 + remainder) .. label
        index = math.floor((index - 1) / 26)
    end
    return label
end

local function trim(value)
    return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Where to send what, from the address in the settings: { format, chat, models }.
-- The address says which of the two request formats a service speaks. It may be
-- the service's base address or a full one that ends in the request's own path.
function AI.service(endpoint)
    local base = trim(endpoint):gsub("/+$", "")
    if not base:match("^https?://[^/%s]+") or base:find("%s") then return nil end
    local host, path = base:match("^https?://([^/]+)(.*)$")
    host = host:lower()
    local format, full = "openai", nil
    if path:match("/chat/completions$") then
        full, base = base, base:gsub("/chat/completions$", "")
    elseif path:match("/messages$") then
        format, full, base = "anthropic", base, base:gsub("/messages$", "")
    elseif host == "api.anthropic.com" or path:match("/anthropic$") or path:match("/anthropic/v1$") then
        format = "anthropic"
    end
    -- Most services want /v1; some have a version of their own in the path.
    if not full and not path:match("/v%d") then base = base .. "/v1" end
    return {
        format = format,
        chat = full or base .. (format == "anthropic" and "/messages" or "/chat/completions"),
        models = base .. "/models",
    }
end

-- An address typed for "another service" of the given format, so that the
-- address alone tells the format from then on.
function AI.endpoint_with_format(endpoint, format)
    local service = AI.service(endpoint)
    if format ~= "anthropic" or not service or service.format == "anthropic" then return trim(endpoint) end
    return (service.chat:gsub("/chat/completions$", "/messages"))
end

local function request_headers(service, api_key)
    local headers = { ["Accept"] = "application/json" }
    if service.format == "anthropic" then
        headers["x-api-key"] = trim(api_key)
        headers["anthropic-version"] = "2026-10-21"
    else
        headers["Authorization"] = "Bearer " .. trim(api_key)
    end
    return headers
end

-- KOReader has good CJK fallback fonts, but no emoji font. Keep common
-- educational symbols readable on the Kindle and replace emoji with a clear
-- text marker instead of letting the renderer fall back to "?".
local DISPLAY_REPLACEMENTS = {
    ["×"] = " x ", ["÷"] = " / ", ["−"] = "-", ["–"] = "-", ["—"] = "-",
    ["≤"] = "<=", ["≥"] = ">=", ["≠"] = "!=", ["≈"] = "约等于",
    ["±"] = "+/-", ["→"] = "->", ["←"] = "<-", ["↔"] = "<->",
    ["√"] = "根号", ["∞"] = "无穷", ["∑"] = "求和", ["∫"] = "积分",
    ["∂"] = "偏导", ["∈"] = "属于", ["∉"] = "不属于", ["∴"] = "因此",
    ["∵"] = "因为", ["•"] = "*", ["★"] = "*", ["✓"] = "[正确]", ["✗"] = "[错误]",
    ["…"] = "...",
}

local function kindle_safe_text(value)
    local output = {}
    for _, char in ipairs(util.splitToChars(tostring(value or ""))) do
        local replacement = DISPLAY_REPLACEMENTS[char]
        if replacement == nil then
            local codepoint = ffiutil.utf8charcode(char)
            if codepoint == 0xFE0E or codepoint == 0xFE0F or codepoint == 0x200D
                    or (codepoint >= 0x1F3FB and codepoint <= 0x1F3FF) then
                replacement = ""
            elseif codepoint and ((codepoint >= 0x1F000 and codepoint <= 0x1FAFF)
                    or (codepoint >= 0x1FC00 and codepoint <= 0x1FFFF)) then
                replacement = "[图标]"
            else
                replacement = char
            end
        end
        table.insert(output, replacement)
    end
    return table.concat(output)
end

local function strip_tagged_block(text, open_tag, close_tag)
    while true do
        local start_at = text:find(open_tag, 1, true)
        if not start_at then return text end
        local close_at = text:find(close_tag, start_at + #open_tag, true)
        if not close_at then
            return trim(text:sub(1, start_at - 1))
        end
        text = text:sub(1, start_at - 1) .. text:sub(close_at + #close_tag)
    end
end

local function strip_thinking(text)
    text = tostring(text or "")
    text = strip_tagged_block(text, "<think>", "</think>")
    text = strip_tagged_block(text, "<thinking>", "</thinking>")
    text = strip_tagged_block(text, "<reasoning>", "</reasoning>")
    text = strip_tagged_block(text, "<thought>", "</thought>")
    return trim(text)
end

local function content_text(value)
    if type(value) == "string" then return value end
    if type(value) == "table" then
        local part_type = tostring(value.type or value.kind or "")
        if SKIP_CONTENT_TYPES[part_type] then return "" end
        if type(value.text) == "string" then return value.text end
        if value.content ~= nil then
            local nested = content_text(value.content)
            if nested ~= "" then return nested end
        end
        if type(value.output_text) == "string" then return value.output_text end
        local parts = {}
        for _, item in ipairs(value) do
            if type(item) == "string" then
                table.insert(parts, item)
            elseif type(item) == "table" then
                local item_text = content_text(item)
                if item_text ~= "" then
                    table.insert(parts, item_text)
                end
            end
        end
        return table.concat(parts)
    end
    return ""
end

local function response_text(payload)
    if type(payload) ~= "table" then return nil end
    -- The Anthropic format: a list of blocks, thinking among them.
    if type(payload.content) == "table" then
        local text = strip_thinking(content_text(payload.content))
        if text ~= "" then return text end
    end
    if type(payload.choices) == "table" and type(payload.choices[1]) == "table" then
        local choice = payload.choices[1]
        local message = choice.message or choice.delta
        if type(message) == "table" then
            -- Keep server-side reasoning; never put it in the visible answer.
            local text = strip_thinking(content_text(message.content))
            if text ~= "" then return text end
            text = strip_thinking(content_text(message.text))
            if text ~= "" then return text end
        end
        local text = strip_thinking(content_text(choice.text))
        if text ~= "" then return text end
    end
    if type(payload.output_text) == "string" then
        local text = strip_thinking(payload.output_text)
        if text ~= "" then return text end
    end
    if type(payload.response) == "string" then
        local text = strip_thinking(payload.response)
        if text ~= "" then return text end
    end
    if type(payload.answer) == "string" then
        local text = strip_thinking(payload.answer)
        if text ~= "" then return text end
    end
    if type(payload.output) == "table" then
        local text = strip_thinking(content_text(payload.output))
        if text ~= "" then return text end
    end
    return nil
end

local function card_context(card, revealed)
    local lines = { _("Card front:"), card.front }
    if card.type == "choice" then
        table.insert(lines, _("Options:"))
        for index, option in ipairs(card.options) do
            table.insert(lines, string.format("%s. %s", option_letter(index), option))
        end
    end
    -- The UI may keep the back hidden, but AI must always receive the complete
    -- card so it explains the supplied answer instead of guessing one.
    table.insert(lines, _("Card back:"))
    table.insert(lines, card.back)
    if card.type == "choice" then
        local correct = {}
        for _, index in ipairs(card.correct_indices or {}) do
            table.insert(correct, option_letter(index + 1))
        end
        table.insert(lines, _("Correct option labels: ") .. table.concat(correct, ", "))
    end
    return table.concat(lines, "\n")
end

local function image_mime_type(path, data)
    if data:sub(1, 8) == "\137PNG\r\n\026\n" then return "image/png" end
    if data:sub(1, 4) == "GIF8" then return "image/gif" end
    if data:sub(1, 2) == "\255\216" then return "image/jpeg" end
    if data:sub(1, 12):sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then
        return "image/webp"
    end
    local extension = path:lower():match("%.([a-z0-9]+)$")
    local extensions = {
        jpg = "image/jpeg", jpeg = "image/jpeg", png = "image/png",
        gif = "image/gif", webp = "image/webp",
    }
    return extensions[extension]
end

local function image_part(path)
    local file = io.open(path, "rb")
    if not file then return nil, _("Card image could not be read") end
    local data = file:read("*a")
    file:close()
    if type(data) ~= "string" or data == "" then
        return nil, _("Card image could not be read")
    end
    if #data > AI.MAX_IMAGE_BYTES then
        return nil, _("Card image is too large")
    end
    local content_type = image_mime_type(path, data)
    if not content_type then return nil, _("Card image format is unsupported") end
    local encoded = mime.b64(data)
    if type(encoded) ~= "string" or encoded == "" then
        return nil, _("Card image encoding failed")
    end
    return {
        type = "image_url",
        image_url = { url = "data:" .. content_type .. ";base64," .. encoded:gsub("%s", "") },
    }, #data
end

function AI.build_messages(config, card, history, question, revealed, image_paths)
    -- Formal order for prompt-prefix caching:
    -- system -> fixed card context (+ images) -> prior Q&A -> new question only.
    local configured_prompt = trim(config.system_prompt)
    local system_prompt = configured_prompt ~= "" and configured_prompt
        or _("You are a patient study assistant. Explain the learner's question clearly and concisely.")
    system_prompt = system_prompt .. "\n\n" .. _(
        "For Kindle e-ink output, use plain text. Do not use emoji, decorative symbols, or LaTeX. "
        .. "Use ASCII forms such as +, -, *, /, =, <=, and >= for formulas, and explain other symbols in words."
    )
    local messages = {
        {
            role = "system",
            content = system_prompt,
        },
    }

    local context = card_context(card, true)
    local context_content = { { type = "text", text = context } }
    local total_image_bytes = 0
    -- An image that is missing, too large, or in another format is left out;
    -- the card text and the other images still go, so AI can still answer.
    for _index, path in ipairs(image_paths or {}) do
        local image, size = image_part(path)
        if image and total_image_bytes + size <= AI.MAX_IMAGE_TOTAL_BYTES then
            total_image_bytes = total_image_bytes + size
            table.insert(context_content, image)
        end
    end
    table.insert(messages, {
        role = "user",
        content = #context_content == 1 and context or context_content,
    })
    table.insert(messages, {
        role = "assistant",
        content = _("I have the full card. Ask your question."),
    })

    local start = math.max(1, #(history or {}) - AI.MAX_HISTORY_MESSAGES + 1)
    for index = start, #(history or {}) do
        local message = history[index]
        if type(message) == "table" and (message.role == "user" or message.role == "assistant") then
            table.insert(messages, { role = message.role, content = trim(message.content) })
        end
    end
    table.insert(messages, {
        role = "user",
        content = trim(question),
    })
    return messages, #context_content - 1
end

-- `wait` seconds without a byte, `total` seconds in all.
local function request_sync(request, body, wait, total)
    local response_body = {}
    if body then request.source = ltn12.source.string(body) end
    request.sink = ltn12.sink.table(response_body)

    socketutil:set_timeout(wait, total)
    local requester = request.url:match("^https://") and https.request or http.request
    local ok, code, headers, status = pcall(function()
        return socket.skip(1, requester(request))
    end)
    socketutil:reset_timeout()

    if not ok then
        return { error = tostring(code) }
    end
    return {
        code = code,
        headers = headers,
        status = status,
        body = table.concat(response_body),
    }
end

-- The same conversation in the Anthropic format: the system prompt is a field
-- of its own, and images are described differently.
local function anthropic_payload(messages)
    local payload = { max_tokens = AI.MAX_ANSWER_TOKENS, messages = {} }
    for _index, message in ipairs(messages) do
        if message.role == "system" then
            payload.system = message.content
        else
            local content = message.content
            if type(content) == "table" then
                content = {}
                for _part, part in ipairs(message.content) do
                    if part.type == "image_url" then
                        local media_type, data = part.image_url.url:match("^data:([^;]+);base64,(.*)$")
                        part = { type = "image", source = { type = "base64", media_type = media_type, data = data } }
                    end
                    table.insert(content, part)
                end
            end
            table.insert(payload.messages, { role = message.role, content = content })
        end
    end
    return payload
end

local function post_chat(service, config, messages)
    -- No temperature and, where it may be left out, no limit: newer models of
    -- several services refuse the request over either.
    local payload = service.format == "anthropic" and anthropic_payload(messages) or { messages = messages }
    payload.model, payload.stream = trim(config.model), false
    local body = JSON.encode(payload)
    local headers = request_headers(service, config.api_key)
    headers["Content-Type"] = "application/json"
    headers["Content-Length"] = tostring(#body)
    -- The answer comes in one piece, so a model that thinks first is silent
    -- for minutes.
    return request_sync({ url = service.chat, method = "POST", headers = headers }, body, 240, 360)
end

-- The provider's own reason for a refused request ({"error": {"message":
-- ...}} in the OpenAI shape), shortened for the Kindle message box.
local function provider_error(body)
    local ok, decoded = pcall(JSON.decode, body or "")
    if not ok or type(decoded) ~= "table" then return nil end
    local err = decoded.error
    local message = type(err) == "table" and err.message or err
    if type(message) ~= "string" then message = decoded.message end
    if type(message) ~= "string" then return nil end
    message = kindle_safe_text(trim(message:gsub("%s+", " ")))
    if message == "" then return nil end
    local chars = util.splitToChars(message)
    if #chars > AI.MAX_PROVIDER_ERROR_CHARS then
        message = table.concat(chars, "", 1, AI.MAX_PROVIDER_ERROR_CHARS) .. "…"
    end
    return message
end

function AI:request(config, card, history, question, revealed, image_paths)
    local service = AI.service(config.endpoint)
    if not service then return { ok = false, error = _("AI endpoint must be an http:// or https:// URL") } end
    if trim(config.model) == "" then return { ok = false, error = _("AI model is not configured") } end
    if trim(config.api_key) == "" then return { ok = false, error = _("Fill in the API key first.") } end
    if trim(question) == "" then return { ok = false, error = _("Question is empty") } end

    local messages, image_count = self.build_messages(
        config, card, history, question, revealed, image_paths
    )
    local response = post_chat(service, config, messages)
    local code = tonumber(response.code)
    -- Text-only models refuse
    -- image parts. Ask once more with the card text alone.
    if image_count > 0 and (code == 400 or code == 422) then
        messages = self.build_messages(config, card, history, question, revealed, nil)
        response = post_chat(service, config, messages)
        code = tonumber(response.code)
    end
    if response.error then return { ok = false, error = _("AI request failed") } end

    if not code then return { ok = false, error = _("AI request failed without an HTTP response") } end
    if code < 200 or code >= 300 then
        local reason = provider_error(response.body)
        if reason then
            return { ok = false, error = string.format(_("AI request failed (HTTP %d): %s"), code, reason) }
        end
        return { ok = false, error = string.format(_("AI request failed (HTTP %d)"), code) }
    end

    local ok, decoded = pcall(JSON.decode, response.body or "")
    if not ok then return { ok = false, error = _("AI returned invalid JSON") } end
    local text = kindle_safe_text(trim(response_text(decoded) or ""))
    if text == "" and type(decoded) == "table" and decoded.stop_reason == "refusal" then
        return { ok = false, error = _("The AI declined to answer this.") }
    end
    if text == "" then
        return { ok = false, error = _("AI returned only internal reasoning. Ask again.") }
    end
    local chars = util.splitToChars(text)
    if #chars > AI.MAX_RESPONSE_CHARS then
        text = table.concat(chars, "", 1, AI.MAX_RESPONSE_CHARS) .. "\n[…]"
    end
    return { ok = true, text = text }
end

-- Models that make pictures, sound or vectors, by the usual words in their names.
local OTHER_USES = {
    "embed", "rerank", "whisper", "tts", "%-asr", "image", "dall%-e", "moderation", "realtime", "transcri", "sora",
    "video", "speech", "audio", "voice", "paraformer", "flux", "stable%-diffusion", "seedream", "seedance", "imagen",
    "veo%-", "lyria", "bge%-", "wanx", "^wan%d", "%-t2i", "%-t2v", "%-i2v",
}

local function answers_questions(id)
    local lowered = id:lower()
    for _index, word in ipairs(OTHER_USES) do
        if lowered:find(word) then return false end
    end
    return true
end

-- The names of the models this key can use: { ok, models } or { ok, error }.
function AI:list_models(config)
    local service = AI.service(config.endpoint)
    if not service then return { ok = false, error = _("AI endpoint must be an http:// or https:// URL") } end
    if trim(config.api_key) == "" then return { ok = false, error = _("Fill in the API key first.") } end
    local url = service.models .. (service.format == "anthropic" and "?limit=1000" or "")
    local response = request_sync({ url = url, method = "GET", headers = request_headers(service, config.api_key) }, nil, 10, 20)
    local code = tonumber(response.code)
    if response.error or not code then
        return { ok = false, error = _("No answer from the AI service. Check that the Kindle is online and the address is right.") }
    end
    local reason = provider_error(response.body)
    if code == 401 or code == 403 then
        return { ok = false, error = _("The AI service does not accept this API key.") .. (reason and "\n" .. reason or "") }
    end
    local ok, decoded = pcall(JSON.decode, response.body or "")
    local list = ok and type(decoded) == "table" and (decoded.data or decoded.models)
    if code < 200 or code >= 300 or type(list) ~= "table" then
        local text = _("This service gave no list of models. Type the model's name yourself.")
        return { ok = false, error = text .. (reason and "\n" .. reason or "") }
    end
    local chat, all, seen = {}, {}, {}
    for _index, item in ipairs(list) do
        local id = type(item) == "table" and (item.id or item.name) or item
        if type(id) == "string" and id ~= "" then
            id = id:gsub("^models/", "") -- Gemini
            if not seen[id] then
                seen[id] = true
                table.insert(all, id)
                if answers_questions(id) then table.insert(chat, id) end
            end
        end
    end
    local models = #chat > 0 and chat or all
    if #models == 0 then
        return { ok = false, error = _("This service gave no list of models. Type the model's name yourself.") }
    end
    table.sort(models, function(a, b)
        local x, y = a:lower(), b:lower()
        if x == y then return a < b end
        return x < y
    end)
    return { ok = true, models = models }
end

return AI
