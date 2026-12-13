local datetime = require('agent.schema.datetime')

local eq = assert.are.same

local function parse_and_format(text)
  local value = datetime.parse(text)

  return value and datetime.format(value)
end

describe('agent.schema.datetime:', function()
  it('dumps every instant in utc', function()
    eq('2026-12-06T10:00:00Z', parse_and_format('2026-12-06T10:00:00Z'))
    eq('2026-12-06T04:30:00Z', parse_and_format('2026-12-06T10:00:00+05:30'))
    eq('2026-12-06T18:00:00Z', parse_and_format('2026-12-06T10:00:00-08:00'))
    eq('2026-12-06T10:00:00Z', parse_and_format('2026-12-06T10:00:00+00:00'))
  end)

  it('writes six digit microseconds only when there is a fraction', function()
    eq('2026-12-06T10:00:00.123456Z', parse_and_format('2026-12-06T10:00:00.123456Z'))
    eq('2026-12-06T10:00:00.500000Z', parse_and_format('2026-12-06T10:00:00.5+00:00'))
    eq('2026-12-06T10:00:00.123456Z', parse_and_format('2026-12-06T10:00:00.1234567Z'))
  end)

  it('keeps seconds and microseconds apart', function()
    eq({ seconds = 946684800, micro = 250000 }, datetime.parse('2000-01-01T00:00:00.25Z'))
  end)

  it('rejects dates without a time or a zone, lowercase markers and numbers', function()
    for _, text in ipairs({
      '2026-12-06',
      '2026-12-06T10:00:00',
      '2026-12-06 10:00:00Z',
      '2026-12-06t10:00:00Z',
      '2026-12-06T10:00:00z',
      '2026-12-06T10:00:00+0530',
      '2026-12-06T10:00',
      '1700000000',
      'not a date',
      '',
    }) do
      assert.is_nil(datetime.parse(text))
    end

    assert.is_nil(datetime.parse(123))
    assert.is_nil(datetime.parse(true))
  end)

  it('rejects impossible values', function()
    assert.is_nil(datetime.parse('2026-02-30T00:00:00Z'))
    assert.is_nil(datetime.parse('2026-12-06T25:00:00Z'))
    assert.is_nil(datetime.parse('2026-12-06T10:00:00+99:00'))
    assert.is_nil(datetime.parse('0000-01-01T00:00:00Z'))
  end)

  it('knows leap days', function()
    assert.is_not_nil(datetime.parse('2024-02-29T00:00:00Z'))
    assert.is_nil(datetime.parse('2026-02-29T00:00:00Z'))
  end)

  it('reads the injected clock', function()
    eq(
      { seconds = 946684800, micro = 0 },
      datetime.get_now({
        get_time = function()
          return 946684800
        end,
      })
    )
  end)

  it('parses iso durations and formats them back', function()
    eq(90.5, datetime.parse_duration('PT1M30.5S'))
    eq(93784, datetime.parse_duration('P1DT2H3M4S'))
    eq(-60, datetime.parse_duration('-PT1M'))
    eq(86400, datetime.parse_duration('P1D'))
    assert.is_nil(datetime.parse_duration(12))
    assert.is_nil(datetime.parse_duration('12'))
    assert.is_nil(datetime.parse_duration('P'))
    assert.is_nil(datetime.parse_duration('00:00:01'))
    eq('PT1M30.5S', datetime.format_duration(90.5))
    eq('P1DT2H3M4S', datetime.format_duration(93784))
    eq('P1D', datetime.format_duration(86400))
    eq('-PT5M', datetime.format_duration(-300))
    eq('PT0S', datetime.format_duration(0))
  end)
end)
