local lazy = require('core.lazy')

local Timer = require('core.Timer')
local event = require('core.event')
local fs = require('core.system.fs')
local process = require('core.system.process')
local console = lazy('core.console')

local vex = {}

vex._bundle = nil
vex._active_plugins = {}
vex._statusline_handle = nil
vex._watch_group = nil
vex._loader_installed = false
vex._loading = false

function vex.resolve_root()
  local path = fs.realpath(debug.getinfo(1, 'S').source:sub(2))
  if not path then return fs.expand('~/.tin/editor') end
  local config = fs.dirname(fs.dirname(fs.dirname(path)))
  local repo = fs.dirname(fs.dirname(fs.dirname(config)))
  return fs.joinpath(repo, 'editor')
end

function vex.resolve_vex_dir()
  return vex.resolve_root()
end

function vex.resolve_bundle_path()
  return fs.joinpath(vex.resolve_root(), 'dist', 'vex.ljbc')
end

function vex.find_binary(opts)
  opts = opts or {}
  if opts.bin and fs.exists(opts.bin) then return opts.bin end

  local root = vex.resolve_root()
  local repo_root = fs.dirname(root)
  local cwd = fs.cwd()
  local candidates = {
    fs.joinpath(repo_root, 'engine', 'zig-out', 'bin', 'vex'),
    fs.joinpath(repo_root, 'bin', 'vex'),
    fs.joinpath(cwd, 'engine', 'zig-out', 'bin', 'vex'),
    fs.expand('~/.tin/engine/zig-out/bin/vex'),
  }

  for _, candidate in ipairs(candidates) do
    if fs.exists(candidate) then return candidate end
  end

  local on_path = fs.exepath('vex')
  if on_path and on_path ~= '' then return on_path end

  return nil, 'vex compiler binary not found (run zig build in engine/)'
end

function vex.list_sources(dir)
  local root = dir or vex.resolve_vex_dir()
  local files = fs.glob(fs.joinpath(root, '**', '*.vex'))
  table.sort(files)
  return files
end

function vex.is_bundle_stale(bundle_path, sources, bin)
  local bundle_mtime = fs.get_mtime(bundle_path)
  if not bundle_mtime then return true end

  if bin then
    local bin_mtime = fs.get_mtime(bin)
    if bin_mtime and bin_mtime > bundle_mtime then return true end
  end

  for _, src in ipairs(sources) do
    local src_mtime = fs.get_mtime(src)
    if src_mtime and src_mtime > bundle_mtime then return true end
  end

  return false
end

function vex.build_bundle(opts)
  opts = opts or {}
  local bin, bin_err = vex.find_binary(opts)
  if not bin then return nil, bin_err end

  local vex_dir = opts.vex_dir or vex.resolve_vex_dir()
  local sources = vex.list_sources(vex_dir)
  if #sources == 0 then return nil, 'no .vex source files found' end

  local out_path = opts.bundle_path or vex.resolve_bundle_path()
  fs.make_dir(fs.dirname(out_path))

  local cmd = { bin, '--bundle', '--root', vex_dir, '--emit', 'ljbc', '-o', out_path }
  for _, src in ipairs(sources) do
    cmd[#cmd + 1] = src
  end

  local result = process.system(cmd, { text = true }):wait()
  if result.code ~= 0 then
    local raw = result.stderr and result.stderr ~= '' and result.stderr or ('vex exited with ' .. tostring(result.code))
    local problem = (raw:gsub('%s+$', ''))
    return nil, problem
  end

  return out_path
end

function vex._read_bytes(path)
  local fh, open_err = io.open(path, 'rb')
  if not fh then return nil, 'cannot open ' .. tostring(path) .. ': ' .. tostring(open_err) end
  local data = fh:read('*a')
  fh:close()
  return data
end

function vex._load_bundle_uncached(opts)
  local bundle_path = opts.bundle_path or vex.resolve_bundle_path()
  local sources = vex.list_sources(opts.vex_dir)
  local bin = vex.find_binary(opts)

  vex._last_build_error = nil
  if opts.rebuild or vex.is_bundle_stale(bundle_path, sources, bin) then
    local built, build_err = vex.build_bundle(opts)
    if not built then
      if not fs.exists(bundle_path) then return nil, build_err end
      vex._last_build_error = build_err
    end
  end

  local bytes, read_err = vex._read_bytes(bundle_path)
  if not bytes then return nil, read_err end

  local chunk, load_err = load(bytes, '@' .. bundle_path, 'b')
  if not chunk then return nil, 'failed to load vex bundle: ' .. tostring(load_err) end

  local ok, loaded = pcall(chunk)
  if not ok then return nil, 'failed to execute vex bundle: ' .. tostring(loaded) end

  if type(loaded.__vex_hosts) ~= 'table' then return nil, 'Vex host manifest missing, rebuild the bundle' end
  local runtime = loaded['std.async']
  if runtime and runtime.install_host then
    runtime.install_host({
      schedule = Timer.schedule,
      defer_ms = function(ms, callback)
        local timer = event.defer(callback, ms)
        return function()
          if not timer:is_closing() then timer:close() end
        end
      end,
      wait = function(done)
        if Timer.fast() then error('cannot block on a Vex task in a fast event') end
        Timer.wait(30000, done, 1)
      end,
    })
  end
  vex._bundle = loaded
  if vex._last_build_error then
    event.run_after_startup(function()
      if vex._last_build_error then console.notify('Using previous Vex bundle: ' .. vex._last_build_error, 'warn') end
    end)
  end
  return loaded
end

function vex.load_bundle(opts)
  opts = opts or {}
  if vex._bundle and not opts.force then return vex._bundle end
  if vex._loading then return nil, 'vex bundle load already in progress' end

  vex._loading = true
  local ok, loaded, err = pcall(vex._load_bundle_uncached, opts)
  vex._loading = false
  if not ok then error(loaded, 0) end
  return loaded, err
end

function vex._resolve_loader(modname, opts)
  if vex._loading then return nil end

  local bundle, err = vex.load_bundle(opts)
  if not bundle then return '\n\t' .. tostring(err) end

  local name = modname == 'config' and 'hosts.nvim' or modname:gsub('^config%.', 'hosts.nvim.')
  local mod = bundle[name]
  if mod == nil then return nil end

  return function()
    if type(mod) == 'table' and type(mod.__init) == 'function' then return mod.__init() or mod end
    return mod
  end
end

function vex.install_loader(opts)
  if vex._loader_installed then return true end
  vex._loader_installed = true

  table.insert(package.loaders, 1, function(name)
    if name == 'config' or name:match('^config%.') or name:match('^ui%.') or name:match('^agent_ui%.types%.') then
      return vex._resolve_loader(name, opts)
    end
  end)
  table.insert(package.loaders, function(name)
    return vex._resolve_loader(name, opts)
  end)
  return true
end

function vex.get_module(name, opts)
  local bundle, err = vex.load_bundle(opts)
  if not bundle then return nil, err end

  local mod = bundle[name]
  if not mod then return nil, 'vex module not found: ' .. tostring(name) end

  return mod
end

function vex.render_view(module_name, view_name, props, opts)
  local mod, err = vex.get_module(module_name, opts)
  if not mod then return nil, err end

  local view = mod[view_name]
  if not view or type(view.project) ~= 'function' then
    return nil, 'vex view not found: ' .. tostring(module_name) .. '.' .. tostring(view_name)
  end

  return view.project(props)
end

function vex.build_highlights(plan)
  local out = {}
  local spans = plan and plan.spans or {}
  for i = 1, #spans do
    local sp = spans[i]
    if sp.hl and sp.hl ~= '' then
      out[#out + 1] = {
        row = sp.line - 1,
        from = sp.col_start,
        to = sp.col_end,
        hl = sp.hl,
      }
    end
  end
  return out
end

function vex.mount_plan(plan, opts)
  local mod, err = vex.get_module('hosts.nvim.host')
  if not mod then return nil, err end
  return mod.mount_plan(plan, opts or {})
end

function vex.mount_panes(win_spec, tree, opts)
  local mod, err = vex.get_module('hosts.nvim.host')
  if not mod then return nil, err end
  return mod.mount_panes(win_spec, tree, opts or {})
end

function vex.build_extmarks(plan)
  local out = {}
  local spans = plan and plan.spans or {}
  for i = 1, #spans do
    local sp = spans[i]
    if sp.hl then
      out[#out + 1] = {
        hl = sp.hl,
        row = sp.line - 1,
        col_range = { from = sp.col_start, to = sp.col_end },
      }
    end
  end
  return out
end

function vex.build_spans(chunks)
  local out = {}
  for _, chunk in ipairs(chunks or {}) do
    local hl = chunk[2]
    out[#out + 1] = {
      text = tostring(chunk[1] or ''),
      hl = (hl ~= nil and hl ~= '') and hl or nil,
    }
  end
  return out
end

function vex.build_chunks(plan)
  local lines = plan and plan.lines or {}
  local by_row = {}
  for _, sp in ipairs(plan and plan.spans or {}) do
    local k = sp.line
    by_row[k] = by_row[k] or {}
    by_row[k][#by_row[k] + 1] = sp
  end

  local rows = {}
  for r, line in ipairs(lines) do
    local spans = by_row[r] or {}
    table.sort(spans, function(a, b)
      if a.col_start ~= b.col_start then return a.col_start < b.col_start end
      return a.col_end < b.col_end
    end)

    local chunks, cursor = {}, 0
    for _, sp in ipairs(spans) do
      if sp.col_start > cursor then chunks[#chunks + 1] = { line:sub(cursor + 1, sp.col_start) } end
      if sp.col_end > sp.col_start and sp.col_start >= cursor then
        chunks[#chunks + 1] = { line:sub(sp.col_start + 1, sp.col_end), sp.hl }
        cursor = sp.col_end
      end
    end
    if cursor < #line then chunks[#chunks + 1] = { line:sub(cursor + 1) } end
    if #chunks == 0 then chunks[1] = { '' } end
    rows[r] = chunks
  end

  return rows
end

function vex.stop_statusline()
  if vex._statusline_handle and type(vex._statusline_handle.deactivate) == 'function' then
    pcall(vex._statusline_handle.deactivate)
  end
  vex._statusline_handle = nil
  return true
end

function vex.activate_statusline(opts)
  local bundle, err = vex.load_bundle(opts)
  if not bundle then return nil, err end
  local selected
  for _, host in ipairs(bundle.__vex_hosts) do
    if host.host_kind == 'statusline' then
      if selected then return nil, 'Multiple exported Vex statuslines' end
      selected = host
    end
  end
  if not selected then return nil, 'No exported Vex statusline' end

  vex.stop_statusline()
  local ok, handle = pcall(selected.activate)
  if not ok then return nil, tostring(handle) end

  vex._statusline_handle = handle
  return handle
end

function vex.stop_plugins()
  for i = #vex._active_plugins, 1, -1 do
    local handle = vex._active_plugins[i]
    if handle and type(handle.deactivate) == 'function' then pcall(handle.deactivate) end
  end
  vex._active_plugins = {}
  return true
end

function vex.activate_plugins(opts)
  local bundle, err = vex.load_bundle(opts)
  if not bundle then return nil, err end

  vex.stop_plugins()

  local activated = {}
  for _, host in ipairs(bundle.__vex_hosts) do
    if host.host_kind == 'popup' or host.host_kind == 'panel' then
      local ok, handle = pcall(host.activate)
      if not ok or not handle then
        vex.stop_plugins()
        return nil, 'Failed to activate ' .. host.name .. ': ' .. tostring(handle)
      end
      vex._active_plugins[#vex._active_plugins + 1] = handle
      activated[#activated + 1] = host.name
    end
  end

  return activated
end

function vex.reload(opts)
  local was_statusline = vex._statusline_handle ~= nil
  local had_plugins = #vex._active_plugins > 0

  local merged = {
    force = true,
    rebuild = true,
    bin = opts and opts.bin or nil,
    vex_dir = opts and opts.vex_dir or nil,
    bundle_path = opts and opts.bundle_path or nil,
  }

  local bundle, err = vex.load_bundle(merged)
  if not bundle then return nil, err end

  if had_plugins then
    local _, plugin_err = vex.activate_plugins()
    if plugin_err then return nil, plugin_err end
  end
  if was_statusline then
    local _, status_err = vex.activate_statusline()
    if status_err then return nil, status_err end
  end

  return bundle
end

function vex._ensure_watcher()
  if vex._watch_group then return vex._watch_group end

  vex._watch_group = event.augroup('vex.bundle.watch')
  vex._watch_group.on('BufWritePost', function()
    local _, err = vex.reload()
    if err then console.warn('Vex reload failed: ' .. tostring(err)) end
  end, { pattern = '*.vex' })

  return vex._watch_group
end

function vex.register_commands()
  event.command('VexReload', function()
    local _, err = vex.reload()
    if err then error(err, 0) end
  end, { desc = 'Rebuild and hot-reload the compiled Vex bytecode bundle' })

  event.command('VexStatusline', function()
    local _, err = vex.activate_statusline()
    if err then error(err, 0) end
  end, { desc = 'Activate the zero-Lua Vex EditorStatusline' })

  event.command('VexStatuslineOff', function()
    vex.stop_statusline()
  end, { desc = 'Deactivate the Vex EditorStatusline and restore the previous statusline' })

  vex._ensure_watcher()
  return vex
end

return vex
