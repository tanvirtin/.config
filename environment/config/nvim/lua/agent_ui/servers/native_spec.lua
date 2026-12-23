local FakeModel = require('agent.models.FakeModel')
local native = require('agent_ui.servers.native')
local async = require('agent_ui.async')
local env = require('agent.testing.env')

local tools_registry = require('nvim_mcp.tools')
local git = require('nvim_mcp.tools.git')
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
    tools_registry.register('git', git)
  end)
  after_each(function()
    tools_registry.unregister('git')
    store.get_root = original
    fs.remove_dir(root)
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
    eq(13, #tools)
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

  it('supports zero-config llama-cpp/auto through Workspace new_session without set_model rejection', function()
    local Workspace = require('agent_ui.session.Workspace')
    local agent = require('agent_ui.agent')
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
            return FakeModel({
              name = (not name or name == 'auto') and 'Qwen3-1.7B-Q8_0.gguf' or name,
              turns = { { blocks = { { text = 'ready' } } } },
              script = { requests = 0 },
              leader = true,
              env = env.freeze(),
            }),
              nil,
              { 'Qwen3-1.7B-Q8_0.gguf' }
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
end)
