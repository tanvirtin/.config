local budgets = require('bench.budgets')
local quality = require('bench.quality')
local resources = require('bench.resources')
local context = require('agent_ui.context')
local chips = require('agent_ui.composer.chips')
local Connection = require('agent_ui.servers.acp.Connection')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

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

check_context(0)
check_disconnect()
local baseline = resources.capture()
for turn = 1, 1000 do
  check_context(turn)
  check_disconnect()
end

for name, value in pairs(resources.get_growth(baseline, resources.capture())) do
  metrics[name] = value
end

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
