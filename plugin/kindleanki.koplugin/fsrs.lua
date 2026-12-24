-- How well a card is remembered: FSRS-6, written from the published formulas
-- and default weights
-- (https://github.com/open-spaced-repetition/awesome-fsrs/wiki/The-Algorithm).
-- A card has a stability, the days until the chance of recalling it falls to
-- 90%, and a difficulty from 1 to 10. Grades: 1 Again, 2 Hard, 3 Good, 4 Easy.
local Fsrs = {}
Fsrs.__index = Fsrs

Fsrs.MAX_STABILITY = 36500

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

-- `weights` are w0 to w20, so weights[1] is w0. `hard_weakens`: a Hard on the
-- same day may lower the stability, as in Anki before 26.08.
function Fsrs:new(weights, hard_weakens)
    return setmetatable({ w = weights, forgetting = 0.9 ^ (-1 / weights[21]) - 1,
        never_weaker_from = hard_weakens and 3 or 2 }, self)
end

-- The chance of recalling a card of this stability after some days.
function Fsrs:retrievability(days, stability)
    return (1 + self.forgetting * days / stability) ^ -self.w[21]
end

-- Days until the chance of recall falls to `retention`.
function Fsrs:interval(stability, retention)
    return stability / self.forgetting * (retention ^ (-1 / self.w[21]) - 1)
end

function Fsrs:first(grade)
    local w = self.w
    return w[grade], clamp(w[5] - math.exp(w[6] * (grade - 1)) + 1, 1, 10)
end

function Fsrs:next_difficulty(difficulty, grade)
    local w = self.w
    local change = -w[7] * (grade - 3)
    local damped = difficulty + change * (10 - difficulty) / 9
    -- Not clamped here: the formula draws towards the unclamped value.
    local easy = w[5] - math.exp(w[6] * 3) + 1
    return clamp(w[8] * easy + (1 - w[8]) * damped, 1, 10)
end

function Fsrs:next_stability(stability, difficulty, grade, days)
    local w, value = self.w, nil
    if days < 1 then
        -- A second look on the same day.
        local growth = math.exp(w[18] * (grade - 3 + w[19])) * stability ^ -w[20]
        if grade >= self.never_weaker_from then growth = math.max(growth, 1) end
        value = stability * growth
    else
        local recall = self:retrievability(days, stability)
        if grade == 1 then
            value = w[12] * difficulty ^ -w[13] * ((stability + 1) ^ w[14] - 1)
                * math.exp(w[15] * (1 - recall))
            value = math.min(value, stability / math.exp(w[18] * w[19]))
        else
            value = stability * (1 + math.exp(w[9]) * (11 - difficulty) * stability ^ -w[10]
                * (math.exp(w[11] * (1 - recall)) - 1)
                * (grade == 2 and w[16] or 1) * (grade == 4 and w[17] or 1))
        end
    end
    return clamp(value, 0.001, Fsrs.MAX_STABILITY)
end

-- Stability and difficulty after an answer `days` days since the last one.
function Fsrs:next(stability, difficulty, grade, days)
    return self:next_stability(stability, difficulty, grade, days), self:next_difficulty(difficulty, grade)
end

-- For a card known only by its interval and the ease of older schedulers: the
-- interval is taken as the stability, and the difficulty is the one for which
-- both would make it `ease` times longer.
function Fsrs:from_interval(interval, ease)
    local w = self.w
    local stability = math.max(w[1], tonumber(interval) or 0)
    local growth = math.exp(w[9]) * stability ^ -w[10] * (math.exp(w[11] * 0.1) - 1)
    return stability, clamp(11 - (math.max(1.3, ease) - 1) / growth, 1, 10)
end

Fsrs.DEFAULT = Fsrs:new{
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194,
    0.001, 1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629,
    1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
}

return Fsrs
