local eq = assert.are.same

local check = require('architecture.support.check')
local project = require('architecture.support.project')
local rules = require('architecture.support.rules')
local source = require('architecture.support.source')

describe('Neovim access:', function()
  it('routes runtime vim access through core and locks in each removed exception', function()
    local modules = { project.load('init.lua') }
    vim.list_extend(modules, project.scan('lua'))

    eq(
      {},
      check.modules(modules, function(module, report)
        if module.path:match('^lua/core/') or module.path:match('^lua/architecture/') then return end

        for _, access in ipairs(source.vim_accesses(module.root, module.source)) do
          report(access.line, 'use a core wrapper for ' .. access.path, module.path .. ':' .. access.path)
        end
      end, { allow = rules.VIM_ACCESSES, allowlist_name = 'VIM_ACCESSES' })
    )
  end)

  it('keeps table copies and extensions in core.utils.object, including in tests and scripts', function()
    local modules = { project.load('init.lua') }
    local wrapped = { deepcopy = 'deep_copy', tbl_extend = 'extend', tbl_deep_extend = 'assign' }

    for _, root in ipairs({ 'lua', 'bench', 'scripts' }) do
      vim.list_extend(modules, project.scan(root, true))
    end

    eq(
      {},
      check.modules(modules, function(module, report)
        if module.path == 'lua/core/utils/object.lua' then return end

        for _, access in ipairs(source.vim_accesses(module.root, module.source)) do
          local name = wrapped[access.name]
          if name then report(access.line, 'use object.' .. name) end
        end
      end)
    )
  end)

  it('catches aliases and bracket access while ignoring comments, strings and unrelated fields', function()
    local text = [[
local editor = vim
local extend = vim['tbl_extend']
local cmd = vim.api.nvim_command
local other = state.vim
local literal = 'vim.fn' -- vim.cmd
]]
    eq({
      { name = '<global>', path = 'vim', line = 1 },
      { name = 'tbl_extend', path = 'vim[\'tbl_extend\']', line = 2 },
      { name = 'api', path = 'vim.api.nvim_command', line = 3 },
    }, source.vim_accesses(source.tree(text), text))
  end)
end)
