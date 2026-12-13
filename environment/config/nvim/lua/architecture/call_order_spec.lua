local eq = assert.are.same

local check = require('architecture.support.check')
local rules = require('architecture.support.rules')
local project = require('architecture.support.project')
local source = require('architecture.support.source')

describe('function definition order:', function()
  it('defines functions and methods before calling them in the same module', function()
    eq(
      {},
      check.modules(project.scan('lua'), function(module, report)
        for _, call in ipairs(source.forward_calls(module.root, module.source)) do
          local edge = call.caller .. ' -> ' .. call.callee
          local message =
            string.format('%s calls %s before its definition on line %d', call.caller, call.callee, call.declared)

          report(call.line, message, module.path .. ':' .. edge)
        end
      end, { allow = rules.FORWARD_CALLS, allowlist_name = 'FORWARD_CALLS' })
    )
  end)

  it('resolves self calls, qualified calls and bare module helpers', function()
    local text = [[
local function first() return later() end
local later = function() end
function Run:main()
  each(function() self:send() end)
  Other.finish()
end
function Run:send() self:send() end
Other.finish = function() end
Run.start = function(self) self:stop() end
function Run:stop() end
]]

    eq({
      { caller = 'first', callee = 'later', line = 1, declared = 2 },
      { caller = 'Run.main', callee = 'Run.send', line = 4, declared = 7 },
      { caller = 'Run.main', callee = 'Other.finish', line = 5, declared = 8 },
      { caller = 'Run.start', callee = 'Run.stop', line = 9, declared = 10 },
    }, source.forward_calls(source.tree(text), text))
  end)

  it('respects receiver identity and source order even within one line', function()
    local text = [[
local M, Other = {}, {}
function M:run() self:finish() end
function Other:finish() end
M.start(); function M.start() return M.start() end
]]

    eq({
      { caller = '<module>', callee = 'M.start', line = 4, declared = 4 },
    }, source.forward_calls(source.tree(text), text))
  end)
end)
