local lazy = require('core.lazy')

local vex = require('ui.vex')
local compact = lazy('compact')
local Timer = require('core.Timer')
local core_text = lazy('core.text')
local client = lazy('agent_ui.client')
local glyph = require('ui.design.glyph')
local theme = lazy('agent_ui.transcript.theme')
local keymaps = lazy('agent_ui.settings.keymaps')
local global_keys = lazy('agent_ui.ui.global_keys')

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

function winbar._render_view(view_name, props)
  local plan, err = vex.render_view('transcript_winbar', view_name, props)
  if err then error(err) end

  return winbar._render_chunks(vex.build_chunks(plan)[1])
end

function winbar._get_module()
  local mod, err = vex.get_module('transcript_winbar')
  if err then error(err) end

  return mod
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

function winbar._build_context_data(usage)
  local share = usage.used / usage.size
  local percent = math.floor(share * 100 + 0.5)
  local full, warn = percent >= winbar.CONTEXT_FULL, percent >= winbar.CONTEXT_WARN
  local group = full and 'UiError' or warn and 'UiWarn' or 'UiMuted'
  local ring = theme.context_ring(share, full and 'UiError' or warn and 'UiWarn' or 'UiAccent')

  return {
    percent = percent,
    group = group,
    ring = ring and { glyph = ring[1], hl = ring[2] } or nil,
  }
end

function winbar.hints()
  local write = keymaps:get('transcript').write
  local help = keymaps:get('transcript').help

  return winbar._render_view('WinbarHints', {
    write_key = ' ' .. (type(write) == 'table' and write[1] or write) .. ' ',
    sessions_key = global_keys.sessions() .. ' ',
    help_key = help .. ' ',
  })
end

function winbar.visible_width(text)
  return core_text.width((text:gsub('%%#[^#]*#', ''):gsub('%%%%', '%%'):gsub('%%[<=*]', '')))
end

function winbar.sticky(prompt, width)
  local first = (prompt.lines[1] or ''):gsub('^> ?', '')
  local head_text = ' ' .. theme.PROMPT_ICON .. ' '
  local room = math.max(math.min(width or winbar.STICKY_WIDTH, winbar.STICKY_WIDTH) - core_text.width(head_text), 8)

  return winbar._render_view('WinbarSticky', {
    head = head_text,
    body = compact.line(first, room),
  })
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

function winbar.context(usage)
  return winbar._render_chunks(
    vex.build_chunks(winbar._get_module().build_context(winbar._build_context_data(usage)))[1]
  )
end

function winbar._format_status(session, prompt, target)
  local running = session:running()
  local state_kind = running and 'running' or (session.state == 'closed' and 'closed' or 'idle')
  local state_icon = running and (theme.working_text() .. ' ') or theme.IDLE_ICON[1]
  local state_icon_hl = running and theme.working_group(Timer.now()) or theme.IDLE_ICON[2]

  local agents = session.subagents and session.subagents:summary() or { active = 0 }
  local agents_text = nil
  if agents.active > 0 then
    local quiet = agents.quiet >= winbar.QUIET_MS and theme.duration(agents.quiet)
    agents_text = string.format(
      '  %d agent%s%s',
      agents.active,
      agents.active == 1 and '' or 's',
      quiet and (glyph.SEPARATOR .. 'quiet ' .. quiet) or ''
    )
  end

  local mode = session:mode()
  local model = session:choice('model')
  local usage = winbar._get_usage(session)
  local has_ctx = usage and usage.used and usage.size and usage.size > 0

  return winbar._render_chunks(vex.build_chunks(winbar._get_module().build_status({
    target_prefix = target and (glyph.STATUS.current .. ' selections go here  ') or nil,
    external = session.external == true and client.following(session) == true,
    state_kind = state_kind,
    state_icon = state_icon,
    state_icon_hl = state_icon_hl,
    agents_text = agents_text,
    waiting = #session:waiting() > 0,
    turns_text = winbar.turns(session, prompt),
    auto_edits = session.auto_edits == true,
    mode_text = mode and theme.MODE_FORMAT:format(mode.name or mode.id) or nil,
    model_text = model and (model.name or model.value) or nil,
    context = has_ctx and winbar._build_context_data(usage) or nil,
    cost_text = usage and usage.cost and string.format('  $%.2f', usage.cost) or nil,
  }))[1])
end

function winbar.transcript(session, prompt, width, target)
  local right = winbar._format_status(session, prompt, target)
  local left = winbar.hints()

  if prompt then left = winbar.sticky(prompt, width and width - winbar.visible_width(right) - 2) end

  return left .. '%<%=' .. right
end

return winbar
