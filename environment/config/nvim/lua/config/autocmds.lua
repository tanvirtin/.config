local lazy = require('core.lazy')
local config = require('config')
local pact_preview = require('ui.pact.preview')
local pact_plugins = require('ui.pact.plugins')
local vex = require('ui.vex')
local lint = lazy('lint')

local augroup = vim.api.nvim_create_augroup
local autocmd = vim.api.nvim_create_autocmd

augroup('YankHighlight', { clear = true })
autocmd('TextYankPost', {
  group = 'YankHighlight',
  callback = function()
    vim.hl.hl_op()
  end,
})

if config.features.lint_on_save then
  augroup('Linting', { clear = true })
  autocmd({ 'BufWritePost', 'BufReadPost', 'InsertLeave' }, {
    group = 'Linting',
    callback = function()
      lint.try_lint()
    end,
  })
end

augroup('AutoReload', { clear = true })
autocmd({ 'FocusGained', 'BufEnter', 'CursorHold', 'CursorHoldI' }, {
  group = 'AutoReload',
  command = 'checktime',
})

require('features.LiveReload')():register_events()

pact_preview.register_command()
pact_plugins.register_commands()
pact_plugins.load_dir()
vex.register_commands()
vex.activate_plugins()

require('core.system.shutdown').setup()
