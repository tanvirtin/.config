local event = require('core.event')
local fs = require('core.system.fs')
local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local panes = require('core.editor.panes')
local notifier = require('ui.notifier')
local Mount = require('ui.pact.Mount')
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
    if name:sub(1, 2) ~= '__' and type(value) == 'table' and type(value.render) == 'function' then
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

  local mod, err = loader.compile_file(handle.path, opts)
  if not mod then return false, err end

  local component = preview._find_entry_component(mod, handle.component_name)
  if not component then return false, 'no exported view or component found in ' .. handle.path end

  local next_mount = Mount(component, {
    buffer = handle.buffer,
    host = handle.opts.host,
    props = handle.opts.props,
    ports = handle.mount.ports,
    initial_ports = handle.opts.initial_ports,
    on_intent = handle.opts.on_intent,
    follow = handle.opts.follow,
  })
  local ok, render_err = next_mount:render()
  if not ok then
    next_mount:unmount()
    return false, render_err
  end

  handle.mount:unmount()
  handle.mount = next_mount
  handle.mount:bind_keys({
    ['<CR>'] = 'activate',
    ['i'] = 'inspect',
    ['q'] = 'dismiss',
  })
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
  local mod, err = loader.compile_file(resolved, opts)
  if not mod then return nil, err end

  local component = preview._find_entry_component(mod, opts.component)
  if not component then return nil, 'no exported view or component found in ' .. resolved end

  local buffer = Buffer():create(false, true)
  local anchor = Window.get_current()
  local window = panes.show('pact', anchor, opts.pane_name or 'preview', buffer, { focus = opts.focus ~= false })

  local mount = Mount(component, {
    buffer = buffer,
    host = opts.host,
    props = opts.props,
    ports = opts.ports,
    initial_ports = opts.initial_ports,
    on_intent = opts.on_intent,
    session = opts.session,
    session_key = opts.session_key,
    strict_ports = opts.strict_ports,
    follow = opts.follow ~= false,
  })

  local ok, render_err = mount:render()
  if not ok then
    mount:unmount()
    if window and window:is_valid() then window:close() end
    if buffer:is_valid() then buffer:delete({ force = true }) end
    return nil, render_err
  end

  mount:bind_keys({
    ['<CR>'] = 'activate',
    ['i'] = 'inspect',
    ['q'] = 'dismiss',
  })

  local handle = {
    path = resolved,
    component_name = component.name,
    buffer = buffer,
    window = window,
    mount = mount,
    opts = opts,
    closed = false,
  }
  preview._active[buffer.bufnr] = handle
  preview._get_watch_group()

  local group = preview._get_augroup()
  group.on({ 'BufWipeout', 'BufUnload' }, function()
    if not handle.closed then
      handle.closed = true
      preview._active[buffer.bufnr] = nil
      handle.mount:unmount()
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
        target = fs.joinpath(fs.cwd(), 'docs', 'pact', 'svg_panel.pact')
      end
    end

    local _, err = preview.open(target)
    if err then error(err, 0) end
  end, { nargs = '?', complete = 'file', desc = 'Compile and preview a .pact file' })
end

return preview
