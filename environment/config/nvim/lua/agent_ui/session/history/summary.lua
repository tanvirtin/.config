local compact = require('compact')
local Timer = require('core.Timer')
local vgit = require('agent_ui.vgit')
local str = require('core.utils.str')
local events = require('agent_ui.types.events')
local clip_bytes = require('core.text').clip_bytes
local diff = require('agent_ui.session.history.diff')

local Summary = {}

Summary.LIMIT = 3000

Summary.REPLY = 800

Summary.FILES = 15

local K = events.KIND

local function duration(ms)
  ms = math.max(0, ms or 0)

  if ms < 1000 then return '0s' end

  local seconds = math.floor(ms / 1000)

  if seconds < 60 then return seconds .. 's' end
  if seconds < 3600 then return string.format('%dm %ds', math.floor(seconds / 60), seconds % 60) end

  return string.format('%dh %dm', math.floor(seconds / 3600), math.floor(seconds % 3600 / 60))
end

local function elapsed(data, times)
  local first = times[1]

  if not first then return '0s' end

  local running = data.state == 'running' or data.state == 'working'
  local last = running and data.now or (times[#times] or data.now)

  return duration((last or first) - first)
end

local function money(cost)
  return string.format('$%.2f', cost or 0)
end

local function scan(history)
  local found = { turns = 0, tools = 0, failed = 0, order = {}, categories = {}, category_order = {} }
  local by_id = {}

  for _, event in ipairs(history) do
    if not event.parent then
      if (event.kind == K.prompt or event.kind == K.user) and not event.steered then found.turns = found.turns + 1 end

      if event.kind == K.stop then found.stop = event.reason end
      if event.kind == K.error then found.error = event.message end

      if event.kind == K.message and event.text and str.trim(event.text) ~= '' then
        found.reply = str.trim(event.text)
      end

      if events.TOOL[event.kind] and event.id then
        local tool = by_id[event.id]

        if not tool then
          tool = { id = event.id }
          by_id[event.id] = tool
          found.order[#found.order + 1] = tool
        end

        if tool.category == nil and event.category then tool.category = event.category end
        if tool.name == nil and event.name then tool.name = event.name end
        if event.status then tool.status = event.status end
      end
    end
  end

  for _, tool in ipairs(found.order) do
    found.tools = found.tools + 1
    if tool.status == 'failed' then found.failed = found.failed + 1 end

    local category = tool.category or (tool.name and tool.name:lower()) or 'other'

    if not found.categories[category] then
      found.categories[category] = 0
      found.category_order[#found.category_order + 1] = category
    end

    found.categories[category] = found.categories[category] + 1
  end

  return found
end

local function tools(found)
  local stop = found.stop or 'none'

  if found.tools == 0 then
    return string.format('turns: %d · tools: 0 · failed: %d · stop: %s', found.turns, found.failed, stop)
  end

  local parts = {}

  for _, category in ipairs(found.category_order) do
    parts[#parts + 1] = string.format('%s %d', category, found.categories[category])
  end

  return string.format(
    'turns: %d · tools: %d (%s) · failed: %d · stop: %s',
    found.turns,
    found.tools,
    table.concat(parts, ', '),
    found.failed,
    stop
  )
end

local function changed(data)
  local files = data.changed or {}

  if #files == 0 then return 'changed: none reported' end

  local parts = {}

  for i = 1, math.min(#files, Summary.FILES) do
    local file = files[i]

    parts[#parts + 1] = string.format('%s (+%d -%d)', file.path, file.added or 0, file.removed or 0)
  end

  local line = 'changed: ' .. table.concat(parts, ', ')

  if #files > Summary.FILES then line = line .. string.format(', and %d more', #files - Summary.FILES) end

  return line
end

local function ask(waiting)
  local first = waiting and waiting[1]

  return first and (first.title or first.tool or first.kind) or nil
end

local function reply(text)
  if not text then return 'none' end

  local line = compact.line(text, Summary.REPLY)

  if #compact.raw(text) > Summary.REPLY then line = line .. ' (truncated)' end

  return line
end

local function kin(data)
  local children, keys = data.children or {}, {}

  if #children > 0 then
    for _, key in ipairs(children) do
      keys[#keys + 1] = key
    end
  else
    for key in pairs(children) do
      keys[#keys + 1] = key
    end
    table.sort(keys)
  end

  return string.format(
    'parent: %s · children: %s',
    data.parent or 'none',
    #keys > 0 and table.concat(keys, ', ') or 'none'
  )
end

function Summary.build(data)
  local times = data.times or {}
  local found = scan(data.history or {})
  local lines = {
    string.format(
      '%s · %s/%s · %s · %s · %s',
      data.key or '?',
      data.agent or '?',
      data.model or '?',
      data.state or '?',
      elapsed(data, times),
      money(data.cost)
    ),
    'title: ' .. compact.line(data.title or '(untitled)', 200),
    tools(found),
    changed(data),
    string.format(
      'waiting: %s · queued prompts: %d',
      compact.line(ask(data.waiting) or 'none', 200),
      data.queued or 0
    ),
    kin(data),
    'last reply: ' .. reply(data.reply or found.reply),
    'error: ' .. compact.line(found.error and tostring(found.error) or 'none', 300),
  }

  return clip_bytes(table.concat(lines, '\n'), Summary.LIMIT)
end

function Summary.of(session, member, fleet_children)
  local files = diff.files(session.history, session.edits, session.dir).files
  local changed_files = {}

  for _, file in ipairs(files) do
    local stat = vgit.stat({ old_lines = file.old_lines, new_lines = file.new_lines }) or {}

    changed_files[#changed_files + 1] = {
      path = diff.relative(file.path, session.dir),
      added = stat.added or 0,
      removed = stat.removed or 0,
    }
  end

  local children = session.children
  if type(fleet_children) == 'table' and #fleet_children > 0 then
    children = {}
    for _, child in ipairs(fleet_children) do
      children[#children + 1] = type(child) == 'table' and child.key or child
    end
  end

  return Summary.build({
    key = session.key,
    agent = member and member.agent or (session.agent and session.agent.name),
    model = member and member.model,
    state = member and member.state or session.state,
    title = session.title,
    history = session.history,
    times = session.times,
    now = Timer.now(),
    waiting = session:waiting(),
    queued = session.prompts and session.prompts:size() or 0,
    parent = session.parent,
    children = children,
    changed = changed_files,
    cost = member and member.cost,
    reply = member and member.reply,
  })
end

return Summary
