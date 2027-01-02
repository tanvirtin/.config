local agent_tools = require('nvim_mcp.agent_tools')

local async = require('core.async')
local process = require('core.system.process')

local eq = assert.are.same

describe('nvim_mcp.agent_tools lua:', function()
  it('gates mutation and execution and bounds tool output', function()
    local tools = {}
    for _, tool in ipairs(agent_tools.build_native()) do
      tools[tool.name] = tool
    end
    eq(false, tools.buffer_read.requires_approval)
    eq(true, tools.buffer_edit.requires_approval)
    eq(true, tools.buffer_write.requires_approval)
    eq(true, tools.shell.requires_approval)
    eq('search', tools.search.kind)
    eq(nil, tools.lua)
    local result = agent_tools.format_output(string.rep('abc', 7000))
    assert.is_true(#result <= 16384)
    assert.matches('truncated', result)
  end)

  it('sanitizes NUL and invalid UTF-8 bytes from tool output while keeping valid UTF-8', function()
    local raw = 'ok\0\255\254caf\195\169\237\160\128\240\159\152\128'
    local cleaned = agent_tools.format_output(raw)

    assert.is_nil(cleaned:find('\0', 1, true))
    assert.matches('café', cleaned, 1, true)
    assert.matches('😀', cleaned, 1, true)
    eq('ok\239\191\189\239\191\189\239\191\189café\239\191\189\239\191\189\239\191\189😀', cleaned)

    local wrapped = agent_tools.format_output({ line = 'a\0\255b' })
    eq({ line = 'a\239\191\189\239\191\189b' }, wrapped)
  end)

  it('waits for shell exit on cancellation without resuming the caller', function()
    local original = process.system
    local exit, killed, resumed
    local function spawn(_, opts, on_exit)
      eq(30000, opts.timeout)
      exit = on_exit
      return {
        kill = function(_, signal)
          killed = signal
        end,
      }
    end
    process.system = spawn
    local task = async.task(function()
      agent_tools.run_shell('pwd', vim.fn.getcwd())
      resumed = true
    end)
    process.system = original
    local closed = false
    task:close(function()
      closed = true
    end)
    eq(9, killed)
    eq(false, closed)
    exit({ code = 137, signal = 9 })
    assert.is_true(vim.wait(500, function()
      return closed
    end, 5))
    eq(nil, resumed)
  end)

  it('asks permission to run the code it was given', function()
    local tool = agent_tools.lua()
    local request = tool.build_permission_request({ code = 'return 1' })

    eq('lua', tool.name)
    eq('Run Lua in Neovim', request.title)
    eq('return 1', request.content[1].content.text)
  end)

  it('refuses a call without code', function()
    local request, problem = agent_tools.lua().build_permission_request({})

    eq(nil, request)
    eq('Lua code is required', problem)
  end)

  it('strips mutation and shell tools when read_only is enabled and never widens', function()
    local names = {}
    for _, tool in
      ipairs(agent_tools.build_native({
        read_only = true,
        names = { 'buffer_read', 'buffer_edit', 'lua', 'shell', 'search' },
      }))
    do
      names[#names + 1] = tool.name
    end
    table.sort(names)
    eq({ 'buffer_read', 'search' }, names)

    local all_ro = {}
    for _, tool in ipairs(agent_tools.build_native({ read_only = true })) do
      all_ro[tool.name] = true
    end
    eq(nil, all_ro.lua)
    eq(nil, all_ro.shell)
    eq(nil, all_ro.buffer_edit)
    eq(nil, all_ro.buffer_write)
    eq(nil, all_ro.buffer_save)
    eq(true, all_ro.buffer_read)
  end)

  it('marks empty shell output explicitly so clean commands are not mistaken for missing output', function()
    local result
    local task = async.task(function()
      result = agent_tools.run_shell('true', vim.fn.getcwd())
    end)
    assert.is_true(vim.wait(1000, function()
      return task:completed()
    end, 5))
    eq('Exit 0 (signal 0)\n(no output)', result)
  end)

  it('reports a shell timeout with the applied duration and partial output', function()
    local task = async.task(function()
      return agent_tools.run_shell('printf partial; exec sleep 5', vim.fn.getcwd(), 1000)
    end)
    local ok, result = task:pwait(3000)
    eq(true, ok)
    eq('Timed out after 1000 ms\npartial', result)
  end)

  it('clamps custom timeout_ms on shell calls', function()
    local original = process.system
    local seen_timeout
    process.system = function(_, opts, on_exit)
      seen_timeout = opts.timeout
      on_exit({ code = 0, signal = 0 })
      return { kill = function() end }
    end
    local task = async.task(function()
      return agent_tools.run_shell('echo ok', vim.fn.getcwd(), 999999)
    end)
    process.system = original
    assert.is_true(vim.wait(500, function()
      return task:completed()
    end, 5))
    eq(300000, seen_timeout)
  end)
end)
