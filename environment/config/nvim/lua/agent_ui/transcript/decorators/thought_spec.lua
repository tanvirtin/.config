local Tile = require('ui.pixel.Tile')
local Block = require('agent_ui.transcript.model.Block')
local decorators = require('agent_ui.transcript.decorators')

local eq = assert.are.same

local function make(lines, fields)
  local block = Block.make(Block.KIND.thought, lines, fields)

  block.start = 0
  block.finish = #lines + 1

  return block
end

local function concealed(marks)
  return vim.tbl_map(
    function(mark)
      return mark.row
    end,
    vim.tbl_filter(function(mark)
      return mark.opts.conceal_lines ~= nil
    end, marks)
  )
end

local function body_group(marks, row)
  local found = vim.tbl_filter(function(mark)
    return mark.row == row and mark.opts.hl_group ~= nil
  end, marks)

  return found[1] and found[1].opts.hl_group
end

local function inline(marks)
  return vim.tbl_filter(function(mark)
    return mark.opts.virt_text_pos == 'inline'
  end, marks)[1].opts.virt_text
end

local function tail(marks)
  local found = vim.tbl_filter(function(mark)
    return mark.opts.virt_text_pos == 'eol'
  end, marks)[1]
  local text = {}

  for _, chunk in ipairs(found.opts.virt_text) do
    text[#text + 1] = chunk[1]
  end

  return table.concat(text)
end

local function preview(marks)
  local found = vim.tbl_filter(function(mark)
    return mark.opts.virt_lines ~= nil
  end, marks)[1]

  if not found then return nil end

  return vim.tbl_map(function(line)
    return { line[1][1], line[1][2] }
  end, found.opts.virt_lines)
end

local SIX = { '> [!thought]', '> one', '> two', '> three', '> four', '> five', '> six' }

describe('agent_ui.transcript.decorators.thought:', function()
  local original

  before_each(function()
    original = Tile.available
    Tile.available = function()
      return false
    end
  end)

  after_each(function()
    Tile.available = original
  end)

  it('previews the newest rows of a pulsing thought at a fixed height, concealing the rest', function()
    local marks = decorators.decorate(make(SIX, { live = true, started = 0 }), { running = true, now = 0 })

    eq({ 1, 2, 3, 4, 5, 6 }, concealed(marks))
    eq({ { 'four', 'UiThoughtFade2' }, { 'five', 'UiThoughtFade1' }, { 'six', 'UiThought' } }, preview(marks))
  end)

  it('draws the preview as plain text, without the markdown markers', function()
    local tick = string.char(96)
    local marks = decorators.decorate(
      make({ '> [!thought]', '> one **bold** and ' .. tick .. 'code' .. tick }, { live = true }),
      { running = true, now = 0 }
    )

    eq({ { 'one bold and code', 'UiThought' } }, preview(marks))
  end)

  it('keeps a finished thought to its newest rows, concealing the rest', function()
    local marks = decorators.decorate(make(SIX, { started = 0, finished = 2000 }), { width = 80 })

    eq(' ▸', inline(marks)[2][1])
    eq({ 1, 2, 3, 4, 5, 6 }, concealed(marks))
    eq({ { 'four', 'UiThoughtFade2' }, { 'five', 'UiThoughtFade1' }, { 'six', 'UiThought' } }, preview(marks))
  end)

  it('previews a lone body row of a pulsing thought in the full thought colour', function()
    local marks = decorators.decorate(make({ '> [!thought]', '> only' }, { live = true }), { running = true, now = 0 })

    eq({ 1 }, concealed(marks))
    eq({ { 'only', 'UiThought' } }, preview(marks))
  end)

  it('fades in two rows when only two body rows exist, the newest in the full thought colour', function()
    local marks =
      decorators.decorate(make({ '> [!thought]', '> one', '> two' }, { live = true }), { running = true, now = 0 })

    eq({ 1, 2 }, concealed(marks))
    eq({ { 'one', 'UiThoughtFade1' }, { 'two', 'UiThought' } }, preview(marks))
  end)

  it('wraps a long pulsing thought so its preview keeps the same height', function()
    local line = string.rep('word ', 20):gsub(' $', '')
    local marks = decorators.decorate(
      make({ '> [!thought]', '> ' .. line }, { live = true, started = 0 }),
      { running = true, now = 0, width = 20 }
    )
    local rows = preview(marks)

    eq(3, #rows)
    eq('UiThoughtFade2', rows[1][2])
    eq('UiThoughtFade1', rows[2][2])
    eq('UiThought', rows[3][2])
    eq('word', rows[3][1]:sub(-4))

    for _, row in ipairs(rows) do
      assert.is_true(vim.fn.strdisplaywidth(row[1]) <= 19)
    end
  end)

  it('hides nothing of a revealed thought', function()
    local marks = decorators.decorate(
      make(SIX, { live = true, first_event = 7 }),
      { running = true, now = 0, revealed = { [7] = true } }
    )

    eq({}, concealed(marks))
    eq(nil, preview(marks))
    eq('UiThought', body_group(marks, 1))
  end)

  it('is labelled Thinking while it pulses and Thought once it is done', function()
    local live = decorators.decorate(make(SIX, { live = true, started = 0 }), { running = true, now = 0 })
    local done = decorators.decorate(make(SIX, { started = 0, finished = 2000 }), {})

    eq(
      'Thinking',
      table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
      end, inline(live)))
    )
    eq('Thought', inline(done)[1][1])
  end)

  it('says how long a finished thought took, before its gist', function()
    local done = decorators.decorate(make({ '> [!thought]', '> the idea' }, { started = 0, finished = 2000 }), {})

    eq('  for 2s · the idea', tail(done))
  end)

  it('shows only the elapsed time of a pulsing thought, with no gist', function()
    local live = decorators.decorate(make(SIX, { live = true, started = 0 }), { running = true, now = 4200 })

    eq('  4s', tail(live))
  end)

  it('conceals nothing and dims the whole body once it is revealed', function()
    local done =
      decorators.decorate(make(SIX, { started = 0, finished = 2000, first_event = 7 }), { revealed = { [7] = true } })

    eq(' ▾', inline(done)[2][1])
    eq({}, concealed(done))
    eq(nil, preview(done))
    eq('UiThought', body_group(done, 1))
  end)
end)
