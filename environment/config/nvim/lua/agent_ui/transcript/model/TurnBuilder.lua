local text = require('core.text')
local compact = require('compact')
local vt = require('core.system.vt')
local Object = require('core.Object')
local fences = require('core.fences')
local str = require('core.utils.str')
local client = require('agent_ui.client')
local context = require('agent_ui.context')
local object = require('core.utils.object')
local mail = require('agent_ui.types.mail')
local core_list = require('core.utils.list')
local swarm = require('agent_ui.types.swarm')
local EVENT = require('agent_ui.types.events').KIND
local Block = require('agent_ui.transcript.model.Block')
local settings = require('agent_ui.settings.transcript')
local elicitation = require('agent_ui.types.elicitation')
local link_text = require('agent_ui.transcript.model.link_text')
local terminals = require('agent_ui.transcript.model.terminals')
local block_text = require('agent_ui.transcript.model.block_text')
local tool_label = require('agent_ui.transcript.model.tool_label')
local output_style = require('agent_ui.transcript.model.output_style')

local TurnBuilder = Object:extend()

TurnBuilder.FINISHED = { [Block.STATUS.completed] = true, [Block.STATUS.failed] = true }

TurnBuilder.TOOL = { tool_call = true, tool_update = true }

TurnBuilder.TOOL_FIELDS = { 'title', 'name', 'category', 'status', 'locations', 'output' }

TurnBuilder.BODY = {
  [Block.CATEGORY.execute] = true,
  [Block.CATEGORY.search] = true,
  [Block.CATEGORY.fetch] = true,
  [Block.CATEGORY.other] = true,
}

TurnBuilder.SURFACE = { [Block.CATEGORY.execute] = output_style.TERMINAL }

local stream_state = setmetatable({}, { __mode = 'k' })

function TurnBuilder.get_stream(block)
  return stream_state[block]
end

function TurnBuilder.set_stream(block, state)
  stream_state[block] = state
end

function TurnBuilder:constructor(history, range, opts)
  opts = opts or {}

  return {
    history = history,
    from = range.from,
    to = range.to,
    last_turn = range.last_turn,
    updates = range.updates,
    kids = range.kids or {},
    homes = range.homes or {},
    opts = opts,
    times = opts.times or {},
    edits = opts.edits or client.edit_log(),
    text = opts.outputs == false,
    list = {},
    tools = {},
    states = {},
    plans = {},
    diffs_shown = {},
    turn = { tools = 0 },
  }
end

function TurnBuilder:_late_kids()
  local late = {}

  for i = self.from, self.to do
    local event = self.history[i]

    if event.kind == EVENT.tool_call then
      for _, index in ipairs(self.kids[event.id] or {}) do
        if index > self.to then late[#late + 1] = index end
      end
    end
  end

  table.sort(late)

  return late
end

function TurnBuilder:_foreign(event)
  local home = event.parent and self.homes[event.parent]

  return home ~= nil and home ~= self.from
end

function TurnBuilder:_event_indices()
  local indices = {}

  for i = self.from, self.to do
    if not self:_foreign(self.history[i]) then indices[#indices + 1] = i end
  end

  core_list.extend(indices, self.late)

  return indices
end

function TurnBuilder:_tool_indices()
  local history, indices, own, seen = self.history, {}, {}, {}

  for i = self.from, self.to do
    local event = history[i]

    if TurnBuilder.TOOL[event.kind] and not self:_foreign(event) and not seen[i] then
      seen[i] = true
      indices[#indices + 1] = i
    end
    if event.kind == EVENT.tool_call and not self:_foreign(event) then own[event.id] = true end
  end

  for _, i in ipairs(self.late) do
    local event = history[i]

    if TurnBuilder.TOOL[event.kind] and not seen[i] then
      seen[i] = true
      indices[#indices + 1] = i
    end
    if event.kind == EVENT.tool_call then own[event.id] = true end
  end

  for id in pairs(own) do
    for _, i in ipairs(self.updates and self.updates[id] or {}) do
      if i > self.to and not seen[i] then
        seen[i] = true
        indices[#indices + 1] = i
      end
    end
  end

  table.sort(indices)

  return indices
end

function TurnBuilder:_collect_states()
  local history, states = self.history, {}

  for _, i in ipairs(self:_tool_indices()) do
    local event = history[i]

    if TurnBuilder.TOOL[event.kind] then
      local state = states[event.id] or { started = i, input = {} }

      for _, key in ipairs(TurnBuilder.TOOL_FIELDS) do
        if event[key] ~= nil then state[key] = event[key] end
      end

      if event.diffs and #event.diffs > 0 then state.diffs = event.diffs end
      if event.terminals then state.terminals = core_list.extend(state.terminals or {}, event.terminals) end
      state.parent = state.parent or event.parent

      for key, value in pairs(event.input or {}) do
        state.input[key] = value
      end

      if TurnBuilder.FINISHED[event.status] then state.finished = i end

      states[event.id] = state
    end
  end

  self.states = states

  return self
end

function TurnBuilder:_collect_plans()
  local history, last, latest = self.history, {}, nil

  for i = self.from, self.to do
    local event = history[i]

    if event.kind == EVENT.prompt or event.kind == EVENT.user then
      if latest then last[latest] = true end
      latest = nil
    elseif event.kind == EVENT.plan then
      latest = i
    end
  end

  if latest then last[latest] = true end

  self.plans = last

  return self
end

function TurnBuilder:_add(kind, lines, fields)
  local list = self.list

  list[#list + 1] = Block.make(kind, lines, fields)

  return list[#list]
end

function TurnBuilder:_stream(kind, text, i, parent, message_id)
  local last = self.list[#self.list]

  if last and last.kind == kind and last.parent == parent then
    last.text = last.text .. text
    last.last_event = i
    last.message_id = message_id or last.message_id
  else
    self:_add(kind, {}, {
      text = text,
      first_event = i,
      last_event = i,
      parent = parent,
      depth = parent and 1 or nil,
      message_id = message_id,
    })
  end

  return self
end

function TurnBuilder:_show_diffs(id, tool)
  local state = self.states[id] or {}

  if self.diffs_shown[id] or not state.diffs then return self end

  self.diffs_shown[id] = true

  for index, diff in ipairs(state.diffs) do
    local edit = self.edits:get(
      diff,
      id .. ':' .. index,
      TurnBuilder.FINISHED[state.status] == true,
      state.status == Block.STATUS.failed
    )
    if not self.text then edit:patch(self.opts.width) end
    local layout = not self.text and edit:patch().layout or nil
    local lines = block_text.diff(edit, tool_label.relative(diff.path, self.opts.dir), self.text, layout)
    local patch = not self.text and edit:patch() or nil
    local stat = edit:stat()
    local added, removed = stat.added, stat.removed
    local last = self.list[#self.list]
    local preview = settings:get('diff_preview_lines')
    local folds = {}

    if patch and #patch.lines > preview + 1 then folds[1] = { Block.DIFF_HEADER + preview, #lines - 2 } end

    self:_add(Block.KIND.diff, lines, {
      id = id,
      patch = patch and {
        layout = patch.layout,
        rows = patch.rows,
        highlights = patch.highlights,
        words = patch.words,
        voids = patch.voids,
        syntax = function()
          return edit:syntax()
        end,
      } or nil,
      whole = edit.whole,
      edit = edit.file,
      folds = folds,
      attached = last ~= nil and last.id == id and (last.kind == Block.KIND.tool or last.kind == Block.KIND.diff),
      path = diff.path,
      added = added,
      removed = removed,
      status = state.status,
      parent = state.parent,
      depth = state.parent and 1 or nil,
    })

    local turn = self.turn

    turn.added, turn.removed = (turn.added or 0) + added, (turn.removed or 0) + removed
    turn.paths = turn.paths or {}

    if not turn.paths[diff.path] then
      turn.paths[diff.path] = true
      turn.files = (turn.files or 0) + 1
    end

    if tool then
      tool.added = (tool.added or 0) + added
      tool.removed = (tool.removed or 0) + removed
    end
  end

  return self
end

function TurnBuilder:on_prompt(event, i)
  if not event.steered then self.turn = { tools = 0, started = self.times[i] } end

  local stripped = context.strip(event.text)
  local message_parts = mail.parse(stripped)
  local from, body = message_parts and message_parts.from, message_parts and message_parts.body
  local goal = swarm.parse(body or stripped)

  if goal then body = '/' .. swarm.COMMAND.name .. (goal ~= '' and (' ' .. goal) or '') end

  local selection = context.selections_in(body or stripped)
  local text, found = selection.rest, selection.labels
  local selections = core_list.extend(object.deep_copy(event.selections or {}), found)
  local lines = block_text.quoted(str.trim(text))

  for _, label in ipairs(selections) do
    lines[#lines + 1] = '> + ' .. label
  end

  local steer_waiting = (self.opts.is_steer_waiting and self.opts.is_steer_waiting(event)) or event.steer_waiting or nil

  self:_add(Block.KIND.prompt, lines, {
    steered = event.steered,
    steer_waiting = steer_waiting,
    from = from,
    lead = goal and true or nil,
    selections = #selections > 0 and #selections or nil,
    first_event = i,
    last_event = i,
    event = i,
  })
end

function TurnBuilder:on_message(event, i)
  self:_stream(Block.KIND.message, event.text, i, event.parent, event.message_id)
end

function TurnBuilder:on_thought(event, i)
  self:_stream(Block.KIND.thought, event.text, i, event.parent)
end

function TurnBuilder.body(terminal, output)
  local lines, runs

  if terminal then
    local screen = terminal:render()
    lines, runs = screen and screen.lines, screen and screen.runs
  end
  if not lines then return output_style.strip(block_text.output(output)) end

  return output_style.styled(block_text.cap(lines), runs, settings:get('output_max'))
end

function TurnBuilder.tail(terminal, output, count)
  local lines = terminal and (terminal:render() or {}).lines or block_text.split(vt.plain(output))

  while #lines > 0 and str.trim(lines[#lines]) == '' do
    lines[#lines] = nil
  end

  if #lines <= count then return lines end

  local out = { string.format('─ %d earlier lines', #lines - count) }

  return core_list.extend(out, lines, #lines - count + 1)
end

function TurnBuilder:on_tool_call(event)
  local opts = self.opts
  local state = self.states[event.id] or { input = {} }
  local entry = tool_label.label(state, event.id, opts.dir)
  local name, argument = entry.label, entry.arguments
  local lines = { '-> ' .. name .. (argument and ' ' .. argument or '') }
  local category = state.category or Block.CATEGORY.other
  local folds = {}
  local lang, ansi
  local terminal = state.terminals and terminals.of(opts.log or self.history, event.id, state.terminals)
  local output = terminal and terminal:output() or state.output

  if opts.outputs ~= false and output and output ~= '' then
    if TurnBuilder.BODY[category] or state.status == Block.STATUS.failed then
      local body

      local rendered = TurnBuilder.body(terminal, output)
      body, ansi = rendered.lines, rendered.spans
      lang = not ansi and state.status ~= Block.STATUS.failed and output_style.language(state.input.command, body)
        or nil

      if lang == 'json' and TurnBuilder.SURFACE[category] == output_style.TERMINAL then
        body = block_text.bound_json(body)
      end

      core_list.extend(lines, fences.wrap(body, output_style.label(lang, TurnBuilder.SURFACE[category])))

      local preview = settings:get('preview_lines')
      local has_tail = #body > preview + 1
      local visible = has_tail and preview or #body
      local available = math.max((opts.width or 80) - 4, 1)
      for index = 1, visible do
        if text.width(body[index]) > available then
          folds[1] = { 1, #lines - 1 }
          break
        end
      end

      if not folds[1] and has_tail then folds[1] = { 2 + preview, #lines - 2 } end
    end
  elseif opts.output_tail and output and output ~= '' then
    if TurnBuilder.BODY[category] or state.status == Block.STATUS.failed then
      local body = TurnBuilder.tail(terminal, output, opts.output_tail)

      if #body > 0 then
        core_list.extend(lines, fences.wrap(body, output_style.label(nil, TurnBuilder.SURFACE[category])))
      end
    end
  end

  self.turn.tools = self.turn.tools + 1

  local tool = self:_add(Block.KIND.tool, lines, {
    id = event.id,
    name = name,
    tool = state.name,
    input = state.input,
    argument = argument,
    status = state.status,
    category = category,
    locations = state.locations,
    output = output,
    lang = lang,
    ansi = ansi,
    started = self.times[state.started],
    finished = state.finished and self.times[state.finished] or nil,
    folds = folds,
    parent = state.parent,
    depth = state.parent and 1 or nil,
  })
  local tools = self.tools

  if state.parent and tools[state.parent] then tools[state.parent].nested = (tools[state.parent].nested or 0) + 1 end

  tools[event.id] = tool
  self:_show_diffs(event.id, tool)
end

function TurnBuilder:on_tool_update(event)
  if event.status == Block.STATUS.failed and not self.tools[event.id] then
    self:_add(Block.KIND.note, block_text.note('failed', compact.line(event.title or event.name or event.id, 200)), {
      label = 'failed',
    })
  end

  self:_show_diffs(event.id, self.tools[event.id])
end

function TurnBuilder:on_plan(event, i)
  if not self.plans[i] then return end

  local plan = block_text.plan(event.entries)
  self:_add(Block.KIND.plan, plan.lines, { statuses = plan.statuses, first_event = i, last_event = i })
end

function TurnBuilder:on_permission(event)
  if event.allowed then return end

  local tool = event.id and self.tools[event.id]
  local outcome = event.cancelled and 'cancelled' or 'refused'

  if tool then
    tool.denied = outcome
  elseif not event.cancelled then
    self:_add(Block.KIND.note, block_text.note('refused', block_text.tool(event.tool, self.opts.dir)), {
      label = 'refused',
    })
  end
end

TurnBuilder.ELICITATION_NOTES = {
  [elicitation.ACTION.decline] = Block.NOTE.declined,
  [elicitation.ACTION.cancel] = Block.NOTE.cancelled,
}

function TurnBuilder:on_elicitation(event)
  local label, detail = TurnBuilder.ELICITATION_NOTES[event.action], event.message

  if event.completed then
    label = Block.NOTE.done
  elseif not label and event.mode == elicitation.MODE.url then
    label = Block.NOTE.opened
  elseif not label then
    local answers = {}

    for _, answer in ipairs(event.answers or {}) do
      answers[#answers + 1] = answer.label .. ' → ' .. answer.value
    end

    label = Block.NOTE.answered
    if #answers > 0 then detail = detail .. ' ' .. table.concat(answers, '; ') end
  end

  self:_add(Block.KIND.note, block_text.note(label, compact.line(detail, 400)), { label = label })
end

function TurnBuilder:on_stop(event, i)
  local times, turn = self.times, self.turn
  local duration = turn.started and times[i] and times[i] - turn.started or nil
  local reason = event.reason or 'end_turn'

  turn.stopped = true
  self:_add(Block.KIND.stop, { '*' .. reason .. '*' }, {
    reason = reason,
    duration = duration,
    tools = turn.tools,
    added = turn.added,
    removed = turn.removed,
    files = turn.files,
    finished = times[i],
    first_event = i,
    last_event = i,
  })
end

function TurnBuilder:on_error(event)
  self:_add(Block.KIND.note, block_text.note('error', event.message), { label = 'error' })
end

function TurnBuilder:on_note(event)
  self:_add(Block.KIND.note, block_text.note(event.label, event.text), { label = event.label })
end

TurnBuilder.HANDLERS = {
  prompt = TurnBuilder.on_prompt,
  user = TurnBuilder.on_prompt,
  message = TurnBuilder.on_message,
  thought = TurnBuilder.on_thought,
  tool_call = TurnBuilder.on_tool_call,
  tool_update = TurnBuilder.on_tool_update,
  plan = TurnBuilder.on_plan,
  permission = TurnBuilder.on_permission,
  elicitation = TurnBuilder.on_elicitation,
  stop = TurnBuilder.on_stop,
  error = TurnBuilder.on_error,
  note = TurnBuilder.on_note,
}

function TurnBuilder:_finish()
  local times, opts, list = self.times, self.opts, self.list
  local ended = self.turn.stopped or not self.last_turn or (opts.running == false and not opts.loading)

  for i, block in ipairs(list) do
    local tail = self.last_turn and i == #list

    if ended and block.kind == Block.KIND.tool and not TurnBuilder.FINISHED[block.status] then
      block.interrupted = true
    end

    if block.text then
      local raw_text = block.text
      local raw_lines = block_text.split(raw_text)

      if block.kind == Block.KIND.thought then
        local quoted = { '> [!thought]' }

        for index, line in ipairs(raw_lines) do
          quoted[index + 1] = line == '' and '>' or '> ' .. line
        end

        block.lines = quoted
        block.started = times[block.first_event]
        block.finished = times[block.last_event + 1]
        block.live = tail and opts.running and not (opts.waiting and #opts.waiting > 0) or false
      else
        block.lines = raw_lines

        local open = not tail and fences.open(block.lines)

        if open then block.lines[#block.lines + 1] = open end
      end

      local has_links = raw_text:find('[', 1, true)
      block.text = nil

      if block.depth then
        block.lines = block_text.indented(block.lines)
        block.indented = true
      end

      local fence_before_last

      if not self.text and has_links then
        local links

        local resolved_stripped = link_text.strip(block.lines)
        block.lines, links, fence_before_last =
          resolved_stripped.lines, resolved_stripped.links, resolved_stripped.fence
        block.links = #links > 0 and links or nil
      elseif not self.text and tail and not block.depth and block.first_event == block.last_event then
        local resolved_stripped = link_text.strip(block.lines)
        local fence = resolved_stripped.fence

        fence_before_last = fence
      end

      if not self.text and tail and not block.depth and block.first_event == block.last_event then
        TurnBuilder.set_stream(block, {
          len = #raw_text,
          tail = raw_text:sub(-32),
          last_raw = raw_lines[#raw_lines] or '',
          fence = fence_before_last,
        })
      end
    else
      block.lines = block_text.flatten(block.lines)
    end
  end

  return list
end

function TurnBuilder:build()
  self.late = self:_late_kids()
  self:_collect_states()
  self:_collect_plans()

  local history, handlers = self.history, TurnBuilder.HANDLERS

  for _, i in ipairs(self:_event_indices()) do
    local event = history[i]
    local handler = handlers[event.kind]

    if handler then handler(self, event, i) end
  end

  return self:_finish()
end

return TurnBuilder
