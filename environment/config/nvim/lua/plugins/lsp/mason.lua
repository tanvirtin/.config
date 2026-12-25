local config = require('config')
local fs = require('core.system.fs')
local process = require('core.system.process')

local cache = {}
local runtime = {}

runtime.REQUIREMENTS = {
  ts_ls = 'npm',
  eslint = 'npm',
  html = 'npm',
  cssls = 'npm',
  jsonls = 'npm',
  graphql = 'npm',
  yamlls = 'npm',
  bashls = 'npm',
  prettier = 'npm',
  stylelint = 'npm',
  gopls = 'go',
  goimports = 'go',
  basedpyright = 'python310',
}

function runtime.get_version(command, flag)
  if fs.exepath(command) == '' then return nil end

  local ok, result = pcall(function()
    return process.system({ command, flag }, { text = true }):wait(3000)
  end)
  if not ok or result.code ~= 0 then return nil end

  return (result.stdout or '') .. (result.stderr or '')
end

function runtime.has_python310()
  local output = runtime.get_version('python3', '--version') or ''
  local major, minor = output:match('(%d+)%.(%d+)')

  major, minor = tonumber(major), tonumber(minor)
  return major ~= nil and (major > 3 or (major == 3 and (minor or 0) >= 10))
end

function runtime.is_available(requirement)
  if cache[requirement] ~= nil then return cache[requirement] end

  local available
  if requirement == 'python310' then
    available = runtime.has_python310()
  else
    available = runtime.get_version(requirement, requirement == 'go' and 'version' or '--version') ~= nil
  end

  cache[requirement] = available
  return available
end

function runtime.filter_packages(names)
  local filtered = {}

  for _, name in ipairs(names) do
    local requirement = runtime.REQUIREMENTS[name]
    if not requirement or runtime.is_available(requirement) then filtered[#filtered + 1] = name end
  end

  return filtered
end

return {
  {
    'williamboman/mason.nvim',
    cmd = 'Mason',
    build = ':MasonUpdate',
    opts = {},
  },
  {
    'williamboman/mason-lspconfig.nvim',
    dependencies = { 'williamboman/mason.nvim' },
    lazy = true,
    opts = function()
      return {
        ensure_installed = runtime.filter_packages(config.lsp_servers),
        automatic_installation = false,
        automatic_enable = false,
      }
    end,
  },
  {
    'WhoIsSethDaniel/mason-tool-installer.nvim',
    dependencies = { 'williamboman/mason.nvim' },
    event = 'VeryLazy',
    opts = function()
      return {
        ensure_installed = runtime.filter_packages(config.mason_tools),
        auto_update = false,
        run_on_start = true,
      }
    end,
    config = function(_, opts)
      local installer = require('mason-tool-installer')

      installer.setup(opts)
      installer.run_on_start()
    end,
  },
}
