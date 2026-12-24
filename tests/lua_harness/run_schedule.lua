#!/usr/bin/env lua
-- Schedule.today() follows the device's local midnight, and cards come back
-- when Anki's own scheduler would bring them back.
--   TZ=<zone> lua run_schedule.lua <zone>
-- Exits 0 and prints ALL OK when every scenario passes.

io.stdout:setvbuf("line")

local zone = arg[1] or error("usage: TZ=<zone> run_schedule.lua <zone>")
local root = (arg[0] or ""):match("^(.*)/tests/lua_harness/[^/]+$") or "."
package.path = root .. "/plugin/kindleanki.koplugin/?.lua;" .. package.path
local Schedule = dofile(root .. "/plugin/kindleanki.koplugin/schedule.lua")

local failures = 0
local function check(name, ok)
    print((ok and "ok   " or "FAIL ") .. name)
    if not ok then failures = failures + 1 end
end

-- 2026-10-06 23:30:00 UTC.
local base = 1791329400
check("fixture timestamp is 23:30 UTC", os.date("!%Y-%m-%d %H:%M", base) == "2026-10-06 23:30")

if zone == "UTC" then
    check("UTC offset is zero", Schedule.utc_offset(base) == 0)
    check("UTC day matches the epoch day", Schedule.today(base) == math.floor(base / 86400))
elseif zone == "Asia/Shanghai" then
    check("Shanghai offset is +8h", Schedule.utc_offset(base) == 8 * 3600)
    -- 07:30 and 09:00 on 2026-10-07 in Beijing are the same study day...
    check("07:30 and 09:00 share a day", Schedule.today(base) == Schedule.today(base + 90 * 60))
    -- ...and 23:00 to 00:30 crosses into the next one.
    local evening = base + 15 * 3600 + 30 * 60 -- 23:00 Beijing
    check("23:00 and 00:30 are different days", Schedule.today(evening) + 1 == Schedule.today(evening + 90 * 60))
    check("Beijing day is one ahead of UTC at 07:30", Schedule.today(base) == math.floor(base / 86400) + 1)
elseif zone == "America/New_York" then
    check("New York offset is -4h in October (DST)", Schedule.utc_offset(base) == -4 * 3600)
    check("19:30 New York is still the UTC day", Schedule.today(base) == math.floor(base / 86400))
end

-- { seconds since the first answer, answer, stability, difficulty after it },
-- as recorded from Anki 26.11 with its default weights.
if zone == "UTC" then
    local recorded = {
        { { 0, "hard", 1.2931, 5.112 }, { 86400, "hard", 3.2495, 6.740 }, { 86460, "again", 1.0676, 8.914 }, { 87060, "hard", 1.0676, 9.264 },
          { 87120, "easy", 1.9215, 9.003 }, { 173520, "again", 0.4671, 9.658 }, { 259920, "good", 1.0958, 9.644 }, { 346320, "again", 0.3235, 9.868 },
          { 432720, "again", 0.1356, 9.942 } },
        { { 0, "easy", 8.2956, 1.000 }, { 3456000, "easy", 155.0210, 1.000 }, { 6912000, "good", 275.0005, 1.000 }, { 6912060, "easy", 343.4925, 1.000 },
          { 6912120, "good", 343.4925, 1.000 }, { 6998520, "hard", 345.2691, 4.011 }, { 7084920, "good", 347.3314, 4.002 }, { 10540920, "hard", 394.3417, 6.003 },
          { 10627320, "again", 5.0752, 8.671 } },
        { { 0, "hard", 1.2931, 5.112 }, { 3456000, "good", 19.7064, 5.102 }, { 6912000, "again", 2.1125, 8.375 }, { 6912600, "good", 2.1131, 8.362 },
          { 10368600, "good", 12.9961, 8.349 }, { 10627800, "good", 16.6431, 8.336 }, { 11491800, "hard", 22.7640, 8.881 }, { 11578200, "good", 23.7278, 8.867 },
          { 11664600, "again", 1.7358, 9.613 } },
        { { 0, "good", 2.3065, 2.118 }, { 259200, "good", 13.8270, 2.111 }, { 518400, "good", 26.0022, 2.104 }, { 518460, "again", 7.4504, 7.390 },
          { 604860, "again", 1.0186, 9.127 }, { 691260, "again", 0.3091, 9.698 }, { 777660, "good", 0.8514, 9.684 }, { 777720, "good", 0.9041, 9.670 },
          { 4233720, "good", 4.2642, 9.656 } },
        { { 0, "hard", 1.2931, 5.112 }, { 259200, "good", 8.0434, 5.102 }, { 3715200, "good", 53.7051, 5.092 }, { 3715260, "good", 53.7051, 5.082 },
          { 3974460, "good", 60.6640, 5.072 }, { 3974520, "again", 16.4396, 8.365 }, { 4060920, "good", 17.6946, 8.352 }, { 4924920, "hard", 23.7920, 8.891 },
          { 5788920, "easy", 38.9677, 8.506 } },
    }
    local start = 1768046400 -- 2026-01-10 12:00 UTC
    local worst = 0
    for _, answers in ipairs(recorded) do
        local state = Schedule.default_state()
        for _, answer in ipairs(answers) do
            local now = start + answer[1]
            Schedule.apply(state, answer[2], Schedule.today(now), false, now)
            worst = math.max(worst, math.abs(state.stability / answer[3] - 1), math.abs(state.difficulty / answer[4] - 1))
        end
    end
    check("memory follows Anki's within 0.5%", worst < 0.005)
end

do
    local today = Schedule.today(base)
    local function answered(ratings)
        local state, day = Schedule.default_state(), today
        for _, rating in ipairs(ratings) do
            Schedule.apply(state, rating, day, false, base + (day - today) * 86400)
            day = state.due
        end
        return state, day
    end
    local state, day = answered({ "good", "good", "good" })
    check("known cards wait longer each time", state.interval > 30 and state.reps == 3 and state.due_at == nil)
    local before = state.interval
    Schedule.apply(state, "again", day, false, base + (day - today) * 86400)
    check("a missed card is due again in ten minutes", state.due == day and state.interval == 0 and state.lapses == 1
        and state.due_at == base + (day - today) * 86400 + 600)
    local after = Schedule.preview_days(state, "good", day)
    check("and does not start over", after > 1 and after < before)

    -- Progress from before 0.3 has an interval and nothing else.
    local old = { interval = 133, due = today, reps = 5, lapses = 0 }
    check("old progress keeps its interval as the base", Schedule.preview_days(old, "good", today) > 266)
    check("a look at the buttons changes nothing", old.stability == nil)
    local late = { interval = 133, due = today - 60, reps = 5, lapses = 0 }
    check("a card remembered late has earned more", Schedule.preview_days(late, "good", today)
        > Schedule.preview_days(old, "good", today))
    local lapsed = { interval = 0, due = today, reps = 4, lapses = 2 }
    check("old missed cards start small", Schedule.preview_days(lapsed, "good", today) <= 2)

    local ordered = true
    for interval = 0, 400, 7 do
        for lapses = 0, 8, 4 do
            local card = { interval = interval, due = today, reps = 1, lapses = lapses }
            local hard, good, easy = Schedule.preview_days(card, "hard", today),
                Schedule.preview_days(card, "good", today), Schedule.preview_days(card, "easy", today)
            ordered = ordered and 1 <= hard and hard <= good and good < easy
        end
    end
    check("harder answers never wait longer", ordered)
    local huge = { interval = 36500, due = today, reps = 9, lapses = 0 }
    Schedule.apply(huge, "easy", today, false, base)
    check("a hundred years is the limit", huge.interval == 36500 and huge.stability <= 36500)
end

do
    local cards = {}
    for index = 1, 50 do cards[index] = index end
    local one, same, other = Schedule.shuffled(cards, 20000), Schedule.shuffled(cards, 20000), Schedule.shuffled(cards, 20001)
    local seen, differs, moved = {}, false, 0
    for index = 1, 50 do
        seen[one[index]] = true
        differs = differs or one[index] ~= other[index]
        if one[index] ~= index then moved = moved + 1 end
        if one[index] ~= same[index] then differs = nil break end
    end
    check("shuffling keeps every card, by the day", #seen == 50 and differs == true and moved > 30 and cards[1] == 1)
end

if failures > 0 then
    print(failures .. " FAILED")
    os.exit(1)
end
print("ALL OK")
