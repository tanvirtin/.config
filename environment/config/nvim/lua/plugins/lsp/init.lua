local list = require('core.utils.list')
local mason = require('plugins.lsp.mason')
local object = require('core.utils.object')

return list.extend({
  {
    'neovim/nvim-lspconfig',
    event = { 'BufReadPre', 'BufNewFile' },
    dependencies = {
      'williamboman/mason.nvim',
      'williamboman/mason-lspconfig.nvim',
      'saghen/blink.cmp',
    },
    config = function()
      vim.diagnostic.config({
        virtual_text = {
          prefix = '●',
          spacing = 2,
        },
        signs = true,
        underline = true,
        update_in_insert = false,
      })

      local servers = require('plugins.lsp.servers')
      local capabilities = require('blink.cmp').get_lsp_capabilities()
      capabilities.offset_encoding = 'utf-16'

      for server_name, server_config in pairs(servers) do
        server_config.capabilities = capabilities
        vim.lsp.config(server_name, server_config)
      end

      vim.lsp.enable(object.keys(servers))
    end,
  },
}, mason)
