-- Anki's scheduling for a synced card, on the Kindle.
--
-- Between two syncs the Kindle needs to know when a card comes back. This
-- follows the rules of Anki's scheduler, FSRS or SM-2 with learning steps,
-- under the deck options the add-on sent. Anki enters the same answers itself
-- at the next sync, and its result replaces the one from here. The only
-- intended difference is the few percent Anki varies each interval by chance.
--
-- A card: kind (0 new, 1 learning, 2 review, 3 relearning), due (a day, 0
-- being the day of the sync; or epoch seconds in short steps), ivl, ease,
-- left (steps remaining), lapses, s and d (FSRS memory), seen (last answer,
-- epoch seconds, 0 when not known).
local Fsrs = require("fsrs")

local AnkiSchedule = {}

AnkiSchedule.NEW, AnkiSchedule.LEARNING, AnkiSchedule.REVIEW, AnkiSchedule.RELEARNING = 0, 1, 2, 3

local DAY = 86400
-- A due above this is a time, below it a day.
local FIRST_EPOCH_DUE = 1000000000

local function round(value) return math.floor(value + 0.5) end

function AnkiSchedule.is_time(due) return due >= FIRST_EPOCH_DUE end

-- Step number `index` (from 1), and the delays Again, Hard and Good lead to
-- with `left` steps remaining; nil when there is no such step.
local function step_index(steps, left)
    return math.min(math.max(#steps - left, 0), math.max(#steps - 1, 0)) + 1
end

local function whole_days_if_long(secs)
    return secs > DAY and round(secs / DAY) * DAY or secs
end

local function hard_delay(steps, left)
    local index = step_index(steps, left)
    local current = steps[index]
    if not current or index > 1 then return current end
    if steps[2] then return whole_days_if_long((current + steps[2]) / 2) end
    return whole_days_if_long(math.min(current * 1.5, current + DAY))
end

-- How far Anki may move an interval by chance.
local function spread(days)
    if days < 2.5 then return 0 end
    return 1 + 0.15 * (math.min(days, 7) - 2.5) + 0.1 * math.max(0, math.min(days, 20) - 7)
        + 0.05 * math.max(0, days - 20)
end

local function memory_after(card, options, clock)
    local fsrs = options.memory
    if not fsrs then
        fsrs = Fsrs:new(options.w, options.hard_weakens)
        options.memory = fsrs
    end
    local result = {}
    local s, d = card.s, card.d
    local known = card.kind ~= AnkiSchedule.NEW and s ~= nil and s > 0
    if not known and card.kind >= AnkiSchedule.REVIEW then
        s, d = fsrs:from_interval(card.ivl, (card.ease or 0) > 0 and card.ease or options.ease)
        known = true
    end
    local days = 0
    if card.kind ~= AnkiSchedule.NEW then
        if (card.seen or 0) > 0 then
            days = math.max(0, math.floor((clock.day_end - card.seen) / DAY))
        elseif card.kind == AnkiSchedule.REVIEW then
            days = math.max(0, card.ivl - (card.due - clock.day))
        end
    end
    for grade = 1, 4 do
        local item = {}
        if known then
            item.s, item.d = fsrs:next(s, d, grade, days)
        else
            item.s, item.d = fsrs:first(grade)
        end
        item.days = fsrs:interval(item.s, options.retention)
        result[grade] = item
    end
    return result
end

-- What each of the four answers would make of the card at `clock`: { now,
-- day, day_end } with day_end the end of that day. Each has kind, left, ivl,
-- ease, lapses, s, d, and secs (short steps) or days.
function AnkiSchedule.next(card, options, clock)
    local memory = options.fsrs and memory_after(card, options, clock)
    local ease = (card.ease or 0) > 0 and card.ease or options.ease
    local lapses = card.lapses or 0
    local results = {}

    local function finish(grade, item)
        item.lapses = item.lapses or lapses
        item.ease = item.ease or ease
        if memory then item.s, item.d = memory[grade].s, memory[grade].d end
        results[grade] = item
        return item
    end
    local function review(grade, days, least, extra)
        extra = extra or {}
        extra.kind, extra.left = AnkiSchedule.REVIEW, 0
        extra.days = math.max(1, math.min(options.max, math.max(round(days), least or 1)))
        extra.ivl = extra.days
        return finish(grade, extra)
    end
    local function learn(grade, kind, left, secs, extra)
        extra = extra or {}
        extra.kind, extra.left, extra.secs = kind, left, secs
        extra.ivl = extra.ivl or card.ivl or 0
        return finish(grade, extra)
    end
    -- FSRS without steps: an interval under half a day stays a short step.
    local function by_memory(grade, kind, steps, least, extra)
        local days = memory[grade].days
        if days < 0.5 and options.short_term and (#steps == 0 or options.short_with_steps) then
            extra = extra or {}
            if kind == AnkiSchedule.RELEARNING then extra.ivl = math.max(1, round(days)) end
            local rest = kind == AnkiSchedule.LEARNING and card.left or 0
            return learn(grade, kind, rest, math.max(1, math.floor(days * DAY)), extra)
        end
        return review(grade, days, least, extra)
    end

    if card.kind == AnkiSchedule.REVIEW then
        local ivl = math.max(1, card.ivl)
        local lapsed = { lapses = lapses + 1, ease = math.max(1.3, ease - 0.2) }
        lapsed.suspend = options.leech > 0 and options.leech_suspends and lapsed.lapses >= options.leech
            and (lapsed.lapses - options.leech) % math.max(1, math.ceil(options.leech / 2)) == 0
        local steps = options.relearn
        if memory then
            lapsed.ivl = math.max(1, math.min(options.max, round(memory[1].days)))
        else
            lapsed.ivl = math.min(options.max, math.max(round(card.ivl * options.lapse), options.min_lapse, 1))
        end
        if steps[1] then
            learn(1, AnkiSchedule.RELEARNING, #steps, steps[1], lapsed)
        elseif memory then
            by_memory(1, AnkiSchedule.RELEARNING, steps, 1, lapsed)
        else
            review(1, lapsed.ivl, 1, lapsed)
        end
        if memory then
            -- A longer interval grows by a day at least. Since Anki 26.08 one
            -- that is shorter by no more than its chance variation stays as it was.
            local function longer(days)
                if round(days) > ivl then return ivl + 1 end
                return options.keeps_interval and round(days + spread(days)) >= ivl and ivl or 0
            end
            local hard = review(2, memory[2].days, longer(memory[2].days), { ease = math.max(1.3, ease - 0.15) })
            local good = review(3, memory[3].days, math.max(longer(memory[3].days), hard.days + 1))
            review(4, memory[4].days, math.max(longer(memory[4].days), good.days + 1), { ease = ease + 0.15 })
            return results
        end
        -- A card answered ahead of time counts as answered on its day.
        local late = math.max(0, clock.day - card.due)
        local hard = review(2, ivl * options.hard * options.factor, options.hard > 1 and ivl + 1 or 0,
            { ease = math.max(1.3, ease - 0.15) })
        local good = review(3, (ivl + late / 2) * ease * options.factor, options.hard > 1 and hard.days + 1 or ivl + 1)
        review(4, (ivl + late) * ease * options.easy * options.factor, good.days + 1, { ease = ease + 0.15 })
        return results
    end

    -- New, learning, relearning: through the steps, then on to days.
    local again = card.kind == AnkiSchedule.RELEARNING
    local kind = again and AnkiSchedule.RELEARNING or AnkiSchedule.LEARNING
    local steps = again and options.relearn or options.learn
    local left = card.kind == AnkiSchedule.NEW and #steps or card.left or 0
    -- What a forgotten card starts from again once it is relearned.
    local function after_lapse()
        if memory then return math.max(1, math.min(options.max, round(memory[1].days))) end
        return math.min(options.max, math.max(round(card.ivl * options.lapse), options.min_lapse, 1))
    end
    local function through(grade, delay, days, remaining, extra)
        if delay then return learn(grade, kind, remaining, delay, extra) end
        if memory then return by_memory(grade, kind, steps, 1, extra) end
        return review(grade, days)
    end
    -- Without FSRS a relearned card goes back to the interval set when it was
    -- forgotten, whatever the longest interval is now.
    local after_good = again and math.max(1, card.ivl) or options.graduate
    through(1, steps[1], after_good, #steps, again and { ivl = after_lapse() } or nil)
    through(2, hard_delay(steps, left), after_good, left)
    through(3, steps[step_index(steps, left) + 1], after_good, #steps - step_index(steps, left))
    if memory then
        local good = math.max(1, round(memory[3].days))
        review(4, memory[4].days, good + 1)
    else
        review(4, again and after_good + 1 or options.easy_days)
    end
    return results
end

-- The card after an answer. The same table as `card` is not changed.
function AnkiSchedule.answer(card, grade, options, clock)
    local after = AnkiSchedule.next(card, options, clock)[grade]
    if after.secs then
        local rest = clock.day_end - clock.now
        if after.secs >= rest then
            after.due = clock.day + math.floor((after.secs - rest) / DAY) + 1
        else
            after.due = clock.now + after.secs
        end
    else
        after.due = clock.day + after.days
    end
    after.seen = clock.now
    return after
end

return AnkiSchedule
