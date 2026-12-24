-- ankisync.lua with files and HTTP for real and KOReader's modules stubbed.
-- require("sync_harness")(<work directory>) returns what the harnesses share.
return function(work)
local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end
local JSON = require("json_min")
local function run(command) local ok = os.execute(command) return ok == true or ok == 0 end
package.preload["json"] = function() return JSON end
package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function(path, what)
            if what == "size" then
                local file = io.open(path, "rb")
                local size = file and file:seek("end")
                if file then file:close() end
                return size
            end
            if run("test -d '" .. path .. "'") then return "directory" end
            return run("test -f '" .. path .. "'") and "file" or nil
        end,
        mkdir = function(path) return run("mkdir '" .. path .. "'") end,
        rmdir = function(path) return run("rmdir '" .. path .. "'") end,
        dir = function(path)
            local handle = io.popen("ls -a '" .. path .. "'")
            local names = handle:read("*a")
            handle:close()
            return names:gmatch("[^\n]+")
        end,
    }
end
package.preload["socketutil"] = function()
    -- The longest a request was allowed to wait for Anki.
    longest_wait = 0
    return {
        set_timeout = function(_self, seconds) longest_wait = math.max(longest_wait, seconds) end,
        reset_timeout = function() end,
    }
end
package.preload["datastorage"] = function()
    return { getDataDir = function() return work end, getSettingsDir = function() return work end }
end
package.preload["luasettings"] = function() return {} end
local Store = require("store")
local AnkiSync = require("ankisync")
AnkiSync.DIR = work .. "/sync"

local settings = { data = {} }
function settings:readSetting(key, default) return self.data[key] == nil and default or self.data[key] end
function settings:saveSetting(key, value) self.data[key] = value return self end
function settings:delSetting(key) self.data[key] = nil return self end
function settings:flush() end
local sync = AnkiSync:new(settings, Store.validate_pack)

local function write(path, text) local f = assert(io.open(path, "wb")) f:write(text) f:close() end
local function read(path) local f = io.open(path, "rb") if not f then return nil end local t = f:read("*a") f:close() return t end
local function finish()
    if failures > 0 then print(failures .. " FAILED") os.exit(1) end
    print("ALL OK")
    os.exit(0)
end

return { JSON = JSON, Store = Store, AnkiSync = AnkiSync, settings = settings, sync = sync,
    check = check, write = write, read = read, finish = finish }
end
