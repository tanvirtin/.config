local Terminals = require('agent_ui.servers.acp.Terminals')

local eq = assert.are.same

local function finished(terminals, id)
  return vim.wait(5000, function()
    return terminals:output(id).exitStatus ~= nil
  end, 10)
end

describe('agent_ui.servers.acp.Terminals:', function()
  it('collects what a command prints and how it exited', function()
    local terminals = Terminals()
    local id = terminals:create({ command = 'sh', args = { '-c', 'printf hello' } })

    assert.is_true(finished(terminals, id))

    local out = terminals:output(id)

    eq('hello', out.output)
    eq(false, out.truncated)
    eq(0, out.exitStatus.exitCode)

    terminals:close()
  end)

  it('keeps only the tail of a capped output, on a character boundary', function()
    local terminals = Terminals()
    local id = terminals:create({ command = 'sh', args = { '-c', 'printf \'éé\'' }, outputByteLimit = 3 })

    assert.is_true(finished(terminals, id))

    local out = terminals:output(id)

    eq('é', out.output)
    eq(true, out.truncated)

    terminals:close()
  end)

  it('reports output and exit as they happen', function()
    local terminals = Terminals()
    local changes, seen_id = {}, nil
    local id = terminals:create({ command = 'sh', args = { '-c', 'printf hello' } }, function(terminal_id, change)
      seen_id = terminal_id
      changes[#changes + 1] = change
    end)

    assert.is_true(finished(terminals, id))
    eq(id, seen_id)

    local text, exit = '', nil

    for _, change in ipairs(changes) do
      if change.chunk then text = text .. change.chunk end
      if change.exit then exit = change.exit end
    end

    eq('hello', text)
    eq({ code = 0 }, exit)

    terminals:close()
  end)

  it('stops reporting once a terminal is released', function()
    local terminals = Terminals()
    local changes = {}
    local id = terminals:create({ command = 'sh', args = { '-c', 'sleep 0.2; printf late' } }, function(_, change)
      changes[#changes + 1] = change
    end)

    terminals:release(id)
    vim.wait(400, function()
      return #changes > 0
    end, 10)

    eq({}, changes)
  end)

  it('forgets a terminal when it is released', function()
    local terminals = Terminals()
    local id = terminals:create({ command = 'sh', args = { '-c', 'sleep 5' } })

    terminals:release(id)

    assert.has_error(function()
      terminals:output(id)
    end)
  end)

  it('resolves pending wait futures when closed and releases terminals owned by a session', function()
    local terminals = Terminals()
    local id_a = terminals:create({ command = 'sh', args = { '-c', 'sleep 5' } }, nil, 's1')
    local id_b = terminals:create({ command = 'sh', args = { '-c', 'sleep 5' } }, nil, 's2')
    local waiter_a = terminals:wait(id_a)
    local waiter_b = terminals:wait(id_b)

    terminals:release_for_session('s1')
    eq(true, waiter_a.done)
    eq(false, waiter_b.done)

    terminals:close()
    eq(true, waiter_b.done)
  end)
end)
