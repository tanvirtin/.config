local agent = require('agent_ui.agents')
local health = require('agent_ui.health')

local eq = assert.are.same

local function make_sink()
  local entries = {}
  local function append(kind, message, advice)
    entries[#entries + 1] = { kind = kind, message = message, advice = advice }
  end
  return {
    entries = entries,
    sink = {
      start = function(name)
        append('start', name)
      end,
      mark_ok = function(message)
        append('ok', message)
      end,
      mark_info = function(message)
        append('info', message)
      end,
      warn = function(message, advice)
        append('warn', message, advice)
      end,
      fail = function(message, advice)
        append('error', message, advice)
      end,
    },
  }
end

describe('agent_ui.health:', function()
  after_each(function()
    agent.load(agent.PATH)
  end)

  it('keeps only the HTTP origin and fails closed on unusual URLs', function()
    eq('https://localhost:8080', agent.format_endpoint('HTTPS://me:secret@localhost:8080/v1?token=private'))
    eq('http://[::1]:8080', agent.format_endpoint('http://[::1]:8080/v1'))
    eq('[redacted]', agent.format_endpoint('custom://secret@host?token=private'))
    eq('[redacted]', agent.format_endpoint('http:///broken?token=private'))
  end)

  it('reports reachable local native models and omits URL credentials', function()
    local path = vim.fn.tempname()
    local file = assert(io.open(path, 'w'))
    file:write(vim.json.encode({
      agents = {
        native = {
          meta = { base_url = 'http://user:secret@127.0.0.1:8080/v1?token=private' },
        },
      },
    }))
    file:close()
    agent.load(path)
    os.remove(path)

    local entries_result = make_sink()
    local entries, sink = entries_result.entries, entries_result.sink
    health.check({
      report = sink,
      probe = function()
        return { reachable = true, models = { 'qwen4-32b' } }
      end,
    })

    local native_entry
    for _, entry in ipairs(entries) do
      assert.is_nil(entry.message:find('secret', 1, true))
      assert.is_nil(entry.message:find('private', 1, true))
      if entry.message:match('^native:') then native_entry = entry end
    end

    eq('ok', native_entry.kind)
    eq('native: reachable at http://127.0.0.1:8080 (qwen4-32b)', native_entry.message)
  end)

  it('reports the built-in native cloud endpoint without probing it', function()
    agent.load('/nonexistent/agents.json')

    local entries_result = make_sink()
    local entries, sink = entries_result.entries, entries_result.sink
    local probes = 0
    health.check({
      report = sink,
      probe = function()
        probes = probes + 1
        return { reachable = false, error = 'model discovery connection failed' }
      end,
    })

    local native_entry
    for _, entry in ipairs(entries) do
      if entry.message:match('^native:') then native_entry = entry end
    end

    eq(0, probes)
    eq('ok', native_entry.kind)
    eq('native: configured for OpenCode Console (https://opencode.ai)', native_entry.message)
  end)

  it('warns with the llama-local startup hint when the local native server is offline', function()
    local path = vim.fn.tempname()
    local file = assert(io.open(path, 'w'))
    file:write(vim.json.encode({
      agents = {
        native = {
          model = 'llama-cpp',
          meta = { base_url = 'http://127.0.0.1:8080/v1', providers = {} },
        },
      },
    }))
    file:close()
    agent.load(path)
    os.remove(path)

    local entries_result = make_sink()
    local entries, sink = entries_result.entries, entries_result.sink
    health.check({
      report = sink,
      probe = function()
        return { reachable = false, error = 'model discovery connection failed' }
      end,
    })

    local native_entry
    for _, entry in ipairs(entries) do
      if entry.message:match('^native:') then native_entry = entry end
    end

    eq('warn', native_entry.kind)
    assert.is_truthy(native_entry.message:find('offline', 1, true))
    eq({ 'Start locally with: llama-local' }, native_entry.advice)
  end)
end)
