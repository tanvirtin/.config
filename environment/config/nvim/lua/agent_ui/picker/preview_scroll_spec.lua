local object = require('core.utils.object')
local hub = require('agent_ui.session.hub')
local surfaces = require('surfaces')
local Tile = require('ui.pixel.Tile')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')
local graphics = require('core.editor.graphics')
local clock = require('ui.clock')
local indicators = require('ui.pixel.indicators')
local SessionPicker = require('agent_ui.picker.SessionPicker')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

local eq = assert.are.same

local EVENT = require('agent_ui.types.events').KIND

local defaults = object.deep_copy(hub.config)

local lines = {}

for i = 1, 80 do
  lines[i] = 'preview line ' .. i
end

local FILLER = table.concat(lines, '\n')

local function settle(predicate)
  vim.wait(1000, predicate, 10)
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local function open()
  local picker = SessionPicker.launch({ dir = '/w' })

  settle(function()
    return #picker._stored > 0 and picker._listing == nil
  end)

  return picker
end

local function talk(session)
  for i = 1, 2 do
    hub.send(session, 'turn ' .. i)
    settle(function()
      return not session:running()
    end)
  end
end

local function pick(picker, session)
  for i, row in ipairs(picker._filtered) do
    if row.session == session and not row.subagent then picker._selected = i end
  end

  picker:_draw_detail()
end

local function window_of(picker)
  return picker._body.elements.preview:get_window()
end

local function height_to(window, from)
  return vim.api.nvim_win_text_height(window.win_id, { start_row = from }).all
end

local function filled(window)
  return height_to(window, window:get_view().topline - 1) <= window:get_height()
end

local function room_below(window, count)
  local view = window:get_view()
  local used = vim.api.nvim_win_text_height(window.win_id, { start_row = view.topline - 1, end_row = count - 1 })

  return window:get_height() - used.all
end

describe('agent_ui.picker.preview:', function()
  local fake, original, agent_names

  before_each(function()
    async.drain()
    hub.shutdown()
    surfaces.close_all()
    hub.config = object.deep_copy(defaults)
    hub.config.spawn = function()
      fake = fake_agent.new({ ['session/prompt'] = fake_agent.replying(FILLER) })
      fake.stored = { { sessionId = 'old', cwd = '/w', title = 'Yesterday', updatedAt = '2026-10-17T09:30:00Z' } }

      return fake
    end
    agent_names = agent.get_names
    agent.get_names = function()
      return { 'claude' }
    end
    original = { available = Tile.available, upload = graphics.upload, delete = graphics.delete }
    vim.cmd('silent! tabonly!')
    vim.cmd('silent! only!')
  end)

  after_each(function()
    indicators.stop()
    clock.stop()
    Tile.drain()
    Tile.available, graphics.upload, graphics.delete = original.available, original.upload, original.delete
    agent.get_names = agent_names
    surfaces.close_all()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
  end)

  it('shows the running status in the room below the last line', function()
    local session = hub.start({ dir = '/w' }):wait()

    talk(session)
    session:transition('running')

    local picker = open()

    pick(picker, session)

    local element = picker._body.elements.preview
    local window = window_of(picker)
    local status = assert(picker._document.status)

    assert.is_true(#status.lines > 0)
    assert.is_true(room_below(window, #element:get_lines()) >= #status.lines)
  end)

  it('scrolls the preview up with <C-u> and keeps its place while a chunk streams in', function()
    local session = hub.start({ dir = '/w' }):wait()

    talk(session)

    local picker = open()

    pick(picker, session)

    local window = window_of(picker)
    local element = picker._body.elements.preview
    local bottom = window:get_view().topline

    assert.is_true(filled(window))

    press('<C-u>')
    settle(function()
      return window:get_view().topline < bottom
    end)

    local scrolled = window:get_view().topline

    assert.is_true(scrolled < bottom)

    session:emit({ kind = EVENT.message, text = 'streamed while scrolled' })
    picker:_draw_detail()

    assert.is_truthy(table.concat(element:get_lines(), '\n'):find('streamed while scrolled', 1, true))
    eq(scrolled, window:get_view().topline)
  end)

  it('follows the end again after <C-d> returns to the bottom', function()
    local session = hub.start({ dir = '/w' }):wait()

    talk(session)

    local picker = open()

    pick(picker, session)

    local window = window_of(picker)
    local bottom = window:get_view().topline

    press('<C-u>')
    settle(function()
      return window:get_view().topline < bottom
    end)

    assert.is_true(window:get_view().topline < bottom)

    press('<C-d>')
    settle(function()
      return filled(window)
    end)

    assert.is_true(filled(window))

    local element = picker._body.elements.preview

    session:emit({ kind = EVENT.message, text = 'one more line' })
    picker:_draw_detail()

    assert.is_truthy(table.concat(element:get_lines(), '\n'):find('one more line', 1, true))
    assert.is_true(filled(window))
    eq(#element:get_lines(), element:get_cursor()[1])
  end)

  it('follows the end again when another session is selected', function()
    local first = hub.start({ dir = '/w' }):wait()
    local second = hub.start({ dir = '/w' }):wait()

    talk(first)
    talk(second)

    local picker = open()

    pick(picker, first)

    local window = window_of(picker)
    local bottom = window:get_view().topline

    press('<C-u>')
    settle(function()
      return window:get_view().topline < bottom
    end)

    assert.is_true(window:get_view().topline < bottom)

    pick(picker, second)

    assert.is_true(filled(window))

    local element = picker._body.elements.preview

    second:emit({ kind = EVENT.message, text = 'a fresh chunk' })
    picker:_draw_detail()

    assert.is_truthy(table.concat(element:get_lines(), '\n'):find('a fresh chunk', 1, true))
    assert.is_true(filled(window))
    eq(#element:get_lines(), element:get_cursor()[1])
  end)
end)
