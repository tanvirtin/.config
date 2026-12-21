local quality = require('bench.quality')
local budgets = require('bench.budgets')
local resources = require('bench.resources')
local Window = require('core.editor.Window')
local context = require('agent_ui.context')
local composer = require('agent_ui.composer')
local Session = require('agent_ui.session.Session')
local Connection = require('agent_ui.servers.acp.Connection')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

vim.o.columns, vim.o.lines = 160, 50
local session =
  Session({ key = 'bench', id = 'bench', dir = vim.fn.getcwd(), connection = Connection(fake_agent.new()) })
local window = Window.get_current()
local source = context.get_source(window)
local samples, baseline = {}, nil

local cycles = tonumber(os.getenv('COMPOSER_CYCLES') or 100)
for run = 1, cycles + 1 do
  local start = vim.uv.hrtime()
  composer.open(session, { source = context.get_source(window) })
  vim.cmd('redraw')
  if run > 1 then samples[#samples + 1] = (vim.uv.hrtime() - start) / 1e6 end
  composer.close(true, session)
  vim.wait(5)
  if run == 1 then baseline = resources.capture() end
end
local metrics = resources.get_growth(baseline, resources.capture())
metrics.composer_open = quality.get_median(samples)
metrics.composer_p99 = quality.get_percentile(samples, 0.99)
print(
  string.format(
    'Composer open with context and first redraw over %d cycles p95 %.3f ms, p99 %.3f ms',
    cycles,
    quality.get_percentile(samples, 0.95),
    metrics.composer_p99
  )
)
samples = {}

composer.open(session, { source = source })
local view = composer.view(session)
local lines = {}
for i = 1, 1000 do
  lines[i] = string.rep('sample ', 12)
end
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
vim.wait(50)
for _ = 1, 100 do
  local start = vim.uv.hrtime()
  view:winbar()
  samples[#samples + 1] = (vim.uv.hrtime() - start) / 1e6
end
metrics.winbar_cached = quality.get_median(samples)
print(string.format('Unchanged 1000-line draft winbar p95 %.3f ms', quality.get_percentile(samples, 0.95)))
composer.close(true, session)
local passed = quality.check(budgets.composer, metrics)
vim.cmd(os.getenv('QUALITY_CHECK') == '1' and not passed and 'cquit 1' or 'qa!')
