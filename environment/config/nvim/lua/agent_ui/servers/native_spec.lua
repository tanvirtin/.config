local FakeModel = require('agent.models.FakeModel')
local native = require('agent_ui.servers.native')
local async = require('agent_ui.async')
local env = require('agent.testing.env')

local store = require('agent.store')
local fs = require('core.system.fs')

local eq = assert.are.same

describe('agent_ui.servers.native:', function()
  local original = store.get_root
  local root
  before_each(function()
    root = fs.tmpname()
    os.remove(root)
    fs.make_dir(root)
    store.get_root = function()
      return root
    end
  end)
  after_each(function()
    store.get_root = original
    fs.remove_dir(root)
  end)

  it('allows native retry defaults to be disabled or overridden', function()
    eq(4, native.build_model_options({}).retry.max_attempts)
    eq(false, native.build_model_options({ meta = { retry = false } }).retry)
    eq(2, native.build_model_options({ meta = { retry = { max_attempts = 2 } } }).retry.max_attempts)
  end)

  it('discovers every configured provider and always includes the requested target', function()
    local options = native.build_model_options({
      model = 'opencode-go/deepseek-v4.1-flash',
      meta = { providers = { 'opencode-go', 'llama-cpp' } },
    })
    eq('opencode-go', options.provider)
    eq('deepseek-v4.1-flash', options.model)
    eq({ 'opencode-go', 'llama-cpp' }, options.discover_providers)

    local switched = native.build_model_options({
      model = 'opencode-go/deepseek-v4.1-flash',
      meta = { providers = { 'opencode-go' } },
    }, 'llama-cpp/qwen4')
    eq('llama-cpp', switched.provider)
    eq('qwen4', switched.model)
    eq({ 'opencode-go', 'llama-cpp' }, switched.discover_providers)
  end)

  it('runs approved Lua against a live unsaved buffer and reports the result through ACP', function()
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'unsaved editor text' })

    local code = string.format('return vim.api.nvim_buf_get_lines(%d, 0, 1, false)[1]', buf)
    local denied = string.format('vim.api.nvim_buf_set_lines(%d, 0, 1, false, { \'changed\' })', buf)
    local tools, events, requests = {}, {}, {}
    local model = FakeModel({
      name = 'test-native',
      leader = true,
      script = { requests = 0 },
      env = env.freeze(),
      turns = {
        {
          blocks = {
            { tool_call = { name = 'buffer_read', id = 'buffer', args = { bufnr = buf } } },
            { tool_call = { name = 'shell', id = 'shell', args = { command = 'pwd' } } },
            { tool_call = { name = 'lua', id = 'read', args = { code = code } } },
            { tool_call = { name = 'lua', id = 'write', args = { code = denied } } },
          },
        },
        { blocks = { { text = 'Done.' } } },
      },
    })

    function model:request(history, settings, options)
      tools = vim.tbl_map(function(tool)
        return tool.name
      end, options.tools)

      return FakeModel.request(self, history, settings, options)
    end

    local dir = vim.fn.getcwd()
    local reason, err = async
      .run(function()
        local connection = assert(native.connect({}, dir, {
          model = function()
            return model
          end,
        }))
        local opened = assert(connection:new_session({ cwd = dir }))

        connection:attach(opened.id, {
          event = function(event)
            events[#events + 1] = event
          end,
          permission = function(request)
            requests[#requests + 1] = request.tool
            local input = request.input
            local allowed = request.tool == 'shell' or input and input.code == code

            return allowed and 'allow_once' or 'reject_once'
          end,
        })

        local stop, failure = connection:prompt(opened.id, { { type = 'text', text = 'Read the editor.' } })

        connection:close()

        return stop, failure
      end)
      :wait()

    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)

    vim.api.nvim_buf_delete(buf, { force = true })

    eq(nil, err)
    eq('end_turn', reason)
    eq(#require('nvim_mcp.agent_tools').NATIVE_TOOLS, #tools)
    assert.is_true(vim.tbl_contains(tools, 'buffer_write'))
    assert.is_true(vim.tbl_contains(tools, 'shell'))
    eq({ 'unsaved editor text' }, lines)

    eq({ 'shell', 'lua', 'lua' }, requests)
    local completed, rejected, shell, buffer

    for _, event in ipairs(events) do
      if event.kind == 'tool_update' and event.id == 'shell' and event.status == 'completed' then
        shell = event.output
      elseif event.kind == 'tool_update' and event.id == 'buffer' and event.status == 'completed' then
        buffer = event.output
      elseif event.kind == 'tool_update' and event.id == 'read' and event.status == 'completed' then
        completed = event.output
      elseif event.kind == 'tool_update' and event.id == 'write' then
        rejected = event.status
      end
    end

    assert.is_truthy(shell:find(dir, 1, true))
    assert.is_truthy(buffer:find('unsaved editor text', 1, true))
    eq('unsaved editor text', completed)
    eq('failed', rejected)
  end)

  it('intersects agent and session tools and strips write/exec tools when read_only is requested', function()
    local seen_tools, seen_settings
    local model = FakeModel({
      name = 'test-native-ro',
      leader = true,
      script = { requests = 0 },
      env = env.freeze(),
      turns = { { blocks = { { text = 'checked' } } } },
    })

    function model:request(history, settings, options)
      seen_settings = settings
      seen_tools = vim.tbl_map(function(tool)
        return tool.name
      end, options.tools)
      table.sort(seen_tools)
      return FakeModel.request(self, history, settings, options)
    end

    local dir = vim.fn.getcwd()
    local reason, err = async
      .run(function()
        local connection = assert(native.connect(
          {
            meta = { tools = { 'buffer_read', 'search', 'buffer_edit', 'lua' }, thinking = false },
          },
          dir,
          {
            model = function()
              return model
            end,
          }
        ))
        local opened = assert(connection:new_session({
          cwd = dir,
          meta = { read_only = true, tools = { 'buffer_read', 'lua', 'shell' } },
        }))
        local stop, failure = connection:prompt(opened.id, { { type = 'text', text = 'Inspect.' } })
        connection:close()
        return stop, failure
      end)
      :wait()

    eq(nil, err)
    eq('end_turn', reason)
    eq({ 'buffer_read' }, seen_tools)
    eq(false, seen_settings.enable_thinking)
    eq({ enable_thinking = false }, seen_settings.chat_template_kwargs)
  end)

  it('keeps qualified model switches on the selected provider without inheriting base settings', function()
    local spec = {
      model = 'llama-cpp/base',
      meta = { base_url = 'http://localhost:9988/v1', extra_body = { cache_prompt = true }, models = { 'base' } },
    }
    local selected
    local dir = vim.fn.getcwd()
    local result, err = async
      .run(function()
        local conn = assert(native.connect(spec, dir, {
          model = function(name)
            selected = native.build_model_options(spec, name)
            return { model = {} }
          end,
        }))
        local opened = assert(conn:new_session({ cwd = dir }))
        local options, problem = conn:use_model(opened.id, 'ollama/other')
        conn:close()
        return options, problem
      end)
      :wait()
    eq(nil, err)
    eq('ollama/other', result[1].current)
    eq('ollama', selected.provider)
    eq('other', selected.model)
    eq(nil, selected.base_url)
    eq(nil, selected.extra_body)
    local base = native.build_model_options(spec, 'llama-cpp/base')
    eq(spec.meta.base_url, base.base_url)
    eq(spec.meta.extra_body, base.extra_body)
  end)

  it('supports zero-config llama-cpp/auto through Workspace new_session without set_model rejection', function()
    local Workspace = require('agent_ui.session.Workspace')
    local agent = require('agent_ui.agents')
    local a = agent.Agent('qwen', {
      server = 'native',
      per_session = true,
      editor_mcp = false,
      model = 'llama-cpp/auto',
    })
    local dir = vim.fn.getcwd()
    local ws = Workspace(dir, {
      spawn = function(spec, cwd)
        return native.spawn(spec, cwd, {
          model = function(name)
            return {
              model = FakeModel({
                name = (not name or name == 'auto') and 'Qwen3-1.7B-Q8_0.gguf' or name,
                turns = { { blocks = { { text = 'ready' } } } },
                script = { requests = 0 },
                leader = true,
                env = env.freeze(),
              }),
              discovered = { 'Qwen3-1.7B-Q8_0.gguf' },
            }
          end,
        })
      end,
    })

    local session, err = async
      .run(function()
        return ws:new_session(a, { key = 'h9' })
      end)
      :wait()

    eq(nil, err)
    eq('Qwen3-1.7B-Q8_0.gguf', session:choice('model').value)
    ws:close()
  end)

  it('disambiguates discovered local model IDs that start with another provider name', function()
    local spec = { model = 'llama-cpp', meta = { base_url = 'http://127.0.0.1:8080/v1' } }
    local seen_opts
    local dir = vim.fn.getcwd()
    local outcome, err = async
      .run(function()
        local conn = assert(native.connect(spec, dir, {
          model = function(name)
            seen_opts = native.build_model_options(spec, name)
            local fake = FakeModel({
              name = 'openai/gpt-oss-20b',
              turns = { { blocks = { { text = 'ok' } } } },
              script = { requests = 0 },
              leader = true,
              env = env.freeze(),
            })
            fake.get_provider_name = function()
              return 'llama-cpp'
            end
            return { model = fake, discovered = { 'openai/gpt-oss-20b' } }
          end,
        }))
        local session_info = assert(conn:new_session({ cwd = dir }))
        local next_opts, problem = conn:use_model(session_info.id, session_info.options[1].current)
        conn:close()
        return { opened = session_info, switched = next_opts }, problem
      end)
      :wait()

    eq(nil, err)
    eq('llama-cpp/openai/gpt-oss-20b', outcome.opened.options[1].current)
    eq('llama-cpp/openai/gpt-oss-20b', outcome.switched[1].current)
    eq('llama-cpp', seen_opts.provider)
    eq('openai/gpt-oss-20b', seen_opts.model)
    eq('http://127.0.0.1:8080/v1', seen_opts.base_url)
  end)

  it('supports ask, accept_edits, plan, and auto modes through ACP config options', function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello' })

    local seen_tools, requests = {}, {}
    local model = FakeModel({
      name = 'test-modes',
      leader = true,
      script = { requests = 0 },
      env = env.freeze(),
      turns = {
        {
          blocks = {
            {
              tool_call = {
                name = 'buffer_edit',
                id = 'edit-1',
                args = { bufnr = buf, old_string = 'hello', new_string = 'edited' },
              },
            },
            { tool_call = { name = 'shell', id = 'shell-1', args = { command = 'pwd' } } },
          },
        },
        { blocks = { { text = 'accept_edits done' } } },
        { blocks = { { text = 'plan done' } } },
        {
          blocks = {
            { tool_call = { name = 'shell', id = 'shell-2', args = { command = 'pwd' } } },
          },
        },
        { blocks = { { text = 'auto done' } } },
      },
    })

    function model:request(history, settings, options)
      seen_tools[#seen_tools + 1] = vim.tbl_map(function(tool)
        return tool.name
      end, options.tools)
      return FakeModel.request(self, history, settings, options)
    end

    local dir = vim.fn.getcwd()
    local outcome, err = async
      .run(function()
        local conn = assert(native.connect({}, dir, {
          model = function()
            return model
          end,
        }))
        local opened = assert(conn:new_session({ cwd = dir }))
        conn:attach(opened.id, {
          permission = function(req)
            requests[#requests + 1] = req.tool
            return 'allow_once'
          end,
        })

        local mode_opt = opened.options[#opened.options]
        local accept_opts = assert(conn:set_option(opened.id, 'mode', 'accept_edits'))
        assert(conn:prompt(opened.id, { { type = 'text', text = 'edit and run' } }))

        local plan_opts = assert(conn:set_option(opened.id, 'mode', 'plan'))
        assert(conn:prompt(opened.id, { { type = 'text', text = 'plan only' } }))

        local auto_opts = assert(conn:set_option(opened.id, 'mode', 'auto'))
        assert(conn:prompt(opened.id, { { type = 'text', text = 'run freely' } }))

        conn:close()
        return {
          initial = mode_opt.current,
          accept = accept_opts[#accept_opts].current,
          plan = plan_opts[#plan_opts].current,
          auto = auto_opts[#auto_opts].current,
        }
      end)
      :wait()

    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    vim.api.nvim_buf_delete(buf, { force = true })

    eq(nil, err)
    eq({ initial = 'ask', accept = 'accept_edits', plan = 'plan', auto = 'auto' }, outcome)
    eq({ 'edited' }, lines)
    eq({ 'shell' }, requests)
    assert.is_false(vim.tbl_contains(seen_tools[3], 'buffer_edit'))
    assert.is_false(vim.tbl_contains(seen_tools[3], 'shell'))
  end)

  it('locks read-only native sessions to plan mode and rejects escalation', function()
    local dir = vim.fn.getcwd()
    local outcome, err = async
      .run(function()
        local conn = assert(native.connect({}, dir, {
          model = function()
            return FakeModel({
              name = 'test-ro-lock',
              leader = true,
              script = { requests = 0 },
              env = env.freeze(),
              turns = { { blocks = { { text = 'ok' } } } },
            })
          end,
        }))
        local opened = assert(conn:new_session({ cwd = dir, meta = { read_only = true } }))
        local _, escalate_err = conn:set_option(opened.id, 'mode', 'auto')
        conn:close()
        return { mode = opened.options[#opened.options], escalate_err = escalate_err }
      end)
      :wait()

    eq(nil, err)
    eq('plan', outcome.mode.current)
    eq(1, #outcome.mode.choices)
    assert.is_truthy(outcome.escalate_err)
  end)

  it('injects live local runtime identity into the system prompt for provider-backed models', function()
    local seen_system
    local model = FakeModel({
      name = 'llama-cpp/Qwen4-35B-A3B-UD-Q4_K_M',
      leader = true,
      script = { requests = 0 },
      env = env.freeze(),
      turns = { { blocks = { { text = 'i am local qwen4' } } } },
    })
    model.get_provider_name = function()
      return 'llama-cpp'
    end
    model.is_local = function()
      return true
    end
    function model:request(history, settings, options)
      seen_system = history[1] and history[1].blocks[1] and history[1].blocks[1].content
      return FakeModel.request(self, history, settings, options)
    end

    local dir = vim.fn.getcwd()
    local stop, err = async
      .run(function()
        local conn = assert(native.connect({}, dir, {
          model = function()
            return model
          end,
        }))
        local opened = assert(conn:new_session({ cwd = dir }))
        local reason, failure = conn:prompt(opened.id, { { type = 'text', text = 'Who are you?' } })
        conn:close()
        return reason, failure
      end)
      :wait()

    eq(nil, err)
    eq('end_turn', stop)
    assert.is_truthy(seen_system:find('served locally via llama-cpp', 1, true))
    assert.is_truthy(seen_system:find('llama-cpp/Qwen4-35B-A3B-UD-Q4_K_M', 1, true))
    assert.is_truthy(seen_system:find('Workspace: ' .. dir, 1, true))
  end)
end)
