local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local str = lazy('core.utils.str')
local list = lazy('core.utils.list')
local Buffer = lazy('core.editor.Buffer')
local Window = lazy('core.editor.Window')
local file = lazy('agent_ui.context.file')
local buffers = lazy('core.editor.buffers')
local content = lazy('agent_ui.types.content')
local Selection = lazy('agent_ui.context.Selection')
local providers = lazy('agent_ui.context.providers')
local transcript = lazy('agent_ui.context.transcript')

local context = {}

context.TAG = 'editor-context'
context.INSTRUCTIONS = 'agent-instructions'

function context.selection(buffer, range)
  local name = buffer:get_name()
  local source = name ~= '' and fs.display(name) or '[No Name]'

  return content.Attachment({
    label = string.format('%s:%s', source, range[1] == range[2] and range[1] or (range[1] .. '-' .. range[2])),
    source = source,
    path = name ~= '' and name or nil,
    range = { range[1], range[2] },
    lines = buffer:get_lines(range[1] - 1, range[2]),
    language = buffer:get_option('filetype'),
  })
end

local function tagged(text)
  local escaped = text:gsub('<', '\\u003c'):gsub('>', '\\u003e')
  return string.format('<%s>%s</%s>', context.TAG, escaped, context.TAG)
end

local function describe(buffer, line, col, range, notes)
  local extra = notes and #notes > 0 and (' ' .. table.concat(notes, ' ')) or ''

  local parts = { file.describe(buffer, line, col, range) }

  if range then parts[#parts + 1] = string.format('They selected lines %d-%d.', range[1], range[2]) end

  return content.context({
    where = tagged(table.concat(parts, ' ') .. extra),
    attachments = range and { context.selection(buffer, range) } or {},
  })
end

function context.absolute(path, dir)
  local expanded = fs.expand(path)

  if expanded:sub(1, 1) ~= '/' then expanded = fs.absolute_path(dir or fs.cwd(), expanded) end

  return fs.normalize(expanded)
end

local function echoed_limit(before, path, start)
  local limit

  for token in before:gmatch('@%S+') do
    local name, from, to = token:match('^@"?([^"]-)"?:(%d+)%-(%d+)')

    if name and tonumber(from) == start and context.absolute(name) == path then limit = tonumber(to) - start + 1 end
  end

  return limit or math.huge
end

function context.strip_echoed(text)
  if not text:find('\n%[/') and not text:find('^%[/') then return text end

  local lines = str.split(text, '\n', { plain = true })
  local out = {}
  local i = 1

  while i <= #lines do
    local path, start = lines[i]:match('^%[(/.-):(%d+)%]$')

    if path then
      start = tonumber(start)

      local file = buffers.lines_of(path)
      local limit = echoed_limit(table.concat(out, '\n'), fs.normalize(path), start)
      local j, taken = i + 1, 0

      while j <= #lines and taken < limit and file[start + taken] ~= nil and lines[j] == file[start + taken] do
        j, taken = j + 1, taken + 1
      end

      i = j

      if lines[i] and lines[i]:match('^%s') and #out > 0 then
        out[#out] = out[#out] .. lines[i]
        i = i + 1
      end
    else
      out[#out + 1] = lines[i]
      i = i + 1
    end
  end

  return table.concat(out, '\n')
end

function context.capture(win, range, notes)
  local window = Window(win)
  local cursor = window:get_cursor()

  return describe(window:get_buffer(), cursor[1], cursor[2], range, notes)
end

function context.capture_buffer(buf, range, notes)
  for _, window in ipairs(Window.list()) do
    if window:get_buffer().bufnr == buf then return context.capture(window.win_id, range, notes) end
  end

  local buffer = Buffer(buf)
  local mark = buffer:get_mark('"')

  return describe(buffer, mark[1] > 0 and mark[1] or 1, mark[2], range, notes)
end

function context.get_anchor(source)
  if type(source) ~= 'table' then return {} end

  return { win = source.win, buf = source.buf }
end

function context.get_source(window)
  return { win = window.win_id, buf = window:get_buffer().bufnr, items = providers.capture(window) }
end

function context.get_items(source)
  if source.items then return source.items end
  if not Buffer.exists(source.buf) then return {} end

  local window = Window.find(source.win)
  if window and window:get_buffer().bufnr == source.buf then return providers.capture(window) end

  local buffer = Buffer(source.buf)
  if buffer:get_option('buftype') == 'terminal' then return {} end
  local mark = buffer:get_mark('"')
  local name = buffer:get_name()
  return {
    {
      label = '@' .. (name ~= '' and fs.basename(name) or 'buffer ' .. source.buf),
      text = file.describe(buffer, math.max(1, mark[1]), mark[2]),
    },
  }
end

function context.select(source, window, view)
  if not view then return Selection(context.get_items(source)) end

  local combined = {
    {
      label = '@transcript',
      text = string.format(
        'The user is in the transcript for session %s, line %d.',
        view.session.key,
        window:get_cursor()[1]
      ),
    },
  }
  local message = transcript.capture(window, view)
  if message then combined[#combined + 1] = message end
  if not view.bufnr or source.buf ~= view.bufnr then
    for _, item in ipairs(context.get_items(source)) do
      if item.text ~= file.EMPTY then
        combined[#combined + 1] = {
          label = item.label,
          text = 'Source snapshot: ' .. item.text,
          disabled = item.disabled,
        }
      end
    end
  end
  return Selection(combined)
end

function context.build_prompt(snapshot, notes)
  local parts = list.extend({}, snapshot or {})
  list.extend(parts, notes or {})
  if #parts > 0 then return content.context({ where = tagged(table.concat(parts, ' ')) }) end
end

function context.capture_source(source, range, notes)
  if not range and source.items then return context.build_prompt(Selection(source.items):snapshot(), notes) end

  if not Buffer.exists(source.buf) then return nil end

  local window = Window.find(source.win)
  if window and window:get_buffer().bufnr == source.buf then return context.capture(source.win, range, notes) end

  return context.capture_buffer(source.buf, range, notes)
end

function context.attach(captured, attachment)
  return content.attach(captured, attachment)
end

function context.instructions(text)
  return string.format('<%s>%s</%s>', context.INSTRUCTIONS, text, context.INSTRUCTIONS)
end

function context.strip(text)
  for _, name in ipairs({ context.INSTRUCTIONS, context.TAG }) do
    local tag = str.escape_pattern(name)

    text = text:gsub('<' .. tag .. '>.-</' .. tag .. '>%s*', '')
  end

  return text
end

function context.selections_in(text)
  local labels = {}

  local rest = text:gsub('Selected lines (%d+)%-(%d+) of (.-):\n(`+)[^\n]*\n.-\n%4%s*', function(from, to, where)
    labels[#labels + 1] = string.format('%s:%s', where, from == to and from or (from .. '-' .. to))
    return ''
  end)

  return { rest = rest, labels = labels }
end

return context
