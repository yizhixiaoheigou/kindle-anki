-- A whole Anki deck on the Kindle: what to study today, and what an answer
-- does to a card, between two syncs.
--
-- The add-on sends the state of every card as rows, and the options of each
-- subdeck as groups. Nothing here changes them. What was answered since is
-- replayed from the outbox on top, so there is no second copy to go stale,
-- and undo is replaying one answer less.
--
-- The rules for daily limits, buried siblings and the order of a day follow
-- Anki's scheduler. Day 0 is the study day of the sync.
local AnkiSchedule = require("ankischedule")

local AnkiDeck = {}

local DAY = 86400
local NEW, REVIEW = AnkiSchedule.NEW, AnkiSchedule.REVIEW
-- In the order Anki collects them for a day.
local SHORT, DAILY, DUE, UNSEEN = 1, 2, 3, 4

-- `deck` is the decoded deck file. False when it is not usable.
function AnkiDeck.prepare(pack, deck)
    if type(deck.fields) ~= "table" or type(deck.groups) ~= "table" or not deck.groups[1] then return false end
    pack.columns = {}
    for index, name in ipairs(deck.fields) do pack.columns[name] = index end
    for _, name in ipairs({ "id", "v", "kind", "due", "ivl", "s", "d", "ease", "left", "lapses",
            "seen", "base", "note", "group", "held" }) do
        if not pack.columns[name] then return false end
    end
    pack.rows, pack.groups, pack.media = deck.cards, deck.groups, tostring(deck.media or "0")
    pack.new_ignores_reviews = deck.new_ignores_reviews == true
    pack.learn_ahead = tonumber(deck.learn_ahead) or 1200
    pack.new_mix = tonumber(deck.new_mix) or 0
    pack.index = {}
    local id = pack.columns.id
    for index, row in ipairs(pack.rows) do pack.index[row[id]] = index end
    AnkiDeck.reset(pack)
    return true
end

function AnkiDeck.reset(pack)
    pack.states, pack.days = {}, {}
end

function AnkiDeck.clock(pack, now)
    local day = now < pack.day_end and 0 or 1 + math.floor((now - pack.day_end) / DAY)
    return { now = now, day = day, day_end = pack.day_end + day * DAY }
end

local function row_state(pack, row)
    local at = pack.columns
    return {
        kind = row[at.kind], due = row[at.due], ivl = row[at.ivl], s = row[at.s], d = row[at.d],
        ease = row[at.ease], left = row[at.left], lapses = row[at.lapses], seen = row[at.seen],
    }
end

local function queue_of(kind, due)
    if kind == NEW then return UNSEEN end
    if AnkiSchedule.is_time(due) then return SHORT end
    return kind == REVIEW and DUE or DAILY
end

local function group_of(pack, row)
    return pack.groups[row[pack.columns.group] + 1] or pack.groups[1]
end

-- What was done on one study day: cards counted against the limits, by
-- group, and the notes whose other cards wait until the next day.
local function day_record(pack, day)
    local record = pack.days[day]
    if not record then
        record = { new = {}, review = {}, buried = {} }
        pack.days[day] = record
    end
    return record
end

local function bury(buried, note, options, queue)
    -- An answer hides siblings only from the piles Anki collects after its own.
    local entry = buried[note] or {}
    buried[note] = entry
    entry[UNSEEN] = entry[UNSEEN] or options.bury_new
    entry[DUE] = entry[DUE] or options.bury_review and queue <= DUE
    entry[DAILY] = entry[DAILY] or options.bury_learning and queue <= DAILY
end

local function count(counts, group)
    counts[group] = (counts[group] or 0) + 1
end

-- The daily limits an answer to this card counts against, as the outbox keeps
-- them: another deck on the Kindle may lie below the same parent.
function AnkiDeck.spends(pack, id)
    local row = pack.rows[pack.index[id]]
    local state = pack.states[id] or row_state(pack, row)
    local queue = queue_of(state.kind, state.due)
    if state.gone or queue == SHORT then return nil end
    local decks, group = {}, group_of(pack, row)
    while group do
        if group.deck then table.insert(decks, group.deck) end
        group = group.parent >= 0 and pack.groups[group.parent + 1] or nil
    end
    return decks[1] and { kind = queue == UNSEEN and "new" or "review", decks = decks } or nil
end

-- An answer to a card of another deck.
local function replay_elsewhere(pack, entry)
    local spent = entry.spent
    if entry.snapshot ~= pack.snapshot or type(spent) ~= "table" or type(spent.decks) ~= "table" then return end
    local day = AnkiDeck.clock(pack, math.floor(tonumber(entry.at) / 1000)).day
    local counts = spent.kind == "new" and day_record(pack, day).new or day_record(pack, day).review
    for _, deck in ipairs(spent.decks) do
        for index, group in ipairs(pack.groups) do
            if group.deck == deck then count(counts, index - 1) end
        end
    end
end

-- Take one outbox entry into account. Returns the card's new state.
function AnkiDeck.replay(pack, entry)
    local id = tostring(entry.card)
    local index = pack.index[id]
    if not index then return replay_elsewhere(pack, entry) end
    if entry.snapshot ~= pack.snapshot then
        -- Answered before the last sync, but Anki could not take it yet. It
        -- is sent again; showing the card now would count it twice.
        pack.states[id] = { gone = true }
        return pack.states[id]
    end
    local row = pack.rows[index]
    local before = pack.states[id] or row_state(pack, row)
    if entry.action or before.gone then
        pack.states[id] = { gone = true }
        return pack.states[id]
    end
    local clock = AnkiDeck.clock(pack, math.floor(tonumber(entry.at) / 1000))
    local options = group_of(pack, row)
    local queue = queue_of(before.kind, before.due)
    local after = AnkiSchedule.answer(before, tonumber(entry.rating), options, clock)
    after.gone = after.suspend or nil
    local record = day_record(pack, clock.day)
    if queue ~= SHORT then
        local counts = queue == UNSEEN and record.new or record.review
        local group = row[pack.columns.group]
        while group and group >= 0 do
            count(counts, group)
            group = pack.groups[group + 1] and pack.groups[group + 1].parent
        end
    end
    bury(record.buried, row[pack.columns.note], options, queue)
    record.buried[row[pack.columns.note]][id] = true
    pack.states[id] = after
    return after
end

-- The four answers' effects on a card now.
function AnkiDeck.answers(pack, id, now)
    local row = pack.rows[pack.index[id]]
    local state = pack.states[id] or row_state(pack, row)
    if state.gone then return nil end
    return AnkiSchedule.next(state, group_of(pack, row), AnkiDeck.clock(pack, now))
end

-- What each group may still show today; a subdeck never more than its parents.
local function limits_for(pack, day)
    local record = pack.days[day] or { new = {}, review = {} }
    local left = {}
    for index, options in ipairs(pack.groups) do
        local group = index - 1
        local today = day == 0
        local new_done = (today and options.new_done or 0) + (record.new[group] or 0)
        local review = (today and options.review_limit_today or options.review_limit)
            - (today and options.review_done or 0) - (record.review[group] or 0)
        local new = (today and options.new_limit_today or options.new_limit) - new_done
        if not pack.new_ignores_reviews then review = review - new_done end
        left[group] = { new = new, review = review, parent = options.parent }
    end
    return left
end

-- Whether the limits leave room for one more card of this group.
local function has_room(left, group, kind)
    while group and left[group] do
        if left[group][kind] <= 0 then return false end
        group = left[group].parent
    end
    return true
end

local function take(left, group, kind)
    while group and left[group] do
        left[group][kind] = left[group][kind] - 1
        group = left[group].parent
    end
end

-- A fixed order for a day that does not follow the order of the ids.
local function shuffle_key(id, day)
    local value = day * 7919 + 17
    for position = math.max(1, #id - 8), #id do
        value = (value * 131 + id:byte(position)) % 1000003
    end
    return (value * 7927 + 104729) % 1000003
end

-- The new cards spread evenly among the others, or before or after them.
local function mixed(reviews, new, mix)
    local result = {}
    local function add(list) for _, item in ipairs(list) do table.insert(result, item) end end
    if mix == 2 then add(new) add(reviews) return result end
    if mix == 1 then add(reviews) add(new) return result end
    local next_review, next_new = 1, 1
    local step = (#reviews + 1) / (#new + 1)
    while next_review <= #reviews or next_new <= #new do
        if next_new <= #new and (next_review > #reviews or next_review > step * next_new) then
            table.insert(result, new[next_new])
            next_new = next_new + 1
        else
            table.insert(result, reviews[next_review])
            next_review = next_review + 1
        end
    end
    return result
end

-- The ids to study now, in order. `usable(row)` says whether a card can be
-- shown; nil that its text is still to come. Also returns how many more come
-- back later today, when the first of them does, how many lack their text, and how
-- many of the ids are new cards.
function AnkiDeck.session(pack, now, usable)
    local clock = AnkiDeck.clock(pack, now)
    local at, states, day = pack.columns, pack.states, clock.day
    local buried = (pack.days[day] or { buried = {} }).buried
    local piles = { {}, {}, {}, {} }
    local later, first_later, lacking = 0, nil, 0
    for _, row in ipairs(pack.rows) do
        local id = row[at.id]
        local state = states[id]
        local kind, due = row[at.kind], row[at.due]
        if state then kind, due = state.kind, state.due end
        local hidden = state and state.gone or not state and day == 0 and row[at.held] == 1
        if not hidden and (kind == NEW or due <= day or AnkiSchedule.is_time(due) and due < clock.day_end) then
            local queue = queue_of(kind, due)
            local siblings = buried[row[at.note]]
            if not (siblings and siblings[queue] and not siblings[id]) then
                local shown = usable(row)
                if shown ~= false then
                    table.insert(piles[queue], { id = id, due = due, row = row, lacking = shown == nil })
                end
            end
        end
    end
    local function by_due(left, right)
        if left.due ~= right.due then return left.due < right.due end
        left.key = left.key or shuffle_key(left.id, day)
        right.key = right.key or shuffle_key(right.id, day)
        if left.key ~= right.key then return left.key < right.key end
        return left.id < right.id
    end
    for queue = SHORT, DUE do table.sort(piles[queue], by_due) end

    local left = limits_for(pack, day)
    local seen = {}
    local function gather(queue, kind)
        local taken = {}
        for _, item in ipairs(piles[queue]) do
            local note, group = item.row[at.note], item.row[at.group]
            if not kind or has_room(left, group, kind) then
                local hidden = seen[note] and seen[note][queue]
                bury(seen, note, group_of(pack, item.row), SHORT)
                if not hidden then
                    if kind then take(left, group, kind) end
                    table.insert(taken, item)
                end
            end
        end
        return taken
    end
    local short, daily = gather(SHORT), gather(DAILY, "review")
    local due = gather(DUE, "review")
    if not pack.new_ignores_reviews then
        for _, rest in pairs(left) do rest.new = math.min(rest.new, rest.review) end
    end
    local unseen = gather(UNSEEN, "new")
    for _, item in ipairs(due) do table.insert(daily, item) end
    local new = 0
    for _, item in ipairs(unseen) do if not item.lacking then new = new + 1 end end
    -- A card without its text still has its place in today's limits: it is
    -- fetched by the next sync, and no other card should come instead.
    local ids, ahead = {}, {}
    local function add(list, item)
        if item.lacking then lacking = lacking + 1 else table.insert(list, item.id) end
    end
    for _, item in ipairs(short) do
        if item.due > now + pack.learn_ahead then
            later = later + 1
            first_later = first_later or item.due
        else
            add(item.due <= now and ids or ahead, item)
        end
    end
    for _, item in ipairs(mixed(daily, unseen, pack.new_mix)) do add(ids, item) end
    for _, id in ipairs(ahead) do table.insert(ids, id) end
    return ids, { later = later, first_later = first_later, lacking = lacking, new = new }
end

-- In how many days, from the study day of the sync, a card is first needed.
function AnkiDeck.needed(pack, index, new_before)
    local row, at = pack.rows[index], pack.columns
    local kind, due = row[at.kind], row[at.due]
    if kind == NEW then
        return math.floor(new_before / math.max(1, pack.groups[1].new_limit))
    end
    return AnkiSchedule.is_time(due) and 0 or due
end

return AnkiDeck
