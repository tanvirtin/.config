local budgets = require('bench.budgets')
local quality = require('bench.quality')
local resources = require('bench.resources')
local context = require('agent_ui.context')
local chips = require('agent_ui.composer.chips')
local Connection = require('agent_ui.servers.acp.Connection')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

local Session = require('agent_ui.session.Session')
local events = require('agent_ui.types.events')
local display = require('agent_ui.ui.display')

local Workspace = require('agent_ui.session.Workspace')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')

local metrics = {
  context_bytes = 0,
  context_mismatches = 0,
  private_context = 0,
  unsettled_requests = 0,
  duplicate_closures = 0,
}

local function check_context(turn)
  local file = 'file ' .. turn
  local source = {
    items = {
      { label = '@file', text = file },
      { label = '@duplicate', text = file },
      { label = '@private', text = 'hidden output', disabled = true },
      { label = '@diagnostics', text = string.rep('a', 5000) },
      { label = '@diff', text = string.rep('b', 5000) },
      { label = '@extra', text = string.rep('c', 5000) },
    },
  }
  local selection = context.select(source)
  local visible = chips.render(selection)
  local snapshot = selection:snapshot()
  selection:toggle(1)
  local where = context.build_prompt(snapshot).where
  if where:find('hidden output', 1, true) then metrics.private_context = metrics.private_context + 1 end
  if #visible ~= #snapshot or #snapshot ~= 3 or snapshot[1] ~= file or not where:find(file, 1, true) then
    metrics.context_mismatches = metrics.context_mismatches + 1
  end
  metrics.context_bytes = math.max(metrics.context_bytes, #table.concat(snapshot))
end

local function check_disconnect()
  local agent = fake_agent.new({
    ['session/prompt'] = function()
      return {}
    end,
  })
  local connection = Connection(agent)
  local closed = 0
  connection:attach('test', {
    close = function()
      closed = closed + 1
    end,
  })
  local pending = connection:request('session/prompt', { sessionId = 'test' })
  assert(not pending.done, 'expected a pending request')
  connection:cancel('test')
  connection:close()
  agent:exit(0)
  if not pending.done or not pending.err then metrics.unsettled_requests = metrics.unsettled_requests + 1 end
  metrics.duplicate_closures = metrics.duplicate_closures + math.abs(closed - 1)
end

local tracked = resources.create_tracker()

local function release(session)
  local view = display.view_of(session)
  tracked:track(session, 'session')
  tracked:track(view, 'transcript view')
  tracked:track(view.document, 'document')
  tracked:track(view.pacer, 'frame timer')
  tracked:track(view.animator, 'animator')
  tracked:track(session.connection, 'connection')
  display.forget(session)
  session:close()
  session.connection:close()
  assert(view.disposed and not view.scheduled, 'view still active after closing')
  assert(not vim.api.nvim_buf_is_valid(view.bufnr), 'transcript buffer survived disposal')
end

local function check_history()
  local session = Session({ key = 'long', id = 'long', connection = Connection(fake_agent.new()) })
  local body = string.rep('line of history\n', 2499)
  for turn = 1, 40 do
    session:emit(events.prompt('turn ' .. turn))
    session:emit(events.new({ kind = events.KIND.message, text = body .. 'answer ' .. turn }))
  end
  display.open(session)
  local view = display.view_of(session)
  view:render()
  local lines = view.document.lines
  assert(#lines >= 100000 and vim.tbl_contains(lines, 'answer 40'), 'truncated large transcript')
  release(session)
end

local function check_recovery()
  local spawned = {}
  local workspace = tracked:track(
    Workspace('/w', {
      restart_ms = 0,
      spawn = function()
        local fake = fake_agent.new(#spawned == 0 and {
          ['session/prompt'] = function()
            return {}
          end,
        } or {})
        spawned[#spawned + 1] = fake
        return fake
      end,
    }),
    'workspace'
  )
  local provider = agent.Agent('claude', { command = 'fake' })
  local session = assert(async
    .run(function()
      return workspace:new_session(provider, { key = 'recover' })
    end)
    :wait())
  tracked:track(session, 'recovered session')
  tracked:track(session.connection, 'lost connection')
  session:prompt('before')
  assert(vim.wait(2000, function()
    return spawned[1]:count('session/prompt') == 1
  end, 1))
  spawned[1]:exit(1)
  assert(
    vim.wait(2000, function()
      return session:idle() and #spawned == 2
    end, 1),
    'recovery stalled'
  )
  assert(spawned[2]:count('session/resume') == 1, 'expected one resume')
  tracked:track(session.connection, 'replacement connection')
  assert(session:prompt('after'):wait())
  assert(spawned[2]:count('session/prompt') == 1, 'duplicated prompt')
  workspace:close()
  assert(spawned[2].closed and session.state == 'closed')
end

local function check_switches(rounds)
  local sessions, providers, tasks = {}, {}, {}
  for i = 1, 3 do
    local id = 'switch-' .. i
    local provider = fake_agent.new({
      ['session/prompt'] = function()
        return {}
      end,
    })
    local session = Session({ key = id, id = id, connection = Connection(provider) }):attach()
    sessions[i], providers[i] = session, provider
    tasks[i] = assert(session:prompt('question ' .. i))
  end
  async.drain()
  for i, session in ipairs(sessions) do
    assert(providers[i]:count('session/prompt') == 1 and not tasks[i].done, 'expected overlapping prompts')
    providers[i]:push(fake_agent.chunk(session.id, string.rep('**answer**\n\n', 40)))
  end
  for round = 1, rounds do
    for i, session in ipairs(sessions) do
      providers[i]:push(fake_agent.chunk(session.id, '\n' .. session.id .. ':' .. round))
    end
    for _, session in ipairs(sessions) do
      display.open(session)
      local view = display.view_of(session)
      if view.dirty then view:render() end
      assert(vim.tbl_contains(view.document.lines, session.id .. ':' .. round), 'stale stream on switch')
    end
  end
  for i, session in ipairs(sessions) do
    providers[i]:push(fake_agent.chunk(session.id, 'pending'))
    session:cancel()
    session:cancel()
    release(session)
    assert(providers[i]:count('session/cancel') == 1, 'duplicate or missing cancellation')
  end
  async.drain()
  for _, task in ipairs(tasks) do
    assert(task.done, 'prompt survived shutdown')
  end
end

check_switches(2)
check_recovery()
check_context(0)
check_disconnect()
check_history()
local baseline = resources.capture()
check_history()
local cycles = tonumber(os.getenv('LIFECYCLE_CYCLES') or 10)
for _ = 1, cycles do
  check_switches(34)
  check_recovery()
end
print(string.format('%d switches across three streams, %d crash recoveries', cycles * 34 * 3, cycles))
for turn = 1, 1000 do
  check_context(turn)
  check_disconnect()
end

for name, value in pairs(resources.get_growth(baseline, resources.capture())) do
  metrics[name] = value
end

metrics.retained_objects = tracked:count_retained()

local function measure_editor_state()
  local tools = require('nvim_mcp.tools')
  local samples = {}
  for run = 1, 220 do
    local start = vim.uv.hrtime()
    tools.run('editor_state', {}, '', 0)
    if run > 20 then samples[#samples + 1] = (vim.uv.hrtime() - start) / 1e6 end
  end
  return quality.get_median(samples)
end

local empty = measure_editor_state()
local scratch = {}
for i = 1, 200 do
  scratch[i] = vim.api.nvim_create_buf(false, true)
end
local populated = measure_editor_state()
for _, buf in ipairs(scratch) do
  vim.api.nvim_buf_delete(buf, { force = true })
end
metrics.scratch_overhead = math.max(0, populated - empty)
print(string.format('Editor state median %.3f ms, with 200 unlisted buffers %.3f ms', empty, populated))

local passed = quality.check(budgets.lifecycle, metrics)
vim.cmd(passed and 'qa!' or 'cquit 1')
