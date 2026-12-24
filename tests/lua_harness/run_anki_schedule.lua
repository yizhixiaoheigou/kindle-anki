#!/usr/bin/env lua
-- The Kindle's scheduling of synced cards against answers recorded from Anki.
--   lua run_anki_schedule.lua
-- fixtures/anki_schedule.json: random cards and deck options, and what each of
-- the four buttons does in Anki 26.11, and in 26.05 (`hard_weakens`), with its
-- random variation switched off.
-- fixtures/anki_days.json: random deck trees, answers, and after each of them
-- the cards Anki has for the day. Of equally due reviews Anki takes any, so for
-- reviews and daily learning cards only the number counts.
io.stdout:setvbuf("line")
local root = (arg[0]):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. root .. "/tests/lua_harness/?.lua;" .. package.path
local JSON = require("json_min")
local AnkiSchedule, AnkiDeck = require("ankischedule"), require("ankideck")

local failures = 0
local function check(name, ok, detail)
    if ok then print("ok   " .. name) return end
    failures = failures + 1
    print("FAIL " .. name .. (detail and "  " .. detail or ""))
end
local function fixture(name)
    local file = assert(io.open(root .. "/tests/fixtures/" .. name, "rb"))
    local value = JSON.decode(file:read("*a"))
    file:close()
    return value
end
-- Anki counts with fewer digits: allow what comes of rounding, nothing else.
local function near(want, have, share, least)
    return want == nil or have ~= nil and math.abs(want - have) <= math.max(least, math.abs(want) * share)
end

local answers, wrong, first = 0, 0, nil
for _, set in ipairs(fixture("anki_schedule.json")) do
    for _, case in ipairs(set.cases) do
        local options = set.options[case.group + 1]
        local results = AnkiSchedule.next(case.card, options, { now = set.now, day = 0, day_end = set.day_end })
        for grade, want in ipairs(case.want) do
            local have = results[grade]
            answers = answers + 1
            local same = want.kind == have.kind and near(want.days, have.days, 0.005, 0) and near(want.secs, have.secs, 0, 1)
                and (want.left or have.left) == have.left and near(want.ease, have.ease, 0, 0.001)
                and (want.lapses or have.lapses) == have.lapses and near(want.s, have.s, 0.003, 0) and near(want.d, have.d, 0, 0.01)
                and (want.kind ~= 3 or want.ivl == have.ivl)
                and (want.kind ~= 2 or not options.leech_suspends or want.suspend == (have.suspend or false))
            if not same then
                wrong = wrong + 1
                first = first or JSON.encode(case.card) .. " button " .. grade .. " want " .. JSON.encode(want) .. " have " .. JSON.encode(have)
            end
        end
    end
end
check(answers .. " answers as in Anki", answers > 1000 and wrong == 0, first)

local days, off, example = 0, 0, nil
for _, case in ipairs(fixture("anki_days.json")) do
    local pack = { snapshot = "s", day_end = case.day_end }
    assert(AnkiDeck.prepare(pack, case.deck))
    local done = 0
    for _, want in ipairs(case.want) do
        while done < want.n do
            done = done + 1
            AnkiDeck.replay(pack, case.entries[done])
        end
        local new, learn, review = {}, 0, 0
        for _, id in ipairs((AnkiDeck.session(pack, case.now, function() return true end))) do
            local state = pack.states[id]
            local kind = state and state.kind or pack.rows[pack.index[id]][pack.columns.kind]
            if kind == 0 then table.insert(new, id) elseif kind == 2 then review = review + 1 else learn = learn + 1 end
        end
        table.sort(new)
        days = days + 1
        if table.concat(new, ",") ~= table.concat(want.new, ",") or learn ~= #want.learn or review ~= #want.review then
            off = off + 1
            example = example or string.format("after %d answers: %d/%d/%d, not %d/%d/%d", done,
                #new, learn, review, #want.new, #want.learn, #want.review)
        end
    end
    -- Undo is replaying one answer less.
    local before = AnkiDeck.session(pack, case.now, function() return true end)
    AnkiDeck.replay(pack, { card = before[1] or pack.rows[1][1], rating = 1, at = tostring(case.now * 1000), snapshot = "s" })
    AnkiDeck.reset(pack)
    for index = 1, done do AnkiDeck.replay(pack, case.entries[index]) end
    if table.concat(before, ",") ~= table.concat((AnkiDeck.session(pack, case.now, function() return true end)), ",") then
        off, example = off + 1, example or "undo"
    end
end
check(days .. " days' cards as in Anki", days > 100 and off == 0, example)

if failures > 0 then print(failures .. " FAILED") os.exit(1) end
print("ALL OK")
