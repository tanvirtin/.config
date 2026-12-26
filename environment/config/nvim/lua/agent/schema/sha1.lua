local bit = require('bit')

local sha1 = {}

local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot
local lshift, rshift, rol = bit.lshift, bit.rshift, bit.rol

function sha1._pad(message)
  local length = #message
  local padding = '\128' .. string.rep('\0', (55 - length) % 64)
  local high, low = math.floor(length * 8 / 4294967296), (length * 8) % 4294967296
  local tail = {}

  for _, word in ipairs({ high, low }) do
    for shift = 24, 0, -8 do
      tail[#tail + 1] = string.char(band(rshift(word, shift), 255))
    end
  end

  return message .. padding .. table.concat(tail)
end

function sha1._expand(block)
  local words = {}

  for index = 0, 15 do
    local a, b, c, d = block:byte(index * 4 + 1, index * 4 + 4)
    words[index] = bor(lshift(a, 24), lshift(b, 16), lshift(c, 8), d)
  end

  for index = 16, 79 do
    words[index] = rol(bxor(words[index - 3], words[index - 8], words[index - 14], words[index - 16]), 1)
  end

  return words
end

function sha1._calculate_round(index, b, c, d)
  if index < 20 then return { value = bor(band(b, c), band(bnot(b), d)), constant = 0x5A827999 } end
  if index < 40 then return { value = bxor(b, c, d), constant = 0x6ED9EBA1 } end
  if index < 60 then return { value = bor(band(b, c), band(b, d), band(c, d)), constant = 0x8F1BBCDC } end

  return { value = bxor(b, c, d), constant = 0xCA62C1D6 }
end

function sha1.hash(message)
  local padded = sha1._pad(message)
  local h0, h1, h2, h3, h4 = 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0

  for offset = 1, #padded, 64 do
    local words = sha1._expand(padded:sub(offset, offset + 63))
    local a, b, c, d, e = h0, h1, h2, h3, h4

    for index = 0, 79 do
      local round = sha1._calculate_round(index, b, c, d)
      local mixed, constant = round.value, round.constant
      local temp = rol(a, 5) + mixed + e + constant + words[index]

      a, b, c, d, e = temp, a, rol(b, 30), c, d
    end

    h0, h1, h2, h3, h4 = h0 + a, h1 + b, h2 + c, h3 + d, h4 + e
  end

  local out = {}

  for _, word in ipairs({ h0, h1, h2, h3, h4 }) do
    out[#out + 1] = bit.tohex(word)
  end

  return table.concat(out)
end

return sha1
