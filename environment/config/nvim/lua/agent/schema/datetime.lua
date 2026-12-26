local datetime = {}

local SECONDS_PER_DAY = 86400
local MIN_SECONDS = -62135596800
local MAX_SECONDS = 253402300799

function datetime._is_leap_year(year)
  return year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0)
end

function datetime._count_days_in_month(year, month)
  local lengths = { 31, datetime._is_leap_year(year) and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

  return lengths[month]
end

function datetime._count_days_from_civil(year, month, day)
  year = month <= 2 and year - 1 or year

  local era = math.floor(year / 400)
  local year_of_era = year - era * 400
  local shifted = month > 2 and month - 3 or month + 9
  local day_of_year = math.floor((153 * shifted + 2) / 5) + day - 1
  local day_of_era = year_of_era * 365 + math.floor(year_of_era / 4) - math.floor(year_of_era / 100) + day_of_year

  return era * 146097 + day_of_era - 719468
end

function datetime._convert_days_to_civil(days)
  days = days + 719468

  local era = math.floor(days / 146097)
  local day_of_era = days - era * 146097
  local year_of_era = math.floor(
    (day_of_era - math.floor(day_of_era / 1460) + math.floor(day_of_era / 36524) - math.floor(day_of_era / 146096))
      / 365
  )
  local day_of_year = day_of_era - (365 * year_of_era + math.floor(year_of_era / 4) - math.floor(year_of_era / 100))
  local shifted = math.floor((5 * day_of_year + 2) / 153)
  local day = day_of_year - math.floor((153 * shifted + 2) / 5) + 1
  local month = shifted < 10 and shifted + 3 or shifted - 9
  local year = year_of_era + era * 400

  return { year = month <= 2 and year + 1 or year, month = month, day = day }
end

function datetime._parse_offset_minutes(zone)
  if zone == 'Z' then return 0 end

  local sign, hours, minutes = zone:match('^([+-])(%d%d):(%d%d)$')

  if not sign or tonumber(hours) > 23 or tonumber(minutes) > 59 then return nil end

  return (sign == '-' and -1 or 1) * (hours * 60 + minutes)
end

function datetime.parse(doc)
  if type(doc) ~= 'string' then return nil end

  local year, month, day, hour, minute, second, rest =
    doc:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(.*)$')

  if not year then return nil end

  local fraction, zone = rest:match('^%.(%d+)(.*)$')

  zone = fraction and zone or rest

  local offset = datetime._parse_offset_minutes(zone)

  year, month, day, hour, minute, second =
    tonumber(year), tonumber(month), tonumber(day), tonumber(hour), tonumber(minute), tonumber(second)

  if not offset or month < 1 or month > 12 or day < 1 or day > datetime._count_days_in_month(year, month) then
    return nil
  end

  if hour > 23 or minute > 59 or second > 59 then return nil end

  local seconds = datetime._count_days_from_civil(year, month, day) * SECONDS_PER_DAY
    + hour * 3600
    + minute * 60
    + second
  seconds = seconds - offset * 60

  if seconds < MIN_SECONDS or seconds > MAX_SECONDS then return nil end

  return { seconds = seconds, micro = tonumber(((fraction or '') .. '000000'):sub(1, 6)) }
end

function datetime.format(value)
  local days = math.floor(value.seconds / SECONDS_PER_DAY)
  local rest = value.seconds - days * SECONDS_PER_DAY
  local date = datetime._convert_days_to_civil(days)
  local year, month, day = date.year, date.month, date.day
  local text = string.format(
    '%04d-%02d-%02dT%02d:%02d:%02d',
    year,
    month,
    day,
    math.floor(rest / 3600),
    math.floor(rest % 3600 / 60),
    rest % 60
  )

  if value.micro ~= 0 then text = text .. string.format('.%06d', value.micro) end

  return text .. 'Z'
end

function datetime.is_instant(value)
  return type(value) == 'table' and value.seconds ~= nil
end

function datetime.get_now(env)
  local now = env.get_time()
  local seconds = math.floor(now)

  return { seconds = seconds, micro = math.floor((now - seconds) * 1000000) }
end

local UNIT_SECONDS = { W = 604800, D = 86400, H = 3600, M = 60, S = 1 }

function datetime.parse_duration(doc)
  if type(doc) ~= 'string' then return nil end

  local sign, body = doc:match('^([+-]?)P(.+)$')

  if not body then return nil end

  local date_part, time_part = body:match('^([^T]*)T?(.*)$')
  local total, matched = 0, false

  for amount, unit in date_part:gmatch('(%d+%.?%d*)([WD])') do
    total, matched = total + tonumber(amount) * UNIT_SECONDS[unit], true
  end

  for amount, unit in time_part:gmatch('(%d+%.?%d*)([HMS])') do
    total, matched = total + tonumber(amount) * UNIT_SECONDS[unit], true
  end

  local leftover = date_part:gsub('%d+%.?%d*[WD]', '') .. time_part:gsub('%d+%.?%d*[HMS]', '')

  if not matched or leftover ~= '' then return nil end

  return sign == '-' and -total or total
end

function datetime.format_duration(seconds)
  local magnitude = math.abs(seconds)
  local days = math.floor(magnitude / 86400)
  local rest = magnitude - days * 86400
  local hours = math.floor(rest / 3600)
  local minutes = math.floor(rest % 3600 / 60)
  local remainder = rest % 60
  local whole = math.floor(remainder)
  local micro = math.floor((remainder - whole) * 1000000 + 0.5)
  local time = ''

  if hours > 0 then time = time .. hours .. 'H' end

  if minutes > 0 then time = time .. minutes .. 'M' end

  if micro > 0 then
    time = time .. whole .. '.' .. string.format('%06d', micro):gsub('0+$', '') .. 'S'
  elseif whole > 0 then
    time = time .. whole .. 'S'
  end

  if days == 0 and time == '' then time = '0S' end

  return (seconds < 0 and '-' or '') .. 'P' .. (days > 0 and days .. 'D' or '') .. (time ~= '' and 'T' .. time or '')
end

return datetime
