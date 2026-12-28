local lazy = require('core.lazy')

local compact = lazy('compact')
local Timer = require('core.Timer')
local core_text = lazy('core.text')
local client = lazy('agent_ui.client')
local glyph = require('ui.design.glyph')
local pact_render = require('ui.pact.render')
local theme = lazy('agent_ui.transcript.theme')
local keymaps = lazy('agent_ui.settings.keymaps')
local global_keys = lazy('agent_ui.ui.global_keys')
local winbar_view = require('ui.pact.gen.transcript_winbar')

local winbar = {}

winbar.STICKY_WIDTH = 80
winbar.QUIET_MS = 30000
winbar.CONTEXT_WARN = 70
winbar.CONTEXT_FULL = 90

function winbar._escape_statusline(text)
  return (text:gsub('%%', '%%%%'))
end

function winbar._render_chunks(chunks)
  local out = {}

  for _, chunk in ipairs(chunks) do
    if chunk[2] then
      out[#out + 1] = '%#' .. chunk[2] .. '#' .. winbar._escape_statusline(chunk[1])
    else
      out[#out + 1] = winbar._escape_statusline(chunk[1])
    end
  end

  return table.concat(out)
end

function winbar._get_prompts(session)
  if session.log then return session.log:get_prompts() end

  return client.turns(session.history or {}).prompts
end

function winbar._get_usage(session)
  if session.log then return session.log:get_usage() end
  if type(session.usage) == 'function' then return session:usage() end

  return client.turns(session.history or {}).usage
end

function winbar.hints()
  local write = keymaps:get('transcript').write
  local help = keymaps:get('transcript').help
  local projected, err = pact_render.build_view(winbar_view.WinbarHints, {
    initial_ports = {
      bar = {
        model = {
          id = 'winbar-hints',
          write_key = ' ' .. (type(write) == 'table' and write[1] or write) .. ' ',
          sessions_key = global_keys.sessions() .. ' ',
          help_key = help .. ' ',
        },
      },
    },
  })
  if err then error(err) end

  return winbar._render_chunks(pact_render.build_chunks(projected.plan)[1])
end

function winbar.visible_width(text)
  return core_text.width((text:gsub('%%#[^#]*#', ''):gsub('%%%%', '%%'):gsub('%%[<=*]', '')))
end

function winbar.sticky(prompt, width)
  local first = (prompt.lines[1] or ''):gsub('^> ?', '')
  local head_text = ' ' .. theme.PROMPT_ICON .. ' '
  local room = math.max(math.min(width or winbar.STICKY_WIDTH, winbar.STICKY_WIDTH) - core_text.width(head_text), 8)
  local projected, err = pact_render.build_view(winbar_view.WinbarSticky, {
    initial_ports = {
      bar = {
        model = {
          id = 'winbar-sticky',
          head = head_text,
          body = compact.line(first, room),
        },
      },
    },
  })
  if err then error(err) end

  return winbar._render_chunks(pact_render.build_chunks(projected.plan)[1])
end

function winbar.turns(session, prompt)
  local prompts = winbar._get_prompts(session)
  local total = #prompts

  if total == 0 then return nil end

  local at = 0
  local target = prompt and (prompt.first_event or prompt.event)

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

function winbar._build_context_chunks(usage)
  local share = usage.used / usage.size
  local percent = math.floor(share * 100 + 0.5)
  local full, warn = percent >= winbar.CONTEXT_FULL, percent >= winbar.CONTEXT_WARN
  local group = full and 'UiError' or warn and 'UiWarn' or 'UiMuted'
  local ring = theme.context_ring(share, full and 'UiError' or warn and 'UiWarn' or 'UiAccent')

  if ring then return {
    { '  ', group },
    { ring[1], ring[2] },
    { ' ' .. percent .. '%', group },
  } end

  return { { '  ctx ' .. percent .. '%', group } }
end

function winbar.context(usage)
  local projected, err = pact_render.build_view(winbar_view.WinbarStatus, {
    initial_ports = {
      bar = {
        model = {
          id = 'winbar-context',
          spans = pact_render.build_spans(winbar._build_context_chunks(usage)),
        },
      },
    },
  })
  if err then error(err) end

  return winbar._render_chunks(pact_render.build_chunks(projected.plan)[1])
end

function winbar._format_status(session, prompt, target)
  local chunks = {}

  if target then chunks[#chunks + 1] = { glyph.STATUS.current .. ' selections go here  ', 'UiAccent' } end

  if session.external and client.following(session) then chunks[#chunks + 1] = { '⇄ external  ', 'UiWarn' } end

  if session:running() then
    local now = Timer.now()

    chunks[#chunks + 1] = { theme.working_text() .. ' ', theme.working_group(now) }
    chunks[#chunks + 1] = { 'running', 'UiAccent' }
  elseif session.state == 'closed' then
    chunks[#chunks + 1] = { theme.IDLE_ICON[1] .. 'closed', theme.IDLE_ICON[2] }
  else
    chunks[#chunks + 1] = { theme.IDLE_ICON[1] .. 'idle', theme.IDLE_ICON[2] }
  end

  local agents = session.subagents and session.subagents:summary() or { active = 0 }

  if agents.active > 0 then
    local quiet = agents.quiet >= winbar.QUIET_MS and theme.duration(agents.quiet)

    chunks[#chunks + 1] = {
      string.format(
        '  %d agent%s%s',
        agents.active,
        agents.active == 1 and '' or 's',
        quiet and (glyph.SEPARATOR .. 'quiet ' .. quiet) or ''
      ),
      'UiAccent',
    }
  end

  if #session:waiting() > 0 then chunks[#chunks + 1] = { '  waiting for you', 'UiWarn' } end

  local turns = winbar.turns(session, prompt)

  if turns then chunks[#chunks + 1] = { '  ' .. turns, 'UiMuted' } end

  local mode = session:mode()
  local model = session:choice('model')

  if session.auto_edits then chunks[#chunks + 1] = { '  edits unasked', 'UiMuted' } end
  if mode then chunks[#chunks + 1] = { '  ' .. theme.MODE_FORMAT:format(mode.name or mode.id), 'UiAccent' } end
  if model then chunks[#chunks + 1] = { '  ' .. (model.name or model.value), 'UiMuted' } end

  local usage = winbar._get_usage(session)

  if usage and usage.used and usage.size and usage.size > 0 then
    for _, chunk in ipairs(winbar._build_context_chunks(usage)) do
      chunks[#chunks + 1] = chunk
    end
  end

  if usage and usage.cost then chunks[#chunks + 1] = { string.format('  $%.2f', usage.cost), 'UiMuted' } end

  chunks[#chunks + 1] = { ' ' }

  local projected, err = pact_render.build_view(winbar_view.WinbarStatus, {
    initial_ports = {
      bar = {
        model = {
          id = 'winbar-status',
          spans = pact_render.build_spans(chunks),
        },
      },
    },
  })
  if err then error(err) end

  return winbar._render_chunks(pact_render.build_chunks(projected.plan)[1])
end

function winbar.transcript(session, prompt, width, target)
  local right = winbar._format_status(session, prompt, target)
  local left = winbar.hints()

  if prompt then left = winbar.sticky(prompt, width and width - winbar.visible_width(right) - 2) end

  return left .. '%<%=' .. right
end

return winbar
