local lazy = require('core.lazy')

local text = lazy('core.text')
local fs = lazy('core.system.fs')
local glyph = lazy('ui.design.glyph')
local client = lazy('agent_ui.client')
local keymaps = lazy('agent_ui.settings.keymaps')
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

  local sessions_label = 'Sessions ' .. #self._live
  local agents_label = 'New session ' .. #client.agents()
  local line = ' Agent  ' .. sessions_label .. '    ' .. agents_label
  local sessions_from = #' Agent  '
  local agents_from = sessions_from + #sessions_label + 4

  title:set_lines({ line })
  title:clear_extmark_highlights()
  title:clear_extmark_texts()
  title:place_extmark_highlight({ hl = 'UiTitle', row = 0, col_range = { from = 1, to = 8 } })
  title:place_extmark_highlight({
    hl = self._mode == 'sessions' and 'UiAccent' or 'UiMuted',
    row = 0,
    col_range = { from = sessions_from, to = sessions_from + #sessions_label },
  })
  title:place_extmark_highlight({
    hl = self._mode == 'agents' and 'UiAccent' or 'UiMuted',
    row = 0,
    col_range = { from = agents_from, to = agents_from + #agents_label },
  })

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

local function hint_width(hint)
  return #hint[1] + 1 + #hint[2]
end

function chrome:_fit_hints(hints, budget)
  local kept = {}

  for i, hint in ipairs(hints) do
    kept[i] = hint
  end

  local function measure()
    local width = 1

    for i, hint in ipairs(kept) do
      width = width + (i > 1 and chrome.HINT_GAP or 0) + hint_width(hint)
    end

    return width
  end

  for i = #hints, 1, -1 do
    if measure() <= budget then break end
    if not kept[i].essential then table.remove(kept, i) end
  end

  return { hints = kept, width = measure() }
end

function chrome:_draw_footer()
  local body = self._body

  if not body or not body.elements.footer then return end

  local footer = body.elements.footer

  if not footer:is_valid() then return end

  local window = footer:get_window()
  local budget = window and window:is_valid() and window:get_width() or self:width()
  local hints = self:_fit_hints(self:_footer_hints(), budget).hints

  local line = ' '
  local highlights = {}

  for i, hint in ipairs(hints) do
    if i > 1 then line = line .. string.rep(' ', chrome.HINT_GAP) end

    local from = #line
    line = line .. hint[1]
    highlights[#highlights + 1] = { hl = 'UiAccent', row = 0, col_range = { from = from, to = #line } }

    from = #line + 1
    line = line .. ' ' .. hint[2]
    highlights[#highlights + 1] = { hl = 'UiMuted', row = 0, col_range = { from = from, to = #line } }
  end

  footer:set_lines({ line })
  footer:clear_extmark_highlights()

  for _, mark in ipairs(highlights) do
    footer:place_extmark_highlight(mark)
  end
end

return chrome
