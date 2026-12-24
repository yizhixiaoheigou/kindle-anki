-- JSON for large files. KOReader brings a reader in C (rapidjson) that is many
-- times faster than its usual one; without it, or if it fails, that one is used.
local JSON = require("json")

local has_fast, fast = pcall(require, "rapidjson")
has_fast = has_fast and type(fast) == "table" and type(fast.decode) == "function"

local FastJSON = {}

-- Like JSON.decode, throws when the text is not JSON.
function FastJSON.decode(text)
    if has_fast then
        local ok, value = pcall(fast.decode, text)
        if ok and type(value) == "table" then return value end
    end
    return JSON.decode(text)
end

function FastJSON.encode(value)
    if has_fast then
        local ok, text = pcall(fast.encode, value)
        if ok and type(text) == "string" then return text end
    end
    return JSON.encode(value)
end

return FastJSON
