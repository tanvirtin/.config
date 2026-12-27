local providers = require('agent.providers')

local eq = assert.are.same

describe('providers:', function()
  it('backs off during local startup and keeps the context advertised by the router', function()
    local calls = 0
    local delays = {}
    local built, err = providers.build_model({
      model = 'llama-cpp/auto',
      retry = {
        max_attempts = 3,
        scheduler = {
          sleep = function(_, delay)
            delays[#delays + 1] = delay
          end,
        },
      },
      transport = {
        stream = function()
          calls = calls + 1
          if calls == 1 then return { code = 7 } end
          if calls == 2 then return { status = 503 } end
          return {
            status = 200,
            body = '{"data":[{"id":"q","meta":{"n_ctx":0},"status":{"value":"sleeping","args":["-c","8192"]}}]}',
          }
        end,
      },
    })
    eq(nil, err)
    eq({ 1, 2 }, delays)
    eq(8192, built.model:get_context_window())
  end)

  it('gives synchronous discovery time for every request and backoff', function()
    local async = require('core.async')
    local task = async.task
    local budget
    async.task = function(fn)
      local pending = task(fn)
      return {
        pwait = function(_, timeout)
          budget = timeout
          return pending:pwait(timeout)
        end,
      }
    end
    local ok, result = pcall(providers.fetch_catalog, {
      provider = 'llama-cpp',
      max_time = 5,
      retry = { max_attempts = 4, initial_delay = 1, max_delay = 8 },
      transport = {
        stream = function()
          return { status = 200, body = '{"data":[{"id":"ready"}]}' }
        end,
      },
    })
    async.task = task
    assert.is_true(ok, tostring(result))
    eq({ 'ready' }, result.ids)
    assert.is_true(budget >= (4 * 5 + 1 + 2 + 4) * 1000)
  end)

  it('bounds local discovery retries and stops immediately on permanent errors or opt-out', function()
    for _, case in ipairs({
      { status = 503, expected = 2 },
      { status = 401, expected = 1 },
      { status = 503, disabled = true, expected = 1 },
    }) do
      local calls = 0
      local built, err = providers.build_model({
        model = 'llama-cpp',
        retry = not case.disabled and { max_attempts = 2, initial_delay = 0 },
        transport = {
          stream = function()
            calls = calls + 1
            return { status = case.status }
          end,
        },
      })
      eq(nil, built)
      eq(case.expected, calls)
      assert.is_truthy(err:find('HTTP ' .. case.status))
    end
  end)

  it('lists providers whose IDs resolve to their catalog entries', function()
    local ids = {}
    for _, entry in ipairs(providers.get_catalog()) do
      assert.is_nil(ids[entry.id])
      ids[entry.id] = true
      assert.is_truthy(providers.get(entry.id))
    end
    assert.is_true(ids.google)
    assert.is_true(ids.gateway)
    assert.is_nil(ids.mlx)
    eq('https://api.openai.com/v1', providers.get('openai').base_url)
  end)

  it('splits a provider from a model name', function()
    eq({ provider = 'google', model = 'gemini-2.5-flash' }, providers.split('google/gemini-2.5-flash'))
    eq({ model = 'gemini-2.5-flash' }, providers.split('gemini-2.5-flash'))
  end)

  it('resolves a provider and model into a request target', function()
    local resolved = providers.resolve({ model = 'google/gemini-2.5-flash', api_key = 'key' })

    eq('google', resolved.id)
    eq('gemini-2.5-flash', resolved.model)
    eq('key', resolved.api_key)
    eq('chat-completions', resolved.protocol)
    eq('https://generativelanguage.googleapis.com/v1beta/openai', resolved.base_url)
  end)

  it('lets an explicit base url win', function()
    local resolved =
      providers.resolve({ provider = 'openai', model = 'm', api_key = 'k', base_url = 'http://localhost:9' })

    eq('http://localhost:9', resolved.base_url)
  end)

  it('uses the OpenCode credential store only for the official Go endpoint', function()
    local env = require('core.system.env')
    local original = env.var
    local data_home = vim.fn.tempname()
    local directory = vim.fs.joinpath(data_home, 'opencode')

    vim.fn.mkdir(directory, 'p')
    vim.fn.writefile({ '{"opencode":{"type":"api","key":"fixture"}}' }, vim.fs.joinpath(directory, 'auth.json'))

    env.var = function(name)
      if name == 'XDG_DATA_HOME' then return data_home end
    end

    local ok, resolved = pcall(providers.resolve, { model = 'opencode-go/deepseek-v4.1-flash' })
    local override_ok, override = pcall(providers.resolve, {
      model = 'opencode-go/deepseek-v4.1-flash',
      base_url = 'http://localhost:9/v1',
    })

    env.var = original
    vim.fn.delete(data_home, 'rf')

    assert.is_true(ok)
    eq('fixture', resolved.api_key)
    assert.is_true(override_ok)
    assert.is_nil(override)
  end)

  it('refuses a missing model', function()
    local resolved, err = providers.resolve({ provider = 'openai', api_key = 'k' })

    eq(nil, resolved)
    eq('OpenAI needs a model: pass provider/model or set DEFAULT_MODEL', err)
  end)

  it('refuses a missing key', function()
    local resolved, err = providers.resolve({ provider = 'google', model = 'm' })

    eq(nil, resolved)
    eq('Google AI Studio needs GOOGLE_GENERATIVE_AI_API_KEY or GEMINI_API_KEY', err)
  end)

  it('resolves a keyless provider without a key', function()
    local resolved = providers.resolve({ provider = 'ollama', model = 'qwen3' })

    eq('http://127.0.0.1:11434/v1', resolved.base_url)
  end)

  it('resolves a model from the configured provider', function()
    local previous = { vim.g.agent_model, vim.g.agent_api_key, vim.g.agent_url }

    vim.g.agent_model = 'openai/gpt-5.2'
    vim.g.agent_api_key = 'secret'
    vim.g.agent_url = 'http://localhost:1/v1'

    local model = (providers.build_model({}) or {}).model

    eq('openai/gpt-5.2', model.model_route)
    eq('http://localhost:1/v1/chat/completions', model:build_url())

    vim.g.agent_model, vim.g.agent_api_key, vim.g.agent_url = previous[1], previous[2], previous[3]
  end)

  it('resolves local model IDs with namespaces and keeps the endpoint keyless', function()
    local model = (
      providers.build_model({ model = 'vllm/Qwen/Qwen3-8B', base_url = 'http://localhost:9000/v1/' }) or {}
    ).model

    eq('vllm', model.provider_name)
    eq('Qwen/Qwen3-8B', model.model_name)
    eq('http://localhost:9000/v1/chat/completions', model:build_url())
    eq(nil, model:request_headers().Authorization)
  end)

  it('discovers local model IDs with a bodyless request and returns selectable IDs', function()
    local request
    local transport = {
      stream = function(_, target, on_line)
        request = target
        eq(nil, on_line)
        return { status = 200, code = 0, body = '{"data":[{"id":"org/z"},{"id":"a"},{"id":"a"},{"id":""}]}' }
      end,
    }

    eq(
      { 'a', 'org/z' },
      (providers.fetch_models({
        provider = 'lm-studio',
        base_url = 'http://localhost:1234/v1/',
        transport = transport,
      }) or {}).names
    )
    eq({ url = 'http://localhost:1234/v1/models', headers = { Accept = 'application/json' } }, request)
  end)

  it('requires a workspace URL for DashScope instead of guessing the key region', function()
    local model, err = providers.resolve({ provider = 'dashscope', model = 'qwen', api_key = 'fixture' })
    eq(nil, model)
    eq('Alibaba Cloud Model Studio needs a base URL', err)
  end)

  it('reports an unsupported protocol before constructing a model', function()
    local built, err = providers.build_model({ model = 'ollama/local', protocol = 'unsupported' })
    local model = built and built.model
    eq(nil, model)
    eq('unknown protocol: unsupported', err)
  end)

  it('returns the reason a model cannot be resolved', function()
    local built, err = providers.build_model({ provider = 'nope', model = 'x' })
    eq(nil, built)
    eq('unknown provider: nope', err)
  end)

  it('keeps endpoint overrides local to each provider', function()
    local llama = (providers.build_model({
      model = 'llama-cpp/qwen4',
      retry = true,
      env = { LLAMA_CPP_BASE_URL = 'http://127.0.0.1:9090/v1' },
    }) or {}).model
    local ollama = (providers.build_model({
      model = 'ollama/qwen4',
      env = { OLLAMA_BASE_URL = 'http://127.0.0.1:9191/v1' },
    }) or {}).model
    eq(true, llama:is_local())
    eq('http://127.0.0.1:9090/v1', llama:get_endpoint_key())
    eq(true, ollama:is_local())
    eq('http://127.0.0.1:9191/v1', ollama:get_endpoint_key())
  end)

  it('allows overriding the llama.cpp cache default without affecting cloud requests', function()
    local llama = assert(providers.build_model({ model = 'llama-cpp/qwen4' })).model
    local custom_llama = (providers.build_model({
      model = 'llama-cpp/qwen4',
      extra_body = { cache_prompt = false, top_k = 20 },
    }) or {}).model
    local cloud = (providers.build_model({
      model = 'openai/gpt-4o',
      api_key = 'sk-test',
    }) or {}).model

    eq({ cache_prompt = true }, llama.extra_body)
    eq({ cache_prompt = false, top_k = 20 }, custom_llama.extra_body)
    eq(nil, cloud.extra_body)
  end)

  it('identifies local servers by address even with a provider override', function()
    eq(true, providers.is_local_url('http://[::1]:8080/v1'))
    eq(
      false,
      (providers.build_model({ model = 'llama-cpp/qwen4', base_url = 'https://gpu.example.com/v1' }) or {}).model:is_local()
    )
  end)

  it('probes a local endpoint with short timeouts and reports reachability cleanly', function()
    local seen
    local reachable = providers.check_endpoint({
      provider = 'llama-cpp',
      transport = {
        stream = function(_, request)
          seen = request
          return { status = 200, code = 0, body = '{"data":[{"id":"qwen4-32b"}]}' }
        end,
      },
    })

    eq(true, reachable.reachable)
    eq(true, reachable.is_local)
    eq({ 'qwen4-32b' }, reachable.models)
    eq(2, seen.connect_timeout)
    eq(5, seen.max_time)

    local down = providers.check_endpoint({
      provider = 'llama-cpp',
      transport = {
        stream = function()
          return { code = 7, status = nil, body = '' }
        end,
      },
    })
    eq(false, down.reachable)
    eq(true, down.is_local)
    eq('model discovery connection failed', down.error)
  end)

  it('resolves endpoint metadata with env and global overrides without requiring a model', function()
    local endpoint = providers.resolve_endpoint({
      model = 'llama-cpp/qwen4',
      env = { LLAMA_CPP_BASE_URL = 'http://127.0.0.1:8888/v1' },
    })

    eq('llama-cpp', endpoint.id)
    eq('http://127.0.0.1:8888/v1', endpoint.base_url)
    eq(true, endpoint.local_server)
  end)

  it('prefers loaded models and reads router context sizes without overriding an explicit model', function()
    local options = {
      provider = 'llama-cpp',
      discover = true,
      transport = {
        stream = function()
          return {
            status = 200,
            code = 0,
            body = [[{"data":[
              {"id":"a","status":{"value":"sleeping","args":["--ctx-size=8192"]}},
              {"id":"b","status":{"value":"loaded","args":["-c","32768"]}}
            ]}]],
          }
        end,
      },
    }
    local built, err = providers.build_model(options)
    local model, ids = built and built.model, built and built.discovered
    eq(nil, err)
    eq({ 'a', 'b' }, ids)
    eq('b', model:get_model_name())
    eq(32768, model:get_context_window())
    options.model = 'a'
    local explicit = (providers.build_model(options) or {}).model
    eq('a', explicit:get_model_name())
    eq(8192, explicit:get_context_window())
  end)

  it('uses sorted model IDs when the router reports no loading status', function()
    local built, err = providers.build_model({
      model = 'llama-cpp',
      transport = {
        stream = function()
          return { status = 200, code = 0, body = '{"data":[{"id":"qwen4-b"},{"id":"qwen4-a"}]}' }
        end,
      },
    })
    local model, discovered = built and built.model, built and built.discovered

    eq(nil, err)
    eq('llama-cpp/qwen4-a', model.model_route)
    eq({ 'qwen4-a', 'qwen4-b' }, discovered)
  end)

  it('uses the context size of the auto-selected model', function()
    local auto_model = (providers.build_model({
      model = 'llama-cpp/auto',
      transport = {
        stream = function()
          return { status = 200, code = 0, body = '{"data":[{"id":"qwen4-live","meta":{"n_ctx":131072}}]}' }
        end,
      },
    }) or {}).model
    eq('llama-cpp/qwen4-live', auto_model.model_route)
    eq(131072, auto_model:get_context_window())
  end)

  it('explains why a local model could not be selected', function()
    local missing_result, missing_err = providers.build_model({
      provider = 'llama-cpp',
      transport = {
        stream = function()
          return { code = 7, status = nil, body = '' }
        end,
      },
    })
    eq(nil, missing_result)
    assert.is_truthy(missing_err:find('no loaded models', 1, true))
  end)

  it('allows discovery to yield inside an existing task', function()
    local core_async = require('core.async')
    local suspend = require('agent.suspend')
    local yielded = false
    local task = core_async.task(function()
      return providers.build_model({
        model = 'llama-cpp',
        transport = {
          stream = function()
            suspend.wait(function(done)
              vim.schedule(function()
                yielded = true
                done()
              end)
            end)
            return { status = 200, code = 0, body = '{"data":[{"id":"qwen4-async"}]}' }
          end,
        },
      })
    end)
    local ok, built_async, async_err = task:pwait(1000)
    eq(true, ok)
    eq(true, yielded)
    eq(nil, async_err)
    eq('llama-cpp/qwen4-async', built_async.model.model_route)
  end)

  it('reports transport exceptions through the endpoint probe', function()
    local thrown = providers.check_endpoint({
      provider = 'llama-cpp',
      transport = {
        stream = function()
          error('curl config value cannot contain control characters', 0)
        end,
      },
    })
    eq(false, thrown.reachable)
    assert.is_truthy(thrown.error:find('control characters', 1, true))
  end)

  it('keeps the requested model and its context on a remote Ollama endpoint', function()
    local lan_result, lan_err = providers.build_model({
      model = 'ollama/qwen3',
      base_url = 'https://gpu.lan.example/v1',
      discover = true,
      transport = {
        stream = function()
          return {
            status = 200,
            code = 0,
            body = '{"data":[{"id":"qwen3","context_length":65536},{"id":"llama3"}]}',
          }
        end,
      },
    })
    local lan_model, lan_discovered = lan_result and lan_result.model, lan_result and lan_result.discovered
    eq(nil, lan_err)
    eq('ollama/qwen3', lan_model.model_route)
    eq(false, lan_model:is_local())
    eq(65536, lan_model:get_context_window())
    eq({ 'llama3', 'qwen3' }, lan_discovered)
  end)
end)
