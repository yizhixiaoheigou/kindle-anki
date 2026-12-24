-- Starts and ends kindle-anki-engine, a program with Anki's own engine inside,
-- for owners who sync with AnkiWeb or a sync server of their own without Anki
-- on a computer. It answers on this Kindle only, like the add-on does on the
-- home network, so ankisync.lua speaks to both alike. Source: kindle-engine/.
local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local socket = require("socket")

local AnkiEngine = {}
AnkiEngine.__index = AnkiEngine

AnkiEngine.PROGRAM = "/mnt/us/kindle-anki/engine/kindle-anki-engine"
-- Its copy of the collection and the key from the login.
AnkiEngine.DIR = "/mnt/us/kindle-anki/ankiweb"
AnkiEngine.PORT = 8769
AnkiEngine.START_SECONDS = 30

local function quote(text)
    return "'" .. tostring(text):gsub("'", "'\\''") .. "'"
end

local function run(command)
    local status = os.execute(command)
    return status == true or status == 0
end

local function read_file(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local contents = file:read("*a")
    file:close()
    return contents
end

local function new_token()
    local random = assert(io.open("/dev/urandom", "rb"))
    local bytes = random:read(16)
    random:close()
    return (bytes:gsub(".", function(char) return string.format("%02x", char:byte()) end))
end

function AnkiEngine:new()
    return setmetatable({}, self)
end

function AnkiEngine:address()
    return "127.0.0.1:" .. self.PORT
end

function AnkiEngine:is_installed()
    return lfs.attributes(self.PROGRAM, "mode") == "file"
end

local function ensure_directory(path)
    if lfs.attributes(path, "mode") == "directory" then return end
    ensure_directory(path:match("^(.*)/[^/]+$"))
    lfs.mkdir(path)
end

-- Whether that process is still our program: numbers are used again.
local function is_ours(pid)
    return pid and (read_file("/proc/" .. pid .. "/cmdline") or ""):find("kindle-anki-engine", 1, true) ~= nil
end

-- Returns the token to talk to it, or nil and an error code.
function AnkiEngine:start()
    self:stop()
    if not self:is_installed() then return nil, "engine_missing" end
    ensure_directory(self.DIR)
    local token, log = new_token(), self.DIR .. "/engine.log"
    os.remove(log)
    -- KOReader's certificates: the Kindle's own are as old as its firmware.
    local command = string.format("KINDLE_ANKI_TOKEN=%s SSL_CERT_FILE=%s %s --dir %s --port %d > %s 2>&1 & echo $!",
        token, quote(DataStorage:getDataDir() .. "/data/ca-bundle.crt"), quote(self.PROGRAM), quote(self.DIR),
        self.PORT, quote(log))
    run("chmod +x " .. quote(self.PROGRAM) .. " 2>/dev/null")
    local handle = io.popen(command)
    local pid = handle and handle:read("*l")
    if handle then handle:close() end
    pid = pid and pid:match("^%d+$")
    if not pid then return nil, "engine_failed" end
    local file = io.open(self.DIR .. "/engine.pid", "wb")
    if file then
        file:write(pid)
        file:close()
    end
    local give_up = socket.gettime() + self.START_SECONDS
    repeat
        if (read_file(log) or ""):find("ready " .. self.PORT, 1, true) then return token end
        socket.sleep(0.1)
    until not is_ours(pid) or socket.gettime() > give_up
    local said = (read_file(log) or ""):sub(-300)
    self:stop()
    return nil, "engine_failed", said
end

-- Also ends one that was left over when KOReader was closed in the middle.
-- Its database survives being stopped at any point.
function AnkiEngine:stop()
    local path = self.DIR .. "/engine.pid"
    local pid = (read_file(path) or ""):match("^%d+$")
    if is_ours(pid) then
        run("kill " .. pid .. " 2>/dev/null")
        local give_up = socket.gettime() + 3
        while is_ours(pid) and socket.gettime() < give_up do socket.sleep(0.05) end
        if is_ours(pid) then run("kill -9 " .. pid .. " 2>/dev/null") end
    end
    os.remove(path)
end

-- Forget the account: the key, and the copy of the collection.
function AnkiEngine:wipe()
    self:stop()
    if lfs.attributes(self.DIR, "mode") ~= "directory" then return end
    for _, folder in ipairs({ self.DIR .. "/media", self.DIR .. "/collection.media", self.DIR }) do
        if lfs.attributes(folder, "mode") == "directory" then
            local names = {}
            for name in lfs.dir(folder) do table.insert(names, name) end
            for _, name in ipairs(names) do
                if lfs.attributes(folder .. "/" .. name, "mode") == "file" then os.remove(folder .. "/" .. name) end
            end
            lfs.rmdir(folder)
        end
    end
end

return AnkiEngine
