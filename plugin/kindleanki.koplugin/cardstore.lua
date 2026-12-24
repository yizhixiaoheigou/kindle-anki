-- The texts of synced cards, for decks too large to hold in memory.
--
--   cards-<n>.jsonl  one card a line, only ever added to
--   cards-<n>.idx    one line for each: id, version, where it is, its images
--
-- The text is written before its index line, so whatever interrupts a sync,
-- every indexed card can be read. A newer line for the same card wins.
-- `compact` copies what is still wanted into a new pair and only then
-- removes the old one.
local JSON = require("json")
local lfs = require("libs/libkoreader-lfs")

local CardStore = {}
CardStore.__index = CardStore

-- Below this much waste the file is not worth copying.
local WORTH_COMPACTING = 1024 * 1024

function CardStore:new(directory)
    return setmetatable({ dir = directory, items = {} }, self)
end

function CardStore:paths(number)
    local stem = string.format("%s/cards-%d", self.dir, number)
    return stem .. ".jsonl", stem .. ".idx"
end

function CardStore:numbers()
    local numbers = {}
    if lfs.attributes(self.dir, "mode") == "directory" then
        for name in lfs.dir(self.dir) do
            local number = name:match("^cards%-(%d+)%.idx$")
            if number then table.insert(numbers, tonumber(number)) end
        end
    end
    table.sort(numbers)
    return numbers
end

local function size_of(path)
    local file = io.open(path, "rb")
    if not file then return 0 end
    local size = file:seek("end")
    file:close()
    return size
end

-- Read the index, again only when a sync has changed it.
function CardStore:refresh()
    local numbers = self:numbers()
    local number = numbers[#numbers] or 1
    local _text, index = self:paths(number)
    local size = size_of(index)
    if self.number == number and self.size == size then return self end
    self.number, self.size, self.items = number, size, {}
    local file = io.open(index, "rb")
    if not file then return self end
    local contents = file:read("*a")
    file:close()
    -- A line cut short by a crash lacks its end mark and is not used.
    for id, version, offset, length, images, reason in
            contents:gmatch("(%d+)\t([^\t\n]*)\t(%d+)\t(%d+)\t([^\t\n]*)\t([^\t\n]*)\t%.\n") do
        self.items[id] = {
            v = version, offset = tonumber(offset), length = tonumber(length),
            images = images ~= "" and images or nil, skip = reason ~= "" and reason or nil,
        }
    end
    return self
end

-- Whether a card can be studied: true or false (no small screen can show it),
-- nil when its text is still to come. A text from before the note was edited
-- does not count, but one that only our own converter would now write
-- differently does: that is the part of the version after "-".
function CardStore:usable(id, version)
    local item = self.items[id]
    if not item or item.v ~= version and item.v:match("^[^-~]*") ~= version:match("^[^-~]*") then return nil end
    return not item.skip
end

-- Whether the text is the one the last sync told of. A card with images, or
-- without one it asked for, has the state of Anki's images behind its version:
-- ask again once that changed.
function CardStore:is_current(id, version, media)
    local item = self.items[id]
    return item ~= nil and (item.v == version and not item.images or item.v == version .. "~" .. media)
end

function CardStore:image_names(id)
    local names = {}
    for name in ((self.items[id] or {}).images or ""):gmatch("[^,]+") do table.insert(names, name) end
    return names
end

function CardStore:read(id)
    local item = self.items[id]
    if not item or item.skip then return nil end
    local file = io.open((self:paths(self.number)), "rb")
    if not file then return nil end
    file:seek("set", item.offset)
    local line = file:read(item.length)
    file:close()
    local ok, card = pcall(JSON.decode, line or "")
    return ok and type(card) == "table" and card or nil
end

local function append(path, contents)
    local file, err = io.open(path, "ab")
    if not file then return nil, err end
    local ok, write_err = file:write(contents)
    local closed, close_err = file:close()
    if not ok or not closed then return nil, write_err or close_err or "write failed" end
    return true
end

local function index_line(id, item)
    return table.concat({ id, item.v, string.format("%d", item.offset), string.format("%d", item.length),
        item.images or "", item.skip or "", ".\n" }, "\t")
end

-- `cards`: { id, v, skip = reason } or { id, v, card = table, images = names }.
function CardStore:add(cards)
    self:refresh()
    local text, index = self:paths(self.number)
    local offset = size_of(text)
    local lines, entries, added = {}, {}, {}
    if size_of(index) > 0 then table.insert(entries, "\n") end
    for _, entry in ipairs(cards) do
        local line = entry.skip and "" or JSON.encode(entry.card)
        local item = {
            v = tostring(entry.v):gsub("[\t\n]", " "), offset = offset, length = #line,
            images = entry.images and entry.images[1] and table.concat(entry.images, ",") or nil,
            skip = entry.skip and tostring(entry.skip):gsub("[\t\n]", " ") or nil,
        }
        if line ~= "" then
            table.insert(lines, line .. "\n")
            offset = offset + #line + 1
        end
        table.insert(entries, index_line(entry.id, item))
        added[entry.id] = item
    end
    local ok, err = append(text, table.concat(lines))
    if ok then ok, err = append(index, table.concat(entries)) end
    if not ok then return nil, err end
    for id, item in pairs(added) do self.items[id] = item end
    self.size = size_of(index)
    return true
end

-- Forget cards no longer in any deck, once enough space is at stake.
function CardStore:compact(wanted)
    self:refresh()
    local text = self:paths(self.number)
    local used, ids = 0, {}
    for id, item in pairs(self.items) do
        if wanted[id] then
            used = used + item.length + 1
            table.insert(ids, id)
        end
    end
    local size = size_of(text)
    if size - used < WORTH_COMPACTING or size < 2 * used then return true end
    table.sort(ids, function(left, right) return self.items[left].offset < self.items[right].offset end)
    local new_text, new_index = self:paths(self.number + 1)
    local from, into = io.open(text, "rb"), io.open(new_text, "wb")
    if not from or not into then
        if from then from:close() end
        return nil, "write failed"
    end
    local entries, offset, ok = {}, 0, true
    for _, id in ipairs(ids) do
        local item = self.items[id]
        from:seek("set", item.offset)
        ok = ok and into:write((from:read(item.length) or "") .. "\n") and true
        table.insert(entries, index_line(id, {
            v = item.v, offset = offset, length = item.length, images = item.images, skip = item.skip,
        }))
        offset = offset + item.length + 1
    end
    from:close()
    ok = into:close() and ok
    ok = ok and append(new_index .. ".tmp", table.concat(entries))
        and os.rename(new_index .. ".tmp", new_index)
    if not ok then
        os.remove(new_text)
        os.remove(new_index .. ".tmp")
        return nil, "write failed"
    end
    self:remove(self.number)
    self:refresh()
    return true
end

function CardStore:remove(up_to)
    for _, number in ipairs(self:numbers()) do
        if not up_to or number <= up_to then
            local text, index = self:paths(number)
            os.remove(index)
            os.remove(text)
        end
    end
    -- The next index can be as long as this one was: `refresh` must read it.
    self.number, self.size, self.items = nil, nil, {}
end

return CardStore
