local lazy = require('core.lazy')

local async = lazy('core.async')
local fs = lazy('core.system.fs')
local report = lazy('core.health')
local agent = lazy('agent_ui.agents')
local providers = lazy('agent.providers')
local SessionHub = lazy('agent_ui.session.SessionHub')

local health = {}

function health._check_endpoint(endpoint, spec)
  local task = async.task(function()
    return providers.check_endpoint({
      provider = endpoint.id,
      base_url = endpoint.base_url,
      env = spec:get_environment(),
      connect_timeout = 1,
      max_time = 2,
    })
  end)
  local ok, result = task:pwait(2500)
  if not ok then
    if not task:completed() then task:close() end
    return { reachable = false, error = 'probe timed out' }
  end

  return result
end

function health._check_native(name, spec, sink, probe)
  local endpoint, err = SessionHub.resolve_endpoint(spec)
  if not endpoint then return sink.warn(string.format('%s: %s', name, tostring(err or 'endpoint not configured'))) end

  local url = agent.format_endpoint(endpoint.base_url)
  if not endpoint.local_server then
    return sink.mark_ok(string.format('%s: configured for %s (%s)', name, endpoint.display_name, url))
  end

  local result = probe(endpoint, spec)
  if result.reachable then
    local loaded = result.models and #result.models > 0 and table.concat(result.models, ', ') or 'no loaded models'
    return sink.mark_ok(string.format('%s: reachable at %s (%s)', name, url, loaded))
  end

  sink.warn(string.format('%s: local server offline at %s (%s)', name, url, result.error or 'unreachable'), {
    'Start locally with: llama-local <verified-local-name>',
  })
end

function health._check_external(name, spec, sink)
  local binary = spec:find_executable()
  if fs.exepath(spec.command or '') ~= '' or fs.exists(binary) then
    return sink.mark_ok(string.format('%s: %s', name, binary))
  end

  sink.mark_info(string.format('%s: %s not found on PATH', name, tostring(spec.command)))
end

function health.check(options)
  options = options or {}
  local sink = options.report or report
  local probe = options.probe or health._check_endpoint

  sink.start('agent_ui')

  local default_agent = agent.get()
  sink.mark_info(
    string.format(
      'Default agent: %s | Default subagent: %s',
      default_agent and default_agent.name or 'none',
      SessionHub.DEFAULTS.subagent
    )
  )

  local llama = fs.exepath('llama-server')
  if llama ~= '' then
    sink.mark_ok('llama-server: ' .. llama)
  else
    sink.warn('llama-server not found on PATH', { 'Install with: tin recipe llama-cpp' })
  end

  for _, tool in ipairs({ 'vusted', 'luacheck' }) do
    local found = fs.exepath(tool)
    if found ~= '' then
      sink.mark_ok(tool .. ': ' .. found)
    else
      sink.mark_info(tool .. ': not found on PATH (install with: tin recipe vusted)')
    end
  end

  local stylua = fs.exepath('stylua')
  if stylua == '' then
    local mason_stylua = fs.expand('~/.local/share/nvim/mason/bin/stylua')
    if fs.exists(mason_stylua) then stylua = mason_stylua end
  end
  if stylua ~= '' then
    sink.mark_ok('stylua: ' .. stylua)
  else
    sink.mark_info('stylua: not found (install via Mason or cargo install stylua)')
  end

  for _, name in ipairs(agent.get_names()) do
    local spec = agent.get(name)
    if spec.server == 'native' then
      health._check_native(name, spec, sink, probe)
    else
      health._check_external(name, spec, sink)
    end
  end
end

return health
