-- When a card of an imported pack comes back.
--
-- FSRS-6, written from the published formulas and default weights
-- (https://github.com/open-spaced-repetition/awesome-fsrs/wiki/The-Algorithm).
-- A card has a stability, the days until the chance of recalling it falls to
-- 90%, and a difficulty from 1 to 10. A forgotten card keeps part of its
-- stability, so it does not start from zero. Synced decks never come here:
-- Anki schedules those.
local Schedule = {}

Schedule.RATING_AGAIN = "again"
Schedule.RATING_HARD = "hard"
Schedule.RATING_GOOD = "good"
Schedule.RATING_EASY = "easy"
Schedule.MAX_INTERVAL_DAYS = 36500
Schedule.AGAIN_SECONDS = 10 * 60

local GRADES = { again = 1, hard = 2, good = 3, easy = 4 }

-- The default weights, w0 to w20 (so W[1] is w0).
local W = {
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194,
    0.001, 1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629,
    1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
}
local FORGETTING = 0.9 ^ (-1 / W[21]) - 1

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

-- The chance of recalling a card of this stability after some days.
function Schedule.retrievability(days, stability)
    return (1 + FORGETTING * days / stability) ^ -W[21]
end

local function first_difficulty(grade)
    return clamp(W[5] - math.exp(W[6] * (grade - 1)) + 1, 1, 10)
end

local function next_difficulty(difficulty, grade)
    local change = -W[7] * (grade - 3)
    local damped = difficulty + change * (10 - difficulty) / 9
    -- Not clamped here: the formula draws towards the unclamped value.
    local easy = W[5] - math.exp(W[6] * 3) + 1
    return clamp(W[8] * easy + (1 - W[8]) * damped, 1, 10)
end

local function next_stability(stability, difficulty, grade, days)
    local value
    if days < 1 then
        -- A second look on the same day.
        local growth = math.exp(W[18] * (grade - 3 + W[19])) * stability ^ -W[20]
        -- As in Anki: only Again makes it weaker.
        if grade >= 2 then growth = math.max(growth, 1) end
        value = stability * growth
    else
        local recall = Schedule.retrievability(days, stability)
        if grade == 1 then
            value = W[12] * difficulty ^ -W[13] * ((stability + 1) ^ W[14] - 1)
                * math.exp(W[15] * (1 - recall))
            value = math.min(value, stability / math.exp(W[18] * W[19]))
        else
            value = stability * (1 + math.exp(W[9]) * (11 - difficulty) * stability ^ -W[10]
                * (math.exp(W[11] * (1 - recall)) - 1)
                * (grade == 2 and W[16] or 1) * (grade == 4 and W[17] or 1))
        end
    end
    return clamp(value, 0.001, Schedule.MAX_INTERVAL_DAYS)
end

local function whole_days(stability)
    -- With 90% as the goal, the interval is the stability itself.
    return clamp(math.floor(stability + 0.5), 1, Schedule.MAX_INTERVAL_DAYS)
end

-- Seconds east of UTC for the device's time zone at `now` (0 when the
-- Kindle has no zone set). Both tables are read back as local time, so
-- their difference is the offset; copying isdst keeps DST out of it.
function Schedule.utc_offset(now)
    now = now or os.time()
    local local_fields = os.date("*t", now)
    local utc_fields = os.date("!*t", now)
    utc_fields.isdst = local_fields.isdst
    return os.difftime(os.time(local_fields), os.time(utc_fields))
end

-- Local civil day number since the Unix epoch. A UTC day index would
-- start the study day at 08:00 in China, so daily limits and due dates
-- follow the device's own midnight instead.
function Schedule.today(now)
    now = now or os.time()
    return math.floor((now + Schedule.utc_offset(now)) / 86400)
end

function Schedule.default_state()
    return {
        due = 0,
        due_at = nil,
        interval = 0,
        reps = 0,
        lapses = 0,
        last_rating = nil,
        reviewed_at = nil,
        extra = false,
        starred = false,
    }
end

function Schedule.is_new(state)
    return state and (tonumber(state.reps) or 0) == 0 and (tonumber(state.lapses) or 0) == 0
end

function Schedule.is_due(state, today, now)
    today = today or Schedule.today()
    now = now or os.time()
    if Schedule.is_new(state) then return false end
    local due_at = tonumber(state.due_at)
    if due_at and due_at > now then return false end
    return (tonumber(state.due) or 0) <= today
end

-- Stability and difficulty of a card already studied. Progress from before
-- 0.3 has only an interval: that interval is taken as the stability, and the
-- difficulty is the one for which the old rule (2.5 times longer, less after
-- each lapse) and this one agree.
local function memory_of(state)
    local stability, difficulty = tonumber(state.stability), tonumber(state.difficulty)
    if stability and difficulty and stability > 0 then
        return stability, clamp(difficulty, 1, 10)
    end
    stability = math.max(W[1], tonumber(state.interval) or 0)
    local ease = math.max(1.3, 2.5 - 0.2 * (tonumber(state.lapses) or 0))
    local growth = math.exp(W[9]) * stability ^ -W[10] * (math.exp(W[11] * 0.1) - 1)
    return stability, clamp(11 - (ease - 1) / growth, 1, 10)
end

local function days_since_review(state, today)
    local reviewed_at = tonumber(state.reviewed_at)
    if reviewed_at then return math.max(0, today - Schedule.today(reviewed_at)) end
    return math.max(0, (tonumber(state.interval) or 0) + today - (tonumber(state.due) or today))
end

local function next_memory(state, grade, today)
    if Schedule.is_new(state) then return W[grade], first_difficulty(grade) end
    local stability, difficulty = memory_of(state)
    return next_stability(stability, difficulty, grade, days_since_review(state, today)),
        next_difficulty(difficulty, grade)
end

-- Days until the card returns for each rating; 0 is later in this round.
-- Easier answers never come back sooner than harder ones.
function Schedule.preview_days(state, rating, today)
    if rating == Schedule.RATING_AGAIN or not GRADES[rating] then return 0 end
    today = today or Schedule.today()
    local days = 0
    for grade = 2, GRADES[rating] do
        local own = whole_days((next_memory(state, grade, today)))
        days = math.max(own, grade == 4 and days + 1 or days)
    end
    return math.min(days, Schedule.MAX_INTERVAL_DAYS)
end

function Schedule.apply(state, rating, today, as_extra, now)
    today = today or Schedule.today()
    now = now or os.time()
    state = state or Schedule.default_state()
    local grade = GRADES[rating]
    if not grade then return state end
    local days = Schedule.preview_days(state, rating, today)
    state.stability, state.difficulty = next_memory(state, grade, today)
    state.interval = days
    state.due = today + days
    if grade == 1 then
        state.lapses = math.min(65535, (tonumber(state.lapses) or 0) + 1)
        state.due_at = now + Schedule.AGAIN_SECONDS
    else
        state.reps = math.min(65535, (tonumber(state.reps) or 0) + 1)
        state.due_at = nil
    end
    state.last_rating = rating
    state.reviewed_at = now
    if as_extra then state.extra = true end
    return state
end

-- The same cards in another order, so that a card is known by its question
-- and not by the one before it. The order depends on the seed only.
function Schedule.shuffled(cards, seed)
    local result = {}
    for index, card in ipairs(cards) do result[index] = card end
    local value = (tonumber(seed) or 0) % 2147483646 + 1
    for index = #result, 2, -1 do
        value = value * 48271 % 2147483647
        local other = value % index + 1
        result[index], result[other] = result[other], result[index]
    end
    return result
end

return Schedule
