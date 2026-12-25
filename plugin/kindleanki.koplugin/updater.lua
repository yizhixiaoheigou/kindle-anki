-- Finds, checks and installs a new version of the plugin, and of the sync
-- engine where it is installed. It comes from our own site, from GitHub, from
-- GitHub through a mirror, or as a file the reader brings. Whichever way,
-- only what packaging/sign_release.py signed is installed: a zip has a
-- release.json with the hash of each file in it. main.lua asks and shows.
--
-- Nothing is sent but the request for the file.
local JSON = require("json")
local Signature = require("signature")
local Store = require("store")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")

local Updater = {}
Updater.__index = Updater

Updater.SITE = "https://kindle-anki.craftworklab.com/download/"
Updater.GITHUB = "https://github.com/yizhixiaoheigou/kindle-anki/releases/"
-- They come and go, so each release names those that work then ("mirrors").
Updater.MIRRORS = { "https://gh-proxy.com/", "https://gh.ddlc.top/", "https://ghproxy.net/" }
Updater.FOLDER = "/mnt/us/kindle-anki/update"
Updater.ENGINE = "/mnt/us/kindle-anki/engine"
Updater.KEY = require("updatekey")
Updater.PLUGIN = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]+$") or ".")

local MANIFEST = "update.json"
local PROGRAM = "kindle-anki-engine"
local MAX_MANIFEST_BYTES = 64 * 1024
local MAX_BYTES = 64 * 1024 * 1024
-- Our site has several addresses. From some countries one is fast and the next
-- hardly answers (measured in China: 98 and 1 KB/s). So: do not wait long, try
-- the next one. This many failures in a row are too many.
local TRIES = 4
-- Bytes per second below which a download moves to the next, and after how long.
local SLOW, SLOW_SECONDS = 16 * 1024, 8

local function mode(path) return lfs.attributes(path, "mode") end

local function read_file(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

-- A long module, so not loaded before it is needed.
local function sha256(text) return require("ffi/sha2").sha256(text) end

local function file_hash(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local add = sha256()
    while true do
        local chunk = file:read(65536)
        if not chunk then break end
        add(chunk)
    end
    file:close()
    return add()
end

local function remove(path)
    if mode(path) == "directory" then
        local names = {}
        for name in lfs.dir(path) do
            if name ~= "." and name ~= ".." then table.insert(names, name) end
        end
        for _, name in ipairs(names) do remove(path .. "/" .. name) end
        lfs.rmdir(path)
    else
        os.remove(path)
    end
end

-- The files below a folder, as paths relative to it.
local function files_below(folder, prefix, found)
    found = found or {}
    for name in lfs.dir(folder) do
        if name ~= "." and name ~= ".." then
            local path = (prefix or "") .. name
            if mode(folder .. "/" .. name) == "directory" then
                files_below(folder .. "/" .. name, path .. "/", found)
            else
                table.insert(found, path)
            end
        end
    end
    return found
end

local function decode(text)
    local ok, value = pcall(JSON.decode, text)
    return ok and type(value) == "table" and value or nil
end

local function version_in(folder)
    return (read_file(folder .. "/_meta.lua") or ""):match('version%s*=%s*"([%d%.]+)"')
end

-- plugins/kindleanki.koplugin -> plugins/.kindleanki.koplugin.previous, where
-- scripts/kindle-deploy.sh puts it, too. KOReader does not load it.
local function previous_of(folder)
    local parent, name = folder:match("^(.*)/([^/]+)$")
    return parent .. "/." .. name .. ".previous"
end

function Updater:new(settings)
    return setmetatable({ settings = settings }, self)
end

function Updater:version()
    return version_in(self.PLUGIN) or "0"
end

function Updater:previous_version()
    return version_in(previous_of(self.PLUGIN))
end

-- Whether version `a` comes after `b`.
function Updater.newer(a, b)
    local first, second = {}, {}
    for number in tostring(a):gmatch("%d+") do table.insert(first, tonumber(number)) end
    for number in tostring(b):gmatch("%d+") do table.insert(second, tonumber(number)) end
    for index = 1, math.max(#first, #second) do
        local x, y = first[index] or 0, second[index] or 0
        if x ~= y then return x > y end
    end
    return false
end

-- "auto", "site", "mirror" or "github".
function Updater:source()
    return self.settings:readSetting("update_source") or "auto"
end

function Updater:set_source(source)
    self.settings:saveSetting("update_source", source)
    self.settings:flush()
end

function Updater:has_engine()
    return mode(self.ENGINE .. "/" .. PROGRAM) == "file"
end

-- What a signed text says, or nil and an error code. `kind` is what it must
-- be about, so that one signed text cannot stand in for another.
function Updater:open_signed(text, kind)
    if self.KEY == "" then return nil, "no_key" end
    local envelope = decode(text)
    if not envelope or type(envelope.signed) ~= "string" then return nil, "not_ours" end
    if not Signature.fits(sha256(envelope.signed), envelope.signature, self.KEY) then return nil, "not_ours" end
    local content = decode(envelope.signed)
    if not content or content.kind ~= kind or type(content.version) ~= "string" then return nil, "not_ours" end
    return content
end

-- For http.request: a connection to this one of a site's addresses. KOReader
-- takes the first that connects, even if nothing comes from it afterwards.
local function connect_to(address, secure)
    return function()
        local sock, err = socket.tcp()
        if not sock then return nil, err end
        local conn = setmetatable({}, { __index = function(_, name)
            return function(_self, ...) return sock[name](sock, ...) end
        end })
        function conn.connect(_self, host, port)
            local ok, problem = sock:connect(address, port)
            if not ok or not secure then return ok, problem end
            ok, problem = require("ssl").wrap(sock, {
                mode = "client", protocol = "any", verify = "none",
                options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1" },
            })
            if not ok then return nil, problem end
            sock = ok
            sock:sni(host)
            sock:settimeout(http.TIMEOUT)
            return sock:dohandshake()
        end
        return conn
    end
end

-- One file from the network, or what follows its first `have` bytes. Returns
-- true, or nil and what went wrong: a number is the answer of a server, words
-- are a broken connection, which is worth another try. "slow" is one below
-- `min_speed`.
local function get(url, sink, want)
    local have, received, give_up, first = want.have or 0, 0, os.time() + want.total_seconds, nil
    local function capped(chunk, err)
        received = received + #(chunk or "")
        if received > want.max_bytes then return nil, "too large" end
        if os.time() > give_up then return nil, "timeout" end
        first = first or socket.gettime()
        local seconds = socket.gettime() - first
        local kept, problem = sink(chunk, err)
        if kept and chunk and want.min_speed and seconds > SLOW_SECONDS and received < want.min_speed * seconds then
            return nil, "slow"
        end
        return kept, problem
    end
    socketutil:set_timeout(want.block_seconds, want.total_seconds)
    local ok, code = pcall(function() return socket.skip(1, http.request{
        url = url, sink = capped, headers = have > 0 and { ["Range"] = "bytes=" .. have .. "-" } or nil,
        create = want.address and connect_to(want.address, url:match("^https:") ~= nil) or nil,
    }) end)
    socketutil:reset_timeout()
    if ok and code == (have > 0 and 206 or 200) then return true end
    return nil, ok and tonumber(code) or tostring(code)
end

-- Our site's addresses, one after the other: place.turn stays at one that
-- works. nil leaves the choice to KOReader.
local function address_of(place)
    if place.name ~= "site" or http.PROXY then return nil end
    if not place.addresses then
        local _first, found = socket.dns.toip(place.files:match("^https?://([^/:]+)") or "")
        place.addresses, place.turn = type(found) == "table" and found.ip or {}, 0
    end
    return place.addresses[place.turn % math.max(1, #place.addresses) + 1]
end

local function next_address(place)
    if place.turn then place.turn = place.turn + 1 end
end

function Updater:mirrors()
    local saved = self.settings:readSetting("update_mirrors")
    return type(saved) == "table" and #saved > 0 and saved or self.MIRRORS
end

-- Where files lie, by the ways the reader allows. Each: { name, latest, files }.
function Updater:places(source)
    local site, mirrors, github = {}, {}, {}
    local function on_github(prefix, name)
        return { name = name, latest = prefix .. self.GITHUB .. "latest/download/", files = prefix .. self.GITHUB .. "download/v%s/" }
    end
    if source == "auto" or source == "site" then
        table.insert(site, { name = "site", latest = self.SITE, files = self.SITE })
    end
    if source == "auto" or source == "mirror" then
        for _, prefix in ipairs(self:mirrors()) do table.insert(mirrors, on_github(prefix, "mirror")) end
    end
    if source == "auto" or source == "github" then table.insert(github, on_github("", "github")) end
    return site, mirrors, github
end

function Updater:ask(place)
    local chunks, started, ok, problem
    -- Only our own site: of the others there are several, and GitHub is the last.
    for _ = 1, place.name == "site" and TRIES or 1 do
        chunks, started = {}, socket.gettime()
        ok, problem = get(place.latest .. MANIFEST, ltn12.sink.table(chunks), {
            block_seconds = 6, total_seconds = 12, max_bytes = MAX_MANIFEST_BYTES, address = address_of(place),
        })
        if ok or type(problem) == "number" then break end
        next_address(place)
    end
    if not ok then return nil, "unreachable" end
    local release, err = self:open_signed(table.concat(chunks), "update")
    if not release then return nil, err end
    place.seconds = socket.gettime() - started
    return release
end

-- The newest release, with the places to get it from in the order to try, or
-- nil and an error code. Waits for the network.
function Updater:check()
    if self.KEY == "" then return nil, "no_key" end
    local site, mirrors, github = self:places(self:source())
    local found, problem, answered = nil, "unreachable", {}
    local function try(place)
        local release, err = self:ask(place)
        if release then
            -- A mirror may still have an older one.
            if not found or self.newer(release.version, found.version) then found = release end
            table.insert(answered, { place = place, version = release.version })
        elseif err ~= "unreachable" then
            problem = err
        end
        return release ~= nil
    end
    local rest = {}
    if not (site[1] and try(site[1])) then
        for _, place in ipairs(mirrors) do try(place) end
        table.sort(answered, function(a, b) return a.place.seconds < b.place.seconds end)
    else
        rest = mirrors
    end
    if #answered > 0 then
        for _, place in ipairs(github) do table.insert(rest, place) end
    else
        for _, place in ipairs(github) do try(place) end
    end
    if not found then return nil, problem end
    found.places = {}
    for _, one in ipairs(answered) do
        if one.version == found.version then table.insert(found.places, one.place) end
    end
    for _, place in ipairs(rest) do table.insert(found.places, place) end
    return found
end

-- Mirrors for the next time, as the release names them.
function Updater:remember_mirrors(release)
    local mirrors = {}
    for _, address in ipairs(type(release.mirrors) == "table" and release.mirrors or {}) do
        if type(address) == "string" and address:match("^https://[%w%.%-]+/$") then table.insert(mirrors, address) end
    end
    if #mirrors == 0 then return end
    self.settings:saveSetting("update_mirrors", mirrors)
    self.settings:flush()
end

-- The engine is fetched only where there is one, and only if it is another.
function Updater:needs_engine(release)
    if not self:has_engine() or type(release.engine) ~= "table" then return false end
    local installed = self:open_signed(read_file(self.ENGINE .. "/release.json") or "", "engine")
    return not installed or type(installed.files) ~= "table" or installed.files[PROGRAM] ~= release.engine.program
end

function Updater:download_bytes(release)
    return (tonumber(release.plugin and release.plugin.size) or 0)
        + (self:needs_engine(release) and tonumber(release.engine.size) or 0)
end

-- One file from one place into `path`. After a break it goes on where it
-- stopped, as long as something comes. Returns true, or nil and an error code.
local function download(place, url, path)
    local give_up, failed, min_speed = os.time() + 900, 0, SLOW
    os.remove(path)
    while failed < TRIES and os.time() < give_up do
        local have = lfs.attributes(path, "size") or 0
        local handle = io.open(path, "ab")
        if not handle then return nil, "no_space" end
        local ok, problem = get(url, ltn12.sink.file(handle), {
            block_seconds = 10, total_seconds = math.max(1, give_up - os.time()), max_bytes = MAX_BYTES - have,
            have = have, min_speed = min_speed, address = address_of(place),
        })
        pcall(handle.close, handle)
        if ok then return true end
        if type(problem) == "number" then
            -- What was added is not the rest of the file.
            os.remove(path)
            if have == 0 then break end
            failed = failed + 1
        else
            -- Where every connection is slow, put up with it.
            if problem == "slow" then min_speed = min_speed / 2 end
            next_address(place)
            failed = (lfs.attributes(path, "size") or 0) > have and 0 or failed + 1
        end
    end
    return nil, "unreachable"
end

function Updater:fetch(release, file)
    if type(file) ~= "table" or not tostring(file.name):match("^[%w][%w%.%-_]*%.zip$") then return nil, "not_ours" end
    local path = self.FOLDER .. "/" .. file.name
    local problem = "unreachable"
    for _, place in ipairs(release.places) do
        local base = place.files:gsub("%%s", (release.version:gsub("[^%w%.]", "")))
        local ok, err = download(place, base .. file.name, path)
        if err == "no_space" then return nil, err end
        if ok and file_hash(path) == file.sha256 then return path end
        if ok then problem = "damaged" end
        os.remove(path)
    end
    return nil, problem
end

-- Unpacks a zip and checks every file in it. Returns what it is: { kind,
-- version, folder }, or nil and an error code. Nothing installed changes.
function Updater:unpack(path)
    local folder = self.FOLDER .. "/unpacked"
    remove(folder)
    if not Store._extract_zip(path, folder) then
        remove(folder)
        return nil, "damaged"
    end
    for kind, inside in pairs({ plugin = "/kindleanki.koplugin", engine = "/kindle-anki/engine" }) do
        local root = folder .. inside
        if mode(root .. "/release.json") == "file" then
            local release, err = self:open_signed(read_file(root .. "/release.json"), kind)
            if not release then
                remove(folder)
                return nil, err
            end
            local expected, count = type(release.files) == "table" and release.files or {}, 0
            for _ in pairs(expected) do count = count + 1 end
            for _, name in ipairs(files_below(root)) do
                if name ~= "release.json" then
                    if expected[name] == nil or file_hash(root .. "/" .. name) ~= expected[name] then
                        remove(folder)
                        return nil, "damaged"
                    end
                    count = count - 1
                end
            end
            if count ~= 0 or next(expected) == nil then
                remove(folder)
                return nil, "damaged"
            end
            local ready = self.FOLDER .. "/" .. kind
            remove(ready)
            local moved = os.rename(root, ready)
            remove(folder)
            if not moved then return nil, "no_space" end
            return { kind = kind, version = release.version, folder = ready }
        end
    end
    remove(folder)
    return nil, "not_ours"
end

function Updater:make_folder()
    lfs.mkdir((self.FOLDER:match("^(.*)/[^/]+$")))
    lfs.mkdir(self.FOLDER)
end

function Updater:clean_up()
    remove(self.FOLDER)
end

-- Fetches a release and makes it ready. Returns the list for install(), or nil
-- and an error code.
function Updater:prepare(release)
    self:clean_up()
    self:make_folder()
    local wanted, ready = { { "plugin", release.plugin } }, {}
    if self:needs_engine(release) then table.insert(wanted, { "engine", release.engine }) end
    for _, one in ipairs(wanted) do
        local path, err = self:fetch(release, one[2])
        local part
        if path then
            part, err = self:unpack(path)
            os.remove(path)
        end
        if part and (part.kind ~= one[1] or part.kind == "plugin" and part.version ~= release.version) then
            part, err = nil, "not_ours"
        end
        if not part then
            self:clean_up()
            return nil, err
        end
        table.insert(ready, part)
    end
    return ready
end

-- The same for a zip the reader has brought. The zip itself stays.
function Updater:prepare_file(path)
    if (lfs.attributes(path, "size") or 0) > MAX_BYTES then return nil, "damaged" end
    self:clean_up()
    self:make_folder()
    local part, err = self:unpack(path)
    if not part then
        self:clean_up()
        return nil, err
    end
    return { part }
end

-- Puts `folder` where `target` is, which is kept as the previous one.
local function swap(folder, target)
    local previous = previous_of(target)
    remove(previous)
    local had = mode(target) == "directory"
    if had and not os.rename(target, previous) then return false end
    if os.rename(folder, target) then return true end
    if had then os.rename(previous, target) end
    return false
end

-- Installs what was made ready. Two renames each, so a full disk or an empty
-- battery does not leave half a plugin. Works after KOReader restarts.
function Updater:install(ready)
    local target = { plugin = self.PLUGIN, engine = self.ENGINE }
    -- The previous engine belongs to the previous plugin only if both came in
    -- the same update.
    remove(previous_of(self.ENGINE))
    -- The engine first: should the plugin fail, the old one works with it, too.
    table.sort(ready, function(a, b) return a.kind < b.kind end)
    for _, part in ipairs(ready) do
        if not swap(part.folder, target[part.kind]) then
            self:clean_up()
            return false
        end
    end
    self:clean_up()
    return true
end

-- Trades the installed version for the previous one, and back again.
function Updater:switch_back()
    for _, target in ipairs({ self.ENGINE, self.PLUGIN }) do
        local previous, aside = previous_of(target), target .. ".aside"
        if mode(previous) == "directory" then
            remove(aside)
            if not os.rename(target, aside) then return false end
            if not os.rename(previous, target) then
                os.rename(aside, target)
                return false
            end
            os.rename(aside, previous)
        end
    end
    return true
end

return Updater
