local process = require('core.system.process')

local lazypath = vim.fn.stdpath('data') .. '/lazy/lazy.nvim'
local revision = '306a05526ada86a7b30af95c5cc81ffba93fef97'
if not vim.uv.fs_stat(lazypath) then
  local clone = process
    .system({
      'git',
      'clone',
      '--filter=blob:none',
      'https://github.com/folke/lazy.nvim.git',
      '--no-checkout',
      lazypath,
    })
    :wait()
  assert(clone.code == 0, clone.stderr)
  local checkout = process.system({ 'git', '-C', lazypath, 'checkout', '--detach', revision }):wait()
  assert(checkout.code == 0, checkout.stderr)
end
local head = process.system({ 'git', '-C', lazypath, 'rev-parse', 'HEAD' }):wait()
local changes = process
  .system({
    'git',
    '-C',
    lazypath,
    '-c',
    'core.fsmonitor=false',
    'status',
    '--ignored',
    '--porcelain',
    '--',
    'lua',
    'plugin',
  })
  :wait()
assert(head.code == 0 and head.stdout == revision .. '\n', 'Restore the pinned lazy.nvim checkout before startup')
assert(changes.code == 0 and changes.stdout == '', 'Restore a clean lazy.nvim checkout before startup')
vim.opt.rtp:prepend(lazypath)

require('lazy').setup({
  local_spec = false,
  spec = {
    { import = 'plugins' },
  },
  defaults = {
    lazy = false,
  },
  install = {
    colorscheme = { 'monokai' },
  },
  checker = {
    enabled = false,
  },
  performance = {
    rtp = {
      disabled_plugins = {
        'gzip',
        'tarPlugin',
        'tohtml',
        'tutor',
        'zipPlugin',
      },
    },
  },
})
