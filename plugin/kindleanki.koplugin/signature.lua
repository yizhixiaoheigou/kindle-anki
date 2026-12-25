-- Whether a text was signed with the release key. Updates come over mirrors run
-- by strangers, and KOReader does not check whom a secure connection leads to,
-- so nothing is installed that does not carry this signature.
--
-- RSA with SHA-256 (PKCS #1 v1.5), as `openssl dgst -sha256 -sign` makes it.
-- Only the public half is here, and it is written out in Lua: which OpenSSL
-- KOReader has changes with its version. packaging/sign_release.py signs.
local Signature = {}

-- Big numbers are lists of 24-bit pieces, lowest first: products and their
-- carries stay below 2^53, exact in every Lua.
local BASE = 2 ^ 24
local floor = math.floor

local function from_hex(hex, pieces)
    local number = {}
    for index = 1, pieces do
        local to = #hex - (index - 1) * 6
        number[index] = to >= 1 and tonumber(hex:sub(math.max(1, to - 5), to), 16) or 0
    end
    return number
end

local function to_hex(number)
    local parts = {}
    for index = #number, 1, -1 do table.insert(parts, string.format("%06x", number[index])) end
    return table.concat(parts)
end

local function not_below(a, b)
    for index = #b, 1, -1 do
        if a[index] ~= b[index] then return a[index] > b[index] end
    end
    return true
end

local function subtract(a, b)
    local borrow = 0
    for index = 1, #b do
        local value = a[index] - b[index] - borrow
        borrow = value < 0 and 1 or 0
        a[index] = value + borrow * BASE
    end
end

-- a * b / BASE^#n modulo n (Montgomery).
local function multiply(a, b, n, inverse)
    local size, sum = #n, {}
    for index = 1, size + 2 do sum[index] = 0 end
    for i = 1, size do
        local carry, digit = 0, a[i]
        for j = 1, size do
            local value = sum[j] + digit * b[j] + carry
            carry = floor(value / BASE)
            sum[j] = value - carry * BASE
        end
        local top = sum[size + 1] + carry
        sum[size + 1], sum[size + 2] = top % BASE, sum[size + 2] + floor(top / BASE)
        local factor = (sum[1] * inverse) % BASE
        carry = floor((sum[1] + factor * n[1]) / BASE)
        for j = 2, size do
            local value = sum[j] + factor * n[j] + carry
            carry = floor(value / BASE)
            sum[j - 1] = value - carry * BASE
        end
        top = sum[size + 1] + carry
        sum[size], sum[size + 1], sum[size + 2] = top % BASE, sum[size + 2] + floor(top / BASE), 0
    end
    local over = sum[size + 1] > 0
    sum[size + 1], sum[size + 2] = nil, nil
    if over or not_below(sum, n) then subtract(sum, n) end
    return sum
end

-- signature ^ 65537 modulo the key.
local function open(signature, modulus)
    local size = math.ceil(#modulus / 6)
    local n, s = from_hex(modulus, size), from_hex(signature, size)
    if n[1] % 2 == 0 or not_below(s, n) then return nil end
    -- -1 / n modulo BASE.
    local inverse = 1
    for _ = 1, 5 do inverse = (inverse * ((2 - (n[1] * inverse) % BASE) % BASE)) % BASE end
    inverse = BASE - inverse
    -- BASE^(2 * size) modulo n, by doubling 1.
    local square = {}
    for index = 1, size do square[index] = index == 1 and 1 or 0 end
    for _ = 1, 48 * size do
        local carry = 0
        for index = 1, size do
            local value = square[index] * 2 + carry
            carry = value >= BASE and 1 or 0
            square[index] = value - carry * BASE
        end
        if carry == 1 or not_below(square, n) then subtract(square, n) end
    end
    local base = multiply(s, square, n, inverse)
    local power = base
    for _ = 1, 16 do power = multiply(power, power, n, inverse) end
    power = multiply(power, base, n, inverse)
    local one = {}
    for index = 1, size do one[index] = index == 1 and 1 or 0 end
    return to_hex(multiply(power, one, n, inverse))
end

local SHA256_HEADER = "3031300d060960864801650304020105000420"

-- `digest` is the text's SHA-256, `signature` and `modulus` (the public key)
-- are hexadecimal, too.
function Signature.fits(digest, signature, modulus)
    if type(signature) ~= "string" or type(modulus) ~= "string" or type(digest) ~= "string" then return false end
    if #modulus < 512 or #modulus ~= #signature or signature:find("%X") or modulus:find("%X") or #digest ~= 64 then
        return false
    end
    local opened = open(signature:lower(), modulus:lower())
    if not opened then return false end
    local tail = "00" .. SHA256_HEADER .. digest:lower()
    -- Compared as a whole: nothing in between may differ.
    local expected = "0001" .. string.rep("ff", #modulus / 2 - 2 - #tail / 2) .. tail
    return opened == string.rep("0", #opened - #expected) .. expected
end

return Signature
