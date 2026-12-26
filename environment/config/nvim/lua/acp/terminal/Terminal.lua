local vt = require('core.system.vt')
local Object = require('core.Object')

local Terminal = Object:extend()

Terminal.FIELDS = { 'command', 'cwd', 'exit' }

function Terminal:constructor(id)
  return { id = id, data = {}, version = 0 }
end

function Terminal:_drop_screen()
  if self.screen then self.screen:close() end

  self.screen = nil
end

function Terminal:close()
  self:_drop_screen()

  return self
end

function Terminal:apply(update)
  for _, key in ipairs(Terminal.FIELDS) do
    local value = update[key]

    if value == false then
      self[key] = nil
    elseif value ~= nil then
      self[key] = value
    end
  end

  if update.cols ~= nil and (update.cols or nil) ~= self.cols then
    self.cols = update.cols or nil
    self:_drop_screen()
  end

  if update.output ~= nil then
    self.data = { update.output or nil }
    self:_drop_screen()
  end

  if update.chunk then
    self.data[#self.data + 1] = update.chunk
    if self.screen then self.screen:write(update.chunk) end
  end

  self.version = self.version + 1

  return self
end

function Terminal:output()
  return table.concat(self.data)
end

function Terminal:running()
  return self.exit == nil
end

function Terminal:render()
  if self.rendered and self.rendered.version == self.version then
    return { lines = self.rendered.lines, runs = self.rendered.runs }
  end

  if not self.screen then
    self.screen = vt.open({ cols = self.cols })

    if not self.screen then return nil end

    self.screen:write(self:output())
  end

  local rendered = self.screen:read()
  local lines, runs = rendered and rendered.lines, rendered and rendered.runs

  if not lines then return nil end

  self.rendered = { version = self.version, lines = lines, runs = runs }

  if not self:running() then self:_drop_screen() end

  return { lines = lines, runs = runs }
end

return Terminal
