local eq = assert.are.same

local check = require('architecture.support.check')
local rules = require('architecture.support.rules')
local project = require('architecture.support.project')
local source = require('architecture.support.source')

describe('function names:', function()
  it('names functions and methods after an action in production modules', function()
    local modules = { project.load('init.lua') }
    vim.list_extend(modules, project.scan('lua'))

    eq(
      {},
      check.check_budgets(modules, function(module, report)
        for _, definition in ipairs(source.named_functions(module.root, module.source)) do
          if not rules.is_action_name(definition.name) then
            report(
              definition.line,
              definition.qualified_name
                .. ' should start with a verb, such as get, find, build, or validate;'
                .. ' if it already does, add that verb to FUNCTION_ACTIONS in support/rules.lua'
            )
          end
        end
      end, { budgets = rules.BUDGETS.FUNCTION_NAMES, budget_name = 'budgets.FUNCTION_NAMES' })
    )
  end)

  it('checks declarations and function assignments while leaving anonymous callbacks alone', function()
    local text = [[
local function image() end
function Run:_find_image_output() end
function Run:is_ready() end
Run.output = function() end
Run["getImage"] = function() end
local response_parts = function() end
local callbacks = { done = function() end }
subscribe(function() end)
function Run:constructor() end
function Run:__tostring() end
]]
    local rejected = {}
    local definitions = source.named_functions(source.tree(text), text)
    eq(8, #definitions)

    for _, definition in ipairs(definitions) do
      if not rules.is_action_name(definition.name) then rejected[#rejected + 1] = definition.name end
    end

    eq({ 'image', 'output', 'response_parts' }, rejected)
  end)
end)
