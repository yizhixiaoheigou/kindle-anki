-- Small JSON module for harnesses that talk to real programs; the plugin
-- uses KOReader's own.
local JSON = {}
local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

function JSON.encode(value)
    local kind = type(value)
    if kind == "string" then
        return '"' .. value:gsub('[%c"\\]', function(c)
            return escapes[c] or string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif kind == "number" then
        return string.format("%.14g", value)
    elseif kind == "boolean" then
        return tostring(value)
    elseif kind == "table" then
        local parts = {}
        if next(value) == nil or value[1] ~= nil then
            for _, item in ipairs(value) do parts[#parts + 1] = JSON.encode(item) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        for key, item in pairs(value) do parts[#parts + 1] = JSON.encode(tostring(key)) .. ":" .. JSON.encode(item) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("cannot encode " .. kind)
end

local function utf8_char(code)
    if code < 0x80 then return string.char(code) end
    if code < 0x800 then return string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64) end
    return string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
end

function JSON.decode(text)
    local pos = 1
    local function skip() pos = text:find("[^ \t\r\n]", pos) or #text + 1 end
    local value
    local function string_value()
        local out = {}
        pos = pos + 1
        while true do
            local stop = text:find('["\\]', pos) or error("unterminated string")
            out[#out + 1] = text:sub(pos, stop - 1)
            if text:sub(stop, stop) == '"' then pos = stop + 1 return table.concat(out) end
            local char = text:sub(stop + 1, stop + 1)
            if char == "u" then
                out[#out + 1] = utf8_char(tonumber(text:sub(stop + 2, stop + 5), 16))
                pos = stop + 6
            else
                out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[char] or char
                pos = stop + 2
            end
        end
    end
    local function list(close, each)
        pos = pos + 1
        skip()
        if text:sub(pos, pos) == close then pos = pos + 1 return end
        while true do
            each()
            skip()
            local char = text:sub(pos, pos)
            pos = pos + 1
            if char == close then return end
            if char ~= "," then error("expected , at " .. pos) end
            skip()
        end
    end
    value = function()
        skip()
        local char = text:sub(pos, pos)
        if char == '"' then return string_value() end
        if char == "{" then
            local object = {}
            list("}", function()
                skip()
                local key = string_value()
                skip()
                if text:sub(pos, pos) ~= ":" then error("expected : at " .. pos) end
                pos = pos + 1
                object[key] = value()
            end)
            return object
        end
        if char == "[" then
            local array = {}
            list("]", function() array[#array + 1] = value() end)
            return array
        end
        for word, result in pairs({ ["true"] = true, ["false"] = false }) do
            if text:sub(pos, pos + #word - 1) == word then pos = pos + #word return result end
        end
        if text:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil end
        local number = text:match("^-?%d[%d.eE+-]*", pos) or error("unexpected character at " .. pos)
        pos = pos + #number
        return tonumber(number)
    end
    return value()
end

return JSON
