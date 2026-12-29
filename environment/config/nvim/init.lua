vim.env.NVIM_LOG_FILE = '/dev/null'

if vim.async == nil or vim.hl.hl_op == nil or vim.api.nvim_win_resize == nil then error('tin neovim is outdated') end

require('ui.vex').install_loader()

require('config.jit')
require('config.options')
require('ui.notifier').setup()
require('config.lazy')
require('config.keymaps')
require('config.autocmds')
require('config.diagnostics')
require('surfaces.select').setup()
require('agent_ui').setup()
require('features.Agent')():setup()
