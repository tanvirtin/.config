local Terminals = require('harness.servers.acp.Terminals')

local eq = assert.are.same

local function finished(terminals, id)
  return vim.wait(5000, function()
    return terminals:output(id).exitStatus ~= nil
  end, 10)
end

describe('harness.servers.acp.Terminals:', function()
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

  it('forgets a terminal when it is released', function()
    local terminals = Terminals()
    local id = terminals:create({ command = 'sh', args = { '-c', 'sleep 5' } })

    terminals:release(id)

    assert.has_error(function()
      terminals:output(id)
    end)
  end)
end)
