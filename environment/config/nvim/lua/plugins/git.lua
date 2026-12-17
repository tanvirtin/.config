return {
  {
    'tanvirtin/vgit.nvim',
    dir = '~/workspace/vgit.nvim',
    dependencies = { 'nvim-tree/nvim-web-devicons' },
    event = 'VimEnter',
    config = function()
      local libgit2 = vim.fn.expand('~/.local/opt/libgit2-1.9.8/lib/libgit2.dylib')
      require('vgit').setup({
        keymaps = {
          ['n <C-k>'] = 'hunk_up',
          {
            mode = 'n',
            key = '<C-j>',
            handler = 'hunk_down',
          },
        },
        settings = {
          libgit2 = {
            enabled = vim.fn.filereadable(libgit2) == 1,
            path = libgit2,
          },
          live_blame = {
            enabled = true,
          },
          live_gutter = {
            enabled = true,
          },
          scene = {
            diff_preference = 'unified',
            keymaps = { quit = '<C-c>' },
          },
          file_diff_view = {
            keymaps = {
              reset = 'r',
              stage = 'S',
              unstage = 'U',
              stage_hunk = 's',
              unstage_hunk = 'u',
              toggle_view = 't',
            },
          },
          status_diff_view = {
            keymaps = {
              reset = 'r',
              stage = 'S',
              unstage = 'U',
              stage_hunk = 's',
              unstage_hunk = 'u',
              toggle_view = 't',
            },
          },
        },
      })

      require('nvim_mcp.tools').register('git', require('nvim_mcp.tools.git'))
    end,
  },
}
