-- Is what was typed the answer that was asked for? "m2" is how one types m²
-- and "fck" f with a lowered ck, but a+b/c is not (a + b)/c. When in doubt the
-- answer is no: the screen then says to look at the back.

-- Raised and lowered characters, and what one types for them.
local RAISED, LOWERED = {}, {}
for plain, forms in pairs({
    ["0"] = "⁰₀", ["1"] = "¹₁", ["2"] = "²₂", ["3"] = "³₃", ["4"] = "⁴₄", ["5"] = "⁵₅", ["6"] = "⁶₆",
    ["7"] = "⁷₇", ["8"] = "⁸₈", ["9"] = "⁹₉", ["+"] = "⁺₊", ["-"] = "⁻₋", ["="] = "⁼₌", ["("] = "⁽₍", [")"] = "⁾₎",
}) do
    local up, down = forms:match("^([\194-\244][\128-\191]*)(.*)$")
    RAISED[up], LOWERED[down] = plain, plain
end
RAISED["ⁿ"], RAISED["ⁱ"] = "n", "i"

local TypedAnswer = { RAISED = RAISED, LOWERED = LOWERED }

local NO_WORD = {}
for sign in ("×÷·√∑∏∫∬∮≤≥≠≈≡±∓→←↔⇒⇔∈∉⊂⊆∪∩∧∨⊕⊗∞，。；：、（）！？“”‘’…"):gmatch("[\194-\244][\128-\191]*") do
    NO_WORD[sign] = true
end

local function is_digit(char) return char ~= nil and char:find("^[%d.]") ~= nil end
-- A letter, a digit, or a character of another script.
local function is_word(char)
    return char ~= nil and (char:find("^[%w.]") ~= nil or char:byte() >= 0xC2 and not NO_WORD[char])
end

-- The characters without spaces. What is raised or lowered always reads
-- ^(…) or _(…), however it was written.
local function read(value)
    local chars, out = {}, {}
    for char in tostring(value or ""):lower():gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        table.insert(chars, char == "−" and "-" or char)
    end
    local index = 1
    local function group(sign, first, last, plain)
        table.insert(out, sign)
        table.insert(out, "(")
        for inner = first, last do table.insert(out, plain and plain[chars[inner]] or chars[inner]) end
        table.insert(out, ")")
        index = last + 1
    end
    while index <= #chars do
        local char = chars[index]
        local plain = RAISED[char] and RAISED or LOWERED[char] and LOWERED
        if plain then
            local last = index
            while plain[chars[last + 1]] do last = last + 1 end
            group(plain == RAISED and "^" or "_", index, last, plain)
        elseif char == "^" or char == "_" then
            local last = index
            if chars[index + 1] == "-" and is_word(chars[index + 2]) then last = index + 1 end
            while is_word(chars[last + 1]) do last = last + 1 end
            if last > index then
                group(char, index + 1, last)
            else
                table.insert(out, char)
                index = index + 1
            end
        else
            if not char:find("^%s") then table.insert(out, char) end
            index = index + 1
        end
    end
    return out
end

-- Where the bracket that opens at each place is closed.
local function pairs_of(chars)
    local open, closed = {}, {}
    for index, char in ipairs(chars) do
        if char == "(" then
            table.insert(open, index)
        elseif char == ")" and #open > 0 then
            closed[table.remove(open)] = index
        end
    end
    return closed
end

-- Whether everything from `first` to `last` is one word or number.
local function one_word(chars, first, last)
    for index = first, last do
        if not is_word(chars[index]) then return false end
    end
    return first <= last
end

-- Brackets that change nothing: around everything, twice around the same,
-- or around one word where leaving them out joins it to nothing else.
local function needless(chars, first, last)
    local before, after = chars[first - 1], chars[last + 1]
    if before == "^" or before == "_" then return false end
    if not before and not after or before == "(" and after == ")" then return true end
    if not one_word(chars, first + 1, last - 1) then return false end
    if is_digit(before) or before == ")" or is_digit(after) or after == "(" then return false end
    local small = last - first == 2
    if not small then
        small = true
        for index = first + 1, last - 1 do small = small and is_digit(chars[index]) end
    end
    if before == "/" or before == "÷" or before == "√" then return small and not is_word(after) end
    return small or not (after == "^" or after == "_" or after == "!" or after == "′" or after == "'")
end

local function simplified(chars)
    for _ = 1, 8 do
        local closed = pairs_of(chars)
        local dropped, any = {}, false
        for first = 1, #chars do
            local last = closed[first]
            -- One at a time where they touch: each decision looks at its neighbours.
            if last and needless(chars, first, last)
                and not (dropped[first - 1] or dropped[first + 1] or dropped[last - 1] or dropped[last + 1]) then
                dropped[first], dropped[last], any = true, true, true
            end
        end
        if not any then break end
        local kept = {}
        for index, char in ipairs(chars) do
            if not dropped[index] then table.insert(kept, char) end
        end
        chars = kept
    end
    return chars
end

-- Whether `typed` is `full`, or leaves out signs one need not type: x2 for x²,
-- but not 23 for 2³.
local function same(full, typed)
    local closed = pairs_of(full)
    local index, other = 1, 1
    while index <= #full do
        local char = full[index]
        if typed[other] == char then
            index, other = index + 1, other + 1
        else
            local last = (char == "^" or char == "_") and closed[index + 1]
            local before = full[index - 1]
            if not last or not is_word(before) or is_digit(before) or is_digit(full[last + 1])
                or not one_word(full, index + 2, last - 1) then return false end
            for inner = index + 2, last - 1 do
                if typed[other] ~= full[inner] then return false end
                other = other + 1
            end
            index = last + 1
        end
    end
    return other > #typed
end

function TypedAnswer.matches(expected, typed)
    expected, typed = simplified(read(expected)), simplified(read(typed))
    return same(expected, typed) or same(typed, expected)
end

return TypedAnswer
