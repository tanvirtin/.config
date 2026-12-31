local agent = require('agent_ui.agents')

local eq = assert.are.same

local function write_json(value)
  local path = vim.fn.tempname()
  local file = assert(io.open(path, 'w'))

  file:write(type(value) == 'string' and value or vim.json.encode(value))
  file:close()

  return path
end

describe('agent_ui.agent:', function()
  after_each(function()
    agent.load(agent.PATH)
  end)

  it('isolates native callers and omits external MCP by default for named profiles', function()
    local path =
      write_json({ agents = { local2 = { server = 'native', model = 'llama-cpp/test' }, legacy = { server = 'tin' } } })
    local loaded = agent.load(path)
    os.remove(path)
    for _, spec in ipairs({ loaded.local2, loaded.legacy }) do
      eq(true, spec.per_session)
      eq(false, spec.editor_mcp)
    end
  end)

  it('has built-in antigravity, claude, codex, copilot and native agents', function()
    local loaded = agent.load('/nonexistent/agents.json')

    eq('agy', loaded.antigravity.command)
    eq({ 'acp' }, loaded.antigravity.args)
    eq('run `agy login` in a terminal', loaded.antigravity.login)
    eq(false, loaded.native.policy.auto_allow)
    eq(false, loaded.antigravity.policy.auto_allow)
    assert.is_truthy(loaded.antigravity.system:find('session_map', 1, true))
    eq('claude-agent-acp', loaded.claude.command)
    eq(nil, loaded.claude.model)
    eq(false, loaded.claude.policy.auto_allow)
    eq('claude', loaded.claude.permission_rules.format)
    assert.is_truthy(loaded.claude.system:find('editor-context', 1, true))
    eq('codex-acp', loaded.codex.command)
    eq('run `codex login` in a terminal', loaded.codex.login)
    eq(false, loaded.codex.policy.auto_allow)
    eq('copilot', loaded.copilot.command)
    eq({ '--acp', '--stdio' }, loaded.copilot.args)
    eq(nil, loaded.copilot.model)
    eq(false, loaded.native.editor_mcp)
    eq('opencode/deepseek-v4.1-flash', loaded.native.model)
    eq({ 'opencode', 'llama-cpp' }, loaded.native.meta.providers)
    eq(65536, loaded.native.meta.context_window)
    assert.is_truthy(loaded.native.args[#loaded.native.args]:match('/scripts/agent_acp%.lua$'))
    eq(false, loaded.copilot.policy.auto_allow)
  end)

  it('loads tin\'s export over the built-ins', function()
    agent.load(write_json({
      agents = {
        claude = { command = 'my-claude', system = 'from tin' },
        native = { meta = { base_url = 'http://127.0.0.1:8081/v1' } },
        gemini = { command = 'gemini', args = { '--experimental-acp' } },
      },
    }))

    eq('my-claude', agent.get('claude').command)
    eq('from tin', agent.get('claude').system)
    eq('opencode/deepseek-v4.1-flash', agent.get('native').model)
    eq('http://127.0.0.1:8081/v1', agent.get('native').meta.base_url)
    eq({ 'opencode', 'llama-cpp' }, agent.get('native').meta.providers)
    eq(65536, agent.get('native').meta.context_window)
    eq({ '--experimental-acp' }, agent.get('gemini').args)
    eq(nil, agent.get('claude').model)
    eq('run `claude auth login` in a terminal', agent.get('claude').login)
    eq({ '--acp', '--stdio' }, agent.get('copilot').args)
    eq('run `copilot login` in a terminal', agent.get('copilot').login)
    eq({ 'antigravity', 'claude', 'codex', 'copilot', 'gemini', 'native', 'opencode' }, agent.get_names())
  end)

  it('loads the old tin profile under the native agent name', function()
    local path = write_json({
      agents = {
        tin = { model = 'legacy-model', server = 'tin' },
        native = { description = 'Local agent' },
      },
      default = 'tin',
    })
    local profiles = agent.load(path)
    os.remove(path)

    assert.is_nil(profiles.tin)
    eq('native', agent.get().name)
    eq('native', agent.get().server)
    eq('legacy-model', agent.get().model)
    eq('Local agent', agent.get().description)
    assert.is_true(agent.get('tin') == agent.get('native'))
  end)

  it('defaults to the agent tin marks as default, else antigravity', function()
    agent.load(write_json({
      agents = { claude = { command = 'claude-agent-acp' }, opencode = { command = 'opencode' } },
      default = 'opencode',
    }))

    eq('opencode', agent.get(nil).command)

    agent.load(write_json({ agents = { claude = { command = 'claude-agent-acp' } } }))

    eq('agy', agent.get(nil).command)
  end)

  it('ignores an unreadable file with a warning', function()
    local notify = vim.notify
    local warned

    vim.notify = function(message)
      warned = message
    end

    local loaded = agent.load(write_json('{not json'))

    vim.notify = notify

    local names = vim.tbl_keys(loaded)

    table.sort(names)
    eq({ 'antigravity', 'claude', 'codex', 'copilot', 'native', 'opencode' }, names)
    assert.is_truthy(warned:find('unreadable', 1, true))
  end)

  it('reads $NAME env values when it spawns, not from the file', function()
    vim.env.AGENT_SPEC_TOKEN = 'secret'

    local a = agent.Agent('x', {
      command = 'x',
      env = { TOKEN = '$AGENT_SPEC_TOKEN', PLAIN = 'p' },
      mcp = { { name = 'm', command = 'm', args = {}, env = { { name = 'KEY', value = '$AGENT_SPEC_TOKEN' } } } },
    })

    eq({ TOKEN = 'secret', PLAIN = 'p' }, a:get_environment())
    eq('secret', a:get_mcp_servers()[1].env[1].value)
    eq('$AGENT_SPEC_TOKEN', a.mcp[1].env[1].value)
    eq(nil, agent.Agent('y', { command = 'y' }):get_environment())
  end)

  it('finds the command on PATH, else where tin installs it', function()
    eq(vim.fn.exepath('sh'), agent.Agent('sh', { command = 'sh' }):find_executable())
    eq(
      vim.fn.expand('~/.local/bin/not-installed-agent'),
      agent.Agent('n', { command = 'not-installed-agent' }):find_executable()
    )
  end)

  it('finds where an agent keeps a session\'s transcript, from its spec or its command', function()
    local dir = vim.fn.tempname()

    vim.fn.mkdir(dir .. '/project', 'p')
    vim.fn.writefile({}, dir .. '/project/abc.jsonl')

    local custom = agent.Agent('custom', { command = 'x', transcripts = dir .. '/*/{id}.jsonl' })

    eq(dir .. '/project/abc.jsonl', custom:find_transcript('abc'))
    eq(nil, custom:find_transcript('missing'))
    eq(nil, agent.Agent('other', { command = 'gemini' }):find_transcript('abc'))
    eq(agent.TRANSCRIPTS['claude-agent-acp'], '~/.claude/projects/*/{id}.jsonl')
    vim.fn.delete(dir, 'rf')
  end)

  it('loads a local Qwen native profile with endpoint, concurrency and protocol metadata', function()
    local path = write_json({
      agents = {
        qwen = {
          description = 'Local Qwen 4 via llama.cpp',
          server = 'native',
          per_session = true,
          editor_mcp = false,
          model = 'llama-cpp/qwen4',
          policy = { auto_allow = true },
          meta = {
            base_url = 'http://127.0.0.1:8080/v1',
            context_window = 65536,
            max_concurrent = 1,
            extra_body = { cache_prompt = true },
          },
        },
      },
    })
    agent.load(path)
    os.remove(path)

    local qwen = agent.get('qwen')
    eq('native', qwen.server)
    eq('llama-cpp/qwen4', qwen.model)
    eq(false, qwen.editor_mcp)
    eq(65536, qwen.meta.context_window)
    eq(1, qwen.meta.max_concurrent)
    eq({ cache_prompt = true }, qwen.meta.extra_body)
    assert.is_truthy(agent.get('claude').system:find('session_map', 1, true))
    assert.is_truthy(agent.get('claude').system:find('agent_list', 1, true))
  end)
end)
