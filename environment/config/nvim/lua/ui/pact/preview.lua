local event = require('core.event')
local fs = require('core.system.fs')
local object = require('core.utils.object')
local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local panes = require('core.editor.panes')
local notifier = require('ui.notifier')
local loader = require('ui.pact.loader')

local preview = {}

preview._active = {}
preview._augroup = nil
preview._watch_group = nil

function preview._get_augroup()
  if not preview._augroup then preview._augroup = event.augroup('pact.preview') end
  return preview._augroup
end

function preview._find_entry_component(mod, preferred_name)
  if preferred_name and mod[preferred_name] then return mod[preferred_name] end

  local fallback = nil
  for name, value in pairs(mod) do
    if name:sub(1, 2) ~= '__' and type(value) == 'table' and type(value.mount) == 'function' then
      if value.is_view then return value end
      fallback = fallback or value
    end
  end

  return fallback
end

function preview.close(handle)
  if not handle or handle.closed then return preview end
  handle.closed = true
  preview._active[handle.buffer.bufnr] = nil

  if handle.mount then handle.mount:unmount() end
  if handle.window and handle.window:is_valid() then handle.window:close() end
  if handle.buffer and handle.buffer:is_valid() then handle.buffer:delete({ force = true }) end

  return preview
end

function preview.reload(handle, opts)
  if not handle or handle.closed then return false, 'preview is closed' end

  local compile_opts = object.extend(opts or {}, { target = 'nvim' })
  local mod, err = loader.compile_file(handle.path, compile_opts)
  if not mod then return false, err end

  local component = preview._find_entry_component(mod, handle.component_name)
  if not component then return false, 'no exported view or component found in ' .. handle.path end

  local ok, next_mount = pcall(component.mount, {
    bufnr = handle.buffer.bufnr,
    win = handle.window and handle.window:is_valid() and handle.window.win_id or nil,
    host = handle.opts.host,
    pixels = handle.opts.pixels,
    props = handle.opts.props,
    ports = handle.mount and handle.mount.ports or nil,
    initial_ports = handle.opts.initial_ports,
    on_intent = handle.opts.on_intent,
    keys = {
      ['<CR>'] = 'activate',
      i = 'inspect',
      q = function()
        preview.close(handle)
      end,
    },
  })
  if not ok then return false, tostring(next_mount) end

  if handle.mount then handle.mount:unmount() end
  handle.mount = next_mount
  return true
end

function preview._get_watch_group()
  if not preview._watch_group then
    preview._watch_group = event.augroup('pact.preview.watch')
    preview._watch_group.on('BufWritePost', function(ev)
      local saved = ev and ev.match and fs.full_path(ev.match) or nil
      if not saved then return end
      for _, handle in pairs(preview._active) do
        if not handle.closed and handle.path == saved then
          local ok, err = preview.reload(handle)
          if not ok then notifier.warn('Pact reload failed: ' .. tostring(err)) end
        end
      end
    end, { pattern = '*.pact' })
  end
  return preview._watch_group
end

function preview.open(path, opts)
  opts = opts or {}
  local resolved = fs.full_path(path)
  local mod, err = loader.compile_file(resolved, object.extend(opts, { target = 'nvim' }))
  if not mod then return nil, err end

  local component = preview._find_entry_component(mod, opts.component)
  if not component then return nil, 'no exported view or component found in ' .. resolved end

  local buffer = Buffer():create(false, true)
  local anchor = Window.get_current()
  local window = panes.show('pact', anchor, opts.pane_name or 'preview', buffer, { focus = opts.focus ~= false })

  local handle = {
    path = resolved,
    component_name = component.name,
    buffer = buffer,
    window = window,
    mount = nil,
    opts = opts,
    closed = false,
  }

  local ok, mount = pcall(component.mount, {
    bufnr = buffer.bufnr,
    win = window.win_id,
    host = opts.host,
    pixels = opts.pixels,
    props = opts.props,
    ports = opts.ports,
    initial_ports = opts.initial_ports,
    on_intent = opts.on_intent,
    session = opts.session,
    session_key = opts.session_key,
    strict_ports = opts.strict_ports,
    keys = {
      ['<CR>'] = 'activate',
      i = 'inspect',
      q = function()
        preview.close(handle)
      end,
    },
  })
  if not ok then
    if window and window:is_valid() then window:close() end
    if buffer:is_valid() then buffer:delete({ force = true }) end
    return nil, tostring(mount)
  end

  handle.mount = mount
  preview._active[buffer.bufnr] = handle
  preview._get_watch_group()

  local group = preview._get_augroup()
  group.on({ 'BufWipeout', 'BufUnload' }, function()
    if not handle.closed then
      handle.closed = true
      preview._active[buffer.bufnr] = nil
      if handle.mount then handle.mount:unmount() end
    end
  end, { buffer = buffer, once = true })

  return handle
end

function preview.register_command()
  return event.command('PactPreview', function(cmd_opts)
    local target = cmd_opts.args
    if not target or target == '' then
      local current = Buffer(0):get_name()
      if current and current:match('%.pact$') then
        target = current
      else
        target = fs.joinpath(loader.resolve_dir(), 'agent_feed.pact')
      end
    end

    local _, err = preview.open(target)
    if err then error(err, 0) end
  end, { nargs = '?', complete = 'file', desc = 'Compile and preview a .pact file' })
end

return preview
