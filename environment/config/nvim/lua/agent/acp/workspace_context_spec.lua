local fs = require('core.system.fs')
local workspace_context = require('agent.acp.workspace_context')

local eq = assert.are.same

describe('agent.acp.workspace_context:', function()
  local root

  before_each(function()
    root = fs.tmpname()
    os.remove(root)
    fs.make_dir(root)
  end)

  after_each(function()
    fs.remove_dir(root)
  end)

  it('builds workspace header with git branch and AGENTS.md from repo root when launched in a subdir', function()
    fs.make_dir(fs.joinpath(root, '.git'))
    fs.make_dir(fs.joinpath(root, 'sub', 'dir'))

    local head = assert(io.open(fs.joinpath(root, '.git', 'HEAD'), 'wb'))
    head:write('ref: refs/heads/feature/native\n')
    head:close()

    local guide = assert(io.open(fs.joinpath(root, 'AGENTS.md'), 'wb'))
    guide:write('# Guide\nRun make test.\n')
    guide:close()

    local built = workspace_context.build(fs.joinpath(root, 'sub', 'dir'))
    assert.is_truthy(built:find('Workspace: ' .. fs.joinpath(root, 'sub', 'dir'), 1, true))
    assert.is_truthy(built:find('(git branch: feature/native)', 1, true))
    assert.is_truthy(built:find('Project instructions (AGENTS.md):', 1, true))
    assert.is_truthy(built:find('Run make test.', 1, true))
  end)

  it('falls back to CLAUDE.md and truncates oversized instruction files cleanly', function()
    local guide = assert(io.open(fs.joinpath(root, 'CLAUDE.md'), 'wb'))
    guide:write(string.rep('rule ', 3000))
    guide:close()

    local text_result = workspace_context.read_instructions(root)
    local text, name = text_result and text_result.text, text_result and text_result.name
    eq('CLAUDE.md', name)
    assert.is_truthy(text:find('truncated; read CLAUDE.md', 1, true))
  end)

  it('returns just the workspace header when no git repo or instructions exist', function()
    eq('Workspace: ' .. root, workspace_context.build(root))
  end)
end)
