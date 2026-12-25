-- Pinyin on nine keys: from digits to Chinese words. No screen here, that is
-- ninekeyboard.lua. The words are in ninekey/words.txt, which
-- packaging/build_ninekey_words.py makes and describes.

local NineKey = {}
NineKey.__index = NineKey

NineKey.LETTERS = {
    ["2"] = "abc", ["3"] = "def", ["4"] = "ghi", ["5"] = "jkl",
    ["6"] = "mno", ["7"] = "pqrs", ["8"] = "tuv", ["9"] = "wxyz",
}
NineKey.MAX_DIGITS = 48
-- 混凝土 is hun'ning'tu; the longest word has four syllables of six letters.
local LONGEST = 24
-- Frequencies are counts out of about this many.
local TOTAL = math.log(95e6)
-- What one letter not typed yet costs a word, in the same logarithm.
local MISSING = 2.5

local DIGIT = {}
for digit, letters in pairs(NineKey.LETTERS) do
    for letter in letters:gmatch(".") do DIGIT[letter] = digit end
end

local SYLLABLES = [[
a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen ceng cha
chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo ci cong cou cu cuan cui
cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo e ei en eng er
fa fan fang fei fen feng fo fou fu ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo ha
hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong
jiu ju juan jue jun ka kai kan kang kao ke ken keng kong kou ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le
lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lue lun luo lv ma mai man mang mao me mei men meng
mi mian miao mie min ming miu mo mou mu na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong
nou nu nuan nue nuo nv o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao
qie qin qing qiong qiu qu quan que qun ran rang rao re ren reng ri rong rou ru ruan rui run ruo sa sai san sang sao se
sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su
suan sui sun suo ta tai tan tang tao te teng ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen
weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo yong you yu
yuan yue yun za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhen zheng zhi zhong zhou zhu zhua zhuai
zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo]]

local function digits_of(pinyin)
    return (pinyin:gsub("%A", ""):gsub("%a", DIGIT))
end

local syllables = {}
for syllable in SYLLABLES:gmatch("%a+") do
    table.insert(syllables, { text = syllable, code = digits_of(syllable) })
end

-- `data` is the text of words.txt.
function NineKey:new(data)
    return setmetatable({ data = data, found = {}, named = {} }, self)
end

-- ------------------------------------------------------------------
-- The word list
-- ------------------------------------------------------------------

-- Where the first line stands that does not come before `key`.
function NineKey:seek(key)
    local data = self.data
    local low, high = 1, #data + 1
    while low < high do
        local start = math.floor((low + high) / 2)
        -- Back to the beginning of the line in the middle.
        while start > low and data:byte(start - 1) ~= 10 do start = start - 1 end
        if data:sub(start, start + #key - 1) < key then
            low = (data:find("\n", start, true) or #data) + 1
        else
            high = start
        end
    end
    return low
end

-- The words from the line at `position` on, as long as their digits begin
-- with `key`.
function NineKey:read(position, key, longer_than)
    local words = {}
    while self.data:sub(position, position + #key - 1) == key do
        local stop = self.data:find("\n", position, true) or #self.data + 1
        local code, text, pinyin, weight = self.data:sub(position, stop - 1):match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t(%d+)")
        if code and #code > (longer_than or 0) then
            table.insert(words, {
                text = text, pinyin = pinyin,
                score = math.log(math.max(tonumber(weight), 0.5)) - TOTAL,
            })
        end
        position = stop + 1
    end
    return words
end

-- The words typed with exactly these digits, the most frequent first.
function NineKey:exact(digits)
    if not self.found[digits] then
        self.found[digits] = self:read(self:seek(digits .. "\t"), digits .. "\t")
    end
    return self.found[digits]
end

-- Words that go on after these digits.
function NineKey:longer(digits)
    if not self.named[digits] then
        local star = digits .. "*"
        local words = self:read(self:seek(star), star)
        if #words == 0 then words = self:read(self:seek(digits), digits, #digits) end
        for _, word in ipairs(words) do
            word.missing = #word.pinyin:gsub(" ", "") - #digits
        end
        self.named[digits] = words
    end
    return self.named[digits]
end

-- ------------------------------------------------------------------
-- What is being typed: { digits =, letters =, breaks = }. The reader can say
-- which letter a digit is (letters[3] = "n") and where a syllable ends
-- (breaks[2] = true: after the second digit; false: not there).
-- ------------------------------------------------------------------

local function fits(word, typed, from)
    if not next(typed.letters) and not next(typed.breaks) then return true end
    local at = from
    for index = 1, #word.pinyin do
        local letter = word.pinyin:sub(index, index)
        if at > #typed.digits then return true end
        if letter ~= " " then
            if typed.letters[at] and typed.letters[at] ~= letter then return false end
            local ends = word.pinyin:sub(index + 1, index + 1)
            ends = ends == " " or ends == ""
            if at < #typed.digits and typed.breaks[at] ~= nil and typed.breaks[at] ~= ends then return false end
            at = at + 1
        end
    end
    return true
end

local function first_fitting(words, typed, from)
    for _, word in ipairs(words) do
        if fits(word, typed, from) then return word end
    end
end

-- The likeliest longer word, given how much of it is missing.
local function best_longer(words, typed, from)
    local best, best_score
    for _, word in ipairs(words) do
        local score = word.score - MISSING * word.missing
        if (not best or score > best_score) and fits(word, typed, from) then
            best, best_score = word, score
        end
    end
    return best, best_score
end

-- The likeliest row of words for all digits, or for as many as make sense.
-- Returns its text, its pinyin and how many digits it covers.
function NineKey:sentence(typed)
    local digits = typed.digits
    local best = { [0] = { score = 0 } }
    for stop = 1, #digits do
        for start = math.max(1, stop - LONGEST + 1), stop do
            -- Not in the middle of a chosen syllable.
            local before = typed.breaks[start - 1] ~= false and best[start - 1]
            local word = before and first_fitting(self:exact(digits:sub(start, stop)), typed, start)
            if word and (not best[stop] or before.score + word.score > best[stop].score) then
                best[stop] = { score = before.score + word.score, word = word, from = start - 1 }
            end
        end
    end
    -- The last word may not be typed to its end.
    local covered = #digits
    for start = math.max(1, #digits - LONGEST + 1), #digits do
        local before = typed.breaks[start - 1] ~= false and best[start - 1]
        if before then
            local word, score = best_longer(self:longer(digits:sub(start)), typed, start)
            if word and (not best[covered] or before.score + score > best[covered].score) then
                best[covered] = { score = before.score + score, word = word, from = start - 1 }
            end
        end
    end
    while not best[covered] do covered = covered - 1 end
    local texts, pinyins, at = {}, {}, covered
    while at > 0 do
        table.insert(texts, 1, best[at].word.text)
        table.insert(pinyins, 1, best[at].word.pinyin)
        at = best[at].from
    end
    return table.concat(texts), table.concat(pinyins, " "), covered
end

-- The words to offer, the likeliest first: { text =, used = } with how many
-- digits each one takes. Whole sentence, words for all digits, then words for
-- the beginning, the longest first. Also returns the pinyin to show.
function NineKey:candidates(typed, limit)
    local digits, list, seen = typed.digits, {}, {}
    limit = limit or 200
    if digits == "" then return list, "" end
    local function offer(text, used)
        if text ~= "" and not seen[text] and #list < limit then
            seen[text] = true
            table.insert(list, { text = text, used = used })
        end
    end
    local text, pinyin, covered = self:sentence(typed)
    if covered == 0 then
        -- No syllable has these first digits. Take as many as a word begins with.
        for used = #digits, 1, -1 do
            local start = { digits = digits:sub(1, used), letters = typed.letters, breaks = {} }
            local words = self:longer(start.digits)
            local best = best_longer(words, start, 1)
            if best then
                offer(best.text, used)
                for _, word in ipairs(words) do
                    if fits(word, start, 1) then offer(word.text, used) end
                end
                return list, NineKey.shown_pinyin(typed, best.pinyin:gsub(" ", ""):sub(1, used), used)
            end
        end
    end
    offer(text, covered)
    local whole = {}
    for _, word in ipairs(self:exact(digits)) do
        if fits(word, typed, 1) then table.insert(whole, { text = word.text, score = word.score }) end
    end
    for _, word in ipairs(self:longer(digits)) do
        if fits(word, typed, 1) then
            table.insert(whole, { text = word.text, score = word.score - MISSING * word.missing })
        end
    end
    table.sort(whole, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.text < b.text
    end)
    for index = 1, math.min(#whole, 16) do offer(whole[index].text, #digits) end
    for used = math.min(#digits - 1, LONGEST), 1, -1 do
        for _, word in ipairs(self:exact(digits:sub(1, used))) do
            if fits(word, typed, 1) then offer(word.text, used) end
        end
    end
    for index = 17, #whole do offer(whole[index].text, #digits) end
    return list, NineKey.shown_pinyin(typed, pinyin, covered)
end

-- The pinyin of what is typed so far: "wo'xiang'w". Digits that make no
-- syllable stay the letters of their key.
function NineKey.shown_pinyin(typed, pinyin, covered)
    local shown, count = {}, 0
    for index = 1, #pinyin do
        local letter = pinyin:sub(index, index)
        if letter == " " then
            table.insert(shown, "'")
        elseif count < #typed.digits then
            count = count + 1
            table.insert(shown, letter)
        end
        if count == #typed.digits then break end
    end
    if covered < #typed.digits then
        table.insert(shown, "'")
        for at = covered + 1, #typed.digits do
            table.insert(shown, typed.letters[at] or NineKey.LETTERS[typed.digits:sub(at, at)]:sub(1, 1))
        end
    end
    return table.concat(shown)
end

-- The syllables the next digits can be, for the reader to choose one: what
-- comes after those chosen already. { text =, at =, letters = }
function NineKey:syllables(typed)
    local at = 1
    while typed.letters[at] do at = at + 1 end
    local rest, list = typed.digits:sub(at), {}
    if rest == "" then return list end
    for _, syllable in ipairs(syllables) do
        local length = math.min(#syllable.code, #rest)
        if syllable.code:sub(1, length) == rest:sub(1, length) then
            local whole = #syllable.code <= #rest
            local shown = syllable.text:sub(1, length)
            local fitting = true
            for index = 1, length - 1 do
                if typed.breaks[at + index - 1] then fitting = false end
            end
            if fitting then
                if whole then
                    local word = self:exact(syllable.code)
                    local score = -100
                    for _, entry in ipairs(word) do
                        if entry.pinyin == syllable.text then score = entry.score break end
                    end
                    table.insert(list, { text = shown, at = at, whole = true, score = score })
                else
                    table.insert(list, { text = shown, at = at, whole = false, score = -200 })
                end
            end
        end
    end
    -- Longer ones first: they explain more of what was typed.
    table.sort(list, function(a, b)
        if #a.text ~= #b.text then return #a.text > #b.text end
        if a.score ~= b.score then return a.score > b.score end
        return a.text < b.text
    end)
    local once, seen = {}, {}
    for _, syllable in ipairs(list) do
        if not seen[syllable.text] then
            seen[syllable.text] = true
            table.insert(once, syllable)
        end
    end
    return once
end

-- ------------------------------------------------------------------
-- Changing what is typed
-- ------------------------------------------------------------------

function NineKey.typed()
    return { digits = "", letters = {}, breaks = {} }
end

function NineKey.add(typed, digit)
    if #typed.digits >= NineKey.MAX_DIGITS then return end
    typed.digits = typed.digits .. digit
end

function NineKey.choose_syllable(typed, syllable)
    for index = 1, #syllable.text do
        local at = syllable.at + index - 1
        typed.letters[at] = syllable.text:sub(index, index)
        if index < #syllable.text then typed.breaks[at] = false end
    end
    if syllable.at > 1 then typed.breaks[syllable.at - 1] = true end
    if syllable.whole then typed.breaks[syllable.at + #syllable.text - 1] = true end
end

-- A syllable ends after what is typed so far.
function NineKey.break_here(typed)
    if typed.digits ~= "" then typed.breaks[#typed.digits] = true end
end

-- Takes back the break or the digit typed last.
function NineKey.back(typed)
    local last = #typed.digits
    if typed.breaks[last] and not typed.letters[last] then
        typed.breaks[last] = nil
        return
    end
    -- A chosen syllable is not chosen any more once it loses a letter.
    local at = last
    while at > 0 and typed.letters[at] do
        typed.letters[at], typed.breaks[at] = nil, nil
        at = at - 1
        if typed.breaks[at] then break end
    end
    typed.breaks[last] = nil
    typed.digits = typed.digits:sub(1, last - 1)
end

-- Drops the first `used` digits, once their word is chosen.
function NineKey.take(typed, used)
    local letters, breaks = {}, {}
    -- The rest of a syllable that was cut through is open again.
    local at = used
    while typed.breaks[at] == false do
        typed.letters[at + 1], typed.breaks[at] = nil, nil
        at = at + 1
    end
    for at = used + 1, #typed.digits do
        letters[at - used], breaks[at - used] = typed.letters[at], typed.breaks[at]
    end
    typed.digits, typed.letters, typed.breaks = typed.digits:sub(used + 1), letters, breaks
end

NineKey.digits_of = digits_of

return NineKey
