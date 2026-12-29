local bench = { runs = 5, nyi = 0 }
local compiler = arg[1] or 'zig-out/bin/vex'
local path = vim.fn.tempname()
local vm = require('jit.vmdef')
local clock = vim.uv.hrtime

function bench.compile(target, files)
  local args = { compiler, '--bundle', '--emit', target, '-o', path }
  if files[1]:match('^%.%./editor/') then vim.list_extend(args, { '--root', '../editor' }) end
  vim.list_extend(args, files)
  local res = vim.system(args):wait(30000)
  assert(res.code == 0, res.stderr)
  local f = assert(io.open(path, 'rb'))
  local bytes = f:read('*a')
  f:close()
  vim.fn.delete(path)
  return bytes
end

function bench.measure(name, count, prepare, cold)
  local times, memory = {}, {}
  local traces, aborts, nyi = 0, 0, 0
  local function record(event, _, _, _, code)
    if event == 'stop' then traces = traces + 1 end
    if event == 'abort' then
      aborts = aborts + 1
      if (vm.traceerr[code] or ''):find('NYI', 1, true) then nyi = nyi + 1 end
    end
  end
  for run = 1, bench.runs do
    local work = prepare()
    jit.flush()
    collectgarbage()
    jit.attach(record, 'trace')
    local start = clock()
    for i = 1, count do
      work.invoke(i)
    end
    times[run] = (clock() - start) / count / 1000
    jit.attach(record)
    if work.verify then work.verify() end
    collectgarbage()
    collectgarbage('stop')
    local before = collectgarbage('count')
    local samples = cold and 1 or math.min(100, count)
    for i = 1, samples do
      work.invoke(count + i)
    end
    memory[run] = (collectgarbage('count') - before) / samples
    collectgarbage('restart')
    if work.close then work.close() end
  end
  table.sort(times)
  table.sort(memory)
  bench.nyi = bench.nyi + nyi
  print(
    ('%-20s %9.3f %9.3f %10.3f %10.3f %6d %6d %6d'):format(
      name,
      times[3],
      times[5],
      memory[3],
      memory[5],
      traces,
      aborts,
      nyi
    )
  )
end

function bench.run(target)
  local all_files = vim.fn.glob('../editor/**/*.vex', false, true)
  local files = {}
  for _, p in ipairs(all_files) do
    if not p:match('/std/test%.vex$') then files[#files + 1] = p end
  end
  local compile_start = clock()
  local bytes = bench.compile(target, files)
  local compile_ms = (clock() - compile_start) / 1e6
  local original = load
  local calls, parsed = 0, 0
  _G.load = function(src, ...)
    calls = calls + 1
    parsed = parsed + #src
    return original(src, ...)
  end
  local app = assert(original(bytes))()
  _G.load = original
  assert(calls == 0)
  local workload = assert(load(bench.compile(target, { 'bench/vex/workload.vex' })))().workload
  print(
    ('%s compile_ms=%.2f bytes=%d nested_loads=%d nested_source_bytes=%d'):format(
      target,
      compile_ms,
      #bytes,
      calls,
      parsed
    )
  )
  print('scenario               med_us    p95_us     med_KiB    p95_KiB traces aborts    NYI')
  bench.measure('load+init', 1, function()
    return {
      invoke = function()
        assert(load(bytes))()
      end,
    }
  end, true)
  local status = app['plugins.statusline'].EditorStatusline
  assert(#status.statusline_text() > 0)
  bench.measure('statusline', 500, function()
    return { invoke = status.statusline_text }
  end)
  local popup = app['plugins.diagnostics'].DiagnosticsPopup
  assert(#popup.project().lines >= 50)
  bench.measure('popup50', 500, function()
    return {
      invoke = function()
        popup.project()
      end,
    }
  end)
  bench.measure('append5000', 100, function()
    local rows = {}
    for i = 1, 5000 do
      rows[i] = 'line ' .. i
    end
    workload.Stream.replace(rows)
    local panel = workload.LogPanel.open()
    local initial = vim.api.nvim_buf_line_count(panel.buf)
    assert(initial == 5000)
    return {
      invoke = function(i)
        workload.Stream.append('extra ' .. i)
      end,
      verify = function()
        assert(vim.api.nvim_buf_line_count(panel.buf) == initial + 100)
        assert(vim.api.nvim_buf_get_lines(panel.buf, 5099, 5100, false)[1] == 'extra 100')
      end,
      close = panel.close,
    }
  end, true)
  for _, name in ipairs({ 'update', 'validate_value' }) do
    bench.measure(name, 10000, function()
      return {
        invoke = workload.Totals[name],
        verify = function()
          assert(workload.Totals.h == 10008)
        end,
      }
    end)
  end
end

assert(jit.status())
print(vim.version().major .. '.' .. vim.version().minor .. ' ' .. jit.version .. ' runs=' .. bench.runs)
local lines, diagnostics = {}, {}
for i = 1, 50 do
  lines[i] = 'source line ' .. i
  diagnostics[i] = { lnum = i - 1, col = 0, severity = 1, message = 'Diagnostic ' .. i }
end
vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
vim.diagnostic.set(vim.api.nvim_create_namespace('VexBench'), 0, diagnostics)
bench.run('ljbc')
bench.run('nvim')
if arg[2] == '--strict-jit' then assert(bench.nyi == 0, 'NYI trace aborts: ' .. bench.nyi) end
