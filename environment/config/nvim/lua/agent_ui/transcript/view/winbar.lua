local lazy = require('core.lazy')
local Timer = require('core.Timer')
local glyph = require('ui.design.glyph')

local compact = lazy('compact')
local core_text = lazy('core.text')
local client = lazy('agent_ui.client')
local theme = lazy('agent_ui.transcript.theme')
local keymaps = lazy('agent_ui.settings.keymaps')
local global_keys = lazy('agent_ui.ui.global_keys')
local EVENT = require('agent_ui.types.events').KIND

local winbar = {}

function winbar.hints()
  local write = keymaps:get('transcript').write

  local help = keymaps:get('transcript').help

  return string.format(
    '%%#UiAccent# %s %%#UiMuted#write to this session   %%#UiAccent#%s %%#UiMuted#sessions   %%#UiAccent#%s %%#UiMuted#keys',
    type(write) == 'table' and write[1] or write,
    (global_keys.sessions():gsub('%%', '%%%%')),
    help
  )
end
winbar.STICKY_WIDTH = 80
winbar.QUIET_MS = 30000

local history_cache = setmetatable({}, { __mode = 'k' })

function winbar._get_history_meta(session)
  local history = session.history
  local count = #history
  local entry = history_cache[session]

  if
    entry
    and entry.history == history
    and entry.count == count
    and entry.last == history[count]
    and entry.first == history[1]
  then
    return entry
  end

  local prompts, usage = {}, nil

  if
    entry
    and entry.history == history
    and entry.count < count
    and entry.first == history[1]
    and entry.last == history[entry.count]
  then
    prompts, usage = entry.prompts, entry.usage

    for i = entry.count + 1, count do
      local event = history[i]

      if event.kind == EVENT.prompt and not event.steered then
        prompts[#prompts + 1] = i
      elseif event.kind == EVENT.usage then
        usage = event
      end
    end
  else
    for i = 1, count do
      local event = history[i]

      if event.kind == EVENT.prompt and not event.steered then
        prompts[#prompts + 1] = i
      elseif event.kind == EVENT.usage then
        usage = event
      end
    end
  end

  entry =
    { history = history, count = count, first = history[1], last = history[count], prompts = prompts, usage = usage }
  history_cache[session] = entry

  return entry
end

local function last_usage(session)
  return winbar._get_history_meta(session).usage
end

local function escape(text)
  return (text:gsub('%%', '%%%%'))
end

function winbar.visible_width(text)
  return core_text.width((text:gsub('%%#[^#]*#', ''):gsub('%%%%', '%%'):gsub('%%[<=*]', '')))
end

function winbar.sticky(prompt, width)
  local first = (prompt.lines[1] or ''):gsub('^> ?', '')
  local head = '%#UiPromptBar# ' .. theme.PROMPT_ICON .. ' %#UiMuted#'
  local room = math.max(math.min(width or winbar.STICKY_WIDTH, winbar.STICKY_WIDTH) - winbar.visible_width(head), 8)

  return head .. escape(compact.line(first, room))
end

function winbar.turns(session, prompt)
  local prompts = winbar._get_history_meta(session).prompts
  local total = #prompts

  if total == 0 then return nil end

  local at = 0
  local target = prompt and prompt.first_event

  if target then
    local low, high = 1, total

    while low <= high do
      local mid = math.floor((low + high) / 2)

      if prompts[mid] <= target then
        at = mid
        low = mid + 1
      else
        high = mid - 1
      end
    end
  end

  return at > 0 and string.format('turn %d/%d', at, total)
    or string.format('%d turn%s', total, total == 1 and '' or 's')
end

local function render(chunks)
  local out = {}

  for _, chunk in ipairs(chunks) do
    out[#out + 1] = '%#' .. chunk[2] .. '#' .. escape(chunk[1])
  end

  return table.concat(out)
end

local function status(session, prompt, target)
  local parts = {}

  if target then parts[#parts + 1] = '%#UiAccent#' .. glyph.STATUS.current .. ' selections go here  ' end

  if session.external and client.following(session) then parts[#parts + 1] = '%#UiWarn#⇄ external  ' end

  if session:running() then
    local now = Timer.now()

    parts[#parts + 1] = render({ { theme.working_text() .. ' ', theme.working_group(now) } }) .. '%#UiAccent#running'
  elseif session.state == 'closed' then
    parts[#parts + 1] = '%#' .. theme.IDLE_ICON[2] .. '#' .. theme.IDLE_ICON[1] .. 'closed'
  else
    parts[#parts + 1] = '%#' .. theme.IDLE_ICON[2] .. '#' .. theme.IDLE_ICON[1] .. 'idle'
  end

  local agents = session.subagents and session.subagents:summary() or { active = 0 }

  if agents.active > 0 then
    local quiet = agents.quiet >= winbar.QUIET_MS and theme.duration(agents.quiet)

    parts[#parts + 1] = string.format(
      '%%#UiAccent#  %d agent%s%s',
      agents.active,
      agents.active == 1 and '' or 's',
      quiet and (glyph.SEPARATOR .. 'quiet ' .. quiet) or ''
    )
  end

  if #session:waiting() > 0 then parts[#parts + 1] = '%#UiWarn#  waiting for you' end

  local turns = winbar.turns(session, prompt)

  if turns then parts[#parts + 1] = '%#UiMuted#  ' .. turns end

  local mode = session:mode()
  local model = session:choice('model')

  if session.auto_edits then parts[#parts + 1] = '%#UiMuted#  edits unasked' end
  if mode then parts[#parts + 1] = '%#UiAccent#  ' .. escape(theme.MODE_FORMAT:format(mode.name or mode.id)) end
  if model then parts[#parts + 1] = '%#UiMuted#  ' .. escape(model.name or model.value) end

  local usage = last_usage(session)

  if usage and usage.used and usage.size and usage.size > 0 then parts[#parts + 1] = winbar.context(usage) end

  if usage and usage.cost then parts[#parts + 1] = string.format('%%#UiMuted#  $%.2f', usage.cost) end

  return table.concat(parts, '') .. ' '
end

winbar.CONTEXT_WARN = 70
winbar.CONTEXT_FULL = 90

function winbar.context(usage)
  local share = usage.used / usage.size
  local percent = math.floor(share * 100 + 0.5)
  local full, warn = percent >= winbar.CONTEXT_FULL, percent >= winbar.CONTEXT_WARN
  local group = full and 'UiError' or warn and 'UiWarn' or 'UiMuted'
  local ring = theme.context_ring(share, full and 'UiError' or warn and 'UiWarn' or 'UiAccent')
  local label = ring and '%#' .. ring[2] .. '#' .. ring[1] .. '%#' .. group .. '# ' or 'ctx '

  return '%#' .. group .. '#  ' .. label .. percent .. '%%'
end

function winbar.transcript(session, prompt, width, target)
  local right = status(session, prompt, target)
  local left = winbar.hints()

  if prompt then left = winbar.sticky(prompt, width and width - winbar.visible_width(right) - 2) end

  return left .. '%<%=' .. right
end

return winbar
