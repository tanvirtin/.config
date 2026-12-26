local lazy = require('core.lazy')

local Timer = lazy('core.Timer')
local date = lazy('core.utils.date')
local glyph = lazy('ui.design.glyph')
local client = lazy('agent_ui.client')
local inbox = lazy('agent_ui.picker.inbox')
local theme = lazy('agent_ui.transcript.theme')
local format = require('agent_ui.picker.format')
local session_types = lazy('agent_ui.types.session')
local session_search = lazy('agent_ui.picker.search')
local FleetMember = lazy('agent_ui.transcript.model.FleetMember')
local TranscriptView = lazy('agent_ui.transcript.view.TranscriptView')

local ago, home, one_line, state_of = format.ago, format.home, format.one_line, format.state_of
local CORPUS_KINDS, STATE_INDICATOR, STATE_ROLE = format.CORPUS_KINDS, format.STATE_INDICATOR, format.STATE_ROLE

local rows = {}

rows.SETTLED_SUBAGENTS = 3

local ACTIVE_SUBAGENT = { running = true, active = true, working = true, in_progress = true }

local STATE_WORD = {
  starting = 'queued',
  queued = 'queued',
  idle = 'idle',
  working = 'working',
  waiting = 'needs you',
  done = 'done',
  failed = 'failed',
  cancelled = 'done',
  gone = 'done',
}

local STATE_HL = { working = 'UiToolDone', waiting = 'UiWarn', failed = 'UiError' }

local DAY = 86400
local RECENT_ORDER = { today = 1, week = 2, older = 3 }

local function recent_section(entry, now)
  local when = entry.updated_at and date.from_iso(entry.updated_at)

  if not when then return 'older' end

  local elapsed = now - when

  if elapsed < DAY then return 'today' end
  if elapsed < DAY * 7 then return 'week' end

  return 'older'
end

local function by_start(a, b)
  local x, y = tonumber(a.key:match('%d+$')), tonumber(b.key:match('%d+$'))

  if x and y and x ~= y then return x < y end

  return a.key < b.key
end

function rows:_live_sessions()
  local out = {}

  for _, session in ipairs(client.sessions()) do
    if session.state ~= 'closed' then out[#out + 1] = session end
  end

  table.sort(out, by_start)

  return out
end

function rows:_forest(sessions)
  local by_key, children, roots = {}, {}, {}

  for _, session in ipairs(sessions) do
    by_key[session.key] = session
  end

  for _, session in ipairs(sessions) do
    local parent = session.parent and by_key[session.parent]

    if parent and parent ~= session then
      children[parent.key] = children[parent.key] or {}
      table.insert(children[parent.key], session)
    else
      roots[#roots + 1] = session
    end
  end

  local urgency = {}

  local function measure(session)
    local own = {
      waiting = #session:waiting() > 0,
      unread = inbox.unread(session),
      running = session:running(),
      inside = 0,
      busy = 0,
      asking = 0,
      fresh = 0,
    }

    for _, child in ipairs(children[session.key] or {}) do
      local below = measure(child)

      own.waiting = own.waiting or below.waiting
      own.fresh = own.fresh + below.fresh + (inbox.unread(child) and 1 or 0)
      own.unread = own.unread or below.unread
      own.running = own.running or below.running
      own.inside = own.inside + 1 + below.inside
      own.busy = own.busy + below.busy + ((#child:waiting() == 0 and child:running()) and 1 or 0)
      own.asking = own.asking + below.asking + (#child:waiting() > 0 and 1 or 0)
    end

    urgency[session.key] = own

    return own
  end

  for _, root in ipairs(roots) do
    measure(root)
  end

  table.sort(roots, by_start)

  for _, list in pairs(children) do
    table.sort(list, by_start)
  end

  return { roots = roots, children = children, urgency = urgency }
end

function rows:_subagents_of(session)
  local subagents = session.subagents

  if not subagents then return {} end

  local active, settled = {}, {}

  for id, child in pairs(subagents.children or {}) do
    local entry = { id = id, child = child, seen = (subagents.seen or {})[id] or 0 }

    if ACTIVE_SUBAGENT[child.state] and not child.done then
      active[#active + 1] = entry
    else
      settled[#settled + 1] = entry
    end
  end

  local function newest(a, b)
    if a.seen ~= b.seen then return a.seen > b.seen end

    return a.id < b.id
  end

  table.sort(active, newest)
  table.sort(settled, newest)

  for i = 1, math.min(#settled, rows.SETTLED_SUBAGENTS) do
    active[#active + 1] = settled[i]
  end

  local order = self._subagent_order
  local fresh = {}

  for _, entry in ipairs(active) do
    local key = session.key .. ':' .. entry.id

    if not order[key] then fresh[#fresh + 1] = { key = key, entry = entry } end
  end

  table.sort(fresh, function(a, b)
    if a.entry.seen ~= b.entry.seen then return a.entry.seen < b.entry.seen end

    return a.key < b.key
  end)

  for _, item in ipairs(fresh) do
    self._subagent_next = self._subagent_next + 1
    order[item.key] = self._subagent_next
  end

  table.sort(active, function(a, b)
    return order[session.key .. ':' .. a.id] < order[session.key .. ':' .. b.id]
  end)

  return active
end

function rows:_subagent_row(session, entry, branch)
  local child = entry.child
  local active = ACTIVE_SUBAGENT[child.state] and not child.done

  return {
    session = session,
    subagent = entry,
    section = 'live',
    nested = true,
    branch = branch,
    children = 0,
    icon = active and glyph.STATUS.running or glyph.STATUS.done,
    icon_hl = active and 'UiAccent' or 'UiMuted',
    indicator = active and { STATE_INDICATOR.running, 'UiToolDone' } or nil,
    label = child.title or child.description or 'subagent',
    label_hl = not active and 'UiMuted' or nil,
    description = table.concat({ 'subagent', child.title or '', child.description or '' }, ' '),
    meta = glyph.join({ 'subagent', active and 'working' or (child.stop or 'done') }),
  }
end

local function rollup(summary)
  local parts = { summary.inside .. ' inside' }

  if summary.asking > 0 then parts[#parts + 1] = summary.asking .. ' asks you' end
  if summary.fresh > 0 then parts[#parts + 1] = summary.fresh .. ' new' end
  if summary.busy > 0 then parts[#parts + 1] = summary.busy .. ' working' end

  return glyph.join(parts)
end

function rows:_live_facts(session, status, agent_name)
  local parts = { agent_name }
  local now = Timer.now()

  if status == 'running' then
    local started = TranscriptView.turn_started(session)
    local elapsed = started and theme.duration(now - started)

    parts[#parts + 1] = elapsed and ('working ' .. elapsed) or 'working'
  elseif status == 'waiting' then
    parts[#parts + 1] = 'asks you'
  else
    local seen = session.times[#session.times]

    if seen then parts[#parts + 1] = ago(now - seen) end
  end

  if session.dir ~= self._dir then parts[#parts + 1] = home(session.dir) end

  return glyph.join(parts)
end

function rows:_live_row(session)
  local resolved_status = state_of(session)
  local status, status_hl = resolved_status.state, resolved_status.highlight
  local agent_name = session.agent and session.agent.name or '?'
  local dir = home(session.dir)
  local unread = status == 'idle' and inbox.unread(session)
  local now = Timer.now()
  local member = FleetMember.of(session)
  local elapsed = member.started and theme.duration(math.max(0, (member.finished or now) - member.started))
  local icon, icon_hl

  if unread then
    icon, icon_hl = glyph.STATUS.current, 'UiAccent'
  elseif status == 'waiting' then
    icon, icon_hl = glyph.STATUS.attention, status_hl
  elseif status == 'running' then
    icon, icon_hl = glyph.STATUS.running, status_hl
  else
    icon, icon_hl = glyph.STATUS.pending, 'UiMuted'
  end

  return {
    session = session,
    section = 'live',
    icon = icon,
    icon_hl = icon_hl,
    unread = unread or nil,
    indicator = {
      STATE_INDICATOR[status],
      status == 'running' and 'UiToolDone' or unread and 'accent' or STATE_ROLE[status],
    },
    columns = {
      { text = STATE_WORD[member.state] or 'idle', hl = STATE_HL[member.state] or 'UiMuted' },
      { text = member.model and member.model:gsub('^[^/]*/', '') or '—', hl = 'UiMuted' },
      { text = member.cost and string.format('$%.3f', member.cost) or '—', hl = 'UiMuted' },
      { text = elapsed or '—', hl = 'UiMuted' },
    },
    label = session.key .. '  ' .. session_types.label(session),
    description = table.concat({ agent_name, status, dir }, ' '),
    meta = unread and glyph.join({ 'new reply', self:_live_facts(session, status, agent_name) })
      or self:_live_facts(session, status, agent_name),
  }
end

function rows:_tree_rows(out)
  local forest = self:_forest(self._live)
  local roots, children, urgency = forest.roots, forest.children, forest.urgency
  local folded = self._folded or {}

  local function walk(session, branch, rails, nested)
    local row = self:_live_row(session)
    local kids = {}

    for _, child in ipairs(children[session.key] or {}) do
      kids[#kids + 1] = { session = child }
    end

    for _, entry in ipairs(self:_subagents_of(session)) do
      kids[#kids + 1] = { subagent = entry }
    end

    row.branch, row.nested, row.children = branch, nested or nil, #kids
    row.folded = #kids > 0 and folded[session.key] == true or nil

    if row.folded and urgency[session.key].inside > 0 then
      row.meta = glyph.join({ rollup(urgency[session.key]), row.meta })
    end

    out[#out + 1] = row

    if row.folded then return end

    for i, kid in ipairs(kids) do
      local last = i == #kids
      local fork = rails .. (last and glyph.TREE.branch_end or glyph.TREE.branch) .. ' '
      local below = rails .. (last and ' ' or glyph.TREE.gutter) .. ' '

      if kid.session then
        walk(kid.session, fork, below, true)
      else
        out[#out + 1] = self:_subagent_row(session, kid.subagent, fork)
      end
    end
  end

  local first = #out + 1

  for _, root in ipairs(roots) do
    walk(root, '', '', false)
  end

  for i = first, #out do
    if out[i].children > 0 then return end
  end

  for i = first, #out do
    out[i].children = nil
  end
end

function rows:_session_rows()
  local rows = {}

  if self._query == '' then
    rows[#rows + 1] = {
      action = 'new',
      icon = glyph.ACTION.add,
      icon_hl = 'UiAccent',
      label = 'New session',
      description = 'start one on any agent',
      meta = '',
      label_hl = 'UiAccent',
    }
  end

  if self._query == '' then
    self:_tree_rows(rows)
  else
    for _, session in ipairs(self._live) do
      rows[#rows + 1] = self:_live_row(session)
    end
  end

  local open = {}

  for _, session in ipairs(client.sessions()) do
    if session.state ~= 'closed' then
      open[session_types.get_identity(session.agent, session.id, session.dir)] = true
    end
  end

  local now = os.time()
  local stored = {}

  for _, entry in ipairs(self._stored) do
    if not open[session_types.get_identity(entry.agent, entry.id, self._dir)] then
      stored[#stored + 1] = { entry = entry, section = recent_section(entry, now) }
    end
  end

  table.sort(stored, function(a, b)
    if a.section ~= b.section then return RECENT_ORDER[a.section] < RECENT_ORDER[b.section] end

    return (a.entry.updated_at or '') > (b.entry.updated_at or '')
  end)

  for _, item in ipairs(stored) do
    local entry = item.entry
    local title = entry.title or 'untitled'
    local when = entry.updated_at and date.from_iso(entry.updated_at)
    local age = when and date.age(when, now).display or ''

    rows[#rows + 1] = {
      stored = entry,
      section = item.section,
      icon = ' ',
      label = title,
      age = age,
      description = entry.agent .. ' ' .. title,
      meta = glyph.join({ entry.agent, age }),
    }
  end

  return rows
end

function rows:_agent_rows()
  local default = client.agent().name
  local names = client.agents()

  table.sort(names, function(a, b)
    if a == default or b == default then return a == default end

    return a < b
  end)

  local rows = {}

  if self._query == '' then
    rows[#rows + 1] = {
      action = 'back',
      icon = glyph.ACTION.back,
      icon_hl = 'UiMuted',
      label = 'Back to sessions',
      description = 'switch, do not start',
      meta = '',
      label_hl = 'UiMuted',
    }
  end

  for _, name in ipairs(names) do
    local spec = client.agent(name)

    rows[#rows + 1] = {
      action = 'agent',
      agent = name,
      spec = spec,
      icon = glyph.ACTION.add,
      icon_hl = 'UiAccent',
      label = name .. (name == default and ' (default)' or ''),
      description = table.concat({ spec.description or '', spec.command or '' }, ' '),
      meta = spec.model or spec.command or '',
      label_hl = name == default and 'UiAccent' or nil,
    }
  end

  return rows
end

function rows:_body_of(row)
  local session = row.session

  if not session then return nil end

  local cached = self._corpus[session.key]
  local revision = session.log and session.log.revision or #session.history

  if cached and cached.revision == revision then return cached.text end

  local parts = {}

  for _, event in ipairs(session.history) do
    if CORPUS_KINDS[event.kind] and event.text and event.text ~= '' then parts[#parts + 1] = one_line(event.text) end
  end

  local joined = table.concat(parts, ' ')

  self._corpus[session.key] = { revision = revision, text = joined }

  return joined
end

function rows:_filter_rows()
  local query = self._query:lower()

  return session_search.rank(self._rows, query, function(row)
    return self:_body_of(row)
  end)
end

return rows
