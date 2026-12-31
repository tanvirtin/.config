local server = require('nvim_mcp.server')

local eq = assert.are.same

local function protocol(call_editor, opts)
  return server.new(require('nvim_mcp.tools').definitions(), call_editor or function()
    return 'called'
  end, opts)
end

local function tools(handler)
  local by_name = {}
  local names = {}

  for _, tool in ipairs(handler:handle({ jsonrpc = '2.0', id = 2, method = 'tools/list' }).result.tools) do
    by_name[tool.name] = tool
    names[#names + 1] = tool.name
  end

  return { tools = by_name, names = names }
end

local function call(handler, name, arguments)
  return handler:handle({
    jsonrpc = '2.0',
    id = 5,
    method = 'tools/call',
    params = { name = name, arguments = arguments },
  }).result
end

describe('nvim_mcp.server:', function()
  it('initializes in a headless process without the editor init file', function()
    local script = vim.api.nvim_get_runtime_file('lua/nvim_mcp/run.lua', false)[1]
    local address = vim.fn.serverstart()
    local result
    local child = vim.system({
      vim.v.progpath,
      '--headless',
      '-u',
      'NONE',
      '-l',
      script,
      address,
    }, { stdin = '{"jsonrpc":"2.0","method":"initialize","id":1,"params":{}}\n' }, function(output)
      result = output
    end)
    local finished = vim.wait(5000, function()
      return result ~= nil
    end)
    vim.fn.serverstop(address)
    if not finished then
      child:kill(9)
      error('MCP initialization timed out')
    end
    eq(0, result.code, result.stderr)
    eq('nvim-mcp', vim.json.decode(result.stdout).result.serverInfo.name)
  end)

  it('answers initialize with the requested protocol version and instructions', function()
    local reply =
      protocol():handle({ jsonrpc = '2.0', id = 1, method = 'initialize', params = { protocolVersion = '2024-11-05' } })

    eq(1, reply.id)
    eq('2024-11-05', reply.result.protocolVersion)
    eq('nvim-mcp', reply.result.serverInfo.name)
    eq(server.INSTRUCTIONS, reply.result.instructions)
  end)

  it('sends no reply to notifications', function()
    eq(nil, protocol():handle({ jsonrpc = '2.0', method = 'notifications/initialized' }))
  end)

  it('returns method-not-found for unknown methods', function()
    local reply = protocol():handle({ jsonrpc = '2.0', id = 9, method = 'nope' })

    eq(-32601, reply.error.code)
    eq(9, reply.id)
  end)

  describe('tools/list', function()
    it('lists the editor tools and none of the raw API', function()
      local tools_result = tools(protocol())
      local by_name, names = tools_result.tools, tools_result.names

      eq('editor_state', names[1])
      assert.is_truthy(by_name.buffer_edit)
      assert.is_truthy(by_name.lua)

      for _, name in ipairs(names) do
        assert.is_falsy(name:match('^nvim_'))
      end
    end)

    it('gives every tool a typed schema that rejects unknown arguments', function()
      local by_name = tools(protocol()).tools

      eq(false, by_name.buffer_edit.inputSchema.additionalProperties)
      eq({ 'content' }, by_name.buffer_write.inputSchema.required)
      eq('array', by_name.buffer_edit.inputSchema.properties.edits.type)
      eq('integer', by_name.buffer_read.inputSchema.properties.start_line.type)
      eq(false, by_name.buffer_read.inputSchema.additionalProperties)
    end)

    it('marks tiers in annotations and _meta', function()
      local by_name = tools(protocol()).tools

      eq({ readOnlyHint = true, openWorldHint = false }, by_name.buffer_read.annotations)
      eq('read', by_name.buffer_read._meta.tier)
      eq(false, by_name.buffer_edit.annotations.destructiveHint)
      eq('write', by_name.buffer_edit._meta.tier)
      eq(true, by_name.buffer_save.annotations.destructiveHint)
      eq(true, by_name.lua.annotations.destructiveHint)
      eq('exec', by_name.lua._meta.tier)
    end)

    it('asks clients that defer tools to load the everyday ones upfront', function()
      local by_name = tools(protocol()).tools

      eq(true, by_name.buffer_edit._meta['anthropic/alwaysLoad'])
      eq(true, by_name.search._meta['anthropic/alwaysLoad'])
      eq(true, by_name.buffer_save._meta['anthropic/alwaysLoad'])
      eq(nil, by_name.cursor_set._meta['anthropic/alwaysLoad'])
    end)

    it('raises the result size limit for buffer_read', function()
      eq(200000, tools(protocol()).tools.buffer_read._meta['anthropic/maxResultSizeChars'])
    end)

    it('encodes empty schema objects as JSON objects, not arrays', function()
      local text = server.encode(protocol():handle({ jsonrpc = '2.0', id = 2, method = 'tools/list' }))

      assert.is_falsy(text:find('"properties":[]', 1, true))
      assert.is_truthy(text:find('"properties":{}', 1, true))
      assert.is_truthy(text:find('"additionalProperties":{}', 1, true))
    end)
  end)

  describe('tools/call', function()
    it('runs an editor tool in the editor with named arguments', function()
      local seen
      local handler = protocol(function(name, args)
        seen = { name, args }
        return { replacements = 1 }
      end)

      local result = call(handler, 'buffer_edit', { old_string = 'a', new_string = 'b' })

      eq({ 'buffer_edit', { old_string = 'a', new_string = 'b' } }, seen)
      eq(false, result.isError)
      eq('{"replacements":1}', result.content[1].text)
    end)

    it('passes a string result through as text', function()
      local result = call(
        protocol(function()
          return '     1\talpha'
        end),
        'buffer_read',
        {}
      )

      eq('     1\talpha', result.content[1].text)
    end)

    it('reports an editor-side failure as an error result', function()
      local result = call(
        protocol(function()
          error('old_string not found', 0)
        end),
        'buffer_edit',
        { old_string = 'a', new_string = 'b' }
      )

      eq(true, result.isError)
      eq('old_string not found', result.content[1].text)
    end)

    it('leaves editor tool results as text only, so large reads are not duplicated', function()
      local result = call(
        protocol(function()
          return '     1\talpha'
        end),
        'buffer_read',
        {}
      )

      eq(nil, result.structuredContent)
    end)

    it('encodes a nil result as null', function()
      eq('null', call(protocol(function() end), 'ex', { command = 'echo 1' }).content[1].text)
    end)

    it('reports an unknown tool', function()
      local result = call(protocol(), 'nope', {})

      eq(true, result.isError)
      eq('unknown tool: nope', result.content[1].text)
    end)

    it('sleeps and calls the editor again while it asks to retry, passing the elapsed time', function()
      local clock = 0
      local slept = {}
      local waits = {}
      local result = call(
        protocol(function(_, _, waited)
          waits[#waits + 1] = waited

          if #waits < 3 then return { _retry_ms = 40 } end

          return { done = true }
        end, {
          now = function()
            return clock
          end,
          sleep = function(ms)
            slept[#slept + 1] = ms
            clock = clock + ms
          end,
        }),
        'buffer_read',
        {}
      )

      eq({ 40, 40 }, slept)
      eq({ 0, 40, 80 }, waits)
      eq(false, result.isError)
      eq('{"done":true}', result.content[1].text)
    end)

    it(
      'permits session_new and session_map -> session_wait retry handoff and blocks arbitrary tool hijacking',
      function()
        local calls = {}
        local proto = server.new({
          {
            name = 'session_new',
            summary = 'new',
            risk = 'exec',
            handoffs = { session_wait = true },
            params = {},
          },
          {
            name = 'session_map',
            summary = 'map',
            risk = 'exec',
            handoffs = { session_wait = true },
            params = {},
          },
          { name = 'session_wait', summary = 'wait', risk = 'read', params = {} },
          { name = 'buffer_read', summary = 'read', risk = 'read', params = {} },
          { name = 'ex', summary = 'ex', risk = 'exec', params = {} },
        }, function(name, arguments)
          calls[#calls + 1] = { name = name, arguments = arguments }
          if name == 'session_new' then
            return { _retry_ms = 10, _retry_tool = 'session_wait', _retry_args = { sessions = { 'h3' } } }
          end
          if name == 'session_map' then
            return {
              _retry_ms = 10,
              _retry_tool = 'session_wait',
              _retry_args = { sessions = { 'h4', 'h5' }, close = true },
            }
          end
          if name == 'buffer_read' and #calls == 5 then
            return { _retry_ms = 10, _retry_tool = 'ex', _retry_args = { command = 'bad' } }
          end
          return { handled = name }
        end, {
          now = function()
            return 0
          end,
          sleep = function() end,
        })

        local handoff = call(proto, 'session_new', { wait = true })
        eq(false, handoff.isError)
        eq('{"handled":"session_wait"}', handoff.content[1].text)
        eq({
          { name = 'session_new', arguments = { wait = true } },
          { name = 'session_wait', arguments = { sessions = { 'h3' } } },
        }, { calls[1], calls[2] })

        local map_handoff = call(proto, 'session_map', { items = { 'a', 'b' } })
        eq(false, map_handoff.isError)
        eq('{"handled":"session_wait"}', map_handoff.content[1].text)
        eq({ name = 'session_wait', arguments = { sessions = { 'h4', 'h5' }, close = true } }, calls[4])

        local blocked = call(proto, 'buffer_read', {})
        eq(false, blocked.isError)
        eq('{"handled":"buffer_read"}', blocked.content[1].text)
        eq('buffer_read', calls[6].name)
      end
    )

    it('fails with a timeout when retries exceed max_wait_ms', function()
      local clock = 0
      local result = call(
        protocol(function()
          return { _retry_ms = 50 }
        end, {
          max_wait_ms = 100,
          now = function()
            return clock
          end,
          sleep = function(ms)
            clock = clock + ms
          end,
        }),
        'buffer_read',
        {}
      )

      eq(true, result.isError)
      assert.is_truthy(result.content[1].text:find('timed out after 100 ms', 1, true))
    end)

    it('reports an error raised on a retry as an error result', function()
      local attempts = 0
      local result = call(
        protocol(function()
          attempts = attempts + 1

          if attempts == 1 then return { _retry_ms = 10 } end

          error('editor went away', 0)
        end, {
          now = function()
            return 0
          end,
          sleep = function() end,
        }),
        'buffer_read',
        {}
      )

      eq(2, attempts)
      eq(true, result.isError)
      eq('editor went away', result.content[1].text)
    end)

    it('calls the editor once for a plain result, without sleeping', function()
      local waits = {}
      local slept = {}
      local result = call(
        protocol(function(_, _, waited)
          waits[#waits + 1] = waited

          return { replacements = 1 }
        end, {
          now = function()
            return 0
          end,
          sleep = function(ms)
            slept[#slept + 1] = ms
          end,
        }),
        'buffer_edit',
        {}
      )

      eq({ 0 }, waits)
      eq({}, slept)
      eq('{"replacements":1}', result.content[1].text)
    end)
  end)

  describe('error_text', function()
    it('keeps a tool error\'s reason, without the Lua prefix and stack trace Neovim adds', function()
      eq(
        'invalid arguments for buffer_edit: old_string: required',
        server.error_text(
          'Lua: invalid arguments for buffer_edit: old_string: required\nstack traceback:\n  [C]: in function \'error\''
        )
      )
      eq('plain', server.error_text('plain'))
    end)
  end)

  it('rejects requests whose method is not a string without crashing', function()
    local reply = protocol():handle({ jsonrpc = '2.0', id = 7, method = 123 })

    eq(7, reply.id)
    eq(-32600, reply.error.code)
  end)
end)
