local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local Object = lazy('core.Object')
local env = lazy('core.system.env')
local console = lazy('core.console')

local agent = {}

agent.PATH = fs.expand('~/.local/share/tin/nvim/agents.json')
agent.DEFAULT = 'claude'

local SYSTEM = table.concat({
  'You are running inside the user\'s Neovim. Each prompt starts with an <editor-context> tag saying where the user is;',
  'editor tools default to that buffer when path and bufnr are omitted. The tag can also carry notes about the scene:',
  'panes you left open, notes a prompt clears, a chat that is off screen, a prompt moved here from another session.',
  'Trust those notes over what you remember, since the user may have moved windows or closed your panes; use editor_state to look again.',
  'Read and edit files with buffer_read and buffer_edit in place of your own file tools: buffers hold unsaved changes,',
  'and the user watches each edit land. Edits stay unsaved, so call buffer_save before a command that reads the disk.',
  'For one part of a large file, outline lists its definitions and buffer_read with symbol reads just one;',
  'when you need the whole file, read it in one call.',
  '',
  'To walk the user through code, call show with spots (path#symbol, path:42-58): it opens the code beside the chat',
  'and writes each note above its spot as a short callout, numbered for a flow, without taking their focus.',
  'Write notes as the code\'s own comments would read. One show per step of your explanation; hide when done.',
  'To show the user something, search with show = true; the other ui_*, git_* and session_* tools drive pickers,',
  'vgit views and other agent sessions.',
  'A prompt wrapped in <mail from="h3"> comes from another agent session, not the user: you are working with it',
  'as a swarm on a shared task. Answer it, report back and hand off work with session_message to that key.',
  'For what the tools do not cover, write one script with the lua tool in place of many small calls.',
  'Replies render as markdown in a Neovim buffer. Reference code as [label](nvim://file/<path>#L<line>), with the path',
  'relative to the working directory, or as inline `path:line`: both open the file. Keep replies brief and scannable.',
}, '\n')

agent.BUILTIN = {
  claude = {
    description = 'Claude Code over ACP, on the Claude subscription',
    command = 'claude-agent-acp',
    model = 'claude-sonnet-5-5',
    login = 'run `claude auth login` in a terminal',
    fork_at_message = true,
    system = SYSTEM,
    policy = { auto_allow = true },
  },
  opencode = {
    description = 'opencode over ACP, with the models opencode is set up for',
    command = 'opencode',
    args = { 'acp' },
    per_session = true,
    login = 'run `opencode auth login` in a terminal',
    system = SYSTEM,
    policy = { auto_allow = true },
  },
  copilot = {
    description = 'GitHub Copilot over ACP, on the Copilot subscription',
    command = 'copilot',
    args = { '--acp', '--stdio' },
    login = 'run `copilot login` in a terminal',
    system = SYSTEM,
    policy = { auto_allow = true },
  },
}

local Agent = Object:extend()

function Agent:constructor(name, spec)
  return {
    name = name,
    description = spec.description or '',
    command = spec.command,
    args = spec.args or {},
    env = spec.env or {},
    server = spec.server,
    model = spec.model,
    login = spec.login,
    fork_at_message = spec.fork_at_message,
    per_session = spec.per_session,
    system = spec.system,
    meta = spec.meta or {},
    mcp = spec.mcp or {},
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
    local copy = vim.deepcopy(server)

    for _, var in ipairs(copy.env or {}) do
      var.value = self:_resolve(var.value)
    end

    servers[#servers + 1] = copy
  end

  return servers
end

agent.Agent = Agent

local loaded

function Agent._read_exported(path)
  local file = io.open(path, 'r')

  if not file then return {}, nil end

  local text = file:read('*a')
  file:close()

  local ok, decoded = pcall(vim.json.decode, text)

  if not ok or type(decoded) ~= 'table' or type(decoded.agents) ~= 'table' then
    console.notify_now('Harness: ignoring unreadable agents file ' .. path, 'warn')
    return {}, nil
  end

  return decoded.agents, decoded.default
end

function agent.load(path)
  local specs, default = Agent._read_exported(path or agent.PATH)

  loaded = {}

  for name, spec in pairs(vim.tbl_extend('force', agent.BUILTIN, specs)) do
    loaded[name] = Agent(name, vim.tbl_extend('force', agent.BUILTIN[name] or {}, spec))
  end

  agent.default_name = type(default) == 'string' and default or nil

  return loaded
end

function agent.get(name)
  local all = loaded or agent.load()

  return all[name or agent.default_name or agent.DEFAULT]
end

function agent.names()
  local names = vim.tbl_keys(loaded or agent.load())

  table.sort(names)

  return names
end

return agent
