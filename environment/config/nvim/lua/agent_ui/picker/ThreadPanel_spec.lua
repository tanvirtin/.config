local object = require('core.utils.object')
local hub = require('agent_ui.session.hub')
local surfaces = require('surfaces')
local async = require('agent_ui.async')
local mail = require('agent_ui.types.mail')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local transcript = require('agent_ui.transcript.view')
local ThreadPanel = require('agent_ui.picker.ThreadPanel')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)

local function settle(predicate)
  vim.wait(1000, predicate, 10)
end

local function deliver(to, from, text)
  hub.send(to, mail.wrap(from.key, text))
  settle(function()
    return not to:running() and #to.history > 0
  end)
  vim.wait(20)
end

local function lines_of(panel)
  return vim.api.nvim_buf_get_lines(panel._body:get_bufnr(), 0, -1, false)
end

local function row_of(panel, needle)
  for i, line in ipairs(lines_of(panel)) do
    if line:find(needle, 1, true) then return i end
  end
end

describe('agent_ui.picker.ThreadPanel:', function()
  before_each(function()
    async.drain()
    hub.shutdown()
    surfaces.close_all()
    hub.config = object.deep_copy(defaults)
    hub.config.spawn = function()
      return fake_agent.new({})
    end
    vim.cmd('silent! tabonly!')
    vim.cmd('silent! only!')
  end)

  after_each(function()
    surfaces.close_all()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
  end)

  it('writes every conversation of a session as markdown, in the order it was sent', function()
    local lead = hub.start({ dir = '/w' }):wait()
    local scout = hub.start({ dir = '/w' }):wait()

    deliver(scout, lead, 'which spec is flaky?')
    deliver(lead, scout, 'Following_spec, timing\n\n```lua\nit(...)\n```')

    local lines = ThreadPanel.markdown(lead, require('core.Timer').now()).lines
    local text = table.concat(lines, '\n')

    eq('## with ' .. scout.key .. ' · 2 messages', lines[1])
    assert.is_truthy(text:find('**' .. lead.key .. ' → ' .. scout.key .. '** · ', 1, true))
    assert.is_truthy(text:find('```lua\nit(...)\n```', 1, true))
    assert.is_truthy(text:find('which spec is flaky?', 1, true) < text:find('Following_spec', 1, true))
  end)

  it('says so when a session has no mail', function()
    local lone = hub.start({ dir = '/w' }):wait()

    eq({ ThreadPanel.EMPTY }, ThreadPanel.markdown(lone, 0).lines)
  end)

  it('opens as a markdown panel that follows new mail and closes with q', function()
    local lead = hub.start({ dir = '/w' }):wait()
    local scout = hub.start({ dir = '/w' }):wait()

    deliver(scout, lead, 'first')

    local panel = ThreadPanel.launch({ session = lead })

    eq('# Mail of ' .. lead.key, lines_of(panel)[1])
    assert.is_truthy(row_of(panel, 'first'))
    assert.is_nil(row_of(panel, 'second'))

    deliver(lead, scout, 'second')

    assert.is_truthy(row_of(panel, 'second'))
    assert.is_truthy(row_of(panel, '2 messages'))

    vim.api.nvim_feedkeys('q', 'x', false)

    eq(false, panel:is_open())
    eq(nil, panel._unwatch)
  end)

  it('opens the transcript a message landed in from anywhere in that message', function()
    local lead = hub.start({ dir = '/w' }):wait()
    local scout = hub.start({ dir = '/w' }):wait()

    deliver(scout, lead, 'go look\nat the second line')

    local panel = ThreadPanel.launch({ session = lead })

    eq(scout.key, panel:target_at(row_of(panel, 'at the second line')))
    assert.is_nil(panel:target_at(1))

    panel:jump(row_of(panel, 'go look'))
    settle(function()
      return transcript.buffer_of(scout) ~= nil
    end)

    eq(false, panel:is_open())
    eq(transcript.buffer_of(scout), vim.api.nvim_get_current_buf())
  end)
end)
