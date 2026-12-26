local async = require('core.async')
local Timer = require('core.Timer')
local process = require('core.system.process')
local Transport = require('agent.providers.Transport')

local eq = assert.are.same

describe('providers.Transport:', function()
  local transport = Transport()

  it('writes a curl config with the body, headers and dump path', function()
    local text = transport:build_config({
      url = 'https://example.com/v1',
      body = '{}',
      headers = { Authorization = 'Bearer k', ['Content-Type'] = 'application/json' },
    }, '/tmp/body', '/tmp/headers')

    assert.truthy(text:find('url = "https://example.com/v1"', 1, true))
    assert.truthy(text:find('data-binary = "@/tmp/body"', 1, true))
    assert.truthy(text:find('dump-header = "/tmp/headers"', 1, true))
    assert.truthy(text:find('header = "Authorization: Bearer k"', 1, true))
    assert.truthy(text:find('no-buffer', 1, true))
  end)

  it('leaves curl in GET mode for a bodyless request', function()
    local config = transport:build_config({ url = 'http://localhost:1234/v1/models' }, '/tmp/body', '/tmp/headers')

    assert.truthy(config:find('url = "http://localhost:1234/v1/models"', 1, true))
    assert.truthy(config:find('connect-timeout = 10', 1, true))
    eq(nil, config:find('data-binary', 1, true))
  end)

  it('writes custom connect_timeout and max_time and allows disabling connect_timeout', function()
    local bounded = transport:build_config(
      { url = 'http://127.0.0.1:8080/v1/models', connect_timeout = 2, max_time = 5 },
      '/tmp/body',
      '/tmp/headers'
    )
    assert.truthy(bounded:find('connect-timeout = 2', 1, true))
    assert.truthy(bounded:find('max-time = 5', 1, true))

    local unbounded = transport:build_config(
      { url = 'http://127.0.0.1:8080/v1/models', connect_timeout = false },
      '/tmp/body',
      '/tmp/headers'
    )
    eq(nil, unbounded:find('connect-timeout', 1, true))
  end)

  it('takes retry headers from the final HTTP response', function()
    local headers = transport:parse_headers({
      'HTTP/1.1 100 Continue',
      'Retry-After: 5',
      'HTTP/2 429',
      'Retry-After-Ms: 2500',
      'X-Should-Retry: false',
    })

    eq({ ['retry-after-ms'] = '2500', ['x-should-retry'] = 'false' }, headers)
  end)

  it('reads the status of the last response', function()
    eq(200, transport:parse_status({ 'HTTP/1.1 100 Continue', 'HTTP/2 200' }))
    eq(401, transport:parse_status({ 'HTTP/1.1 401 Unauthorized' }))
    eq(nil, transport:parse_status(nil))
  end)

  it('splits a stream into lines and keeps the remainder', function()
    local remainder_result = transport:split_lines('', 'data: one\r\ndata: two\npartial')
    local rest, lines = remainder_result.remainder, remainder_result.lines

    eq('partial', rest)
    eq({ 'data: one', 'data: two' }, lines)
  end)

  it('delivers subprocess chunks outside fast events and propagates handler errors', function()
    local shell_transport = Transport({
      process = {
        system = function(_, options, on_exit)
          return process.system({ 'sh', '-c', [[printf 'data: first\ndata: second\n']] }, options, on_exit)
        end,
      },
    })
    local seen = {}
    local task = async.task(function()
      local ok, err = pcall(
        shell_transport.stream,
        shell_transport,
        { url = 'https://example.com', body = '{}' },
        function(line)
          seen[#seen + 1] = { line, Timer.fast() }
          error('consumer stopped', 0)
        end
      )
      if not ok then return nil, err end
      return true
    end)
    local completed, ok, err = task:pwait(1000)
    eq(true, completed)
    eq(nil, ok)
    eq('consumer stopped', err)
    eq({ { 'first', false } }, seen)
  end)

  it('reports the terminal SSE marker and stops delivering payloads after it', function()
    local shell_transport = Transport({
      process = {
        system = function(_, options, on_exit)
          return process.system(
            { 'sh', '-c', [[printf 'data: first\ndata: [DONE]\ndata: ignored\n']] },
            options,
            on_exit
          )
        end,
      },
    })
    local seen = {}
    local task = async.task(function()
      return shell_transport:stream({ url = 'https://example.com' }, function(line)
        seen[#seen + 1] = line
      end)
    end)
    local ok, response = task:pwait(1000)
    assert.is_true(ok, tostring(response))
    eq({ 'first' }, seen)
    eq(true, response.done_marker)
  end)

  it('reads only data payloads', function()
    eq('{"a":1}', transport:parse_data('data: {"a":1}'))
    eq(nil, transport:parse_data('data: [DONE]'))
    eq(nil, transport:parse_data('data: '))
    eq(nil, transport:parse_data(': keepalive'))
  end)

  it('fails explicitly and skips curl when writing a temporary file fails', function()
    local spawned = false
    local failing_transport = Transport({
      process = {
        system = function()
          spawned = true
        end,
      },
    })
    local original_open = io.open
    io.open = function()
      return nil, 'permission denied'
    end

    local ok, err = pcall(failing_transport.stream, failing_transport, { url = 'https://example.com', body = '{}' })
    io.open = original_open

    eq(false, ok)
    eq(false, spawned)
    assert.is_truthy(tostring(err):find('failed to open temporary file: permission denied', 1, true))
  end)

  it('removes temporary files when an in-flight stream is cancelled and kills curl on consumer errors', function()
    local killed, config_used = 0, nil
    local exit_cb
    local cancelling_transport = Transport({
      process = {
        system = function(cmd, _, on_exit)
          config_used = cmd[3]
          exit_cb = on_exit
          return {
            kill = function()
              killed = killed + 1
              vim.schedule(function()
                exit_cb({ code = 143 })
              end)
            end,
          }
        end,
      },
    })

    local task = async.task(function()
      return cancelling_transport:stream({ url = 'https://example.com', body = '{}' })
    end)
    assert.is_true(vim.wait(500, function()
      return config_used ~= nil
    end, 5))

    local closed = false
    task:close(function()
      closed = true
    end)
    assert.is_true(vim.wait(500, function()
      return closed
    end, 5))
    eq(1, killed)
    eq(0, vim.fn.filereadable(config_used))

    local consumer_killed = 0
    local erroring_transport = Transport({
      process = {
        system = function(_, opts, on_exit)
          vim.schedule(function()
            opts.stdout(nil, 'data: boom\n')
          end)
          return {
            kill = function()
              consumer_killed = consumer_killed + 1
              on_exit({ code = 143 })
            end,
          }
        end,
      },
    })

    local error_task = async.task(function()
      return erroring_transport:stream({ url = 'https://example.com' }, function()
        error('stop stream', 0)
      end)
    end)
    local ok = error_task:pwait(1000)
    eq(false, ok)
    eq(1, consumer_killed)
  end)

  it('preserves dump-header file until status and headers are read on normal completion, then deletes it', function()
    local header_path, config_path
    local header_transport = Transport({
      process = {
        system = function(cmd, opts, on_exit)
          config_path = cmd[3]
          local fd = assert(io.open(config_path, 'rb'))
          local cfg = fd:read('*a')
          fd:close()
          header_path = assert(cfg:match('dump%-header = "([^"]+)"'))
          local hfd = assert(io.open(header_path, 'wb'))
          hfd:write('HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n')
          hfd:close()
          return process.system({ 'sh', '-c', [[printf '{"ok":true}']] }, opts, on_exit)
        end,
      },
    })

    local task = async.task(function()
      return header_transport:stream({ url = 'http://127.0.0.1:8080/v1/models' })
    end)
    local ok, response = task:pwait(1000)

    assert.is_true(ok, tostring(response))
    eq(200, response.status)
    eq('application/json', response.headers['content-type'])
    eq('{"ok":true}', response.body)
    eq(0, vim.fn.filereadable(header_path))
    eq(0, vim.fn.filereadable(config_path))
  end)

  it('rejects control characters in curl config values and settles once when consumer throws before exit', function()
    assert.has_error(function()
      transport:build_config({
        url = 'http://127.0.0.1:8080/v1/models',
        headers = { Authorization = 'Bearer secret\noutput = "/tmp/pwned"' },
      }, '/tmp/body', '/tmp/headers')
    end, 'curl config value cannot contain control characters')

    assert.has_error(function()
      transport:build_config({ url = 'http://127.0.0.1:8080/v1/models\r\n' }, '/tmp/body', '/tmp/headers')
    end, 'curl config value cannot contain control characters')

    local stdout_cb, exit_cb
    local late_transport = Transport({
      process = {
        system = function(_, opts, on_exit)
          stdout_cb = opts.stdout
          exit_cb = on_exit
          return { kill = function() end }
        end,
      },
    })
    local task = async.task(function()
      return late_transport:stream({ url = 'http://127.0.0.1:8080/v1/models' }, function()
        error('consumer boom', 0)
      end)
    end)
    assert.is_true(vim.wait(500, function()
      return stdout_cb ~= nil
    end, 5))
    stdout_cb(nil, 'data: {}\n')
    local ok, err = task:pwait(1000)
    eq(false, ok)
    eq('consumer boom', err)
    exit_cb({ code = 143 })
    vim.wait(20, function()
      return false
    end)
  end)
end)
