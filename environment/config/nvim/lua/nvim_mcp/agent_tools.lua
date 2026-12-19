local json = require('core.utils.json')
local Tool = require('agent.tools.Tool')
local tools = require('nvim_mcp.tools')
local object = require('core.utils.object')
local Declaration = require('agent.tools.Declaration')

local agent_tools = {}

agent_tools.SYSTEM = table.concat({
  'You are running inside the user\'s Neovim.',
  'Use the lua tool and vim.api to read and edit live buffers, including unsaved changes.',
  'Keep answers short and concrete.',
}, ' ')

function agent_tools.build(options)
  options = options or {}

  local out = {}

  for _, entry in ipairs(tools.entries()) do
    local wanted = options.names == nil or object.contains(options.names, entry.name)

    if wanted then
      out[#out + 1] = Tool({
        name = entry.name,
        timeout = options.timeout,
        run = function(args)
          local value = tools.run(entry.name, args, options.caller or '', options.waited)

          if value == nil or value == json.null then return 'ok' end

          return value
        end,
        declaration = Declaration.build({
          name = entry.name,
          description = entry.summary,
          params = entry.params,
        }),
      })
    end
  end

  return out
end

function agent_tools.lua()
  local tool = assert(agent_tools.build({ names = { 'lua' } })[1])

  tool.declined = 'Lua script declined'
  tool.build_permission_request = function(args)
    if type(args.code) ~= 'string' or args.code == '' then return nil, 'Lua code is required' end

    return {
      title = 'Run Lua in Neovim',
      content = { { type = 'content', content = { type = 'text', text = args.code } } },
    }
  end

  return tool
end

function agent_tools.names()
  return object.map(function(entry)
    return entry.name
  end, tools.entries())
end

return agent_tools
