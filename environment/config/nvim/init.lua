if vim.async == nil then error('tin neovim is outdated') end

require('config.jit')
require('config.options')
require('ui.notifier').setup()
require('config.lazy')
require('config.keymaps')
require('config.autocmds')
require('config.diagnostics')
require('surfaces.select').setup()
require('harness').setup()
