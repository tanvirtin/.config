local hl = require('ui.hl')
local motion = require('ui.motion')
local Buffer = require('core.editor.Buffer')
local settings = require('agent_ui.settings')
local Fades = require('agent_ui.transcript.effects.Fades')

local function fade_group(started, now)
  local progress = (now - started) / settings.transcript:get('fade_ms')
  local index = motion.steps(hl.FADE_STEPS - 1, motion.ease.out_cubic(progress))

  return 'UiFade' .. index
end

local eq = assert.are.same

describe('agent_ui.transcript.effects.Fades:', function()
  local buffer, fades

  before_each(function()
    buffer = Buffer():create(false, true)
    buffer:set_lines({ 'a', 'b', 'c', 'd' })
    fades = Fades(buffer)
  end)

  after_each(function()
    vim.api.nvim_buf_delete(buffer.bufnr, { force = true })
  end)

  local function details(overlay)
    return vim.tbl_filter(function(mark)
      return (mark[4].virt_text_pos == 'overlay') == (overlay == true)
    end, buffer:get_extmarks(Fades.NAMESPACE, 0, -1, { details = true }))
  end

  local function marks()
    return vim.tbl_map(function(mark)
      return { mark[2], mark[4].end_row, mark[4].hl_group }
    end, details())
  end

  local function spans()
    return vim.tbl_map(function(mark)
      return { mark[2], mark[3], mark[4].hl_group }
    end, details())
  end

  local function bounds()
    return vim.tbl_map(function(mark)
      return { mark[2], mark[3], mark[4].end_row, mark[4].end_col, mark[4].hl_group }
    end, details())
  end

  local function view_of(kind)
    return {
      document = {
        block_at = function()
          return { kind = kind }
        end,
      },
    }
  end

  it('starts new rows dimmed and eases them to full, then leaves them alone', function()
    eq(true, fades:touch(1, 2, 1000))
    eq(true, fades:step(1000))
    eq({ { 1, 3, 'UiFade1' } }, marks())

    fades:step(1100)

    local mid = tonumber(marks()[1][3]:match('%d+$'))

    assert.is_true(mid > 1)
    eq(false, fades:step(1200))
    eq({}, marks())
  end)

  it('does not fade a rewrite of the whole transcript', function()
    eq(false, fades:touch(0, 500, 0))
    eq(false, fades:step(0))
  end)

  it('keeps separate chunks fading on their own clocks', function()
    fades:touch(0, 0, 1000)
    fades:touch(2, 3, 1100)
    fades:step(1120)

    eq(2, #marks())
  end)

  it('fades each streamed row once, instead of restarting the fade on the rewritten tail', function()
    eq(true, fades:touch(1, 2, 1000))
    eq(true, fades:touch(2, 3, 1010))
    eq(false, fades:touch(1, 3, 1020))

    fades:step(1020)

    local rows = vim.tbl_map(function(mark)
      return mark[2]
    end, buffer:get_extmarks(Fades.NAMESPACE, 0, -1))

    eq({ 1, 3 }, rows)
  end)

  it('fades a thought toward its own dim colour, so streamed lines never flash brighter than the block', function()
    fades = Fades(buffer, view_of('thought'))

    eq(true, fades:touch(1, 2, 1000))
    fades:step(1000)

    eq({ { 1, 3, 'UiThoughtStream1' } }, marks())
  end)

  it('keeps plain message text free of overlays while it fades in', function()
    buffer:set_lines({ 'a', 'planning the next careful step', 'c', 'd' })

    fades:touch(1, 1, 1000)
    fades:step(1000)

    eq({}, details(true))
  end)

  it('dissolves only the text appended to a row that is already on screen', function()
    fades:remember(1, 1)

    buffer:set_lines({ 'a', 'bcd', 'c', 'd' })

    eq(1, fades:grown(1))
    eq(true, fades:touch(1, 1, 1000, nil, fades:grown(1)))

    fades:step(1000)

    eq({ { 1, 1, 'UiFade1' } }, spans())
  end)

  it('keeps a fading line at its current brightness when more text is appended', function()
    fades:touch(1, 1, 1000)
    fades:step(1060)

    buffer:set_lines({ 'a', 'bcd', 'c', 'd' })
    fades.seen[1] = 'b'

    eq(true, fades:touch(1, 1, 1060, nil, 1))
    fades:step(1060)

    eq({
      { 1, 0, 1, 1, fade_group(1000, 1060) },
      { 1, 1, 2, 0, 'UiFade1' },
    }, bounds())
    assert.is_true(fade_group(1000, 1060) ~= 'UiFade1')
  end)

  it('keeps an earlier suffix on its own clock when a later suffix starts', function()
    fades:touch(1, 1, 1000)

    buffer:set_lines({ 'a', 'bc', 'c', 'd' })
    fades.seen[1] = 'b'
    fades:touch(1, 1, 1030, nil, 1)

    buffer:set_lines({ 'a', 'bcd', 'c', 'd' })
    fades.seen[1] = 'bc'
    fades:touch(1, 1, 1090, nil, 2)
    fades:step(1090)

    eq({
      { 1, 0, fade_group(1000, 1090) },
      { 1, 1, fade_group(1030, 1090) },
      { 1, 2, 'UiFade1' },
    }, spans())
    assert.is_true(fade_group(1030, 1090) ~= 'UiFade1')
  end)

  it('does not restart a fade below the line that grew', function()
    fades:touch(1, 2, 1000)
    fades:step(1060)

    buffer:set_lines({ 'a', 'bcd', 'c', 'd' })

    fades:touch(1, 2, 1060, nil, 1)
    fades:step(1060)

    eq(
      { { 2, 3, fade_group(1000, 1060) } },
      vim.tbl_filter(function(mark)
        return mark[1] == 2
      end, marks())
    )
    eq(fade_group(1000, 1060), spans()[1][3])
    eq('UiFade1', spans()[2][3])
  end)

  it('keeps the live prefix when many suffixes arrive inside one dissolve', function()
    fades:touch(1, 1, 1000)

    local line = 'b'

    for _ = 1, 12 do
      line = line .. 'x'
      buffer:set_lines({ 'a', line, 'c', 'd' })
      fades.seen[1] = line:sub(1, -2)
      fades:touch(1, 1, 1000, nil, #line - 1)
    end

    fades:step(1000)

    eq(0, spans()[1][2])
    eq(fade_group(1000, 1000), spans()[1][3])
    assert.is_true(#spans() > 8)
  end)

  it('leaves a row alone when it was rewritten rather than appended to', function()
    fades:remember(1, 1)

    buffer:set_lines({ 'a', 'zzz', 'c', 'd' })

    assert.is_nil(fades:grown(1))
  end)
end)
