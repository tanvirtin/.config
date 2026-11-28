local config = require('config')

return {
  {
    'tanvirtin/monokai.nvim',
    lazy = false,
    priority = 1000,
    config = function()
      if config.colorscheme == 'monokai' then vim.cmd.colorscheme('monokai') end
    end,
  },
}
