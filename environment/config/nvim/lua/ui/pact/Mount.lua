local Object = require('core.Object')
local Buffer = require('core.editor.Buffer')
local Window = require('core.editor.Window')
local highlight = require('core.editor.highlight')
local keymap = require('core.editor.keymap')
local Bitmap = require('ui.pixel.Bitmap')
local Tile = require('ui.pixel.Tile')
local paint = require('ui.pixel.paint')
local Follow = require('ui.pact.Follow')
local port = require('ui.pact.port')
local project = require('ui.pact.project')
local state = require('ui.pact.state')

local Mount = Object:extend()

Mount._hl_cache = {}
Mount._namespace = nil

function Mount._get_namespace()
  if not Mount._namespace then Mount._namespace = Buffer.namespace('pact.mount') end
  return Mount._namespace
end

function Mount._resolve_highlight_group(fill, bold)
  if not fill and not bold then return nil end

  if type(fill) == 'string' and not fill:match('^#') and not bold then return fill end

  local key = tostring(fill or 'none') .. ':' .. tostring(bold == true)
  local cached = Mount._hl_cache[key]
  if cached then return cached end

  local safe_fill = tostring(fill or 'none'):gsub('[^%w]', '_')
  local group = 'PactHl_' .. safe_fill .. (bold and '_B' or '')
  local spec = {}
  if type(fill) == 'string' and fill:match('^#%x%x%x%x%x%x$') then spec.fg = fill end
  if bold then spec.bold = true end
  highlight.set(group, spec)
  Mount._hl_cache[key] = group

  return group
end

function Mount:constructor(definition, opts)
  opts = opts or {}
  local buffer = opts.buffer or Buffer():create(false, true)
  local props = {}
  for name, value in pairs(opts.props or {}) do
    props[name] = value
  end

  local mount = {
    definition = definition,
    buffer = buffer,
    namespace = Mount._get_namespace(),
    host = opts.host or {},
    props = props,
    ports = {},
    unsubscribes = {},
    key_bindings = {},
    follow = opts.follow and Follow() or nil,
    instance = state.create_instance(definition, opts.host),
    plan = nil,
    bitmaps = {},
    tiles = {},
    mark_ids = {},
    revision = 0,
    unmounted = false,
  }

  for _, binding in ipairs(definition.ports or {}) do
    local resolved, err = port.resolve(binding, definition.manifest, opts)
    if not resolved then error(err or ('could not resolve port ' .. tostring(binding.port)), 0) end
    mount.ports[binding.param] = resolved
    mount.props[binding.param] = resolved
  end

  return mount
end

function Mount:_attach_ports(on_update)
  if #self.unsubscribes > 0 then return end

  for _, channel in pairs(self.ports) do
    if type(channel.subscribe) == 'function' then
      local unsub = channel:subscribe(on_update)
      self.unsubscribes[#self.unsubscribes + 1] = unsub
    end
  end
end

function Mount:get_port(param_name)
  return self.ports[param_name]
end

function Mount:_clear_owned_marks()
  if not self.buffer:is_valid() then
    self.mark_ids = {}
    return
  end

  for _, id in ipairs(self.mark_ids) do
    self.buffer:del_extmark(self.namespace, id)
  end
  self.mark_ids = {}
end

function Mount:_release_tiles()
  for _, entry in ipairs(self.tiles) do
    entry.tile:release()
  end
  self.tiles = {}
end

function Mount:_unbind_keys()
  if not self.buffer:is_valid() then
    self.key_bindings = {}
    return
  end

  for _, binding in ipairs(self.key_bindings) do
    keymap.sync_buffer(self.buffer, binding.mode, { binding.key }, binding.callback, binding.desc, false)
  end
  self.key_bindings = {}
end

function Mount:_has_pixels()
  if self.host.capability and self.host.capability.pixels ~= nil then return self.host.capability.pixels == true end
  return Tile.available()
end

function Mount:_paint_surfaces(surfaces, use_tiles)
  local bitmaps = {}
  local tiles = {}

  for index, surface in ipairs(surfaces) do
    if #surface.commands > 0 then
      if use_tiles and Tile.available() then
        local tile = Tile.acquire(surface.width_cells, surface.height_cells)
        local ok, err = pcall(function()
          tile:paint(function(bitmap)
            paint.run(bitmap, surface.commands, 0, 0)
          end)
        end)
        if not ok then
          tile:release()
          for _, entry in ipairs(tiles) do
            entry.tile:release()
          end
          return nil, tostring(err)
        end
        tiles[#tiles + 1] = { surface = surface, tile = tile }
        bitmaps[index] = { surface = surface, bitmap = tile.bitmap }
      else
        local bitmap = Bitmap.new(surface.width_px, surface.height_px)
        local ok, err = pcall(paint.run, bitmap, surface.commands, 0, 0)
        if not ok then return nil, tostring(err) end
        bitmaps[index] = { surface = surface, bitmap = bitmap }
      end
    end
  end

  return { bitmaps = bitmaps, tiles = tiles }
end

function Mount:_apply_plan(plan, painted, expected_tick)
  if self.unmounted or not self.buffer:is_valid() then
    for _, entry in ipairs(painted.tiles) do
      entry.tile:release()
    end
    return false, 'mount is no longer valid'
  end

  if expected_tick ~= nil and self.buffer:get_changedtick() ~= expected_tick then
    for _, entry in ipairs(painted.tiles) do
      entry.tile:release()
    end
    return false, 'stale buffer revision'
  end

  if plan.buffer_mode ~= 'attached' then
    local windows = self.follow and self.buffer:get_windows() or nil
    if windows then self.follow:observe_all(windows) end
    self.buffer:set_option('modifiable', true)
    self.buffer:set_lines(plan.lines, 0, -1)
    self.buffer:set_option('modifiable', false)
    if windows then self.follow:sync_all(windows) end
  end

  self:_clear_owned_marks()
  self:_release_tiles()

  for _, hl in ipairs(plan.highlights) do
    local group = Mount._resolve_highlight_group(hl.fill, hl.bold)
    if group then
      local id = self.buffer:set_extmark(self.namespace, hl.row, hl.col_start, {
        end_col = hl.col_end,
        hl_group = group,
      })
      if id then self.mark_ids[#self.mark_ids + 1] = id end
    end
  end

  for _, entry in ipairs(painted.tiles) do
    local surface = entry.surface
    for row_offset = 1, surface.height_cells do
      local target_row = surface.row + row_offset - 1
      local id = self.buffer:set_extmark(self.namespace, target_row, surface.col, {
        virt_text = entry.tile:chunks(row_offset, surface.width_cells),
        virt_text_pos = 'overlay',
      })
      if id then self.mark_ids[#self.mark_ids + 1] = id end
    end
  end

  self.plan = plan
  self.bitmaps = painted.bitmaps
  self.tiles = painted.tiles
  self.revision = self.revision + 1
  return true
end

function Mount:_get_target_width()
  if not self.buffer:is_valid() then return nil end
  local windows = self.buffer:get_windows()
  if #windows == 0 then return nil end
  local width = windows[1]:get_width()
  return width > 0 and width or nil
end

function Mount:render(next_props)
  if self.unmounted then return false, 'mount has been unmounted' end
  self:_attach_ports(function()
    if not self.unmounted then self:render() end
  end)
  if next_props ~= nil then
    for name, value in pairs(next_props) do
      self.props[name] = value
    end
  end

  local tick = self.buffer:is_valid() and self.buffer:get_changedtick() or nil
  local resolved, err = self.instance:render(self.props)
  if err then return false, err end

  local pixels = self:_has_pixels()
  local plan = project.build_plan(resolved, { pixels = pixels, width = self:_get_target_width() })
  local painted, paint_err = self:_paint_surfaces(plan.surfaces, pixels)
  if paint_err then return false, paint_err end

  return self:_apply_plan(plan, painted, tick)
end

function Mount:dispatch(event_name, row, payload)
  if self.unmounted or not self.plan then return false, 'mount has no active plan' end

  local target = nil
  for index = #self.plan.hits, 1, -1 do
    local hit = self.plan.hits[index]
    if row >= hit.row_start and row <= hit.row_end and hit.events[event_name] then
      target = hit.events[event_name]
      break
    end
  end

  if not target then return false, 'no handler for ' .. tostring(event_name) end

  local _, err = target.instance:run_event(target.handler, event_name, payload)
  if err then return false, err end

  return self:render()
end

function Mount:bind_keys(bindings)
  if self.unmounted or not self.buffer:is_valid() then return self end

  for key, event_name in pairs(bindings or {}) do
    local entry = {
      mode = 'n',
      key = key,
      desc = 'Pact: ' .. tostring(event_name),
      callback = function()
        local cursor = Window.get_current():get_cursor()
        self:dispatch(event_name, cursor[1] - 1)
      end,
    }
    keymap.sync_buffer(self.buffer, entry.mode, { entry.key }, entry.callback, entry.desc, true)
    self.key_bindings[#self.key_bindings + 1] = entry
  end

  return self
end

function Mount:land_windows(windows)
  if not self.follow then self.follow = Follow() end
  for _, window in ipairs(windows or self.buffer:get_windows()) do
    self.follow:land(window)
  end
  return self
end

function Mount:unmount()
  if self.unmounted then return self end
  self.unmounted = true

  for _, unsub in ipairs(self.unsubscribes) do
    unsub()
  end
  self.unsubscribes = {}
  if self.follow then self.follow:clear() end
  self:_unbind_keys()
  self:_release_tiles()
  self:_clear_owned_marks()
  self.plan = nil
  self.bitmaps = {}
  return self
end

return Mount
