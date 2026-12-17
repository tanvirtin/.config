local checkout = vim.env.VGIT_DIR or vim.fn.expand('~/workspace/vgit.nvim')

return {
  {
    'tanvirtin/vgit.nvim',
    branch = 'alpha-v2.0.x',
    dir = vim.fn.isdirectory(checkout) == 1 and checkout or nil,
    dependencies = { 'nvim-tree/nvim-web-devicons' },
    event = 'VimEnter',
    config = function()
      local extension = vim.fn.has('mac') == 1 and 'dylib' or 'so'
      local libgit2 = vim.fn.expand('~/.local/opt/libgit2-1.9.8/lib/libgit2.' .. extension)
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
