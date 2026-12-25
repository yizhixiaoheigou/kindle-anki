#!/usr/bin/env lua
-- updater.lua against a pretended website, GitHub and mirrors.
--   lua run_updater.lua <scratch folder> <http://127.0.0.1:port> <public key>
-- tests/test_kindle_updater_lua.py makes the folder and runs the server.
-- Exits 0 and prints ALL OK when every scenario passes.
io.stdout:setvbuf("line")

local scratch, server, key = arg[1], arg[2], arg[3]
local root = (arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. root .. "/tests/lua_harness/?.lua;" .. package.path

local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end

local function quote(value) return "'" .. value:gsub("'", "'\\''") .. "'" end
local function run(command)
    local status = os.execute(command)
    return status == true or status == 0
end
local function output(command)
    local handle = io.popen(command)
    local text = handle:read("*a")
    handle:close()
    return text
end

package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function(path, name)
            if name == "size" then return tonumber((output("wc -c < " .. quote(path)))) end
            if run("test -d " .. quote(path)) then return "directory" end
            return run("test -f " .. quote(path)) and "file" or nil
        end,
        mkdir = function(path) return run("mkdir " .. quote(path) .. " 2>/dev/null") end,
        rmdir = function(path) return run("rmdir " .. quote(path)) end,
        dir = function(path) return output("ls -a " .. quote(path)):gmatch("[^\n]+") end,
    }
end
package.preload["json"] = function() return require("json_min") end
package.preload["socketutil"] = function() return { set_timeout = function() end, reset_timeout = function() end } end
package.preload["store"] = function()
    return { _extract_zip = function(zip, folder) return run("unzip -q -o " .. quote(zip) .. " -d " .. quote(folder) .. " 2>/dev/null") end }
end
package.preload["ffi/sha2"] = function()
    local function hash(text)
        local file = assert(io.open(scratch .. "/hash.tmp", "wb"))
        file:write(text)
        file:close()
        return output("openssl dgst -sha256 -r " .. quote(scratch .. "/hash.tmp")):sub(1, 64)
    end
    return { sha256 = function(text)
        if text then return hash(text) end
        local chunks = {}
        return function(chunk)
            if not chunk then return hash(table.concat(chunks)) end
            table.insert(chunks, chunk)
        end
    end }
end

local Updater = require("updater")
check("the source ships with a key or says it has none", Updater.KEY == "" or #Updater.KEY == 768)
Updater.KEY = key
Updater.SITE = server .. "/site/"
Updater.GITHUB = server .. "/github/"
Updater.MIRRORS = { server .. "/slow/", server .. "/fast/" }
Updater.PLUGIN = scratch .. "/plugins/kindleanki.koplugin"
Updater.ENGINE = scratch .. "/data/engine"
Updater.FOLDER = scratch .. "/data/update"

local saved = {}
local updater = Updater:new({
    readSetting = function(_, name) return saved[name] end,
    saveSetting = function(_, name, value) saved[name] = value end,
    flush = function() end,
})
local function world(name) return output("curl -s " .. quote(server .. "/world/" .. name)) end
local function read(path)
    local file = io.open(path, "rb")
    local text = file and file:read("*a")
    if file then file:close() end
    return text
end
local function names(release)
    local list = {}
    for _, place in ipairs(release and release.places or {}) do
        table.insert(list, place.name == "mirror" and place.latest:match("/(%a+)/http") or place.name)
    end
    return table.concat(list, " ")
end

check("the version comes from _meta.lua", updater:version() == "0.2.0")
check("versions compare by number", Updater.newer("0.10.0", "0.9.1") and Updater.newer("1.0", "0.9.9")
    and not Updater.newer("0.2.0", "0.2") and not Updater.newer("0.2.0", "0.3.0"))

-- Where it comes from.
world("site=ok&github=ok&slow=ok&fast=ok")
local release = updater:check()
check("the website is asked first", release and release.version == "0.3.0" and names(release) == "site slow fast github")
world("site=down&github=ok&slow=ok&fast=ok")
check("then the fastest mirror", names(updater:check()) == "fast slow github")
world("site=down&github=ok&slow=page&fast=page")
check("a mirror's advertisement is no release", names(updater:check()) == "github")
world("site=down&github=down&slow=down&fast=down")
local none, err = updater:check()
check("no network at all is said", none == nil and err == "unreachable")
world("site=forged&github=down&slow=forged&fast=down")
none, err = updater:check()
check("a release signed by somebody else is none", none == nil and err == "not_ours")
world("site=down&github=ok&slow=ok&fast=old")
release = updater:check()
check("a mirror that lags behind does not hide the new one", release.version == "0.3.0" and names(release) == "slow github")
world("site=ok&github=ok&slow=ok&fast=ok")
for source, expected in pairs({ site = "site", mirror = "fast slow", github = "github" }) do
    updater:set_source(source)
    check("only this source: " .. source, names(updater:check()) == expected)
end
updater:set_source("auto")

-- Fetching and checking.
release = updater:check()
updater:remember_mirrors(release)
check("the release names the mirrors for next time", #saved.update_mirrors > 0 and saved.update_mirrors[1]:match("^https://") ~= nil)
updater:remember_mirrors({ mirrors = { "http://plain.example/", "https://a.example/x?y" } })
check("but only proper ones", saved.update_mirrors[1]:match("example") == nil)
saved.update_mirrors = nil
check("no engine, no engine to fetch", not updater:needs_engine(release) and updater:download_bytes(release) == release.plugin.size)

world("site=cut&github=ok&slow=page&fast=changed")
release = updater:check()
local ready, problem = updater:prepare(release)
check("what a source has damaged comes from the next", ready ~= nil and #ready == 1 and ready[1].version == "0.3.0")
check("until it is installed nothing changes", updater:version() == "0.2.0" and updater:previous_version() == nil)
updater:clean_up()
check("a cancelled update leaves nothing", not run("test -e " .. quote(Updater.FOLDER)))
for _, kind in ipairs({ "breaks", "deaf", "crawls" }) do
    world("site=" .. kind .. "&github=down&slow=down&fast=down")
    release = updater:check()
    check("a bad line is tried again: " .. kind, names(release) == "site slow fast github")
    ready = release and updater:prepare(release)
    check("and a broken download goes on: " .. kind, ready and #ready == 1 and ready[1].version == "0.3.0")
end
updater:clean_up()
world("site=ok&github=down&slow=down&fast=down")
do -- Nobody listens at the first of the site's addresses.
    local dns, before = require("socket").dns, require("socket").dns.toip
    dns.toip = function() return "127.0.0.9", { ip = { "127.0.0.9", "127.0.0.1" } } end
    Updater.SITE = server:gsub("127%.0%.0%.1", "site.invalid") .. "/site/"
    release = updater:check()
    check("a dead address of the site: the next one", names(release) == "site slow fast github")
    check("which is kept for the download", release and release.places[1].turn == 1 and updater:prepare(release) ~= nil)
    dns.toip, Updater.SITE = before, server .. "/site/"
    updater:clean_up()
end
world("site=ok&github=ok&slow=ok&fast=ok")
release = updater:check()
world("site=cut&github=changed&slow=changed&fast=changed")
ready, problem = updater:prepare(release)
check("changed everywhere: refused", ready == nil and problem == "damaged" and updater:version() == "0.2.0")
world("site=ok&github=ok&slow=ok&fast=ok")

-- Installing, and back.
check("it installs", updater:install(updater:prepare(updater:check())) and updater:version() == "0.3.0")
check("all of it", read(Updater.PLUGIN .. "/web/index.html") == "new page" and read(Updater.PLUGIN .. "/gone.lua") == nil)
check("the old one is kept beside it", updater:previous_version() == "0.2.0"
    and run("test -d " .. quote(scratch .. "/plugins/.kindleanki.koplugin.previous")))
check("the workspace is empty again", not run("test -e " .. quote(Updater.FOLDER)))
check("switching back works", updater:switch_back() and updater:version() == "0.2.0" and updater:previous_version() == "0.3.0"
    and read(Updater.PLUGIN .. "/gone.lua") == "old")
check("and forth again", updater:switch_back() and updater:version() == "0.3.0")

-- With the engine.
run("mkdir -p " .. quote(Updater.ENGINE) .. " && printf old > " .. quote(Updater.ENGINE .. "/kindle-anki-engine"))
release = updater:check()
check("an engine of unknown age is replaced", updater:needs_engine(release)
    and updater:download_bytes(release) == release.plugin.size + release.engine.size)
check("both install", updater:install(updater:prepare(release)) and read(Updater.ENGINE .. "/kindle-anki-engine") == "new engine")
check("the same engine is not fetched again", not updater:needs_engine(release))
check("both go back", updater:switch_back() and read(Updater.ENGINE .. "/kindle-anki-engine") == "old")
check("both come again", updater:switch_back() and read(Updater.ENGINE .. "/kindle-anki-engine") == "new engine")

-- Files the reader brings.
local function file(name)
    local parts, why = updater:prepare_file(scratch .. "/files/" .. name)
    return parts and parts[1] or why
end
local part = file("good.zip")
check("a downloaded zip is accepted", part.kind == "plugin" and part.version == "0.3.0" and run("test -f " .. quote(scratch .. "/files/good.zip")))
check("so is an engine", file("engine.zip").kind == "engine")
for name, expected in pairs({ ["changed.zip"] = "damaged", ["extra.zip"] = "damaged", ["missing.zip"] = "damaged",
        ["forged.zip"] = "not_ours", ["unsigned.zip"] = "not_ours", ["pack.zip"] = "not_ours", ["swapped.zip"] = "not_ours",
        ["cut.zip"] = "damaged" }) do
    check("refused: " .. name, file(name) == expected and not run("test -e " .. quote(Updater.FOLDER)))
end
check("nothing of that was installed", updater:version() == "0.3.0")

Updater.KEY = ""
none, err = updater:check()
check("without a key there are no updates", none == nil and err == "no_key" and file("good.zip") == "no_key")

print(failures == 0 and "ALL OK" or failures .. " FAILED")
os.exit(failures == 0 and 0 or 1)
