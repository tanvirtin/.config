local eq = assert.are.same

local Mount = require('ui.pact.Mount')
local loader = require('ui.pact.loader')
local client = require('agent_ui.client')
local pact_bridge = require('agent_ui.ui.pact_bridge')

local function compile_pact_file(pact_path)
  local mod, err = loader.compile_file(pact_path)
  assert.is_nil(err)
  return mod
end

describe('agent_ui.ui.pact_bridge:', function()
  it('merges repeated tool updates into a normalized Thread snapshot', function()
    local session = {
      key = 'h6',
      history = {
        { kind = 'plan', entries = { { content = 'step' } } },
        {
          kind = 'tool_call',
          id = 't1',
          title = 'Edit a.lua',
          status = 'in_progress',
          diffs = { { path = '/a.lua' } },
        },
        { kind = 'tool_update', id = 't1', status = 'done', diffs = { { path = '/a.lua' } } },
        { kind = 'tool_update', id = 't2', title = 'Tests', status = 'error', diffs = {} },
      },
    }

    local snapshot = pact_bridge.build_thread_snapshot(session)
    eq('h6', snapshot.id)
    eq(2, #snapshot.tools)
    eq('completed', snapshot.tools[1].status)
    eq({ { path = '/a.lua' } }, snapshot.tools[1].diffs)
    eq('failed', snapshot.tools[2].status)
  end)

  it('streams live session updates through AgentSession into a compiled .pact view', function()
    local root = vim.fn.fnamemodify(vim.fn.getcwd(), ':h:h:h')
    local mod = compile_pact_file(root .. '/docs/pact/agent_feed.pact')
    local session = {
      key = 'live-1',
      history = {
        { kind = 'tool_call', id = 't1', title = 'Read file', status = 'in_progress', diffs = {} },
      },
    }

    local listeners = {}
    local orig_on = client.on
    client.on = function(_, cb)
      listeners[#listeners + 1] = cb
      return function()
        listeners[#listeners] = nil
      end
    end

    pact_bridge.register_services()

    local ok, err = pcall(function()
      local mount = Mount(mod.LiveTranscript, {
        strict_ports = true,
        session = session,
        host = { capability = { pixels = false } },
      })
      assert.is_true(mount:render())
      assert.is_truthy(table.concat(mount.buffer:get_lines(0, -1), '\n'):find('* running Read file', 1, true))

      session.history[2] = {
        kind = 'tool_update',
        id = 't1',
        status = 'completed',
        diffs = { { path = '/src/app.lua' } },
      }
      for _, cb in ipairs(listeners) do
        cb(session)
      end

      assert.is_truthy(table.concat(mount.buffer:get_lines(0, -1), '\n'):find('* completed Read file', 1, true))
      mount:unmount()
      eq({}, listeners)
    end)

    pact_bridge.unregister_services()
    client.on = orig_on
    assert.is_true(ok, err)
  end)
end)
