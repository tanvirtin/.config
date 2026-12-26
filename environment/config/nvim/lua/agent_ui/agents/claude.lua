local json = require('core.utils.json')
local permission = require('agent_ui.types.permission')

local claude = {}

claude.KEY = 'permissions'
claude.TRANSCRIPT_PATTERN = '~/.claude/projects/*/{id}.jsonl'

function claude.parse_rule(text)
  local tool, content = text:match('^([^%(]+)%((.*)%)$')

  if not tool then return { tool = text } end

  return { tool = tool, content = content ~= '' and content or nil }
end

function claude.read_rules(text)
  local ok, decoded = pcall(json.decode, text)

  if not ok or type(decoded) ~= 'table' then return nil, 'the file is not valid JSON' end

  local section = type(decoded[claude.KEY]) == 'table' and decoded[claude.KEY] or {}
  local out = {}

  for _, behavior in ipairs({ permission.BEHAVIOR.allow, permission.BEHAVIOR.ask, permission.BEHAVIOR.deny }) do
    for _, rule in ipairs(type(section[behavior]) == 'table' and section[behavior] or {}) do
      if type(rule) == 'string' then out[#out + 1] = { behavior = behavior, text = rule } end
    end
  end

  return out
end

function claude.get_rule_path(behavior)
  return { claude.KEY, behavior }
end

claude.RULE_FORMAT = {
  parse = claude.parse_rule,
  read = claude.read_rules,
  get_path = claude.get_rule_path,
}

function claude.build_spec(system_prompt)
  return {
    description = 'Claude Code over ACP, on the Claude subscription',
    command = 'claude-agent-acp',
    login = 'run `claude auth login` in a terminal',
    fork_at_message = true,
    background_agents = true,
    permission_rules = {
      format = 'claude',
      paths = { '~/.claude/settings.json', '.claude/settings.json', '.claude/settings.local.json' },
    },
    system = system_prompt,
    modes = {
      default = 'ask',
      acceptEdits = 'accept_edits',
      plan = 'plan',
      dontAsk = 'auto',
      bypassPermissions = 'auto',
      auto = 'auto',
    },
    policy = { auto_allow = false },
  }
end

return claude
