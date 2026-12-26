local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local env = lazy('core.system.env')
local console = lazy('core.console')
local json = lazy('core.utils.json')
local object = lazy('core.utils.object')
local builtins = require('agent_ui.agents.builtins')

local agents = {}

agents.PATH = fs.expand('~/.local/share/tin/nvim/agents.json')
agents.DEFAULT = 'antigravity'
agents.BUILTIN = builtins.SPECS
agents.TRANSCRIPTS = builtins.TRANSCRIPTS
agents.RULE_FORMATS = builtins.RULE_FORMATS

local Agent = Object:extend()

function Agent:constructor(name, spec)
  local server = spec.server == 'tin' and 'native' or spec.server
  local per_session, editor_mcp = spec.per_session, spec.editor_mcp
  if server == 'native' then
    if per_session == nil then per_session = true end
    if editor_mcp == nil then editor_mcp = false end
  end
  return {
    name = name,
    description = spec.description or '',
    command = spec.command,
    args = spec.args or {},
    env = spec.env or {},
    server = server,
    model = spec.model,
    login = spec.login,
    fork_at_message = spec.fork_at_message,
    background_agents = spec.background_agents == true,
    per_session = per_session,
    system = spec.system,
    meta = spec.meta or {},
    mcp = spec.mcp or {},
    editor_mcp = editor_mcp ~= false,
    modes = spec.modes or {},
    policy = spec.policy or {},
    transcripts = spec.transcripts,
    permission_rules = spec.permission_rules,
  }
end

function Agent:find_transcript(id)
  local pattern = self.transcripts or agents.TRANSCRIPTS[fs.basename(self.command or '')]

  if not pattern or not id then return nil end

  local matches = fs.glob(fs.expand((pattern:gsub('{id}', id))))

  return matches[1]
end

function Agent:_resolve(value)
  if type(value) == 'string' and value:sub(1, 1) == '$' then return env.var(value:sub(2)) or '' end

  return value
end

function Agent:find_executable()
  local found = fs.exepath(self.command)

  if found ~= '' then return found end

  return fs.expand('~/.local/bin/' .. self.command)
end

function Agent:get_environment()
  if next(self.env) == nil then return nil end

  local vars = {}

  for key, value in pairs(self.env) do
    vars[key] = self:_resolve(value)
  end

  return vars
end

function Agent:get_mcp_servers()
  local servers = {}

  for _, server in ipairs(self.mcp) do
    local copy = object.deep_copy(server)

    for _, var in ipairs(copy.env or {}) do
      var.value = self:_resolve(var.value)
    end

    servers[#servers + 1] = copy
  end

  return servers
end

agents.Agent = Agent

local loaded

function agents.get_rule_format(name)
  return agents.RULE_FORMATS[name]
end

function agents.format_endpoint(url)
  local scheme, authority = url:match('^(%a+)://([^/?#]+)')
  scheme = scheme and scheme:lower()
  if scheme ~= 'http' and scheme ~= 'https' then return '[redacted]' end
  local host = authority:gsub('^.*@', '')
  if not host:match('^[%w%.%-_]+:?%d*$') and not host:match('^%[[%x:.]+%]:?%d*$') then return '[redacted]' end
  return scheme .. '://' .. host
end

function agents._read_exported(path)
  local file = io.open(path, 'r')

  if not file then return { agents = {} } end

  local text = file:read('*a')
  file:close()

  local ok, decoded = pcall(json.decode, text)

  if not ok or type(decoded) ~= 'table' or type(decoded.agents) ~= 'table' then
    console.notify_now('Agent: ignoring unreadable agents file ' .. path, 'warn')
    return { agents = {} }
  end

  return { agents = decoded.agents, default = decoded.default }
end

function agents.load(path)
  local exported = agents._read_exported(path or agents.PATH)
  local specs, default = exported.agents, exported.default

  if specs.tin then
    specs.native = object.extend(specs.tin, specs.native or {})
    specs.tin = nil
  end
  if default == 'tin' then default = 'native' end

  loaded = {}

  for name, spec in pairs(object.extend(agents.BUILTIN, specs)) do
    local builtin = agents.BUILTIN[name] or {}
    local merged = object.extend(builtin, spec)
    if builtin.meta or spec.meta then merged.meta = object.extend(builtin.meta or {}, spec.meta or {}) end
    if builtin.modes or spec.modes then merged.modes = object.extend(builtin.modes or {}, spec.modes or {}) end
    loaded[name] = Agent(name, merged)
  end

  agents.default_name = type(default) == 'string' and default or nil

  return loaded
end

function agents.get(name)
  local all = loaded or agents.load()

  name = name or agents.default_name or agents.DEFAULT

  return all[name == 'tin' and 'native' or name]
end

function agents.get_names()
  local names = object.keys(loaded or agents.load())

  table.sort(names)

  return names
end

return agents
