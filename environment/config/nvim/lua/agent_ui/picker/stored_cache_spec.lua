local object = require('core.utils.object')
local hub = require('agent_ui.session.hub')
local surfaces = require('surfaces')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')
local clock = require('ui.clock')
local jsonrpc = require('acp.jsonrpc')
local indicators = require('ui.pixel.indicators')
local SessionPicker = require('agent_ui.picker.SessionPicker')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local stored_cache = require('agent_ui.picker.stored_cache')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)

local OLD = { sessionId = 'old', cwd = '/w', title = 'Yesterday', updatedAt = '2026-10-17T09:30:00Z' }
local FRESH = { sessionId = 'fresh', cwd = '/w', title = 'Today', updatedAt = '2026-11-30T09:30:00Z' }

local function settle(predicate)
  vim.wait(1000, predicate, 10)
end

local function stored_ids(picker)
  local out = {}

  for _, entry in ipairs(picker._stored) do
    out[#out + 1] = entry.id
  end

  return out
end

local function rows_text(picker)
  return table.concat(picker._body.elements.list:get_lines(), '\n')
end

describe('agent_ui.picker.stored_cache:', function()
  local fake, agent_names, requests

  local function answer(index, sessions)
    fake:push(jsonrpc.result(requests[index].id, { sessions = sessions }))
  end

  local function launch()
    return SessionPicker.launch({ dir = '/w' })
  end

  local function wait_for_request(count)
    settle(function()
      return fake ~= nil and #requests >= count
    end)
  end

  before_each(function()
    async.drain()
    hub.shutdown()
    surfaces.close_all()
    stored_cache.clear()
    requests = {}
    hub.config = object.deep_copy(defaults)
    hub.config.spawn = function()
      fake = fake_agent.new({
        ['session/list'] = function(message)
          requests[#requests + 1] = message

          return {}
        end,
      })

      return fake
    end
    agent_names = agent.get_names
    agent.get_names = function()
      return { 'claude' }
    end
    vim.cmd('silent! tabonly!')
    vim.cmd('silent! only!')
  end)

  after_each(function()
    indicators.stop()
    clock.stop()
    agent.get_names = agent_names
    surfaces.close_all()
    stored_cache.clear()
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
  end)

  it('restores metadata after memory is cleared and discards corrupt cache data', function()
    local fs = require('core.system.fs')
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir)
    local path = fs.cache_path('agent-sessions', dir .. '\nclaude')
    local entries = { { id = 'old', agent = 'claude', title = 'Yesterday' } }
    stored_cache.put(dir, 'claude', entries)
    stored_cache.clear()
    eq(entries, stored_cache.get(dir, { 'claude' }))
    eq(nil, stored_cache.get(dir, { 'other' }))
    vim.fn.writefile({ '{' }, path)
    stored_cache.clear()
    eq(nil, stored_cache.get(dir, { 'claude' }))
    vim.fn.delete(path)
    vim.fn.delete(dir, 'd')
  end)

  it('shows the last stored list at once on a second open, then replaces it in the background', function()
    local first = launch()

    wait_for_request(1)
    answer(1, { OLD })
    settle(function()
      return #first._stored == 1
    end)

    first:close()

    local second = launch()

    wait_for_request(2)
    eq({ 'old' }, stored_ids(second))
    assert.is_true(second._listing == nil or second._listing.cached == true)
    assert.is_truthy(rows_text(second):find('Yesterday', 1, true))

    answer(2, { FRESH })
    settle(function()
      return #second._stored == 1 and second._stored[1].id == 'fresh'
    end)

    eq({ 'fresh' }, stored_ids(second))
    assert.is_nil(rows_text(second):find('Yesterday', 1, true))
  end)

  it('does not bring a deleted stored session back from the cache', function()
    local first = launch()

    wait_for_request(1)
    answer(1, { OLD })
    settle(function()
      return #first._stored == 1
    end)

    first:query('Yesterday')
    first._selected = 1
    first:delete()
    first:delete()
    settle(function()
      return #first._stored == 0
    end)

    eq(0, #first._stored)

    first:close()

    local second = launch()

    wait_for_request(2)
    eq({}, stored_ids(second))
    assert.is_nil(rows_text(second):find('Yesterday', 1, true))
  end)
end)
