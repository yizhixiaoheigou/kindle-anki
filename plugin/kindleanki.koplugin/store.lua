local FastJSON = require("fastjson")
local JSON = require("json")
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local Schedule = require("schedule")
local http = require("socket.http")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")

local Store = {}
Store.__index = Store

local DATA_DIR = DataStorage:getDataDir()
local PACK_ROOTS = {
    "/mnt/us/kindle-anki/packs",
    DATA_DIR .. "/kindle-anki/packs",
    "/mnt/us/folo-anki/packs",
    DATA_DIR .. "/folo-anki/packs",
}
local AI_ROOTS = {
    "/mnt/us/kindle-anki/ai",
    DATA_DIR .. "/kindle-anki/ai",
    "/mnt/us/folo-anki/ai",
    DATA_DIR .. "/folo-anki/ai",
}
local PACK_DIR = PACK_ROOTS[1]
local SETTINGS_FILE = DataStorage:getSettingsDir() .. "/kindle_anki.lua"
local SETTINGS_FILE_LEGACY = DataStorage:getSettingsDir() .. "/folo_anki.lua"
local FORMAT_NAMES = { ["kindle-anki"] = true, ["folo-kindle-anki"] = true }

local PROGRESS_FLUSH_EVERY = 10 -- flash-wear guard: batch progress writes
local DEFAULT_DAILY_NEW = 20
local MIN_DAILY_NEW = 1
local MAX_DAILY_NEW = 999
local AI_MAX_TOTAL_BYTES = 8 * 1024 * 1024

local function is_directory(path)
    return lfs.attributes(path, "mode") == "directory"
end

local function ensure_directory(path)
    if is_directory(path) then return true end
    local parent = path:match("^(.*)/[^/]+$")
    if parent and parent ~= "" and not is_directory(parent) then
        ensure_directory(parent)
    end
    return lfs.mkdir(path)
end

local function read_file(path)
    local file = io.open(path, "rb")
    if not file then return nil, "cannot open " .. path end
    local contents = file:read("*a")
    file:close()
    return contents
end

local function write_file(path, contents)
    local parent = path:match("^(.*)/[^/]+$")
    if parent then ensure_directory(parent) end
    -- Beside the target, then rename: a full disk or a crash leaves the old
    -- file instead of half of the new one.
    local temporary = path .. ".tmp"
    local file, err = io.open(temporary, "wb")
    if not file then return nil, err end
    local written, write_err = file:write(contents)
    local closed, close_err = file:close()
    if not written or not closed then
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

local function basename(path)
    return path:match("([^/]+)$") or path
end

local function dirname(path)
    return path:match("^(.*)/[^/]+$") or "."
end

local function copy_file(src, dest)
    local contents, err = read_file(src)
    if not contents then return nil, err end
    return write_file(dest, contents)
end

local function under_directory(path, root)
    if type(path) ~= "string" or type(root) ~= "string" or root == "" then
        return false
    end
    if path == root then return false end
    return path:sub(1, #root + 1) == root .. "/"
end

local function remove_directory(path)
    if not is_directory(path) then return true end
    local ok, iterator, directory_object = pcall(lfs.dir, path)
    if not ok or not iterator then return nil, "cannot read " .. path end
    for name in iterator, directory_object do
        if name ~= "." and name ~= ".." then
            local child = path .. "/" .. name
            if is_directory(child) then
                local removed, err = remove_directory(child)
                if not removed then return nil, err end
            else
                os.remove(child)
            end
        end
    end
    local removed = lfs.rmdir(path)
    if not removed then return nil, "cannot remove " .. path end
    return true
end

local function copy_directory(src, dest)
    if not is_directory(src) then return true end
    ensure_directory(dest)
    local ok, iterator, directory_object = pcall(lfs.dir, src)
    if not ok or not iterator then return nil, "cannot read " .. src end
    for name in iterator, directory_object do
        if name ~= "." and name ~= ".." then
            local from = src .. "/" .. name
            local to = dest .. "/" .. name
            if is_directory(from) then
                local copied, copy_err = copy_directory(from, to)
                if not copied then return nil, copy_err end
            else
                local copied, copy_err = copy_file(from, to)
                if not copied then return nil, copy_err end
            end
        end
    end
    return true
end

local function find_pack_json(directory)
    local found
    local function walk(path)
        if found or not is_directory(path) then return end
        local ok, iterator, directory_object = pcall(lfs.dir, path)
        if not ok or not iterator then return end
        for name in iterator, directory_object do
            if name ~= "." and name ~= ".." then
                local child = path .. "/" .. name
                if name:match("%.kindle%-anki%.json$") or name:match("%.folo%-kindle%.json$") then
                    found = child
                    return
                elseif is_directory(child) then
                    walk(child)
                end
            end
        end
    end
    walk(directory)
    return found
end

-- Unpacked-size cap for one pack zip, against zip bombs. Converted packs
-- are card text plus images, far below this.
local MAX_UNPACKED_BYTES = 1024 * 1024 * 1024
local MAX_DOWNLOAD_BYTES = 512 * 1024 * 1024

local function safe_zip_entry(name)
    -- Zip-slip guard: no absolute paths, backslashes, or ".." segments.
    -- ".." inside a segment is an ordinary name ("Ch 1..3.kindle-anki.json").
    if type(name) ~= "string" or name == "" or name:sub(1, 1) == "/"
            or name:find("\\", 1, true) then
        return false
    end
    for segment in name:gmatch("[^/]+") do
        if segment == ".." then return false end
    end
    return true
end

local function shell_quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

-- Entry names from `unzip -l` output. Info-ZIP and busybox both print
-- "length date time name" rows; busybox has no `-Z1`.
local function zip_names_from_listing(text)
    local names = {}
    for line in tostring(text or ""):gmatch("[^\r\n]+") do
        local name = line:match("^%s*%d+%s+%S+%s+%d+:%d+%s+(.+)$")
        if name then table.insert(names, name) end
    end
    return names
end

local function zip_listing(zip_path)
    for _, command in ipairs({ "unzip -Z1 ", "unzip -l " }) do
        local handle = io.popen(command .. shell_quote(zip_path) .. " 2>/dev/null")
        if handle then
            local text = handle:read("*a") or ""
            handle:close()
            local names = {}
            if command == "unzip -Z1 " then
                for line in text:gmatch("[^\r\n]+") do table.insert(names, line) end
            else
                names = zip_names_from_listing(text)
            end
            if #names > 0 then return names end
        end
    end
    return nil
end

-- Unpacked bytes, summed from the same rows; nil when none can be read.
local function zip_size_from_listing(text)
    local total
    for line in tostring(text or ""):gmatch("[^\r\n]+") do
        local size = line:match("^%s*(%d+)%s+%S+%s+%d+:%d+%s+.+$")
        if size then total = (total or 0) + tonumber(size) end
    end
    return total
end

local function zip_unpacked_size(zip_path)
    local handle = io.popen("unzip -l " .. shell_quote(zip_path) .. " 2>/dev/null")
    if not handle then return nil end
    local text = handle:read("*a")
    handle:close()
    return zip_size_from_listing(text)
end

local function remove_symlinks(directory)
    for child in lfs.dir(directory) do
        if child ~= "." and child ~= ".." then
            local path = directory .. "/" .. child
            if lfs.symlinkattributes and lfs.symlinkattributes(path, "mode") == "link" then
                os.remove(path)
            elseif lfs.attributes(path, "mode") == "directory" then
                remove_symlinks(path)
            end
        end
    end
end

-- KOReader's libarchive reader (ffi/archiver, KOReader 2025.08+). Every
-- name is checked before anything is written; only regular files are
-- extracted, so links and devices never reach the disk.
local function extract_with_archiver(Archiver, zip_path, dest)
    local reader = Archiver.Reader:new()
    if not reader:open(zip_path) then return false end
    local total = 0
    for entry in reader:iterate() do
        if not safe_zip_entry(entry.path) then
            reader:close()
            return false
        end
        if entry.mode == "file" then
            total = total + (tonumber(entry.size) or 0)
            if total > MAX_UNPACKED_BYTES then
                reader:close()
                return false
            end
        end
    end
    if reader.err then
        reader:close()
        return false
    end
    local ok = true
    for entry in reader:iterate() do
        if entry.mode == "file" and not reader:extractToPath(entry.path, dest .. "/" .. entry.path) then
            ok = false
            break
        end
    end
    if reader.err then ok = false end
    reader:close()
    return ok
end

-- Older KOReader: shell out to unzip. Refuse when the names cannot be
-- listed, rather than extracting blind.
local function extract_with_unzip(zip_path, dest)
    local names = zip_listing(zip_path)
    if not names then return false end
    for _, name in ipairs(names) do
        if not safe_zip_entry(name) then return false end
    end
    local size = zip_unpacked_size(zip_path)
    if not size or size > MAX_UNPACKED_BYTES then return false end
    local status = os.execute("unzip -o " .. shell_quote(zip_path) .. " -d " .. shell_quote(dest) .. " >/dev/null 2>&1")
    return status == 0 or status == true
end

local function extract_zip(zip_path, dest)
    ensure_directory(dest)
    local ok_mod, Archiver = pcall(require, "ffi/archiver")
    local ok
    if ok_mod and type(Archiver) == "table" and type(Archiver.Reader) == "table" then
        ok = extract_with_archiver(Archiver, zip_path, dest)
    else
        ok = extract_with_unzip(zip_path, dest)
    end
    if ok then pcall(remove_symlinks, dest) end
    return ok
end

local function validate_image_refs(card, field)
    local refs = card[field]
    if refs == nil then return true end
    if type(refs) ~= "table" or #refs > 8 then return false end
    for _, image in ipairs(refs) do
        if type(image) ~= "table" or type(image.name) ~= "string"
                or image.name == "" or image.name == "." or image.name == ".."
                or image.name:match("[/\\\\]")
                or type(image.width) ~= "number" or type(image.height) ~= "number"
                or image.width < 1 or image.height < 1 then
            return false
        end
    end
    return true
end

-- Bold and raised text only change how a card looks: marks that make no sense
-- are dropped, not a reason to refuse the pack.
local function check_marks(card, field)
    local marks = card[field]
    if marks == nil then return end
    local good = {}
    for _, mark in ipairs(type(marks) == "table" and marks or {}) do
        if type(mark) == "table" and type(mark[1]) == "number" and type(mark[2]) == "number"
                and mark[1] >= 0 and mark[2] >= 1 and mark[1] % 1 == 0 and mark[2] % 1 == 0
                and (mark[3] == "b" or mark[3] == "sup" or mark[3] == "sub") and #good < 200 then
            table.insert(good, mark)
        end
    end
    card[field] = good
end

local function all_strings(list)
    for index = 1, #list do
        if type(list[index]) ~= "string" then return false end
    end
    return true
end

-- Mirrors tools/kindle_cards.py validate_package for the fields the review
-- UI reads: packs reach the Kindle over unauthenticated LAN pages, and a
-- string index or a table option would crash KOReader mid-review.
local function valid_correct_indices(card)
    local indices = card.correct_indices
    if type(indices) ~= "table" or #indices < 1 then return false end
    local seen = {}
    for position = 1, #indices do
        local index = indices[position]
        if type(index) ~= "number" or index ~= math.floor(index)
                or index < 0 or index >= #card.options or seen[index] then
            return false
        end
        seen[index] = true
    end
    return card.mode ~= "single" or #indices == 1
end

local function validate_pack(pack)
    if type(pack) ~= "table" or pack.version ~= 1 or not FORMAT_NAMES[pack.format] then
        return false, "unsupported pack format"
    end
    if type(pack.title) ~= "string" or type(pack.decks) ~= "table" or type(pack.cards) ~= "table" then
        return false, "pack is missing title, decks, or cards"
    end
    if pack.media_dir ~= nil then
        if type(pack.media_dir) ~= "string" or pack.media_dir == "" or pack.media_dir == "."
                or pack.media_dir == ".." or pack.media_dir:match("[/\\\\]") then
            return false, "invalid media directory"
        end
    end
    local deck_ids = {}
    for _, deck in ipairs(pack.decks) do
        if type(deck) ~= "table" or type(deck.id) ~= "number" or type(deck.name) ~= "string" then
            return false, "invalid deck entry"
        end
        deck_ids[deck.id] = true
    end
    local card_ids = {}
    for _, card in ipairs(pack.cards) do
        if type(card) ~= "table" then return false, "invalid card entry" end
        if type(card.id) ~= "number" or type(card.deck_id) ~= "number" or not deck_ids[card.deck_id] then
            return false, "invalid card deck reference"
        end
        if card_ids[card.id] then return false, "duplicate card id" end
        card_ids[card.id] = true
        if type(card.front) ~= "string" or type(card.back) ~= "string" then
            return false, "card is missing front or back"
        end
        if not validate_image_refs(card, "front_images")
                or not validate_image_refs(card, "back_images") then
            return false, "card has invalid image references"
        end
        check_marks(card, "front_marks")
        check_marks(card, "back_marks")
        if card.type == "short_answer" then
            if card.expected_answers ~= nil and (type(card.expected_answers) ~= "table"
                    or not all_strings(card.expected_answers)) then
                return false, "short answer card has invalid expected answers"
            end
        elseif card.type == "choice" then
            local marks = card.options_marks
            if type(marks) ~= "table" or type(card.options) ~= "table" or #marks ~= #card.options then
                card.options_marks = nil
            else
                -- check_marks works on a field, and here the field is a number.
                for index = 1, #marks do check_marks(marks, index) end
            end
            if card.mode ~= "single" and card.mode ~= "multiple" then
                return false, "choice card has invalid mode"
            end
            if type(card.options) ~= "table" or #card.options < 2 or #card.options > 64 then
                return false, "choice card has an invalid option count"
            end
            if not all_strings(card.options) then
                return false, "choice card options must be text"
            end
            if not valid_correct_indices(card) then
                return false, "choice card has invalid correct indices"
            end
        else
            return false, "unknown card type"
        end
    end
    if pack.ai ~= nil and type(pack.ai) ~= "table" then
        return false, "ai must be an object"
    end
    if type(pack.ai) == "table" then
        if pack.ai.key ~= nil or pack.ai["api-key"] ~= nil
                or pack.ai.token ~= nil or pack.ai.secret ~= nil then
            return false, "use the canonical pack.ai.api_key field"
        end
        if pack.ai.api_key ~= nil and type(pack.ai.api_key) ~= "string" then
            return false, "ai.api_key must be text"
        end
    end
    return true
end

local function list_json_files(directory)
    local files = {}
    if not is_directory(directory) then return files end
    local ok, iterator, directory_object = pcall(lfs.dir, directory)
    if not ok or not iterator then return files end
    for name in iterator, directory_object do
        if name:sub(1, 1) ~= "." and name:match("%.json$") then
            table.insert(files, directory .. "/" .. name)
        end
    end
    table.sort(files)
    return files
end

local function pack_key(pack)
    return pack._path or pack.title
end

-- The folder "media_dir" of the pack at `path`, or nil. One plain name, as in
-- validate_pack: it can never be the library folder or its parent.
local function library_media(path, media_dir)
    if type(media_dir) ~= "string" or media_dir == "" or media_dir == "." or media_dir == ".."
            or media_dir:find("[/\\]") then
        return nil
    end
    local media = dirname(path) .. "/" .. media_dir
    for _, root in ipairs(PACK_ROOTS) do
        if under_directory(media, root) then return media end
    end
end

local function sanitize_segment(value)
    value = tostring(value or "pack"):gsub("[^%w%._%-]+", "_")
    if value == "" then value = "pack" end
    return value
end

local function short_hash(text)
    local hash = 0
    for index = 1, #text do hash = (hash * 131 + text:byte(index)) % 4294967291 end
    return string.format("%08x", hash)
end

-- The folder of a pack's AI chats. A name in Chinese leaves nothing but "_"
-- of itself, and another library folder can hold a pack of the same name: what
-- the name does not tell apart, a number made of the whole path does.
local function ai_folder(path)
    local name = basename(path):gsub("%.json$", "")
    local folder = sanitize_segment(name)
    if folder ~= name or folder:match("^%.*$") or dirname(path) ~= PACK_DIR then folder = folder .. "-" .. short_hash(path) end
    return folder
end

-- Versions up to 0.2.0 stored a state for every card, touched or not. All of
-- the progress is written each time, so thousands of those make a Kindle stand
-- still for seconds.
local function drop_untouched(progress)
    local default = Schedule.default_state()
    for _, pack in pairs(progress) do
        local cards = type(pack) == "table" and type(pack.cards) == "table" and pack.cards or {}
        for id, state in pairs(cards) do
            local touched = type(state) ~= "table"
            for key, value in pairs(touched and {} or state) do touched = touched or default[key] ~= value end
            if not touched then cards[id] = nil end
        end
    end
end

function Store:new(settings)
    if not settings then
        settings = LuaSettings:open(SETTINGS_FILE)
        if not (settings and settings.data and next(settings.data) ~= nil) then
            local legacy = LuaSettings:open(SETTINGS_FILE_LEGACY)
            if legacy and legacy.data and next(legacy.data) ~= nil then
                legacy.file = SETTINGS_FILE
                settings = legacy
            end
        end
    end
    local progress = settings:readSetting("progress", {})
    if type(progress) ~= "table" then progress = {} end
    drop_untouched(progress)
    local store = setmetatable({
        settings = settings,
        progress = progress,
        -- Packs deleted while a study screen may still show them.
        deleted = {},
    }, self)
    store:rename_ai_folders()
    return store
end

-- Once: chats used to be kept under the bare name. Where two packs shared a
-- folder nobody can tell whose chats they are, so that one stays as it is.
function Store:rename_ai_folders()
    if self.settings:readSetting("ai_folders") == 2 then return end
    local owners = {}
    for _, directory in ipairs(PACK_ROOTS) do
        for _, path in ipairs(list_json_files(directory)) do
            local before = sanitize_segment((basename(path):gsub("%.json$", "")))
            owners[before] = owners[before] or {}
            table.insert(owners[before], path)
        end
    end
    for before, paths in pairs(owners) do
        local after = ai_folder(paths[1])
        if #paths == 1 and after ~= before and before ~= "." and before ~= ".." then
            for _, root in ipairs(self:ai_roots()) do
                if is_directory(root .. "/" .. before) then
                    os.rename(root .. "/" .. before, root .. "/" .. after)
                end
            end
        end
    end
    self.settings:saveSetting("ai_folders", 2):flush()
end

function Store.clamp_count(value)
    if type(value) == "string" then
        value = value:match("^%s*(.-)%s*$")
    end
    local count = tonumber(value)
    if not count then return nil end
    count = math.floor(count)
    if count < MIN_DAILY_NEW or count > MAX_DAILY_NEW then return nil end
    return count
end

function Store:daily_new_for(pack)
    local progress = self:progress_for(pack)
    return Store.clamp_count(progress.daily_new)
end

function Store:set_daily_new(pack, value)
    local count = Store.clamp_count(value)
    if not count then return nil end
    local progress = self:progress_for(pack)
    progress.daily_new = count
    self:save_progress()
    return count
end

function Store:list()
    self:flush_progress()
    self:finish_update()
    local result = {}
    local seen = {}
    -- Its successor is in place, but the file could not be removed yet.
    local update = self.settings:readSetting("pack_update")
    if type(update) == "table" and update.moved then seen[update.old] = true end
    for _, directory in ipairs(PACK_ROOTS) do
        for _, path in ipairs(list_json_files(directory)) do
            if not seen[path] then
                local pack = self:load(path)
                if pack then
                    pack._path = path
                    table.insert(result, pack)
                end
                seen[path] = true
            end
        end
    end
    table.sort(result, function(left, right) return left.title < right.title end)
    return result
end

-- An updated pack gets a new file, "name.r2.kindle-anki.json"; this is the
-- name without the revision.
local function pack_stem(path)
    return (basename(path):gsub("%.json$", ""):gsub("%.folo%-kindle$", "")
        :gsub("%.kindle%-anki$", ""):gsub("%.r%d+$", ""))
end

local function listed_match(self, pack, source_json)
    local packs = self:list()
    for _, existing in ipairs(packs) do
        if existing._path == source_json then return existing end
    end
    local stem = pack_stem(source_json)
    for _, existing in ipairs(packs) do
        if pack_stem(existing._path) == stem or existing.title == pack.title then return existing end
    end
    return nil
end

-- Which card of `old` each card of `new` is. Anki's own card id says it;
-- cards without one, or added to Anki anew, are matched by their text.
-- Returns { [new card id] = old card } and how many were kept, added, removed.
local function match_cards(old, new)
    -- Everything that makes it the same question. Pictures by their names,
    -- which come from Anki: a question can be nothing but a picture.
    local function text_of(card)
        local parts = { card.type, card.front, card.back }
        for _, field in ipairs({ "options", "correct_indices", "front_images", "back_images" }) do
            table.insert(parts, "\1" .. field)
            for _, item in ipairs(type(card[field]) == "table" and card[field] or {}) do
                table.insert(parts, tostring(type(item) == "table" and item.name or item))
            end
        end
        return table.concat(parts, "\0")
    end
    local function source_of(card)
        local id = tonumber(card.source_card_id)
        return id and string.format("%.0f", id) or nil
    end
    local by_source, by_text = {}, {}
    for _, card in ipairs(old.cards) do
        local source, text = source_of(card), text_of(card)
        if source then by_source[source] = card end
        by_text[text] = by_text[text] or {}
        table.insert(by_text[text], card)
    end
    local matches, used, kept = {}, {}, 0
    local function match(card, found)
        matches[card.id], used[found], kept = found, true, kept + 1
    end
    for _, card in ipairs(new.cards) do
        local found = by_source[source_of(card) or ""]
        if found and not used[found] then match(card, found) end
    end
    for _, card in ipairs(new.cards) do
        if not matches[card.id] then
            for _, found in ipairs(by_text[text_of(card)] or {}) do
                if not used[found] then
                    match(card, found)
                    break
                end
            end
        end
    end
    return matches, { kept = kept, added = #new.cards - kept, removed = #old.cards - kept }
end

-- Progress is kept under the numbers of the cards. This tells whether the cards of
-- another file have the same numbers.
local function card_order(pack)
    local parts = {}
    for index, card in ipairs(pack.cards) do
        local source = tonumber(card.source_card_id)
        parts[index] = tostring(card.id) .. "\1"
            .. (source and string.format("%.0f", source) or tostring(card.front) .. "\1" .. tostring(card.back))
    end
    return short_hash(table.concat(parts, "\2"))
end

-- The pack's JSON text with another media folder name. Card text cannot
-- match: quotes inside JSON strings are escaped.
local function with_media_dir(text, name)
    local _, value_start = text:find('"media_dir"%s*:%s*"')
    if not value_start then return nil end
    local position = value_start + 1
    while position <= #text do
        local char = text:sub(position, position)
        if char == "\\" then
            position = position + 2
        elseif char == '"' then
            return text:sub(1, value_start - 1) .. JSON.encode(name) .. text:sub(position + 1)
        else
            position = position + 1
        end
    end
    return nil
end

function Store:load(path)
    local contents, read_error = read_file(path)
    if not contents then return nil, read_error end
    local ok, pack = pcall(FastJSON.decode, contents)
    if not ok then return nil, "invalid JSON" end
    local valid, error_text = validate_pack(pack)
    if not valid then return nil, error_text end
    return pack
end

-- Images first, the JSON last: the JSON is what lists the pack, so a copy
-- that stops halfway never shows up as a pack without its images. `stem`
-- renames the copy and its media folder.
function Store:copy_pack_into_library(pack, source_json, stem)
    ensure_directory(PACK_DIR)
    local text, read_err = read_file(source_json)
    if not text then return nil, read_err end
    local dest = PACK_DIR .. "/" .. (stem and stem .. ".kindle-anki.json" or basename(source_json))
    local dest_media, had_media
    if type(pack.media_dir) == "string" then
        local source_media = dirname(source_json) .. "/" .. pack.media_dir
        if stem then
            pack.media_dir = stem .. ".kindle-anki.media"
            text = with_media_dir(text, pack.media_dir)
            if not text then return nil, "invalid media directory" end
        end
        if is_directory(source_media) then
            dest_media = PACK_DIR .. "/" .. pack.media_dir
            had_media = is_directory(dest_media)
            local media_ok, media_err = copy_directory(source_media, dest_media)
            if not media_ok then
                if not had_media then remove_directory(dest_media) end
                return nil, media_err
            end
        end
    end
    local copied, copy_err = write_file(dest, text)
    if not copied then
        if dest_media and not had_media then remove_directory(dest_media) end
        return nil, copy_err
    end
    pack._path = dest
    self.deleted[pack_key(pack)] = nil
    return pack
end

-- Whether progress or chats are left of a pack at `path`.
function Store:has_history(path)
    local progress = self.progress[path]
    if type(progress) == "table" then
        for _, part in ipairs({ "cards", "decks", "days" }) do
            if type(progress[part]) == "table" and next(progress[part]) ~= nil then return true end
        end
    end
    for _, root in ipairs(self:ai_roots()) do
        if #list_json_files(root .. "/" .. ai_folder(path)) > 0 then return true end
    end
    return false
end

-- The name for a pack that is new to the library, nil for that of its file.
-- Where a file was damaged or lost, its progress and chats are still here, under
-- the numbers of its cards: they go on with the same cards, never with others.
function Store:free_stem(source_json, order)
    if not self:has_history(PACK_DIR .. "/" .. basename(source_json)) then return nil end
    local stem = pack_stem(source_json)
    for path, progress in pairs(self.progress) do
        local name = dirname(path) == PACK_DIR and basename(path):match("^(.*)%.kindle%-anki%.json$")
        if name and pack_stem(path) == stem and type(progress) == "table" and progress.order == order then return name end
    end
    local name, revision = nil, 1
    repeat
        revision = revision + 1
        name = stem .. ".r" .. revision
        local path = PACK_DIR .. "/" .. name .. ".kindle-anki.json"
    until not self:has_history(path) and not lfs.attributes(path, "mode")
    return name
end

-- Put a newer version of a pack in the place of `old`, with the progress,
-- stars and AI chats of the cards both have. The new version is complete
-- under its own file name before anything of the old one goes. "pack_update"
-- in the settings says how far it got, for finish_update after a crash.
function Store:replace_pack(old, pack, source_json, matches)
    -- `list` has just tried to finish the last update.
    if type(self.settings:readSetting("pack_update")) == "table" then
        return nil, "the files of the last update cannot be removed"
    end
    local stem, revision = pack_stem(old._path), 2
    while lfs.attributes(PACK_DIR .. "/" .. stem .. ".r" .. revision .. ".kindle-anki.json", "mode") do
        revision = revision + 1
    end
    local name = stem .. ".r" .. revision
    local update = { new = PACK_DIR .. "/" .. name .. ".kindle-anki.json", new_media = name .. ".kindle-anki.media" }
    self.settings:saveSetting("pack_update", update):flush()
    local added, err = self:copy_pack_into_library(pack, source_json, name)
    if not added then
        self:finish_update()
        return nil, err
    end

    local before, after = self:progress_for(old), {}
    for key, value in pairs(before) do after[key] = value end
    after.cards, after.decks, after.order = {}, {}, card_order(pack)
    local new_ids = {}
    for new_id, old_card in pairs(matches) do
        local old_id = tostring(old_card.id)
        after.cards[tostring(new_id)] = before.cards[old_id]
        new_ids[old_id] = tostring(new_id)
    end
    self.progress[pack_key(pack)] = after
    self.progress[pack_key(old)] = nil
    self.deleted[pack_key(old)] = { cards = {}, decks = {}, days = {} }
    update.old, update.old_media, update.moved, update.chats = old._path, old.media_dir, true, {}
    update.before = before
    for _, root in ipairs(self:ai_roots()) do
        for _, path in ipairs(list_json_files(root .. "/" .. ai_folder(old._path))) do
            local new_id = new_ids[basename(path):match("^(.*)%.json$")]
            if new_id then
                table.insert(update.chats, { path, root .. "/" .. ai_folder(pack._path) .. "/" .. new_id .. ".json" })
            end
        end
    end
    -- On the flash, not only on its way there, before the old one goes.
    os.execute("sync")
    -- One write for both: from here on the new version is the one that counts.
    self.settings:saveSetting("pack_update", update)
    self:save_progress(true)
    self:finish_update()
    return pack
end

-- Bring an update of a pack to its end: to the new version once that has the
-- progress, else back to the old one.
function Store:finish_update()
    local update = self.settings:readSetting("pack_update")
    if type(update) ~= "table" then return end
    -- Every chat has to arrive; else all stays as it is until the next try.
    local function move_chats(from, to)
        for _, chat in ipairs(update.chats) do
            if lfs.attributes(chat[from], "mode") == "file" then
                ensure_directory(dirname(chat[to]))
                if not os.rename(chat[from], chat[to]) then return false end
            end
        end
        return true
    end
    if update.moved and update.before and not self:load(update.new) then
        -- Damaged by a power cut: the old version is still here.
        if self:load(update.old) then
            if not move_chats(2, 1) then return end
            self.progress[update.old], self.progress[update.new] = update.before, nil
            self.deleted[update.old] = nil
            update.moved = nil
            self.settings:saveSetting("pack_update", update)
            self:save_progress(true)
            if not self:remove_pack_files(update.new, update.new_media) then return end
        end
    elseif update.moved then
        if not move_chats(1, 2) then return end
        if not self:remove_pack_files(update.old, update.old_media) then return end
    elseif not self:remove_pack_files(update.new, update.new_media) then
        return
    end
    self.settings:saveSetting("pack_update", false):flush()
end

-- The JSON first: while it is there, the pack is listed and needs the rest.
function Store:remove_pack_files(path, media_dir)
    local removed, err = os.remove(path)
    if not removed and lfs.attributes(path, "mode") == "file" then return nil, err or "cannot remove " .. path end
    local media = library_media(path, media_dir)
    if media then remove_directory(media) end
    for _, root in ipairs(self:ai_roots()) do remove_directory(root .. "/" .. ai_folder(path)) end
    return true
end

function Store:add_pack(pack, source_json, options)
    local hit = listed_match(self, pack, source_json)
    if not hit then
        local order = card_order(pack)
        local added, err = self:copy_pack_into_library(pack, source_json, self:free_stem(source_json, order))
        if not added then return nil, err end
        self:progress_for(added).order = order
        self:save_progress(true)
        return added
    end
    if hit._path == source_json then return hit, nil, true end
    local matches, update = match_cards(hit, pack)
    -- Same name but not one card in common: another deck, not a new version.
    if update.kept == 0 then return hit, nil, true end
    if update.removed > 0 and not (options and options.allow_removal) then
        update.confirm = true
        return hit, nil, true, update
    end
    local added, err = self:replace_pack(hit, pack, source_json, matches)
    if not added then return nil, err end
    update.old_path = hit._path
    return added, nil, false, update
end

-- Returns pack, error, existing, update.
-- A pack already in the library is updated and keeps its progress; `update`
-- then counts the cards kept, added, and removed. `existing` is true when
-- nothing was changed: another deck has the name, or, with update.confirm,
-- the new version lacks some cards and options.allow_removal was not given.
function Store:import_from_path(path, options)
    if type(path) ~= "string" or path == "" then
        return nil, "missing path"
    end
    ensure_directory(PACK_DIR)
    local lower = path:lower()
    if lower:match("%.zip$") then
        local tmp = PACK_DIR .. "/.import-tmp"
        local function clean_up() os.execute("rm -rf " .. shell_quote(tmp)) end
        clean_up()
        if not extract_zip(path, tmp) then
            clean_up()
            return nil, "could not unzip pack"
        end
        local json_path = find_pack_json(tmp)
        if not json_path then
            clean_up()
            return nil, "zip does not contain a Kindle pack JSON"
        end
        local pack, err = self:load(json_path)
        if not pack then
            clean_up()
            return nil, err
        end
        local added, add_err, existing, update = self:add_pack(pack, json_path, options)
        clean_up()
        return added, add_err, existing, update
    end
    if not lower:match("%.json$") then
        return nil, "choose a .kindle-anki.json, .folo-kindle.json, or zip pack"
    end
    local pack, err = self:load(path)
    if not pack then return nil, err end
    return self:add_pack(pack, path, options)
end

function Store:delete_pack(pack)
    if type(pack) ~= "table" or type(pack._path) ~= "string" then
        return nil, "missing pack"
    end
    local path = pack._path
    local in_library = false
    for _, root in ipairs(PACK_ROOTS) do
        if under_directory(path, root) then
            in_library = true
            break
        end
    end
    if not in_library then
        return nil, "pack is not in the library folder"
    end
    if not path:lower():match("%.json$") then
        return nil, "pack path is not JSON"
    end
    -- The progress goes first and at once: after a crash in between, another
    -- pack of this name must not find it.
    local key, title = pack_key(pack), pack.title or ""
    local progress, titled = self.progress[key], self.progress[title]
    self.progress[key], self.progress[title] = nil, nil
    self:save_progress(true)
    local removed, err = self:remove_pack_files(path, pack.media_dir)
    if not removed then
        self.progress[key], self.progress[title] = progress, titled
        self:save_progress(true)
        return nil, err
    end
    self.deleted[key] = { cards = {}, decks = {}, days = {} }
    return true
end

function Store:pack_dir()
    return PACK_DIR
end

function Store:computer_host()
    local host = self.settings:readSetting("computer_host", "")
    if type(host) == "string" then return host end
    return ""
end

function Store:set_computer_host(host)
    self.settings:saveSetting("computer_host", tostring(host or "")):flush()
end

function Store:list_computer_packs(host, port)
    host = tostring(host or ""):gsub("^%s+", ""):gsub("%s+$", "")
    port = tonumber(port) or 8766
    if host == "" then return nil, "missing computer IP" end
    local url = string.format("http://%s:%d/packs", host, port)
    local chunks = {}
    socketutil:set_timeout(8, 15)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            sink = ltn12.sink.table(chunks),
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, tostring(code) end
    if tonumber(code) ~= 200 then
        return nil, "computer returned " .. tostring(code)
    end
    local decoded_ok, payload = pcall(JSON.decode, table.concat(chunks))
    if not decoded_ok or type(payload) ~= "table" or type(payload.packs) ~= "table" then
        return nil, "computer did not return a pack list"
    end
    return payload.packs
end

function Store:fetch_ai_settings(host, code, port)
    host = tostring(host or ""):gsub("^%s+", ""):gsub("%s+$", "")
    code = tostring(code or ""):gsub("^%s+", ""):gsub("%s+$", "")
    port = tonumber(port) or 8766
    if host == "" then return nil, "missing computer IP" end
    if code == "" then return nil, "missing pairing code" end
    local url = string.format("http://%s:%d/ai-settings?code=%s", host, port, code)
    local chunks = {}
    socketutil:set_timeout(8, 15)
    local ok, response = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            sink = ltn12.sink.table(chunks),
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, tostring(response) end
    if tonumber(response) ~= 200 then
        return nil, "computer returned " .. tostring(response)
    end
    local decoded_ok, payload = pcall(JSON.decode, table.concat(chunks))
    if not decoded_ok or type(payload) ~= "table" or type(payload.api_key) ~= "string" then
        return nil, "computer did not return AI settings"
    end
    return payload
end

function Store:import_from_computer(host, name, port, pack_id, options)
    host = tostring(host or ""):gsub("^%s+", ""):gsub("%s+$", "")
    name = tostring(name or "")
    port = tonumber(port) or 8766
    pack_id = tonumber(pack_id)
    if host == "" then return nil, "missing computer IP" end
    if pack_id == nil and not name:match("%.kindle%-anki%.zip$") and not name:match("%.folo%-kindle%.zip$") then
        return nil, "choose a .kindle-anki.zip or .folo-kindle.zip pack"
    end
    ensure_directory(PACK_DIR)
    local url
    if pack_id ~= nil then
        url = string.format("http://%s:%d/packs/%d", host, port, pack_id)
    else
        url = string.format("http://%s:%d/packs/%s", host, port, name)
    end
    local dest = PACK_DIR .. "/.download.kindle-anki.zip"
    local file, err = io.open(dest, "wb")
    if not file then return nil, err end
    -- Same cap as the :8767 upload; a bad or hostile "computer" could
    -- otherwise fill the Kindle's storage.
    local received = 0
    local file_sink = ltn12.sink.file(file)
    local function capped_sink(chunk, sink_err)
        if chunk then
            received = received + #chunk
            if received > MAX_DOWNLOAD_BYTES then return nil, "pack is larger than 512 MB" end
        end
        return file_sink(chunk, sink_err)
    end
    socketutil:set_timeout(20, 120)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            sink = capped_sink,
        })
    end)
    socketutil:reset_timeout()
    pcall(function() file:close() end)
    if not ok or tonumber(code) ~= 200 then
        os.remove(dest)
        if not ok then return nil, tostring(code) end
        return nil, "download failed: " .. tostring(code)
    end
    local pack, import_err, existing, update = self:import_from_path(dest, options)
    os.remove(dest)
    return pack, import_err, existing, update
end

function Store:progress_for(pack)
    local key = pack_key(pack)
    -- A session still open on a deleted pack can finish, but is not saved.
    if self.deleted[key] then return self.deleted[key] end
    if type(self.progress[key]) ~= "table" then
        self.progress[key] = { cards = {}, decks = {}, days = {} }
    end
    if type(self.progress[key].cards) ~= "table" then
        self.progress[key].cards = {}
    end
    if type(self.progress[key].decks) ~= "table" then
        self.progress[key].decks = {}
    end
    if type(self.progress[key].days) ~= "table" then
        self.progress[key].days = {}
    end
    return self.progress[key]
end

function Store:save_progress(force)
    -- Flash on Kindle is slow and wears out: batch progress writes and flush
    -- every PROGRESS_FLUSH_EVERY reviews, or immediately when forced.
    self._progress_pending = (self._progress_pending or 0) + 1
    if not force and self._progress_pending < PROGRESS_FLUSH_EVERY then
        return
    end
    self._progress_pending = 0
    self.settings:saveSetting("progress", self.progress):flush()
end

function Store:flush_progress()
    if (self._progress_pending or 0) > 0 then
        self:save_progress(true)
    end
end

-- For reading. A card never touched has a default state that is not stored:
-- storing it for every card made the settings file, rewritten every few
-- reviews, grow with the size of the library. To change a state, use
-- stored_state.
function Store:card_state(pack, card)
    local progress = self:progress_for(pack)
    local key = tostring(card.id)
    local state = progress.cards[key]
    if type(state) ~= "table" then return Schedule.default_state() end
    -- Migrate MVP records that only stored last_rating.
    if state.due == nil then
        local migrated = Schedule.default_state()
        migrated.last_rating = state.last_rating
        migrated.reviewed_at = state.reviewed_at
        if state.last_rating and state.last_rating ~= "skipped" then
            Schedule.apply(migrated, state.last_rating, Schedule.today(), false)
        end
        progress.cards[key] = migrated
        state = migrated
    end
    return state
end

function Store:stored_state(pack, card)
    local state = self:card_state(pack, card)
    self:progress_for(pack).cards[tostring(card.id)] = state
    return state
end

function Store:day_stats(pack, today)
    today = today or Schedule.today()
    local progress = self:progress_for(pack)
    local key = tostring(today)
    if type(progress.days[key]) ~= "table" then
        progress.days[key] = { new_done = 0, review_done = 0, extra_done = 0 }
    end
    return progress.days[key]
end

function Store:record_review(pack, card, rating, options)
    options = options or {}
    if rating == "skipped" then
        return self:card_state(pack, card)
    end
    local state = self:stored_state(pack, card)
    local was_new = Schedule.is_new(state)
    local as_extra = options.as_extra and true or false
    Schedule.apply(state, rating, options.today or Schedule.today(), as_extra)
    local stats = self:day_stats(pack, options.today)
    if as_extra then
        stats.extra_done = (stats.extra_done or 0) + 1
    elseif was_new then
        stats.new_done = (stats.new_done or 0) + 1
    else
        stats.review_done = (stats.review_done or 0) + 1
    end
    self:save_progress()
    return state
end

-- Call before a review; the returned function takes that review back,
-- schedule and daily counts alike. Undo in reverse order.
function Store:undo_point(pack, card)
    local function copy(value)
        if type(value) ~= "table" then return nil end
        local result = {}
        for key, item in pairs(value) do result[key] = item end
        return result
    end
    local card_key, day_key = tostring(card.id), tostring(Schedule.today())
    local progress = self:progress_for(pack)
    local state, day = copy(progress.cards[card_key]), copy(progress.days[day_key])
    return function()
        local current = self:progress_for(pack)
        current.cards[card_key], current.days[day_key] = state, day
        self:save_progress()
        return true
    end
end

function Store:set_next_index(pack, deck_id, next_index)
    local progress = self:progress_for(pack)
    if type(progress.decks[tostring(deck_id)]) ~= "table" then
        progress.decks[tostring(deck_id)] = {}
    end
    progress.decks[tostring(deck_id)].next_index = next_index
    self:save_progress()
end

function Store:next_index(pack, deck_id)
    local progress = self:progress_for(pack)
    local deck_progress = progress.decks[tostring(deck_id)]
    return deck_progress and deck_progress.next_index or 1
end

function Store:is_starred(pack, card)
    return self:card_state(pack, card).starred == true
end

function Store:toggle_star(pack, card)
    local state = self:stored_state(pack, card)
    state.starred = not state.starred
    self:save_progress()
    return state.starred
end

-- Take a card out of study, or back in. Its schedule stays as it is.
function Store:stop_card(pack, card, stop)
    self:stored_state(pack, card).stopped = stop and true or nil
    self:save_progress()
end

function Store:deck_cards(pack, deck_id)
    local cards = {}
    for _, card in ipairs(pack.cards) do
        if card.deck_id == deck_id then table.insert(cards, card) end
    end
    return cards
end

-- Today's numbers for one deck, for the list and deck screens. `today`
-- is what a study session would hold now: due reviews plus the new cards
-- the pack's daily quota still allows (the quota is shared by its decks).
function Store:deck_summary(pack, deck)
    local today = Schedule.today()
    local stats = self:day_stats(pack, today)
    local daily_new = self:daily_new_for(pack)
    local new_remaining = math.max(0, (daily_new or 0) - (stats.new_done or 0))
    local summary = { total = 0, due = 0, new = 0, starred = 0, missed = 0, stopped = 0, waiting = 0,
        daily_new = daily_new }
    for _, card in ipairs(pack.cards) do
        local state = card.deck_id == deck.id and self:card_state(pack, card)
        if state and state.stopped then
            summary.stopped = summary.stopped + 1
        elseif state then
            summary.total = summary.total + 1
            if Schedule.is_new(state) then
                summary.new = summary.new + 1
            elseif Schedule.is_due(state, today) then
                summary.due = summary.due + 1
            elseif Schedule.is_waiting(state, today) then
                summary.waiting = summary.waiting + 1
            end
            if state.starred == true then summary.starred = summary.starred + 1 end
            if state.last_rating == "again" then summary.missed = summary.missed + 1 end
        end
    end
    summary.new_today = math.min(new_remaining, summary.new)
    summary.today = summary.due + summary.new_today
    return summary
end

-- Same numbers for a whole pack. The new-card quota is per pack, so it is
-- applied once to the pack's total rather than summed over decks.
function Store:pack_summary(pack)
    local summary = { total = 0, due = 0, new = 0, starred = 0, missed = 0, stopped = 0, waiting = 0,
        daily_new = self:daily_new_for(pack) }
    for _, deck in ipairs(pack.decks) do
        local part = self:deck_summary(pack, deck)
        for _, key in ipairs({ "total", "due", "new", "starred", "missed", "stopped", "waiting" }) do
            summary[key] = summary[key] + part[key]
        end
    end
    local stats = self:day_stats(pack, Schedule.today())
    local new_remaining = math.max(0, (summary.daily_new or 0) - (stats.new_done or 0))
    summary.new_today = math.min(new_remaining, summary.new)
    summary.today = summary.due + summary.new_today
    return summary
end

function Store:build_session(pack, deck, mode, extra_count)
    local today = Schedule.today()
    local cards, stopped = {}, {}
    for _, card in ipairs(self:deck_cards(pack, deck.id)) do
        table.insert(self:card_state(pack, card).stopped and stopped or cards, card)
    end
    local stats = self:day_stats(pack, today)
    local daily_new = self:daily_new_for(pack) or 0
    local new_remaining = math.max(0, daily_new - (stats.new_done or 0))
    local due_list, new_list, later_list = {}, {}, {}
    for _, card in ipairs(cards) do
        local state = self:card_state(pack, card)
        if Schedule.is_new(state) then
            table.insert(new_list, card)
        elseif Schedule.is_due(state, today) then
            table.insert(due_list, card)
        else
            table.insert(later_list, card)
        end
    end
    local session = {}
    local meta = {
        mode = mode or "study",
        as_extra = false,
        today = today,
        daily_new = daily_new,
        new_remaining = new_remaining,
        due_count = #due_list,
    }

    if mode == "browse" or mode == "stopped" then
        meta.mode = mode
        return mode == "stopped" and stopped or cards, meta
    end

    if mode == "starred" then
        for _, card in ipairs(cards) do
            if self:is_starred(pack, card) then table.insert(session, card) end
        end
        meta.mode = "starred"
        meta.as_extra = true
        return Schedule.shuffled(session, today), meta
    end

    if mode == "errors" then
        for _, card in ipairs(cards) do
            if self:card_state(pack, card).last_rating == "again" then
                table.insert(session, card)
            end
        end
        meta.mode = "errors"
        meta.as_extra = true
        return Schedule.shuffled(session, today), meta
    end

    if mode == "extra" then
        extra_count = Store.clamp_count(extra_count)
        -- New cards first. Only when none are left, cards not due yet, the
        -- soonest due first; the ones just studied would otherwise lead.
        local pool = new_list
        local due, order = {}, {}
        for index, card in ipairs(later_list) do
            due[card], order[card] = tonumber(self:card_state(pack, card).due) or 0, index
        end
        table.sort(later_list, function(left, right)
            if due[left] ~= due[right] then return due[left] < due[right] end
            return order[left] < order[right]
        end)
        for _, card in ipairs(later_list) do table.insert(pool, card) end
        if extra_count then
            for index = 1, math.min(extra_count, #pool) do
                table.insert(session, pool[index])
            end
        end
        meta.mode = "extra"
        meta.as_extra = true
        meta.extra_count = extra_count or 0
        meta.extra_available = #pool
        return session, meta
    end

    -- Default study: dues first, then remaining new-card quota for this pack.
    -- Reviews come in another order every day. New cards keep the pack's own,
    -- which usually follows a book.
    for _, card in ipairs(Schedule.shuffled(due_list, today)) do table.insert(session, card) end
    for index = 1, math.min(new_remaining, #new_list) do
        table.insert(session, new_list[index])
    end
    meta.new_count = math.min(new_remaining, #new_list)
    return session, meta
end

function Store:ai_roots()
    return AI_ROOTS
end

function Store:ai_path(pack, card)
    local pack_name = ai_folder(pack._path or PACK_DIR .. "/" .. tostring(pack.title))
    local card_name = sanitize_segment(card.id)
    if card_name == "." or card_name == ".." then card_name = "card" end
    for _, root in ipairs(self:ai_roots()) do
        local path = root .. "/" .. pack_name .. "/" .. card_name .. ".json"
        if lfs.attributes(path, "mode") == "file" then
            return path, root
        end
    end
    local preferred = self:ai_roots()[1]
    ensure_directory(preferred .. "/" .. pack_name)
    return preferred .. "/" .. pack_name .. "/" .. card_name .. ".json", preferred
end

function Store:load_ai_history(pack, card)
    local path = self:ai_path(pack, card)
    local contents = read_file(path)
    if not contents or contents == "" then return {} end
    local ok, payload = pcall(JSON.decode, contents)
    if not ok or type(payload) ~= "table" then return {} end
    if type(payload.messages) == "table" then return payload.messages end
    if type(payload) == "table" and payload[1] then return payload end
    return {}
end

function Store:save_ai_history(pack, card, history)
    if self.deleted[pack_key(pack)] then return true end
    local path = self:ai_path(pack, card)
    local payload = {
        card_id = card.id,
        updated_at = os.time(),
        messages = history or {},
    }
    return write_file(path, JSON.encode(payload))
end

function Store:clear_ai_history(pack, card)
    local path = self:ai_path(pack, card)
    os.remove(path)
    return true
end

local function walk_ai_files(root, files)
    if not is_directory(root) then return end
    local ok, iterator, directory_object = pcall(lfs.dir, root)
    if not ok or not iterator then return end
    for name in iterator, directory_object do
        if name ~= "." and name ~= ".." then
            local path = root .. "/" .. name
            local mode = lfs.attributes(path, "mode")
            if mode == "directory" then
                walk_ai_files(path, files)
            elseif mode == "file" and name:match("%.json$") then
                local size = lfs.attributes(path, "size") or 0
                local mod = lfs.attributes(path, "modification") or 0
                table.insert(files, { path = path, size = size, modified = mod })
            end
        end
    end
end

function Store:ai_usage()
    local files = {}
    for _, root in ipairs(self:ai_roots()) do
        walk_ai_files(root, files)
    end
    local total = 0
    for _, item in ipairs(files) do total = total + item.size end
    return total, files
end

function Store:cleanup_ai_space(max_bytes)
    max_bytes = max_bytes or AI_MAX_TOTAL_BYTES
    local total, files = self:ai_usage()
    if total <= max_bytes then return 0, total end
    table.sort(files, function(a, b) return a.modified < b.modified end)
    local removed = 0
    for _, item in ipairs(files) do
        if total <= max_bytes then break end
        if os.remove(item.path) then
            total = total - item.size
            removed = removed + 1
        end
    end
    return removed, total
end

Store.Schedule = Schedule
Store.DEFAULT_DAILY_NEW = DEFAULT_DAILY_NEW
Store.MIN_DAILY_NEW = MIN_DAILY_NEW
Store.MAX_DAILY_NEW = MAX_DAILY_NEW
Store.AI_MAX_TOTAL_BYTES = AI_MAX_TOTAL_BYTES
Store.validate_pack = validate_pack

-- Test hooks for the zip guards.
Store._extract_zip = extract_zip
Store._zip_names_from_listing = zip_names_from_listing
Store._zip_size_from_listing = zip_size_from_listing

return Store
