local hl = require('ui.hl')
local motion = require('ui.motion')
local Timer = require('core.Timer')
local Object = require('core.Object')
local layer = require('ui.design.layer')
local Buffer = require('core.editor.Buffer')
local settings = require('agent_ui.settings')
local theme = require('agent_ui.transcript.theme')

local Fades = Object:extend()

Fades.NAMESPACE = Buffer.namespace('agent_ui.fade')
Fades.EFFECT_PRIORITY = layer.of('effect')
Fades.MAX = 64

function Fades:constructor(buffer, view)
  return { buffer = buffer, view = view, chunks = {}, high = -1, seen = {} }
end

function Fades:reset()
  if self.buffer and self.buffer:is_valid() then self.buffer:clear_namespace(Fades.NAMESPACE) end

  self.chunks = {}
  self.high = -1
  self.seen = {}

  return self
end

function Fades:_read_line(row)
  local lines = self.view and self.view.document and self.view.document.lines
  local line = lines and lines[row + 1]

  if line ~= nil then return line end

  return self.buffer:get_lines(row, row + 1)[1] or ''
end

function Fades:_clear_mark(chunk)
  if chunk.mark_id then
    self.buffer:del_extmark(Fades.NAMESPACE, chunk.mark_id)
    chunk.mark_id = nil
    chunk.last_step = nil
  end
end

function Fades:grown(row)
  local previous = self.seen[row]

  if not previous or previous == '' then return nil end

  local line = self:_read_line(row)

  if #line > #previous and line:sub(1, #previous) == previous then return #previous end
end

function Fades:remember(from, to)
  self.seen = {}

  local lines = self.view and self.view.document and self.view.document.lines

  if lines and lines[from + 1] ~= nil then
    for row = from, to do
      self.seen[row] = lines[row + 1]
    end

    return
  end

  for index, line in ipairs(self.buffer:get_lines(from, to + 1)) do
    self.seen[from + index - 1] = line
  end
end

function Fades:group(row)
  local view = self.view
  local block = view and view.document:block_at(row)

  return block and block.kind == 'thought' and 'UiThoughtStream' or 'UiFade'
end

function Fades:clip(row, cut)
  local kept = {}

  for _, chunk in ipairs(self.chunks) do
    if chunk.to < row or chunk.from > row then
      kept[#kept + 1] = chunk
    else
      self:_clear_mark(chunk)

      if chunk.from < row then
        kept[#kept + 1] =
          { from = chunk.from, to = row - 1, col = chunk.col, group = chunk.group, started = chunk.started }
      end

      local start_col = chunk.from == row and chunk.col or 0
      local prefix_end = chunk.to == row and chunk.end_col and math.min(chunk.end_col, cut) or cut

      if start_col < prefix_end then
        kept[#kept + 1] = {
          from = row,
          to = row,
          col = start_col > 0 and start_col or nil,
          end_col = prefix_end,
          group = chunk.group,
          started = chunk.started,
        }
      end

      if chunk.to > row then
        kept[#kept + 1] = { from = row + 1, to = chunk.to, group = chunk.group, started = chunk.started }
      end
    end
  end

  self.chunks = kept
end

function Fades:touch(from, to, now, any_size, col)
  local limit = settings.transcript:get('fade_rows')

  if settings.transcript:get('fade_ms') <= 0 or (not any_size and to - from + 1 > limit) then return false end

  if col then
    self:clip(from, col)
    table.insert(self.chunks, { from = from, to = from, col = col, group = self:group(from), started = now })

    local rest = math.max(from + 1, self.high + 1)

    if rest <= to then table.insert(self.chunks, { from = rest, to = to, group = self:group(rest), started = now }) end
  elseif not any_size then
    from = math.max(from, self.high + 1)

    if from > to then return false end

    table.insert(self.chunks, { from = from, to = to, group = self:group(from), started = now })
  else
    table.insert(self.chunks, { from = from, to = to, col = col, group = self:group(from), started = now })
  end

  self.high = math.max(self.high, to)

  while #self.chunks > Fades.MAX do
    self:_clear_mark(table.remove(self.chunks, 1))
  end

  return true
end

function Fades:observe()
  local view = self.view
  local touched = view.document.touched

  if theme.reduced() or not touched or not view.session:running() or view.session:loading() then return false end

  local from, to = touched.from, touched.to

  self.seen = self.seen or {}

  local col = self:grown(from)
  local fading = self:touch(from, to, Timer.now(), nil, col)

  self:remember(from, to)

  return fading
end

function Fades:reveal(row)
  if theme.reduced() then return false end

  local document = self.view.document
  local block = document:block_at(row - 1)

  for _, fold in ipairs(block and block.folds or {}) do
    local from, to = block.start + fold[1], block.start + fold[2]

    if row - 1 >= from and row - 1 <= to then return self:touch(from, to, Timer.now(), true) end
  end

  return false
end

function Fades:step(now)
  local ms = settings.transcript:get('fade_ms')
  local alive = {}

  for _, chunk in ipairs(self.chunks) do
    local progress = (now - chunk.started) / ms

    if progress >= 1 then
      self:_clear_mark(chunk)
    else
      local index = motion.steps(hl.FADE_STEPS - 1, motion.ease.out_cubic(progress))

      if chunk.last_step ~= index or chunk.mark_id == nil then
        local line = self:_read_line(chunk.from)
        local col = chunk.col
        local group = (chunk.group or 'UiFade') .. index

        if col and col > 0 then col = math.min(col, #line) end

        if chunk.end_col and chunk.from == chunk.to then
          local stop = math.min(chunk.end_col, #line)

          if stop > (col or 0) then
            chunk.mark_id = self.buffer:set_extmark(Fades.NAMESPACE, chunk.from, col or 0, {
              id = chunk.mark_id,
              end_row = chunk.from,
              end_col = stop,
              hl_group = group,
              priority = Fades.EFFECT_PRIORITY,
            })
          else
            self:_clear_mark(chunk)
          end
        else
          chunk.mark_id = self.buffer:set_extmark(Fades.NAMESPACE, chunk.from, col or 0, {
            id = chunk.mark_id,
            end_row = chunk.to + 1,
            end_col = 0,
            hl_group = group,
            priority = Fades.EFFECT_PRIORITY,
          })
        end

        chunk.last_step = index
      end

      alive[#alive + 1] = chunk
    end
  end

  self.chunks = alive

  if #alive == 0 then self.buffer:clear_namespace(Fades.NAMESPACE) end

  return #alive > 0
end

return Fades
