local lazy = require('core.lazy')

local text = lazy('core.text')
local Timer = lazy('core.Timer')
local client = lazy('harness.client')
local glyph = lazy('ui.design.glyph')
local catalog = lazy('ui.pixel.catalog')
local theme = lazy('harness.transcript.theme')
local threads = lazy('harness.picker.threads')
local format = require('harness.picker.format')
local highlight = lazy('core.editor.highlight')
local session_types = lazy('harness.types.session')
local FleetMember = lazy('harness.transcript.model.FleetMember')

local home = format.home

local detail = {}

detail.THREADS = 3

local function width_of(picker)
  local element = picker._body and picker._body.elements.detail

  if element and element:is_valid() then return element:get_width() end

  return 80
end

local function wrap(value, width)
  local out, line = {}, ''

  for word in value:gmatch('%S+') do
    if line == '' then
      line = word
    elseif text.width(line .. ' ' .. word) <= width then
      line = line .. ' ' .. word
    else
      out[#out + 1] = line
      line = word
    end
  end

  if line ~= '' then out[#out + 1] = line end

  return out
end

function detail:_detail_of(row)
  local lines, highlights = {}, {}
  local extras = {}

  local function put(value, hl)
    lines[#lines + 1] = value

    if hl then highlights[#highlights + 1] = { hl = hl, row = #lines - 1, col_range = { from = 0, to = #value } } end
  end

  local function field(key, value, hl)
    if value == nil or value == '' then return end

    value = tostring(value)

    local line = ' ' .. key
    local from = #line + 2

    lines[#lines + 1] = line .. '  ' .. value
    highlights[#highlights + 1] = { hl = 'UiMuted', row = #lines - 1, col_range = { from = 1, to = 1 + #key } }

    if hl then
      highlights[#highlights + 1] = { hl = hl, row = #lines - 1, col_range = { from = from, to = #lines[#lines] } }
    end
  end

  if row and row.subagent then
    local child = row.subagent.child

    put(' ' .. (child.title or 'subagent'), 'UiTitle')

    if child.description and child.description ~= child.title then put(' ' .. child.description, 'UiMuted') end

    field('in', session_types.label(row.session))
    field('state', child.done and (child.stop or 'done') or child.state or 'working')

    if child.summary and child.summary ~= '' then
      put('')
      put(' ' .. format.one_line(child.summary), 'UiMuted')
    end

    put('')
    put(' <CR> opens the transcript it runs in', 'UiMuted')
  elseif row and row.session then
    local session = row.session
    local now = Timer.now()
    local member = FleetMember.of(session, now)
    local facts = { member.model or 'default' }

    if member.cost then facts[#facts + 1] = string.format('$%.3f', member.cost) end

    if member.started then
      local finish = member.finished or (FleetMember.live(member) and now)
      local elapsed = finish and theme.duration(finish - member.started)

      if elapsed then facts[#facts + 1] = elapsed end
    end

    put(
      ' ' .. session.key .. '  ' .. session_types.label(session),
      highlight.exists('UiTitle') and 'UiTitle' or 'UiAccent'
    )
    put(' ' .. glyph.join(facts), 'UiMuted')

    if member.state == FleetMember.STATE.waiting and member.ask then
      put('')
      put(' asks  ' .. member.ask, 'UiWarn')
    elseif member.state == FleetMember.STATE.working and member.tool then
      put('')
      put(' now  ' .. member.tool, 'UiMuted')
    end

    local mail = threads.of(session)

    if #mail > 0 then
      put('')
      put(' mail', 'UiMuted')

      for t, thread in ipairs(mail) do
        if t > detail.THREADS then break end

        local last = thread.messages[#thread.messages]
        local arrow = last.from == session.key and ' → ' or ' ← '
        local head = ' ' .. thread.peer .. arrow

        lines[#lines + 1] = head .. format.one_line(last.text)
        highlights[#highlights + 1] = {
          hl = last.from == session.key and 'UiAccent' or 'UiPath',
          row = #lines - 1,
          col_range = { from = 1, to = #head },
        }
      end
    end

    local tree = {}

    if session.parent then tree[#tree + 1] = 'lead ' .. session.parent end
    if (row.children or 0) > 0 then
      tree[#tree + 1] = row.children .. (row.children == 1 and ' member' or ' members')
    end

    if #tree > 0 then
      put('')
      put(' ' .. glyph.join(tree), 'UiMuted')
    end

    local badge = format.MEMBER_BADGE[member.state]

    if badge then
      extras.badge, extras.color = badge[1], badge[2]
    end
  elseif row and row.stored then
    local entry = row.stored
    local spec = client.agent(entry.agent)

    put(' ' .. (entry.title or 'untitled'), 'UiTitle')
    field('agent', entry.agent)
    field('used', row.age, 'UiMuted')
    field('dir', home(self._dir))
    field('fork', spec and spec.fork_at_message and 'from any message' or 'not supported', 'UiMuted')

    if self._pending_delete == entry.id then
      put(' press ' .. self:_delete_key() .. ' again to delete for good', 'UiWarn')
    end
  elseif row and row.action == 'agent' then
    put(' ' .. row.agent, 'UiTitle')

    for _, line in ipairs(wrap(row.spec.description or '', math.max(20, width_of(self) - 2))) do
      put(' ' .. line, 'UiMuted')
    end

    field('command', row.spec.command)
    field('model', row.spec.model or 'whatever it is set to')
    field('login', row.spec.login, 'UiMuted')
    field('fork', row.spec.fork_at_message and 'from any message' or 'not supported', 'UiMuted')
  elseif row and row.action == 'new' then
    put(' New session', 'UiTitle')
    put(' Start a conversation on any of the agents you have.', 'UiMuted')
    put(' Press <CR> to see them, then <CR> again to start.', 'UiMuted')
  elseif row and row.action == 'back' then
    put(' Sessions', 'UiTitle')
    put(' Switch between the sessions you have open.', 'UiMuted')
    put(' Each one is a transcript buffer; pick it to switch to it.', 'UiMuted')
  else
    put(' Nothing selected', 'UiMuted')
  end

  return lines, highlights, extras
end

function detail:_draw_detail()
  self:_draw_preview()

  local body = self._body

  if not body or not body.elements.detail or self._loading then return end

  local detail = body.elements.detail

  if not detail:is_valid() then return end

  local row = self._filtered[self._selected]
  local lines, highlights, extras = self:_detail_of(row)
  local marks = {}

  for _, mark in ipairs(highlights) do
    marks[#marks + 1] = mark.hl .. mark.row .. ':' .. mark.col_range.from .. '-' .. mark.col_range.to
  end

  local key = table.concat(lines, '\n') .. '\0' .. table.concat(marks, ';') .. '\0' .. (extras.badge or '')

  if key == self._detail_drawn and (not extras.badge or self._badge) then return end

  self._detail_drawn = key
  self:_release_badge()

  detail:set_lines(lines)
  detail:clear_extmark_highlights()
  detail:clear_extmark_texts()

  for _, mark in ipairs(highlights) do
    detail:place_extmark_highlight(mark)
  end

  if extras.badge then
    self._badge = catalog.render('badge', { text = extras.badge, color = extras.color })
    detail:place_extmark_text({ texts = self._badge.lines[1], row = 0, col = 0, pos = 'eol' })
  end
end

return detail
