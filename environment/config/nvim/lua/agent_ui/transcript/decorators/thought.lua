local text = require('core.text')
local compact = require('compact')
local str = require('core.utils.str')
local MarkSpec = require('ui.MarkSpec')
local list = require('core.utils.list')
local layer = require('ui.design.layer')
local glyph = require('ui.design.glyph')
local nodes = require('ui.markdown.nodes')
local theme = require('agent_ui.transcript.theme')

local CALLOUT = nodes.CALLOUTS.thought

local GIST = 72
local BODY_PRIORITY = layer.of('body')
local THOUGHT_TAIL = 3
local FADES = { 'UiThoughtFade2', 'UiThoughtFade1', 'UiThought' }

local function body(line)
  return (line:gsub('^%s*>%s?', ''))
end

local function plain(line)
  return (
    line
      :gsub('%[([^%]]-)%]%b()', '%1')
      :gsub('`([^`]*)`', '%1')
      :gsub('%*%*(.-)%*%*', '%1')
      :gsub('__(.-)__', '%1')
      :gsub('%*(.-)%*', '%1')
      :gsub('_(.-)_', '%1')
  )
end

local function preview(block, width, count)
  local rows, limit = {}, math.max((width or 80) - 1, 8)

  for index = #block.lines, 2, -1 do
    local room = count - #rows

    if room <= 0 then break end

    rows = list.extend(text.wrap_tail(plain(body(block.lines[index])), limit, room), rows)
  end

  local lines = {}

  for i, row in ipairs(rows) do
    lines[#lines + 1] = { { row, FADES[#FADES - (#rows - i)] } }
  end

  return lines
end

local function gist(block, ctx)
  for index = 2, #block.lines do
    local line = str.trim((block.lines[index]:gsub('^[%s>]*', '')))

    if line ~= '' then
      local heading = line:match('^%*%*(.-)%*%*')
      local text = (heading and heading ~= '' and heading or line):gsub('[*`]', '')

      return compact.line(text, math.min(GIST, math.max((ctx.width or GIST + 24) - 24, 12)))
    end
  end
end

local function elapsed(block, ctx)
  local ms = math.max(0, ctx.now - block.started)

  return theme.duration(ms) or math.floor(ms / 1000) .. 's'
end

local function tail(block, ctx, pulsing)
  if pulsing then
    if not (block.started and ctx.now) then return {} end

    return { { '  ' .. elapsed(block, ctx), 'UiMuted' } }
  end

  local duration = block.started and block.finished and theme.duration(block.finished - block.started)
  local summary = gist(block, ctx)
  local out = {}

  if duration then out[#out + 1] = { '  for ' .. duration, 'UiMuted' } end
  if summary then
    out[#out + 1] = { duration and glyph.SEPARATOR or '  ', 'UiMuted' }
    out[#out + 1] = { summary, 'UiThought' }
  end

  return out
end

return function(block, ctx)
  local out = {}
  local first = block.lines[1] or ''
  local last = #block.lines
  local pulsing = block.live and ctx.running
  local revealed = ctx.revealed and block.first_event and ctx.revealed[block.first_event]
  local header = pulsing and theme.shimmer('Thinking', 'Thought', ctx.now, 'UiThought')
    or { { CALLOUT.label, CALLOUT.hl } }

  if not pulsing and CALLOUT.icon ~= '' then table.insert(header, 1, { CALLOUT.icon, CALLOUT.hl }) end

  if not pulsing and last > 1 then
    header[#header + 1] = { ' ' .. (revealed and glyph.FOLD.open or glyph.FOLD.closed), 'UiMuted' }
  end

  MarkSpec.add(out, block.start, #(first:match('^[%s>]*') or ''), {
    virt_text = header,
    virt_text_pos = 'inline',
  })

  if last > 1 and not revealed then
    local first_conceal = ctx.conceal_from and math.max(2, ctx.conceal_from) or 2

    for index = first_conceal, last do
      MarkSpec.add(out, block.start + index - 1, 0, { conceal_lines = '' })
    end

    local lines = preview(block, ctx.width, THOUGHT_TAIL)

    if #lines > 0 then MarkSpec.add(out, block.start, 0, { virt_lines = lines }) end
  elseif last > 1 then
    MarkSpec.add(out, block.start + 1, 0, {
      end_row = block.start + last - 1,
      end_col = #block.lines[last],
      hl_group = 'UiThought',
    }, BODY_PRIORITY)
  end

  local chunks = tail(block, ctx, pulsing)

  if #chunks > 0 then MarkSpec.add(out, block.start, 0, { virt_text = chunks, virt_text_pos = 'eol' }) end

  return out
end
