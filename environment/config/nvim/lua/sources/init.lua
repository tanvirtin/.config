local Timer = require('core.Timer')
local text = require('core.text')
local str = require('core.utils.str')
local list = require('core.utils.list')
local object = require('core.utils.object')
local process = require('core.system.process')

local sources = {}

local registry = {}

function sources.register(source)
  assert(type(source.name) == 'string', 'a source needs a name')
  assert(type(source.collect) == 'function', 'a source needs collect')

  registry[source.name] = source

  return source
end

local BUILTIN = { 'files', 'grep', 'lsp', 'diagnostics', 'buffers' }

local loaded = false

function sources._load_builtin()
  if loaded then return end

  loaded = true

  for _, name in ipairs(BUILTIN) do
    sources.register(require('sources.' .. name))
  end
end

function sources.get(name)
  sources._load_builtin()

  return registry[name]
end

function sources.names()
  sources._load_builtin()

  local names = object.keys(registry)

  table.sort(names)

  return names
end

function sources.collect(name, query, opts, timeout_ms)
  local source = sources.get(name)

  if not source then
    local err = 'unknown source: ' .. tostring(name)
    return {}, err
  end

  local items, finished, failure = {}, false, nil
  local cancel = source.collect(query or '', opts or {}, function(batch)
    list.extend(items, batch)
  end, function(err)
    failure = err
    finished = true
  end)

  Timer.wait(timeout_ms or 10000, function()
    return finished
  end, 10)

  if not finished then
    if cancel then
      local ok, err = pcall(cancel)
      failure = ok and 'timed out; showing what arrived' or ('timed out; cancel failed: ' .. tostring(err))
    else
      failure = 'timed out; showing what arrived'
    end
  end

  return items, failure
end

function sources.filter(items, query)
  if not query or query == '' then return items end

  return text.fuzzy(items, query, function(item)
    return item.label or item.path or ''
  end)
end

function sources._flush_lines(state, chunk, final, parse, emit)
  local buffered = state.pending .. (chunk or '')
  local lines = str.split(buffered, '\n', { plain = true })

  state.pending = final and '' or table.remove(lines)

  local batch = {}

  for _, line in ipairs(lines) do
    if line ~= '' then
      local item = parse(line)
      if item then batch[#batch + 1] = item end
    end
  end

  if #batch > 0 then Timer.schedule(function()
    if not state.cancelled then emit(batch) end
  end) end
end

function sources.lines(cmd, opts, parse, emit, done)
  local state = { pending = '', cancelled = false }

  local ok, proc = pcall(process.system, cmd, {
    cwd = opts.cwd,
    stdin = false,
    text = true,
    stdout = function(_, chunk)
      if chunk then sources._flush_lines(state, chunk, false, parse, emit) end
    end,
  }, function(out)
    sources._flush_lines(state, nil, true, parse, emit)
    Timer.schedule(function()
      if state.cancelled then return end
      done((out.code ~= 0 and out.code ~= 1 and out.signal == 0) and str.trim(out.stderr or '') or nil)
    end)
  end)

  if not ok then
    Timer.schedule(function()
      done(tostring(proc))
    end)
    return function() end
  end

  return function()
    state.cancelled = true
    pcall(proc.kill, proc, 15)
  end
end

return sources
