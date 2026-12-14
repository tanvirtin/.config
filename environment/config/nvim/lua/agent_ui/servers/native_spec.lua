local FakeModel = require('agent.models.FakeModel')
local native = require('agent_ui.servers.native')
local async = require('agent_ui.async')
local env = require('agent.testing.env')

local eq = assert.are.same

describe('agent_ui.servers.native:', function()
  it('runs approved Lua against a live unsaved buffer and reports the result through ACP', function()
    local buf = vim.api.nvim_create_buf(false, true)

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'unsaved editor text' })

    local code = string.format('return vim.api.nvim_buf_get_lines(%d, 0, 1, false)[1]', buf)
    local denied = string.format('vim.api.nvim_buf_set_lines(%d, 0, 1, false, { \'changed\' })', buf)
    local tools, events = {}, {}
    local model = FakeModel({
      name = 'test-native',
      leader = true,
      script = { requests = 0 },
      env = env.freeze(),
      turns = {
        {
          blocks = {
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
          spawn = function(agent, cwd)
            return native.spawn(agent, cwd, {
              model = function()
                return model
              end,
            })
          end,
        }))
        local opened = assert(connection:new_session({ cwd = dir }))

        connection:attach(opened.id, {
          event = function(event)
            events[#events + 1] = event
          end,
          permission = function(request)
            local input = request.input
            local allowed = input and input.code == code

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
    eq({ 'lua' }, tools)
    eq({ 'unsaved editor text' }, lines)

    local completed, rejected

    for _, event in ipairs(events) do
      if event.kind == 'tool_update' and event.id == 'read' and event.status == 'completed' then
        completed = event.output
      elseif event.kind == 'tool_update' and event.id == 'write' then
        rejected = event.status
      end
    end

    eq('unsaved editor text', completed)
    eq('failed', rejected)
  end)
end)
