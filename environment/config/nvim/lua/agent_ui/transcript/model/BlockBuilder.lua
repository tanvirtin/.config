local pact = require('ui.pact')
local compact = require('compact')
local Object = require('core.Object')
local fences = require('core.fences')
local str = require('core.utils.str')
local glyph = require('ui.design.glyph')
local client = require('agent_ui.client')
local core_list = require('core.utils.list')
local theme = require('agent_ui.transcript.theme')
local keymaps = require('agent_ui.settings.keymaps')
local Block = require('agent_ui.transcript.model.Block')
local fleet = require('agent_ui.transcript.model.fleet')
local link_text = require('agent_ui.transcript.model.link_text')
local block_text = require('agent_ui.transcript.model.block_text')
local TurnBuilder = require('agent_ui.transcript.model.TurnBuilder')

local BlockBuilder = Object:extend()

BlockBuilder.Block = Block
BlockBuilder.fence_for = fences.fence_for
BlockBuilder.fences = fences.fences
BlockBuilder.fenced_at = fences.fenced_at

BlockBuilder.STOP_REASONS = {
  cancelled = 'interrupted',
  max_tokens = 'hit the token limit',
  max_turn_requests = 'hit the turn limit',
  refusal = 'refused',
  error = 'failed',
}

BlockBuilder.GROUPABLE = { [Block.CATEGORY.read] = 'file', [Block.CATEGORY.search] = 'pattern' }

BlockBuilder.GROUP_VERB = { [Block.CATEGORY.read] = 'Read', [Block.CATEGORY.search] = 'Searched' }

BlockBuilder.ROW = { [Block.KIND.tool] = true, [Block.KIND.diff] = true, [Block.KIND.fleet] = true }

BlockBuilder.SUBAGENT_TAIL = 4

function BlockBuilder:constructor(opts)
  return { opts = opts or {} }
end

function BlockBuilder.last_activity(block, times)
  return block.finished
    or (block.last_event and times[block.last_event + 1] or times[block.last_event])
    or block.started
end

local SETTLED = { [Block.STATUS.completed] = true, [Block.STATUS.failed] = true }

function BlockBuilder.settle(child, parent)
  if child.kind ~= Block.KIND.tool or SETTLED[child.status] or not SETTLED[parent.status] then return end

  child.settled = true

  if parent.status == Block.STATUS.completed then child.status = Block.STATUS.completed end
end

function BlockBuilder.nest(list, times)
  local owners, children = {}, {}

  for _, block in ipairs(list) do
    if block.kind == Block.KIND.tool and block.id and not block.parent then owners[block.id] = true end
  end

  for _, block in ipairs(list) do
    if block.parent and owners[block.parent] then
      children[block.parent] = children[block.parent] or {}
      table.insert(children[block.parent], block)
    end
  end

  if not next(children) then return list end

  local out = {}

  for _, block in ipairs(list) do
    if not (block.parent and owners[block.parent]) then
      out[#out + 1] = block

      if block.kind == Block.KIND.tool and children[block.id] then
        for _, child in ipairs(children[block.id]) do
          local at = times and BlockBuilder.last_activity(child, times)

          if at and block.finished and at > block.finished then block.finished = at end
        end

        for i, child in ipairs(children[block.id]) do
          child.first_child = i == 1 or nil
          child.last_child = i == #children[block.id] or nil
          child.open_parent = not SETTLED[block.status] or nil
          child.sibling = i
          child.siblings = #children[block.id]
          BlockBuilder.settle(child, block)
        end

        core_list.extend(out, children[block.id])
      end
    end
  end

  return out
end

function BlockBuilder.groupable(block)
  return block.kind == Block.KIND.tool
    and not block.parent
    and block.status == Block.STATUS.completed
    and BlockBuilder.GROUPABLE[block.category] ~= nil
end

function BlockBuilder.group_label(run)
  local counts, order = {}, {}

  for _, block in ipairs(run) do
    if not counts[block.category] then order[#order + 1] = block.category end
    counts[block.category] = (counts[block.category] or 0) + 1
  end

  local parts = {}

  for i, category in ipairs(order) do
    local verb = BlockBuilder.GROUP_VERB[category]

    parts[#parts + 1] = (i == 1 and verb or verb:lower())
      .. ' '
      .. theme.plural(counts[category], BlockBuilder.GROUPABLE[category])
  end

  return table.concat(parts, ', ')
end

function BlockBuilder._render_block(view_name, model)
  local projected, err = pact.render('transcript_blocks', view_name, {
    initial_ports = {
      block = {
        model = model,
      },
    },
  })
  if err then error(err) end

  return projected.plan.lines
end

function BlockBuilder.make_group(run)
  local label = BlockBuilder.group_label(run)
  local id = 'group:' .. (run[1].id or '')
  local lines = BlockBuilder._render_block('GroupHeader', {
    id = id,
    label = label,
  })
  local header = Block.make(Block.KIND.tool, lines, {
    id = id,
    name = label,
    status = Block.STATUS.completed,
    category = run[1].category,
    grouped = #run,
    started = run[1].started,
    finished = run[#run].finished,
    folds = {},
  })

  for i, block in ipairs(run) do
    block.parent = id
    block.depth = 1
    block.first_child = i == 1 or nil
    block.last_child = i == #run or nil
  end

  return header
end

function BlockBuilder._flush_group_run(out, run, live, at_end)
  if #run >= 2 and not (at_end and live) then out[#out + 1] = BlockBuilder.make_group(run) end

  core_list.extend(out, run)
end

function BlockBuilder.group(list, live)
  local out, run = {}, {}

  for _, block in ipairs(list) do
    if BlockBuilder.groupable(block) then
      run[#run + 1] = block
    else
      BlockBuilder._flush_group_run(out, run, live, false)
      run = {}
      out[#out + 1] = block
    end
  end

  BlockBuilder._flush_group_run(out, run, live, true)

  return out
end

function BlockBuilder.tighten(list)
  local ROW = BlockBuilder.ROW

  for i, block in ipairs(list) do
    local after = list[i + 1]
    local spaced = (ROW[block.kind] and #block.lines > 1) or block.last_child
    local tight = after ~= nil
      and not spaced
      and ((ROW[after.kind] and (ROW[block.kind] or block.depth ~= nil)) or (ROW[block.kind] and after.depth ~= nil))

    block.tight = tight or nil
  end

  return list
end

function BlockBuilder.artifact(block)
  if block.kind == Block.KIND.diff then return true end

  return block.kind == Block.KIND.tool and #block.lines > 1
end

function BlockBuilder.frame(list)
  local open

  for i, block in ipairs(list) do
    local after = list[i + 1]
    local heads_diff = block.kind == Block.KIND.tool
      and after ~= nil
      and after.kind == Block.KIND.diff
      and after.attached == true

    block.frame_top, block.frame_bottom = nil, nil

    if block.kind == Block.KIND.diff and block.attached and open then
      open.frame_bottom = nil
      block.frame_bottom = true
      open = block
    elseif BlockBuilder.artifact(block) or heads_diff then
      block.frame_top, block.frame_bottom = not open or nil, true
      open = block
    else
      open = nil
    end
  end

  return list
end

function BlockBuilder.lines(list)
  local out, n = {}, 0

  for i, block in ipairs(list) do
    block.start = n

    for _, line in ipairs(block.lines) do
      n = n + 1
      out[n] = line
    end

    local streaming = i == #list and block.kind == Block.KIND.message

    if not streaming then
      n = n + 1
      out[n] = ''
    end

    block.finish = n
  end

  return out
end

function BlockBuilder._clone_blocks(blocks)
  local out = {}

  for i, block in ipairs(blocks) do
    out[i] = Block.clone(block)
  end

  return out
end

function BlockBuilder:_invalidate(index)
  local cache = self.opts.cache
  local outputs = self.opts.outputs ~= false

  if cache.epoch ~= index.epoch or cache.width ~= self.opts.width or cache.outputs ~= outputs then
    for key in pairs(cache) do
      if type(key) == 'number' then cache[key] = nil end
    end

    cache.epoch, cache.late = index.epoch, 0
    cache.width, cache.outputs = self.opts.width, outputs
  end

  for k = cache.late + 1, #index.late do
    cache[index.late[k]] = nil
  end

  cache.late = #index.late

  return self
end

function BlockBuilder:_collapsed(count)
  local lines = BlockBuilder._render_block('CollapsedBanner', {
    id = 'collapsed:' .. tostring(count),
    count = count,
    separator = glyph.SEPARATOR,
    activate_key = keymaps:get('transcript').activate,
  })

  return Block.make(Block.KIND.collapsed, lines)
end

function BlockBuilder:run(history, title)
  local opts = self.opts
  local title_lines = BlockBuilder._render_block('TitleBlock', {
    id = 'transcript-title',
    title = compact.line(title or 'untitled', 200),
  })
  local list = { Block.make(Block.KIND.title, title_lines) }
  local index = client.turns(history, opts.index)
  local starts, updates = index.starts, index.updates
  local cache = opts.cache

  if cache then self:_invalidate(index) end
  if opts.edits then opts.edits:prime(history) end

  local first = 1

  if opts.live_turns and #starts > opts.live_turns then
    first = #starts - opts.live_turns + 1
    list[#list + 1] = self:_collapsed(first - 1)
  end

  for n = first, #starts do
    local from = starts[n]
    local to = (starts[n + 1] or #history + 1) - 1
    local last_turn = n == #starts
    local cached = cache and cache[from]
    local turn

    if cached and cached.to == to and not last_turn then
      turn = BlockBuilder._clone_blocks(cached.blocks)
    else
      local range =
        { from = from, to = to, last_turn = last_turn, updates = updates, kids = index.kids, homes = index.homes }

      turn = BlockBuilder.nest(TurnBuilder(history, range, opts):build(), opts.times or {})
      turn = fleet.gather(turn)

      if opts.groups then turn = BlockBuilder.group(turn, last_turn and opts.running) end
      if cache and not last_turn then
        cache[from] = { to = to, blocks = turn }
        turn = BlockBuilder._clone_blocks(turn)
      end
    end

    core_list.extend(list, turn)
  end

  return BlockBuilder.frame(BlockBuilder.tighten(list))
end

function BlockBuilder.queued(texts, items)
  local out = {}

  for slot, text in ipairs(texts or {}) do
    local item = items and items[slot]
    out[#out + 1] = Block.make(Block.KIND.queued, block_text.quoted(str.trim(text)), {
      slot = slot,
      text = text,
      id = item and tostring(item.order) or nil,
    })
  end

  return out
end

function BlockBuilder.extend_stream(tail, event, n, opts)
  local state = TurnBuilder.get_stream(tail)

  if not state or opts.outputs == false or tail.depth then return nil end

  local raw_text = event.text or ''

  if #raw_text < state.len then return nil end

  local prev_tail = state.tail or ''

  if prev_tail ~= '' and raw_text:sub(state.len - #prev_tail + 1, state.len) ~= prev_tail then return nil end

  local times = opts.times or {}
  local is_thought = tail.kind == Block.KIND.thought
  local live = is_thought and (opts.running and not (opts.waiting and #opts.waiting > 0) or false) or nil
  local finished = is_thought and times[n + 1] or nil

  if #raw_text == state.len then
    if not is_thought or (tail.live == live and tail.finished == finished) then return tail end
  end

  local delta = raw_text:sub(state.len + 1)
  local combined = (state.last_raw or '') .. delta
  local raw_added = block_text.split(combined)
  local styled_added = raw_added

  if is_thought then
    styled_added = {}

    for index, line in ipairs(raw_added) do
      styled_added[index] = line == '' and '>' or '> ' .. line
    end
  end

  local base_row = #tail.lines
  local stripped = link_text.strip(styled_added, state.fence, base_row - 1)
  local stripped_added, new_links, fence_before_last = stripped.lines, stripped.links, stripped.fence
  local lines = core_list.slice(tail.lines, 1, base_row - 1)

  for _, line in ipairs(stripped_added) do
    lines[#lines + 1] = line
  end

  local links

  if tail.links or #new_links > 0 then
    links = {}

    for _, link in ipairs(tail.links or {}) do
      if link.row < base_row then links[#links + 1] = link end
    end

    for _, link in ipairs(new_links) do
      links[#links + 1] = link
    end

    if #links == 0 then links = nil end
  end

  local updated = Block.make(tail.kind, lines, {
    first_event = tail.first_event,
    last_event = n,
    parent = tail.parent,
    message_id = event.message_id or tail.message_id,
    started = is_thought and (times[tail.first_event] or tail.started) or nil,
    finished = finished,
    live = live,
    links = links,
  })

  TurnBuilder.set_stream(updated, {
    len = #raw_text,
    tail = raw_text:sub(-32),
    last_raw = raw_added[#raw_added] or '',
    fence = fence_before_last,
  })

  return updated
end

function BlockBuilder.build(history, title, opts)
  local previous = opts and opts.previous
  local tail = previous and previous[#previous]
  local n = #history
  local event = history[n]

  if
    tail
    and event
    and not event.parent
    and tail.first_event == n
    and tail.last_event == n
    and tail.kind == event.kind
    and (tail.kind == Block.KIND.message or tail.kind == Block.KIND.thought)
  then
    local list = core_list.slice(previous, 1)
    local updated = BlockBuilder.extend_stream(tail, event, n, opts)

    if updated then
      list[#list] = updated
      return list
    end

    local range = { from = n, to = n, last_turn = true, updates = {} }
    list[#list] = TurnBuilder(history, range, opts):build()[1]
    return list
  end

  return BlockBuilder(opts):run(history, title)
end

return BlockBuilder
