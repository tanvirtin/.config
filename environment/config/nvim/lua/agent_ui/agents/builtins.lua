local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local env = lazy('core.system.env')
local claude = require('agent_ui.agents.claude')

local builtins = {}

local root = fs.dirname(fs.dirname(fs.dirname(fs.dirname(fs.full_path(debug.getinfo(1, 'S').source:sub(2))))))

builtins.SYSTEM = table.concat({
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

builtins.SPECS = {
  antigravity = {
    description = 'Google Antigravity over ACP, on the Google AI Pro plan',
    command = 'agy',
    args = { 'acp' },
    login = 'run `agy login` in a terminal',
    system = builtins.SYSTEM,
    modes = { default = 'ask', ['accept-edits'] = 'accept_edits', plan = 'plan', auto = 'auto' },
    policy = { auto_allow = false },
  },
  claude = claude.build_spec(builtins.SYSTEM),
  codex = {
    description = 'OpenAI Codex over ACP, on the ChatGPT or OpenAI subscription',
    command = 'codex-acp',
    login = 'run `codex login` in a terminal',
    system = builtins.SYSTEM,
    modes = { ['read-only'] = 'plan', auto = 'auto', ['full-access'] = 'auto' },
    policy = { auto_allow = false },
  },
  native = {
    description = 'Native local/cloud agent with structured editor, git, LSP and shell tools',
    server = 'native',
    per_session = true,
    model = 'opencode/deepseek-v4.1-flash',
    command = env.progpath(),
    args = { '-u', 'NONE', '-i', 'NONE', '--headless', '-l', fs.joinpath(root, 'scripts/agent_acp.lua') },
    editor_mcp = false,
    meta = {
      providers = { 'opencode', 'llama-cpp' },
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
    system = builtins.SYSTEM,
    policy = { auto_allow = false },
  },
  copilot = {
    description = 'GitHub Copilot over ACP, on the Copilot subscription',
    command = 'copilot',
    args = { '--acp', '--stdio' },
    login = 'run `copilot login` in a terminal',
    system = builtins.SYSTEM,
    policy = { auto_allow = false },
  },
}

builtins.TRANSCRIPTS = {
  ['claude-agent-acp'] = claude.TRANSCRIPT_PATTERN,
}

builtins.RULE_FORMATS = {
  claude = claude.RULE_FORMAT,
}

return builtins
