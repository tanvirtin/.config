local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local vgit = os.getenv('VGIT_DIR') or vim.fn.expand('~/workspace/vgit.nvim')
if vim.fn.isdirectory(vgit) == 0 then vgit = vim.fn.stdpath('data') .. '/lazy/vgit.nvim' end

package.path = root
  .. '/lua/?.lua;'
  .. root
  .. '/lua/?/init.lua;'
  .. vgit
  .. '/lua/?.lua;'
  .. vgit
  .. '/lua/?/init.lua;'
  .. package.path

local quality = require('bench.quality')
local budgets = require('bench.budgets')
local Connection = require('agent_ui.servers.acp.Connection')
local Session = require('agent_ui.session.Session')
local BlockBuilder = require('agent_ui.transcript.model.BlockBuilder')
local display = require('agent_ui.ui.display')
local events = require('agent_ui.servers.acp.updates')
local jsonrpc = require('acp.jsonrpc')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

local TURNS = tonumber(os.getenv('TURNS') or 30)
local CHUNKS = tonumber(os.getenv('CHUNKS') or 1500)
local enforce = os.getenv('QUALITY_CHECK') == '1' or os.getenv('BENCH_BUDGET_MS') ~= nil
local TICKS = tonumber(os.getenv('TICKS') or 300)

vim.o.columns, vim.o.lines = 160, 50

local function now()
  return vim.uv.hrtime() / 1e6
end

local out = {}
local metrics = {}

local function log(...)
  out[#out + 1] = string.format(...)
end

local spent = {}

local function wrap(module, name, label)
  local ok, tbl = pcall(require, module)

  if not ok or type(tbl[name]) ~= 'function' then return end

  local fn = tbl[name]

  tbl[name] = function(...)
    local start = now()
    local value, err = fn(...)
    local entry = spent[label] or { 0, 0 }

    entry[1], entry[2] = entry[1] + now() - start, entry[2] + 1
    spent[label] = entry

    return value, err
  end
end

local function report()
  local labels = vim.tbl_keys(spent)

  table.sort(labels, function(a, b)
    return spent[a][1] > spent[b][1]
  end)

  for _, label in ipairs(labels) do
    log('    %-26s %9.1f ms %7d calls', label, spent[label][1], spent[label][2])
  end

  spent = {}
end

local function wired(agent)
  local transport = { stderr = {} }
  local on_message, on_close

  function transport:on_message(callback)
    on_message = callback
  end

  function transport:on_close(callback)
    on_close = callback
  end

  function transport:send(message)
    agent:send(jsonrpc.decode(jsonrpc.encode(message)))
  end

  function transport:close()
    agent:close()
  end

  agent:on_message(function(message)
    if on_message then on_message(jsonrpc.decode(jsonrpc.encode(message))) end
  end)

  agent:on_close(function(out)
    if on_close then on_close(out) end
  end)

  return transport
end

wrap('agent_ui.transcript.model.BlockBuilder', 'build', 'BlockBuilder.build')
wrap('agent_ui.transcript.view.Document', 'write', 'Document.write')
wrap('agent_ui.transcript.view.Document', 'decorate_visible', 'Document.decorate_visible')
wrap('agent_ui.transcript.view.Document', 'tick', 'Document.tick')
wrap('agent_ui.transcript.view.Document', '_status', 'Document._status')
wrap('ui.markdown.Renderer', 'annotate', 'Renderer.annotate')
wrap('agent_ui.vgit', 'patch', 'vgit.patch')
wrap('agent_ui.vgit', 'stat', 'vgit.stat')
wrap('agent_ui.edits.Edit', 'syntax', 'Edit.syntax')
wrap('agent_ui.transcript.decorators', 'decorate', 'decorators.decorate')
wrap('core.editor.buffers', 'lines_of', 'buffers.lines_of')
wrap('agent_ui.transcript.model.output_style', 'strip', 'output_style.strip')
wrap('agent_ui.transcript.model.output_style', 'language', 'output_style.language')
wrap('ui.markdown.Renderer', 'syntax', 'Renderer.syntax')

local files = vim.fn.glob(root .. '/lua/agent_ui/**/*.lua', false, true)
local session = Session({ key = 'bench', id = 'bench', dir = root, connection = Connection(fake_agent.new()) })

local function update(fields)
  session:_on_event(events.from_update(fields))
end

local function text(value)
  return { type = 'text', text = value }
end

local PARAGRAPH = 'Here is some **bold** text with `inline code` and a [link](lua/agent_ui/init.lua) to read.\n'
local CODE = '```lua\nlocal x = 1\nfor i = 1, 10 do\n  print(i, x)\nend\nreturn x\n```\n'
local KINDS = { 'read', 'search', 'execute', 'edit' }

local tool_id = 0

local function tool(kind)
  tool_id = tool_id + 1

  local id = 't' .. tool_id
  local output = {}

  for line = 1, 40 do
    output[line] = 'output line ' .. line .. ' of tool ' .. id
  end

  local content = { { type = 'content', content = text(table.concat(output, '\n')) } }

  if kind == 'edit' then
    local path = files[tool_id % #files + 1]
    local new = table.concat(vim.list_slice(vim.fn.readfile(path), 5, 8), '\n')

    content[#content + 1] = { type = 'diff', path = path, oldText = new .. '\n-- old', newText = new }
  end

  update({ sessionUpdate = 'tool_call', toolCallId = id, title = 'Tool ' .. id, kind = kind, status = 'pending' })
  update({ sessionUpdate = 'tool_call_update', toolCallId = id, status = 'completed', content = content })
end

local function turn()
  session:emit(events.prompt('please do task ' .. tool_id))
  update({ sessionUpdate = 'agent_thought_chunk', content = text('Thinking about it.\nMore thoughts.') })

  for i = 1, 10 do
    tool(KINDS[i % #KINDS + 1])
  end

  for i = 1, 8 do
    update({
      sessionUpdate = 'agent_message_chunk',
      content = text('## Heading ' .. i .. '\n\n' .. PARAGRAPH .. '\n- item one\n- item two\n\n' .. CODE .. '\n'),
    })
  end

  session:emit(events.stop('end_turn'))
end

local function time(label, n, fn)
  local start = now()

  for _ = 1, n do
    fn()
  end

  log('  %-34s %8.2f ms/op', label, (now() - start) / n)
end

for _ = 1, TURNS do
  turn()
end

log(
  'agent_ui bench: %d turns, %d events, %d reply chunks after %d thought chunks',
  TURNS,
  #session.history,
  CHUNKS,
  math.floor(CHUNKS / 2)
)

local RUNS = tonumber(os.getenv('RUNS') or 5)

local function open_once()
  local started = now()

  display.open(session)

  local mounted = now()

  vim.cmd('redraw')

  return { mount = mounted - started, render = now() - mounted }
end

local load = (vim.uv.loadavg())
local cpus = #vim.uv.cpu_info()

if load > cpus / 2 then log('warning: load average %.1f on %d cpus, timings are noisy', load, cpus) end

pcall(function()
  require('lazy').load({ plugins = { 'vgit.nvim' } })
end)
spent = {}

local mount_result = open_once()
local cold_mount, cold_show = mount_result.mount, mount_result.render

log('open cold (first open, every diff patched)')
log('  mount %.1f ms, show+redraw %.1f ms', cold_mount, cold_show)
report()
display.forget(session)

local mounts, shows, totals = {}, {}, {}

for run = 1, RUNS do
  if run > 1 then
    display.forget(session)
    spent = {}
  end

  local timing = open_once()
  local mount, show = timing.mount, timing.render

  mounts[run], shows[run], totals[run] = mount, show, mount + show
end

local view = display.view_of(session)

log('open warm (%d runs after the cold one, median / min)', RUNS)
log(
  '  mount %.1f / %.1f ms, show+redraw %.1f / %.1f ms, total %.1f / %.1f ms, %d lines',
  quality.get_median(mounts),
  math.min(unpack(mounts)),
  quality.get_median(shows),
  math.min(unpack(shows)),
  quality.get_median(totals),
  math.min(unpack(totals)),
  vim.api.nvim_buf_line_count(view.bufnr)
)

metrics.transcript_open = quality.get_median(totals)

report()

log('build')
time('BlockBuilder.build (cached)', 20, function()
  BlockBuilder.build(session.history, session.title, {
    times = session.times,
    cache = view.cache,
    edits = view.edits,
    groups = true,
    live_turns = 50,
  })
end)
spent = {}

local function measure_idle()
  local clock = require('ui.clock')
  vim.wait(350)
  local beats = clock.beats()
  local start, cpu = now(), os.clock()
  vim.wait(1000)
  local elapsed = now() - start
  local percent = (os.clock() - cpu) * 100000 / elapsed
  log('idle transcript: %.3f%% process CPU, %d clock beats in %.0f ms', percent, clock.beats() - beats, elapsed)
  metrics.idle_subscription = clock.has(view.beat_key) and 1 or 0
end

measure_idle()
session:emit(events.prompt('stream test'))
session.state = 'running'

local prompted = now()

view:render()
vim.cmd('redraw')
log('new prompt')
log('  render %.2f ms', now() - prompted)
report()

local function window(costs, from, to)
  local sum, n = 0, 0

  for i = math.max(math.floor(#costs * from), 1), math.floor(#costs * to) do
    sum, n = sum + costs[i], n + 1
  end

  return n > 0 and sum / n or 0
end

local function stream(label, kind, chunks)
  local total, worst, at, samples, costs = 0, 0, 0, {}, {}

  for chunk = 1, chunks do
    local piece = chunk % 60 == 0 and ('\n' .. CODE .. '\n')
      or ('word' .. chunk .. ' ' .. (chunk % 12 == 0 and '\n\n' or ''))

    update({ sessionUpdate = kind, content = text(piece) })

    local start = now()

    view:render()
    vim.cmd('redraw')

    local took = now() - start

    if took > worst then
      worst, at = took, chunk
    end

    total = total + took
    costs[chunk] = took

    if chunk % 300 == 0 then samples[#samples + 1] = string.format('%d:%.1f', chunk, took) end
  end

  log(label)
  log(
    '  per chunk avg %.2f ms, worst %.2f ms at chunk %d, at chunk(ms) %s',
    total / chunks,
    worst,
    at,
    table.concat(samples, ' ')
  )

  local early, late = window(costs, 0.1, 0.3), window(costs, 0.8, 1)
  local growth = early > 0 and late / early or 0

  log('  early %.2f ms, late %.2f ms, growth %.1fx', early, late, growth)
  local tail = quality.get_percentile(costs, 0.99)
  log('  redraw p95 %.3f ms, p99 %.3f ms', quality.get_percentile(costs, 0.95), tail)

  if kind == 'agent_message_chunk' then
    metrics.reply_late, metrics.reply_growth = late, growth
    metrics.reply_p99 = tail
  else
    metrics.thought_growth = growth
    metrics.thought_p99 = tail
  end

  report()
end

local function stream_tool(label, lines)
  local total, worst, output = 0, 0, {}

  update({
    sessionUpdate = 'tool_call',
    toolCallId = 'live',
    title = 'make test',
    kind = 'execute',
    status = 'in_progress',
    rawInput = { command = 'make test 2>&1 | tee out.log' },
  })

  for line = 1, lines do
    output[line] = line % 25 == 0 and ('\27[31mFAIL\27[0m lua/x_spec.lua:' .. line .. ': expected')
      or line % 7 == 0 and ('warning: lua/y.lua:' .. line .. ': unused')
      or ('\27[32mok\27[0m test ' .. line .. ' passed')

    update({
      sessionUpdate = 'tool_call_update',
      toolCallId = 'live',
      status = 'in_progress',
      content = { { type = 'content', content = text(table.concat(output, '\n')) } },
    })

    local start = now()

    view:render()
    vim.cmd('redraw')

    local took = now() - start

    worst = math.max(worst, took)
    total = total + took
  end

  update({ sessionUpdate = 'tool_call_update', toolCallId = 'live', status = 'completed' })
  log(label)
  log('  per update avg %.2f ms, worst %.2f ms', total / lines, worst)
  report()
end

stream_tool('stream tool output', 300)
stream('stream thought', 'agent_thought_chunk', math.floor(CHUNKS / 2))
log('  thought folded away: %s', tostring(view.document:folded(view.document.blocks[#view.document.blocks])))
stream('stream reply', 'agent_message_chunk', CHUNKS)
local matches = vim.deep_equal(vim.api.nvim_buf_get_lines(view.bufnr, 0, -1, false), view.document.lines)
metrics.render_mismatch = matches and 0 or 1
log('buffer matches the document: %s', tostring(matches))

local function animate()
  local total, worst = 0, 0

  for _ = 1, TICKS do
    local start = now()

    view:tick()
    vim.cmd('redraw')

    local took = now() - start

    worst = math.max(worst, took)
    total = total + took
  end

  log('animate (%d ticks of a running session)', TICKS)
  log('  per tick avg %.2f ms, worst %.2f ms', total / TICKS, worst)

  metrics.animation_tick = total / TICKS

  report()
end

animate()

local FRAMES_MS = tonumber(os.getenv('FRAMES_MS') or 3000)

local function frames()
  local Tile = require('ui.pixel.Tile')
  local clock = require('ui.clock')
  local graphics = require('core.editor.graphics')
  local tokens = require('ui.design.motion')
  local saved = { available = Tile.available, upload = graphics.upload, set_hl = vim.api.nvim_set_hl }
  local uploads, sets, chunk = 0, 0, 0

  Tile.available = function()
    return true
  end
  graphics.upload = function()
    uploads = uploads + 1
  end
  vim.api.nvim_set_hl = function(...)
    sets = sets + 1

    return saved.set_hl(...)
  end

  local function pump(ms)
    local stop = now() + ms

    while now() < stop do
      chunk = chunk + 1
      update({ sessionUpdate = 'agent_message_chunk', content = text('word' .. chunk .. ' ') })
      view:render()
      vim.wait(tokens.FRAME_MS)
    end
  end

  local longest = math.max(unpack(vim.tbl_values(tokens.PERIOD)))

  pump(longest)

  local first = { uploads = uploads, sets = sets }

  uploads, sets = 0, 0

  local beats = clock.beats()

  pump(FRAMES_MS)

  local seconds = FRAMES_MS / 1000

  Tile.available, graphics.upload, vim.api.nvim_set_hl = saved.available, saved.upload, saved.set_hl

  log('frames (pixel loaders on, the real clock, a reply streaming for %.1f s after one %d ms loop)', seconds, longest)
  log('  first loop: %d kitty uploads, %d nvim_set_hl calls', first.uploads, first.sets)
  log(
    '  after: %.1f kitty uploads/s, %.1f nvim_set_hl/s, %.1f clock beats/s, %d subscribers',
    uploads / seconds,
    sets / seconds,
    (clock.beats() - beats) / seconds,
    clock.count()
  )

  metrics.frame_uploads, metrics.frame_highlights = uploads, sets

  report()
end

frames()

local function measure_allocations()
  local count, updates, renders = 32, 0, 0
  collectgarbage('collect')
  collectgarbage('stop')
  local ok, err = pcall(function()
    for i = 1, count do
      local before = collectgarbage('count')
      update({ sessionUpdate = 'agent_message_chunk', content = text(' sample ' .. i) })
      local updated = collectgarbage('count')
      view:render()
      vim.cmd('redraw')
      updates = updates + updated - before
      renders = renders + collectgarbage('count') - updated
    end
  end)
  collectgarbage('restart')
  assert(ok, err)
  metrics.chunk_heap = (updates + renders) / count
  log('Lua heap per chunk with GC paused: update %.2f KiB, redraw %.2f KiB', updates / count, renders / count)
end

measure_allocations()
view:dispose()

local function ttft()
  local samples = {}
  local session = Session({
    key = 'ttft',
    id = 'bench',
    dir = root,
    connection = Connection(wired(fake_agent.new())),
  })
  local first

  session:attach()

  local unsubscribe = session:subscribe(function(event)
    if not first and event.kind == events.KIND.message then first = now() end
  end)

  for prompt = 1, 20 do
    first = nil

    local started = now()

    session:prompt('bench ' .. prompt)
    vim.wait(1000, function()
      return first ~= nil
    end, 1)

    samples[prompt] = (first or now()) - started

    vim.wait(1000, function()
      return session.state == 'idle'
    end, 1)
  end

  unsubscribe()

  log('time to first token (%d prompts, Session:prompt to the first agent_message_chunk in history)', #samples)
  log('  median %.3f ms, p95 %.3f ms', quality.get_median(samples), quality.get_percentile(samples, 0.95))

  metrics.first_token = quality.get_median(samples)

  report()
end

local function relay_tools(name, calls)
  local address = vim.fn.serverstart()

  local response = ''
  local proc = vim.system({
    vim.v.progpath,
    '--headless',
    '-u',
    'NONE',
    '-l',
    root .. '/lua/nvim_mcp/run.lua',
    address,
  }, {
    stdin = true,
    stdout = function(_, data)
      if data then response = response .. data end
    end,
  })

  local function send(id, method, params, timeout)
    response = ''

    proc:write(jsonrpc.encode({ jsonrpc = '2.0', id = id, method = method, params = params }) .. '\n')

    return vim.wait(timeout, function()
      return response:sub(-1) == '\n'
    end, 1)
  end

  local ready = send(0, 'initialize', {}, 5000)
  local samples = {}

  if ready then
    for call = 1, calls do
      local started = now()
      local ok = send(call, 'tools/call', { name = name, arguments = {} }, 2000)

      samples[call] = now() - started

      local reply = ok and jsonrpc.decode(response)
      if not reply or reply.id ~= call or not reply.result or reply.result.isError then
        ready = false
        break
      end
    end
  end

  proc:kill(15)

  local waited, done = pcall(function()
    return proc:wait(1000)
  end)

  if not waited or not done then proc:kill(9) end

  vim.fn.serverstop(address)
  return { samples = samples, ready = ready }
end

local function tools_bench()
  local tools = require('nvim_mcp.tools')
  local settled = false
  vim.schedule(function()
    settled = true
  end)
  assert(vim.wait(1000, function()
    return settled
  end, 1))
  local name = 'editor_state'
  local calls = 200
  local samples = {}

  for call = 1, calls do
    local started = now()

    tools.run(name, {}, '', 0)
    samples[call] = now() - started
  end

  local in_process = quality.get_median(samples)

  log('editor tool round-trip (%s, %d calls)', name, calls)
  log(
    '  in-process median %.3f ms, p95 %.3f ms, p99 %.3f ms',
    in_process,
    quality.get_percentile(samples, 0.95),
    quality.get_percentile(samples, 0.99)
  )

  metrics.tool_call = in_process

  local samples_result = relay_tools(name, calls)
  local relay, ready = samples_result.samples, samples_result.ready

  if ready and #relay == calls then
    metrics.relay_overhead = math.max(0, quality.get_median(relay) - in_process)
    log(
      '  relay median %.3f ms, p95 %.3f ms, overhead %.3f ms',
      quality.get_median(relay),
      quality.get_percentile(relay, 0.95),
      metrics.relay_overhead
    )
  else
    log('  relay unavailable, in-process sample only')
  end

  report()
end

ttft()
tools_bench()

session.state = 'idle'

io.stdout:write(table.concat(out, '\n') .. '\n')
local passed = quality.check(budgets.stream, metrics)
vim.cmd(enforce and not passed and 'cquit 1' or 'qa!')
