local event = require('core.event')
local fs = require('core.system.fs')
local Buffer = require('core.editor.Buffer')
local notifier = require('ui.notifier')
local loader = require('ui.pact.loader')

local plugins = {}

plugins._active = {}
plugins._watch_group = nil

function plugins.resolve_dir()
  return fs.joinpath(loader.resolve_dir(), 'plugins')
end

function plugins._resolve_path(path_or_name)
  if not path_or_name or path_or_name == '' then return nil, 'missing pact plugin path' end
  if fs.exists(path_or_name) then return fs.full_path(path_or_name) end

  local normalized = loader.normalize_name(path_or_name)
  local in_plugins = fs.joinpath(plugins.resolve_dir(), normalized .. '.pact')
  if fs.exists(in_plugins) then return fs.full_path(in_plugins) end

  local in_pact = fs.joinpath(loader.resolve_dir(), normalized .. '.pact')
  if fs.exists(in_pact) then return fs.full_path(in_pact) end

  return nil, 'pact plugin not found: ' .. tostring(path_or_name)
end

function plugins._find_entry(path_or_name)
  if not path_or_name or path_or_name == '' then return nil end

  local direct = plugins._active[path_or_name]
  if direct then return direct end

  local resolved = plugins._resolve_path(path_or_name)
  if resolved and plugins._active[resolved] then return plugins._active[resolved] end

  local normalized = loader.normalize_name(path_or_name)
  for _, entry in pairs(plugins._active) do
    if entry.name == normalized then return entry end
  end

  return nil
end

function plugins._activate_resolved(resolved, opts)
  opts = opts or {}
  local mod, err = loader.compile_file(resolved, { target = 'nvim', bin = opts.bin })
  if not mod then return nil, err end
  if type(mod.activate) ~= 'function' then
    return nil, 'pact file ' .. resolved .. ' does not declare a statusline or popup plugin'
  end

  local prev = plugins._active[resolved]
  local ok, act_err = pcall(mod.activate, opts)
  if not ok then return nil, tostring(act_err) end

  if prev and prev.mod ~= mod and type(prev.mod.deactivate) == 'function' then pcall(prev.mod.deactivate) end

  local entry = {
    path = resolved,
    name = loader.normalize_name(fs.basename(resolved)),
    mod = mod,
    opts = opts,
  }
  plugins._active[resolved] = entry
  return entry
end

function plugins._ensure_watcher()
  if plugins._watch_group then return plugins._watch_group end

  plugins._watch_group = event.augroup('pact.plugins.watch')
  plugins._watch_group.on('BufWritePost', function(ev)
    local saved = ev and ev.match and fs.full_path(ev.match) or nil
    local existing = saved and plugins._active[saved] or nil
    if not existing then return end

    local next_entry, err = plugins._activate_resolved(existing.path, existing.opts)
    if not next_entry then notifier.warn('Pact plugin reload failed: ' .. tostring(err)) end
  end, { pattern = '*.pact' })

  return plugins._watch_group
end

function plugins.load(path_or_name, opts)
  local resolved, resolve_err = plugins._resolve_path(path_or_name)
  if not resolved then return nil, resolve_err end

  local entry, err = plugins._activate_resolved(resolved, opts)
  if not entry then return nil, err end

  plugins._ensure_watcher()
  return entry
end

function plugins.reload(path_or_name)
  local entry = plugins._find_entry(path_or_name)
  if not entry then return false, 'pact plugin not active: ' .. tostring(path_or_name) end

  local next_entry, err = plugins._activate_resolved(entry.path, entry.opts)
  if not next_entry then return false, err end
  return true
end

function plugins.unload(path_or_name)
  local entry = plugins._find_entry(path_or_name)
  if not entry then return false, 'pact plugin not active: ' .. tostring(path_or_name) end

  plugins._active[entry.path] = nil
  if entry.mod and type(entry.mod.deactivate) == 'function' then pcall(entry.mod.deactivate) end
  return true
end

function plugins.unload_all()
  local paths = {}
  for path in pairs(plugins._active) do
    paths[#paths + 1] = path
  end
  for _, path in ipairs(paths) do
    plugins.unload(path)
  end
  return plugins
end

function plugins.list()
  local out = {}
  for _, entry in pairs(plugins._active) do
    out[#out + 1] = { name = entry.name, path = entry.path }
  end
  table.sort(out, function(a, b)
    return a.name < b.name
  end)
  return out
end

function plugins.load_dir(dir, opts)
  local target_dir = dir or plugins.resolve_dir()
  local files = fs.glob(fs.joinpath(target_dir, '*.pact'))
  table.sort(files)

  local loaded = {}
  local errors = {}
  for _, file in ipairs(files) do
    local entry, err = plugins.load(file, opts)
    if entry then
      loaded[#loaded + 1] = entry
    else
      errors[#errors + 1] = { path = file, error = err }
    end
  end

  return { loaded = loaded, errors = errors }
end

function plugins._resolve_command_target(args)
  if args and args ~= '' then return args end
  local current = Buffer(0):get_name()
  if current and current:match('%.pact$') then return current end
  return nil
end

function plugins.register_commands()
  event.command('PactPlugin', function(cmd_opts)
    local target = plugins._resolve_command_target(cmd_opts.args)
    local _, err = plugins.load(target)
    if err then error(err, 0) end
  end, { nargs = '?', complete = 'file', desc = 'Compile and activate a .pact plugin' })

  event.command('PactPluginReload', function(cmd_opts)
    local target = plugins._resolve_command_target(cmd_opts.args)
    local _, err = plugins.reload(target)
    if err then error(err, 0) end
  end, { nargs = '?', complete = 'file', desc = 'Reload an active .pact plugin' })

  event.command('PactPluginOff', function(cmd_opts)
    local target = plugins._resolve_command_target(cmd_opts.args)
    local _, err = plugins.unload(target)
    if err then error(err, 0) end
  end, { nargs = '?', complete = 'file', desc = 'Deactivate an active .pact plugin' })

  return plugins
end

return plugins
