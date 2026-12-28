local pact = require('ui.pact')
local json = require('core.utils.json')
local Block = require('agent_ui.transcript.model.Block')

local fleet = {}

fleet.VERBS = {
  new = true,
  map = true,
  wait = true,
  prompt = true,
  message = true,
  read = true,
  list = true,
  cancel = true,
  close = true,
}

fleet.SETTLED = { [Block.STATUS.completed] = true, [Block.STATUS.failed] = true }

function fleet.verb(block)
  if block.kind ~= Block.KIND.tool or block.parent or block.grouped then return nil end

  for _, name in ipairs({ block.tool or '', block.name or '' }) do
    local verb = name:match('session_(%a+)$')

    if verb and fleet.VERBS[verb] then return verb end
  end
end

function fleet._decode_output(output)
  if type(output) ~= 'string' or output == '' then return nil end

  local ok, value = pcall(json.decode, output)

  return ok and type(value) == 'table' and value or nil
end

function fleet._extract_text(value)
  return type(value) == 'string' and value ~= '' and value or nil
end

function fleet._extract_entries(verb, block)
  local input = block.input or {}

  if verb == 'new' then
    local result = fleet._decode_output(block.output)
    local key = result and fleet._extract_text(result.session)

    if not key then return {} end

    return {
      {
        key = key,
        spawned = true,
        agent = fleet._extract_text(input.agent),
        prompt = fleet._extract_text(input.prompt),
      },
    }
  end

  if verb == 'map' or verb == 'wait' then
    local entries = {}
    local result = fleet._decode_output(block.output)
    local spawned = verb == 'map' or nil
    local agent = spawned and fleet._extract_text(input.agent) or nil
    local prompt = spawned and fleet._extract_text(input.prompt) or nil

    for _, item in ipairs(result and type(result.sessions) == 'table' and result.sessions or {}) do
      local key = type(item) == 'table' and fleet._extract_text(item.session) or fleet._extract_text(item)

      if key then entries[#entries + 1] = { key = key, spawned = spawned, agent = agent, prompt = prompt } end
    end

    for _, key in ipairs(result and type(result.running) == 'table' and result.running or {}) do
      if fleet._extract_text(key) then entries[#entries + 1] = { key = key, spawned = spawned } end
    end

    if #entries == 0 and type(input.sessions) == 'table' then
      for _, key in ipairs(input.sessions) do
        if fleet._extract_text(key) then entries[#entries + 1] = { key = key } end
      end
    end

    return entries
  end

  local key = fleet._extract_text(input.session)

  return key and { { key = key } } or {}
end

function fleet.members(run)
  local members, seen = {}, {}

  for _, block in ipairs(run) do
    local verb = fleet.verb(block)

    for _, entry in ipairs(verb and fleet._extract_entries(verb, block) or {}) do
      local existing = seen[entry.key]

      if not existing then
        local member = {
          key = entry.key,
          spawned = entry.spawned,
          agent = entry.agent,
          prompt = entry.prompt,
        }

        seen[entry.key] = member
        members[#members + 1] = member
      elseif entry.spawned then
        existing.spawned = true
        existing.agent = existing.agent or entry.agent
        existing.prompt = existing.prompt or entry.prompt
      end
    end
  end

  return members
end

function fleet._render_summary(id, members)
  local rows = {}

  for index, member in ipairs(members) do
    rows[index] = {
      id = member.key,
      key = member.key,
      tone = member.spawned and 'UiTitle' or 'UiMuted',
    }
  end

  local projected, err = pact.render('fleet_summary', 'FleetSummary', {
    initial_ports = {
      summary = {
        model = {
          id = id,
          title = 'fleet',
          members = rows,
        },
      },
    },
  })
  if err then error(err) end

  return projected.plan.lines
end

function fleet.block(run)
  local id = 'fleet:' .. (run[1].id or '')
  local members = fleet.members(run)
  local lines = fleet._render_summary(id, members)
  local settled = true
  local failed = false

  for _, block in ipairs(run) do
    if not fleet.SETTLED[block.status] then settled = false end
    if block.status == Block.STATUS.failed then failed = true end
  end

  return Block.make(Block.KIND.fleet, lines, {
    id = id,
    name = 'fleet',
    status = settled and (failed and Block.STATUS.failed or Block.STATUS.completed) or Block.STATUS.in_progress,
    members = members,
    started = run[1].started,
    finished = settled and run[#run].finished or nil,
    folds = #members > 0 and { { 1, #members } } or {},
  })
end

function fleet.gather(list)
  local run, first = {}, nil

  for i, block in ipairs(list) do
    local verb = fleet.verb(block)

    if verb and #fleet._extract_entries(verb, block) > 0 then
      run[#run + 1] = block
      first = first or i
    end
  end

  if #run == 0 then return list end

  local out = {}
  local absorbed = {}

  for _, block in ipairs(run) do
    absorbed[block] = true
  end

  for i, block in ipairs(list) do
    if i == first then out[#out + 1] = fleet.block(run) end
    if not absorbed[block] then out[#out + 1] = block end
  end

  return out
end

function fleet.digest(block, snapshot)
  local parts = {}

  for _, member in ipairs(block.members or {}) do
    local live = snapshot and snapshot[member.key]

    parts[#parts + 1] = member.key .. '=' .. (live and live.digest or '-')
  end

  return table.concat(parts, ';')
end

return fleet
