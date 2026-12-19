local eq = assert.are.same

local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

describe('the editor tools, surfaces, sources and ui:', function()
  it('never reach up into the agent_ui', function()
    local found = {}

    for _, root in ipairs(rules.ROOTS) do
      for _, module in ipairs(project.scan(root)) do
        for _, require in ipairs(module.requires) do
          if require.literal and rules.prefix(require.name, 'agent_ui') then
            found[#found + 1] = string.format('%s:%d: %s %s', module.path, require.line, require.call, require.name)
          end
        end
      end
    end

    eq({}, found)
  end)
end)
