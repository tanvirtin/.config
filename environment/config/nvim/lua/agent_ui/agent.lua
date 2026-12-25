local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local env = lazy('core.system.env')
local console = lazy('core.console')
local json = lazy('core.utils.json')
local object = lazy('core.utils.object')

local agent = {}
local root = fs.dirname(fs.dirname(fs.dirname(fs.full_path(debug.getinfo(1, 'S').source:sub(2)))))

agent.PATH = fs.expand('~/.local/share/tin/nvim/agents.json')
agent.DEFAULT = 'antigravity'

local SYSTEM = table.concat({
  'You are working in the user\'s live Neovim. <editor-context> describes their current buffer, window and visible panes.',
  'Editor tools default to that buffer when no target is given. Refresh with editor_state when focus or layout matters.',
  '',
  'Use buffer_read and buffer_edit to preserve unsaved work. Save the buffers a command needs before it reads disk.',
  'Use outline and symbol reads for targeted work. Read the whole buffer once when you need it.',
  'Batch custom editor work into one lua script using vim.api.',
  '',
  'Use show to walk the user through code with short callouts on symbols or line ranges. Use search with show = true for results worth displaying.',
  'Write scannable replies. Link to code with [label](nvim://file/<path>#L<line>) or path:line, relative to the workspace.',
  '',
  'Use agent_list to see available local and cloud agents, models and capabilities.',
  'Delegate bounded edits, tests, audits and structured extraction to the native agent via session_new (supports read_only, thinking, output_schema and wait = true) or fan out across files with session_map (auto-closes workers by default; pass close = false to reuse them).',
  'Follow children with session_read or session_wait and reuse them for follow-ups.',
  'Treat <mail from="h3"> as a message from another agent. Coordinate and report back with session_message.',
}, '\n')

agent.BUILTIN = {
  antigravity = {
    description = 'Google Antigravity over ACP, on the Google AI Pro plan',
    command = 'agy',
    args = { 'acp' },
    login = 'run `agy login` in a terminal',
    system = SYSTEM,
    modes = { default = 'ask', ['accept-edits'] = 'accept_edits', plan = 'plan', auto = 'auto' },
    policy = { auto_allow = false },
  },
  claude = {
    description = 'Claude Code over ACP, on the Claude subscription',
    command = 'claude-agent-acp',
    login = 'run `claude auth login` in a terminal',
    fork_at_message = true,
    background_agents = true,
    permission_rules = {
      format = 'claude',
      paths = { '~/.claude/settings.json', '.claude/settings.json', '.claude/settings.local.json' },
    },
    system = SYSTEM,
    modes = {
      default = 'ask',
      acceptEdits = 'accept_edits',
      plan = 'plan',
      dontAsk = 'auto',
      bypassPermissions = 'auto',
      auto = 'auto',
    },
    policy = { auto_allow = false },
  },
  codex = {
    description = 'OpenAI Codex over ACP, on the ChatGPT or OpenAI subscription',
    command = 'codex-acp',
    login = 'run `codex login` in a terminal',
    system = SYSTEM,
    modes = { ['read-only'] = 'plan', auto = 'auto', ['full-access'] = 'auto' },
    policy = { auto_allow = false },
  },
  native = {
    description = 'Native local/cloud agent with structured editor, git, LSP and shell tools',
    server = 'native',
    per_session = true,
    model = 'llama-cpp',
    command = env.progpath(),
    args = { '-u', 'NONE', '-i', 'NONE', '--headless', '-l', fs.joinpath(root, 'scripts/agent_acp.lua') },
    editor_mcp = false,
    meta = {
      context_window = 65536,
    },
    modes = { ask = 'ask', accept_edits = 'accept_edits', plan = 'plan', auto = 'auto' },
    policy = { auto_allow = false },
  },
  opencode = {
    description = 'opencode over ACP, with the models opencode is set up for',
    command = 'opencode',
    args = { 'acp' },
    per_session = true,
    login = 'run `opencode auth login` in a terminal',
    system = SYSTEM,
    policy = { auto_allow = false },
  },
  copilot = {
    description = 'GitHub Copilot over ACP, on the Copilot subscription',
    command = 'copilot',
    args = { '--acp', '--stdio' },
    login = 'run `copilot login` in a terminal',
    system = SYSTEM,
    policy = { auto_allow = false },
  },
}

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

agent.TRANSCRIPTS = {
  ['claude-agent-acp'] = '~/.claude/projects/*/{id}.jsonl',
}

function Agent:transcript(id)
  local pattern = self.transcripts or agent.TRANSCRIPTS[fs.basename(self.command or '')]

  if not pattern or not id then return nil end

  local matches = fs.glob(fs.expand((pattern:gsub('{id}', id))))

  return matches[1]
end

function Agent:_resolve(value)
  if type(value) == 'string' and value:sub(1, 1) == '$' then return env.var(value:sub(2)) or '' end

  return value
end

function Agent:executable()
  local found = fs.exepath(self.command)

  if found ~= '' then return found end

  return fs.expand('~/.local/bin/' .. self.command)
end

function Agent:environment()
  if next(self.env) == nil then return nil end

  local env = {}

  for key, value in pairs(self.env) do
    env[key] = self:_resolve(value)
  end

  return env
end

function Agent:mcp_servers()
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

agent.Agent = Agent

local loaded

function agent.format_endpoint(url)
  local scheme, authority = url:match('^(%a+)://([^/?#]+)')
  scheme = scheme and scheme:lower()
  if scheme ~= 'http' and scheme ~= 'https' then return '[redacted]' end
  local host = authority:gsub('^.*@', '')
  if not host:match('^[%w%.%-_]+:?%d*$') and not host:match('^%[[%x:.]+%]:?%d*$') then return '[redacted]' end
  return scheme .. '://' .. host
end

function agent._read_exported(path)
  local file = io.open(path, 'r')

  if not file then return {}, nil end

  local text = file:read('*a')
  file:close()

  local ok, decoded = pcall(json.decode, text)

  if not ok or type(decoded) ~= 'table' or type(decoded.agents) ~= 'table' then
    console.notify_now('Agent: ignoring unreadable agents file ' .. path, 'warn')
    return {}, nil
  end

  return decoded.agents, decoded.default
end

function agent.load(path)
  local specs, default = agent._read_exported(path or agent.PATH)

  if specs.tin then
    specs.native = object.extend(specs.tin, specs.native or {})
    specs.tin = nil
  end
  if default == 'tin' then default = 'native' end

  loaded = {}

  for name, spec in pairs(object.extend(agent.BUILTIN, specs)) do
    local builtin = agent.BUILTIN[name] or {}
    local merged = object.extend(builtin, spec)
    if builtin.meta or spec.meta then merged.meta = object.extend(builtin.meta or {}, spec.meta or {}) end
    if builtin.modes or spec.modes then merged.modes = object.extend(builtin.modes or {}, spec.modes or {}) end
    loaded[name] = Agent(name, merged)
  end

  agent.default_name = type(default) == 'string' and default or nil

  return loaded
end

function agent.get(name)
  local all = loaded or agent.load()

  name = name or agent.default_name or agent.DEFAULT

  return all[name == 'tin' and 'native' or name]
end

function agent.names()
  local names = object.keys(loaded or agent.load())

  table.sort(names)

  return names
end

return agent
