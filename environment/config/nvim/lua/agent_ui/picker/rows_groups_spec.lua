local object = require('core.utils.object')
local hub = require('agent_ui.session.hub')
local surfaces = require('surfaces')
local Tile = require('ui.pixel.Tile')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')
local clock = require('ui.clock')
local graphics = require('core.editor.graphics')
local indicators = require('ui.pixel.indicators')
local SessionPicker = require('agent_ui.picker.SessionPicker')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

local eq = assert.are.same
local defaults = object.deep_copy(hub.config)
local NOW = os.time()
local DAY = 86400

local function iso(seconds)
  return os.date('!%Y-%m-%dT%H:%M:%SZ', NOW - seconds)
end

local function stored(id, title, seconds)
  return { sessionId = id, cwd = '/w', title = title, updatedAt = iso(seconds) }
end

local function settle(predicate)
  vim.wait(1000, predicate, 10)
end

local function open()
  local picker = SessionPicker.launch({ dir = '/w' })

  settle(function()
    return #picker._stored > 0 and picker._listing == nil
  end)

  return picker
end

describe('agent_ui.picker.rows:', function()
  local fake, original, agent_names, listed

  local function list_lines(picker)
    return picker._body.elements.list:get_lines()
  end

  local function header(picker, label)
    for _, line in ipairs(list_lines(picker)) do
      local trimmed = vim.trim(line)

      if trimmed:sub(1, #label + 1) == label .. ' ' then return trimmed end
    end
  end

  local function titles(picker)
    local out = {}

    for _, row in ipairs(picker._filtered) do
      if row.stored then out[#out + 1] = row.label end
    end

    return out
  end

  before_each(function()
    async.drain()
    hub.shutdown()
    surfaces.close_all()
    hub.config = object.deep_copy(defaults)
    listed = {
      stored('today-new', 'today newest', 60),
      stored('today-old', 'today older', 3 * 3600),
      stored('week', 'week one', 3 * DAY),
      stored('old-one', 'old one', 30 * DAY),
      stored('old-two', 'old two', 45 * DAY),
    }
    hub.config.spawn = function()
      fake = fake_agent.new()
      fake.stored = listed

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

  it('files stored sessions under Today, This week and Older, newest first', function()
    local picker = open()

    eq('Today 2', header(picker, 'Today'))
    eq('This week 1', header(picker, 'This week'))
    eq('Older 2', header(picker, 'Older'))
    eq({ 'today newest', 'today older', 'week one', 'old one', 'old two' }, titles(picker))
  end)

  it('hides the header of an empty group', function()
    listed = { stored('old', 'old one', 30 * DAY) }

    local picker = open()

    eq('Older 1', header(picker, 'Older'))
    assert.is_nil(header(picker, 'Today'))
    assert.is_nil(header(picker, 'This week'))
  end)

  it('hides trailing empty groups', function()
    listed = { stored('fresh', 'today one', 60) }

    local picker = open()

    eq('Today 1', header(picker, 'Today'))
    assert.is_nil(header(picker, 'This week'))
    assert.is_nil(header(picker, 'Older'))
  end)

  it('drops the headers while a query is typed', function()
    local picker = open()

    picker:query('one')

    assert.is_nil(header(picker, 'Today'))
    assert.is_nil(header(picker, 'This week'))
    assert.is_nil(header(picker, 'Older'))
  end)

  it('keeps stored sessions from other agents visible when a live session shares the same id', function()
    local live = hub.load({ dir = '/w', agent = 'opencode', id = 'today-new' }):wait()
    assert.is_truthy(live)

    local picker = open()

    eq({ 'today newest', 'today older', 'week one', 'old one', 'old two' }, titles(picker))
  end)

  it('hides only the matching live session in the same directory and agent', function()
    local live = hub.load({ dir = '/w', agent = 'claude', id = 'today-new' }):wait()
    local other_dir = hub.load({ dir = '/other', agent = 'claude', id = 'today-old' }):wait()
    assert.is_truthy(live)
    assert.is_truthy(other_dir)

    local picker = open()

    eq({ 'today older', 'week one', 'old one', 'old two' }, titles(picker))
  end)
end)
