local mail = require('agent_ui.types.mail')
local threads = require('agent_ui.picker.threads')
local events = require('agent_ui.types.events')

local eq = assert.are.same

local function session(key, timed)
  local out = { key = key, dir = '/w', history = {}, times = {} }

  for _, item in ipairs(timed or {}) do
    out.history[#out.history + 1] = item[2]
    out.times[#out.times + 1] = item[1]
  end

  return out
end

local function texts(thread)
  return vim.tbl_map(function(message)
    return message.from .. '>' .. message.to .. ' ' .. message.text
  end, thread.messages)
end

describe('agent_ui.picker.threads:', function()
  it('joins both halves of a conversation in the order it was sent, without any field of its own', function()
    local h4 = session('h4', {
      { 10, events.prompt(mail.wrap('h5', 'which spec is flaky?')) },
      { 30, events.prompt(mail.wrap('h5', 'ok, skip it for now')) },
    })
    local h5 = session('h5', {
      { 5, events.prompt('split the work') },
      { 20, events.prompt(mail.wrap('h4', 'Following_spec, timing')) },
    })

    local found = threads.of(h5, { h4, h5 })

    eq(1, #found)
    eq('h4', found[1].peer)
    eq({
      'h5>h4 which spec is flaky?',
      'h4>h5 Following_spec, timing',
      'h5>h4 ok, skip it for now',
    }, texts(found[1]))
    eq(found[1].messages, threads.of(h4, { h4, h5 })[1].messages)
  end)

  it('keeps one thread per peer, the most recent first, and leaves out mail between others', function()
    local me = session('h1', { { 50, events.prompt(mail.wrap('h3', 'done')) } })
    local h2 = session('h2', { { 10, events.prompt(mail.wrap('h1', 'start')) } })
    local h3 = session('h3', { { 60, events.prompt(mail.wrap('h2', 'not about h1')) } })

    local found = threads.of(me, { me, h2, h3 })

    eq(
      { 'h3', 'h2' },
      vim.tbl_map(function(thread)
        return thread.peer
      end, found)
    )
    eq({ { 'h3>h1 done' }, { 'h1>h2 start' } }, { texts(found[1]), texts(found[2]) })
  end)
end)
