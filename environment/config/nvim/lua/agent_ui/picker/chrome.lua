local lazy = require('core.lazy')

local text = lazy('core.text')
local fs = lazy('core.system.fs')
local glyph = lazy('ui.design.glyph')
local client = lazy('agent_ui.client')
local pact_render = require('ui.pact.render')
local hint_bar = require('ui.pact.gen.hint_bar')
local keymaps = lazy('agent_ui.settings.keymaps')
local picker_tabs = require('ui.pact.gen.picker_tabs')
local FleetMember = lazy('agent_ui.transcript.model.FleetMember')

local chrome = {}

function chrome:_draw_count()
  local body = self._body

  if not body or not body.elements.input then return end

  local input = body.elements.input

  input:clear_extmark_texts()

  if not self._compose then return end

  local label = self._compose:running() and 'steers its turn' or 'starts a turn'

  input:place_extmark_text({ text = label, hl = 'UiMuted', row = 0, col = 0, pos = 'right_align' })
end

function chrome:draw_input(value)
  local body = self._body

  if not body or not body.elements.input then return end

  local input = body.elements.input

  if not input:is_valid() then return end

  local prompt = self:_prompt()
  value = value or (self._compose and self:get_message() or self._query)

  input:set_lines({ prompt .. value })
  input:set_cursor({ 1, #prompt + #value })
  input:clear_extmark_highlights()
  input:place_extmark_highlight({ hl = 'UiAccent', row = 0, col_range = { from = 0, to = #prompt } })
  self:_draw_count()
end

function chrome:_swarm_parts()
  local live = {}

  for _, session in ipairs(client.sessions()) do
    if session.state ~= 'closed' then live[#live + 1] = session end
  end

  local working, waiting, cost = 0, 0, 0

  for _, session in ipairs(live) do
    local member = FleetMember.of(session)

    if member.state == FleetMember.STATE.working then working = working + 1 end
    if member.state == FleetMember.STATE.waiting then waiting = waiting + 1 end
    if member.cost then cost = cost + member.cost end
  end

  local parts = { #live .. ' live' }

  if working > 0 then parts[#parts + 1] = working .. ' working' end
  if waiting > 0 then parts[#parts + 1] = waiting .. ' need you' end
  if cost > 0 then parts[#parts + 1] = string.format('$%.3f', cost) end
  if type(self._dir) == 'string' and self._dir ~= '' then parts[#parts + 1] = fs.display(self._dir) end

  return parts
end

function chrome:_draw_tabs()
  local body = self._body

  if not body then return end

  local title = body.elements.title

  if not title:is_valid() then return end

  local projected, err = pact_render.build_view(picker_tabs.PickerTabs, {
    initial_ports = {
      tabs = {
        model = {
          id = 'picker-tabs',
          sessions_label = 'Sessions ' .. #self._live,
          sessions_hl = self._mode == 'sessions' and 'UiAccent' or 'UiMuted',
          agents_label = 'New session ' .. #client.agents(),
          agents_hl = self._mode == 'agents' and 'UiAccent' or 'UiMuted',
        },
      },
    },
  })
  if err then error(err) end

  local line = projected.plan.lines[1]

  title:set_lines({ line })
  title:clear_extmark_highlights()
  title:clear_extmark_texts()
  for _, mark in ipairs(pact_render.build_extmarks(projected.plan)) do
    title:place_extmark_highlight(mark)
  end

  local right

  if self._query ~= '' then
    right = { #self._filtered .. ' of ' .. #self._rows }
  else
    right = self:_swarm_parts()
  end

  if not right then return end

  local window = title:get_window()
  local width = window and window:is_valid() and window:get_width() or self:width()
  local room = width - #line - 2

  if room <= 0 then return end

  while #right > 1 and text.width(glyph.join(right)) > room do
    right[#right] = nil
  end

  title:place_extmark_text({
    text = text.truncate(glyph.join(right), room),
    hl = 'UiMuted',
    row = 0,
    col = 0,
    pos = 'right_align',
  })
end

chrome.HINT_GAP = 2

function chrome:_footer_hints()
  if self._compose then
    return {
      { '<CR>', 'send to ' .. self._compose.key, essential = true },
      { '<Esc>', 'back to search', essential = true },
    }
  end

  if self._mode == 'sessions' then
    local bindings = keymaps:get('sessions')
    if self._footer_full then
      return {
        { bindings.fork, 'fork' },
        { bindings.delete, 'delete' },
        { bindings.fold, 'fold' },
        { '<C-d>/<C-u>', 'scroll' },
        { '<C-n>/<C-p>', 'move' },
        { '<Esc>', 'close', essential = true },
        { '<C-k>', 'less', essential = true },
      }
    end

    return {
      { '<CR>', 'open', essential = true },
      { bindings.message, 'message' },
      { bindings.mail, 'mail' },
      { '<Tab>', 'new', essential = true },
      { '<C-k>', 'keys', essential = true },
    }
  end

  return {
    { '<CR>', 'start', essential = true },
    { '<Tab>', 'back' },
    { '<C-n>/<C-p>', 'move' },
    { '<Esc>', 'close', essential = true },
  }
end

function chrome._measure_hint(hint)
  return #hint[1] + 1 + #hint[2]
end

function chrome._measure_hints(hints)
  local width = 1

  for i, hint in ipairs(hints) do
    width = width + (i > 1 and chrome.HINT_GAP or 0) + chrome._measure_hint(hint)
  end

  return width
end

function chrome:_fit_hints(hints, budget)
  local kept = {}

  for i, hint in ipairs(hints) do
    kept[i] = hint
  end

  for i = #hints, 1, -1 do
    if chrome._measure_hints(kept) <= budget then break end
    if not kept[i].essential then table.remove(kept, i) end
  end

  return { hints = kept, width = chrome._measure_hints(kept) }
end

function chrome:_draw_footer()
  local body = self._body

  if not body or not body.elements.footer then return end

  local footer = body.elements.footer

  if not footer:is_valid() then return end

  local window = footer:get_window()
  local budget = window and window:is_valid() and window:get_width() or self:width()
  local hints = self:_fit_hints(self:_footer_hints(), budget).hints
  local entries = {}

  for index, hint in ipairs(hints) do
    entries[#entries + 1] = {
      id = tostring(index),
      has_gap = index > 1,
      shortcut = tostring(hint[1]),
      label = ' ' .. tostring(hint[2]),
    }
  end

  local projected, err = pact_render.build_view(hint_bar.HintBar, {
    initial_ports = {
      bar = {
        model = {
          id = 'session-picker-footer',
          gap_text = string.rep(' ', chrome.HINT_GAP),
          trailing_space = false,
          hints = entries,
        },
      },
    },
  })
  if err then error(err) end

  footer:set_lines(projected.plan.lines)
  footer:clear_extmark_highlights()

  for _, mark in ipairs(pact_render.build_extmarks(projected.plan)) do
    footer:place_extmark_highlight(mark)
  end
end

return chrome
