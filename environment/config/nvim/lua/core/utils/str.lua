local str = {}

str.split = vim.split
str.trim = vim.trim
str.starts_with = vim.startswith
str.ends_with = vim.endswith
str.escape_pattern = vim.pesc
str.encode_base64 = vim.base64.encode
str.decode_base64 = vim.base64.decode

function str.length(s)
  local _, count = string.gsub(s, '[^\128-\193]', '')

  return count
end

function str.shorten(s, limit)
  if #s > limit then
    s = s:sub(1, limit - 3)
    s = s .. '...'
  end

  return s
end

function str.concat(existing_text, new_text)
  local top_range = #existing_text
  local end_range = top_range + #new_text
  local text = existing_text .. new_text

  return { text = text, range = {
    top = top_range,
    bot = end_range,
  } }
end

function str.strip(given_string, substring)
  if substring == '' then return given_string end

  return (given_string:gsub(vim.pesc(substring), '', 1))
end

function str.clean_utf8(text)
  if type(text) ~= 'string' or not text:find('[%z\128-\255]') then return text end

  local out = {}
  local i, len = 1, #text

  while i <= len do
    local b1 = text:byte(i)
    if b1 > 0 and b1 < 128 then
      local next_special = text:find('[%z\128-\255]', i + 1) or (len + 1)
      out[#out + 1] = text:sub(i, next_special - 1)
      i = next_special
    elseif b1 >= 194 and b1 <= 223 then
      local b2 = text:byte(i + 1)
      if b2 and b2 >= 128 and b2 <= 191 then
        out[#out + 1] = text:sub(i, i + 1)
        i = i + 2
      else
        out[#out + 1] = '\239\191\189'
        i = i + 1
      end
    elseif b1 >= 224 and b1 <= 239 then
      local b2, b3 = text:byte(i + 1, i + 2)
      local valid_b2 = b2
        and (
          (b1 == 224 and b2 >= 160 and b2 <= 191)
          or (b1 == 237 and b2 >= 128 and b2 <= 159)
          or (b1 ~= 224 and b1 ~= 237 and b2 >= 128 and b2 <= 191)
        )
      if valid_b2 and b3 and b3 >= 128 and b3 <= 191 then
        out[#out + 1] = text:sub(i, i + 2)
        i = i + 3
      else
        out[#out + 1] = '\239\191\189'
        i = i + 1
      end
    elseif b1 >= 240 and b1 <= 244 then
      local b2, b3, b4 = text:byte(i + 1, i + 3)
      local valid_b2 = b2
        and (
          (b1 == 240 and b2 >= 144 and b2 <= 191)
          or (b1 == 244 and b2 >= 128 and b2 <= 143)
          or (b1 > 240 and b1 < 244 and b2 >= 128 and b2 <= 191)
        )
      if valid_b2 and b3 and b3 >= 128 and b3 <= 191 and b4 and b4 >= 128 and b4 <= 191 then
        out[#out + 1] = text:sub(i, i + 3)
        i = i + 4
      else
        out[#out + 1] = '\239\191\189'
        i = i + 1
      end
    else
      out[#out + 1] = '\239\191\189'
      i = i + 1
    end
  end

  return table.concat(out)
end

return str
