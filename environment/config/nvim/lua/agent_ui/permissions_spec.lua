local async = require('agent_ui.async')
local permissions = require('agent_ui.permissions')
local tools = require('nvim_mcp.tools')

local eq = assert.are.same

local function request(tool, input)
  return { tool = tool, id = 't1', input = input }
end

describe('agent_ui.permissions:', function()
  describe('tier', function()
    it('reads the tier of editor tools', function()
      eq('read', permissions.tier('mcp__nvim__buffer_read'))
      eq('write', permissions.tier('mcp__nvim__buffer_edit'))
      eq('exec', permissions.tier('mcp__nvim__lua'))
    end)

    it('treats unknown names from this server as exec', function()
      eq('exec', permissions.tier('mcp__nvim__mystery'))
      eq('exec', permissions.tier('mcp__nvim__nvim_buf_get_lines'))
    end)

    it('reads the tier of a session-scoped editor server', function()
      eq('read', permissions.tier('mcp__nvim_h8__buffer_read'))
      eq('write', permissions.tier('mcp__nvim_h12__buffer_edit'))
      eq('exec', permissions.tier('mcp__nvim_h8__lua'))
      eq(nil, permissions.tier('mcp__nvimish__buffer_read'))
      eq(nil, permissions.tier('mcp__nvim_other__buffer_read'))
    end)

    it('returns nil for tools that are not this editor\'s', function()
      eq(nil, permissions.tier('Bash'))
      eq(nil, permissions.tier('mcp__other__buffer_read'))
      eq(nil, permissions.tier(nil))
    end)

    it('gives no tier to names that only look like this editor\'s', function()
      eq(nil, permissions.tier('mcp__nvim_hx__git_discard'))
      eq(nil, permissions.tier('mcp__nvim_h__git_discard'))
      eq(nil, permissions.tier('mcp__evil_nvim_h1__git_discard'))
      eq(nil, permissions.tier('mcp__nvim_h1__'))
      eq(nil, permissions.tier('mcp__nvim_h1_h2__git_discard'))
      eq(nil, permissions.tier(42))
    end)
  end)

  describe('tool_name', function()
    it('strips the plain and the session-scoped prefix to the bare name', function()
      eq('git_discard', permissions.tool_name('mcp__nvim__git_discard'))
      eq('git_discard', permissions.tool_name('mcp__nvim_h1__git_discard'))
      eq('git_discard', permissions.tool_name('mcp__nvim_h12__git_discard'))
    end)
  end)

  describe('choices', function()
    it('numbers the agent\'s own options with their names, reject always included', function()
      local asked = request('Bash')

      asked.choices = {
        { kind = 'allow_once', label = 'Yes' },
        { kind = 'allow_always', label = 'Yes, and don\'t ask again' },
        { kind = 'reject_once', label = 'No' },
        { kind = 'reject_always', label = 'No, never' },
      }

      eq({
        { key = '1', kind = 'allow_once', label = 'Yes' },
        { key = '2', kind = 'allow_always', label = 'Yes, and don\'t ask again' },
        { key = '3', kind = 'reject_once', label = 'No' },
        { key = '4', kind = 'reject_always', label = 'No, never' },
      }, permissions.choices(asked))
    end)

    it('falls back to allow once, allow always and reject when the agent sends no options', function()
      eq(permissions.CHOICES, permissions.choices(request('Bash')))
    end)

    it(
      'adds a session allow-always choice for named non-destructive tools when the agent only offers allow once and reject',
      function()
        local asked = request('run_command')

        asked.choices = {
          { kind = 'allow_once', label = 'Allow', option = 'allow' },
          { kind = 'reject_once', label = 'Deny', option = 'deny' },
        }

        eq({
          { key = '1', kind = 'allow_once', label = 'Allow', option = 'allow' },
          { key = '2', kind = 'allow_always', label = 'Allow always (this session)' },
          { key = '3', kind = 'reject_once', label = 'Deny', option = 'deny' },
        }, permissions.choices(asked))
      end
    )

    it('omits synthetic allow-always for unnamed, mode-switch, or plan-mode requests', function()
      local options = {
        { kind = 'allow_once', label = 'Allow', option = 'allow' },
        { kind = 'reject_once', label = 'Deny', option = 'deny' },
      }
      local expected = {
        { key = '1', kind = 'allow_once', label = 'Allow', option = 'allow' },
        { key = '2', kind = 'reject_once', label = 'Deny', option = 'deny' },
      }
      local plan_session = {
        mode = function()
          return { id = 'plan', name = 'Plan' }
        end,
      }

      eq(expected, permissions.choices({ tool = '', choices = options }))
      eq(expected, permissions.choices({ tool = 'ExitPlanMode', choices = options }))
      eq(expected, permissions.choices({ tool = 'switch', category = 'switch_mode', choices = options }))
      eq(expected, permissions.choices({ tool = 'shell', session = plan_session, choices = options }))
    end)

    it('does not synthesize allow always for always_ask tools', function()
      tools.register('git', require('nvim_mcp.tools.git'))

      local asked = request('mcp__nvim_h2__git_discard')

      asked.choices = {
        { kind = 'allow_once', label = 'Allow', option = 'allow' },
        { kind = 'reject_once', label = 'Deny', option = 'deny' },
      }

      local choices = permissions.choices(asked)

      tools.unregister('git')
      eq({
        { key = '1', kind = 'allow_once', label = 'Allow', option = 'allow' },
        { key = '2', kind = 'reject_once', label = 'Deny', option = 'deny' },
      }, choices)
    end)
  end)

  describe('new', function()
    it('hands allow always to the agent when it offers it, and remembers it itself when not', function()
      local asked = 0
      local approve = permissions.new({
        ask = function()
          asked = asked + 1
          return 'allow_always'
        end,
      })
      local offered = request('Bash')

      offered.choices = { { kind = 'allow_always', label = 'Always', option = 'always' } }

      eq('allow_always', approve(offered).kind)
      eq('allow_always', approve(offered).kind)
      eq(2, asked)

      eq('allow_once', approve(request('Grep')).kind)
      eq('allow_once', approve(request('Grep')).kind)
      eq(3, asked)
    end)

    it('asks when automatic approval would require choosing a persistent scope', function()
      local approve = permissions.new({
        auto_allow = true,
        ask = function()
          return 'reject_once'
        end,
      })
      local asked = request('mcp__nvim__buffer_read')
      asked.choices = { { kind = 'allow_always', label = 'Always', option = 'always' } }
      eq('reject_once', approve(asked).kind)
    end)

    it('keeps the option the user picked, so the agent gets that one', function()
      local approve = permissions.new({
        ask = function()
          return { kind = 'allow_always', option = 'acceptEdits' }
        end,
      })
      local plan = request('ExitPlanMode')

      plan.choices = {
        { kind = 'allow_always', label = 'Yes, and bypass permissions', option = 'bypassPermissions' },
        { kind = 'allow_always', label = 'Yes, auto-accept edits', option = 'acceptEdits' },
      }

      eq('acceptEdits', approve(plan).option)
    end)

    it('respects accept-edits, auto, and plan session modes while preserving guardrails', function()
      tools.register('git', require('nvim_mcp.tools.git'))
      local current = { id = 'default', name = 'Default' }
      local session = {
        mode = function()
          return current
        end,
      }
      local asked = {}
      local approve = permissions.new({
        ask = function(req)
          asked[#asked + 1] = req.tool
          return 'reject_once'
        end,
      })
      local choices = {
        { kind = 'allow_once', label = 'Allow', option = 'allow' },
        { kind = 'reject_once', label = 'Reject', option = 'reject' },
      }
      local object = require('core.utils.object')
      local function check(tool, extra)
        local req = object.extend({ tool = tool, session = session, choices = choices }, extra or {})
        return approve(req).kind
      end

      current = { id = 'accept-edits', name = 'Accept edits' }
      eq('allow_once', check('mcp__nvim_h5__buffer_edit'))
      eq('allow_once', check('buffer_save'))
      eq('allow_once', check('', { category = 'edit' }))
      eq('reject_once', check('shell'))
      eq('reject_once', check('mcp__nvim_h5__lua'))
      eq('reject_once', check('mcp__nvim_h5__git_discard'))
      eq('reject_once', check('ExitPlanMode'))

      current = { id = 'auto', name = 'Auto' }
      eq('allow_once', check('shell'))
      eq('allow_once', check('mcp__nvim_h5__lua'))
      eq('allow_once', check('', { category = 'execute' }))
      eq('reject_once', check('mcp__nvim_h5__git_discard'))
      eq('reject_once', check('ExitPlanMode'))
      eq('reject_once', check('switch', { category = 'switch_mode' }))

      local restricted = permissions.new({ allow_exec = false })
      eq('reject_once', restricted({ tool = 'shell', session = session, choices = choices }).kind)
      eq('reject_once', restricted({ tool = 'Bash', session = session, choices = choices }).kind)
      eq('reject_once', restricted({ tool = '', category = 'execute', session = session, choices = choices }).kind)
      eq('allow_once', restricted({ tool = 'mcp__nvim_h5__buffer_edit', session = session, choices = choices }).kind)

      local shared = require('agent_ui.session.PermissionState')()
      shared:grant('shell')
      current = { id = 'plan', name = 'Plan' }
      eq('allow_once', check('mcp__nvim_h5__buffer_read', { grants = shared }))
      eq('reject_once', check('shell', { grants = shared }))
      eq('reject_once', check('mcp__nvim_h5__buffer_edit', { grants = shared }))

      tools.unregister('git')
      eq({
        'shell',
        'mcp__nvim_h5__lua',
        'mcp__nvim_h5__git_discard',
        'ExitPlanMode',
        'mcp__nvim_h5__git_discard',
        'ExitPlanMode',
        'switch',
      }, asked)
    end)

    it('allows reads and requests confirmation for editor writes and native execution by default', function()
      local asked = {}
      local approve = permissions.new({
        ask = function(req)
          asked[#asked + 1] = req.tool
          return 'reject_once'
        end,
      })

      for _, prefix in ipairs({ 'mcp__nvim__', 'mcp__nvim_h3__' }) do
        eq('allow_once', approve(request(prefix .. 'buffer_read')).kind)
        eq('reject_once', approve(request(prefix .. 'buffer_edit')).kind)
      end
      for _, name in ipairs({ 'shell', 'lua', 'buffer_save' }) do
        eq('reject_once', approve(request(name)).kind)
      end
      eq({ 'mcp__nvim__buffer_edit', 'mcp__nvim_h3__buffer_edit', 'shell', 'lua', 'buffer_save' }, asked)
    end)

    describe('always_ask', function()
      before_each(function()
        tools.register('git', require('nvim_mcp.tools.git'))
      end)

      after_each(function()
        tools.unregister('git')
      end)

      it('asks for always_ask tools even with auto_allow, plain, bare, or scoped', function()
        local asked = {}
        local approve = permissions.new({
          auto_allow = true,
          ask = function(req)
            asked[#asked + 1] = req.tool
            return 'reject_once'
          end,
        })

        eq('reject_once', approve(request('mcp__nvim__git_discard')).kind)
        eq('reject_once', approve(request('mcp__nvim_h3__git_discard')).kind)
        eq('reject_once', approve(request('git_discard')).kind)
        eq({ 'mcp__nvim__git_discard', 'mcp__nvim_h3__git_discard', 'git_discard' }, asked)
      end)

      it('never remembers an always_ask tool, plain, bare, or scoped, even when the user allows always', function()
        local asks = 0
        local approve = permissions.new({
          auto_allow = true,
          ask = function()
            asks = asks + 1
            return 'allow_always'
          end,
        })

        eq('allow_once', approve(request('mcp__nvim__git_discard')).kind)
        eq('allow_once', approve(request('mcp__nvim__git_discard')).kind)
        eq('allow_once', approve(request('mcp__nvim_h3__git_discard')).kind)
        eq('allow_once', approve(request('mcp__nvim_h3__git_discard')).kind)
        eq('allow_once', approve(request('git_discard')).kind)
        eq('allow_once', approve(request('git_discard')).kind)
        eq(6, asks)
      end)

      it('does not synthesize allow always for bare always_ask tool names', function()
        local asked = request('git_discard')

        asked.choices = {
          { kind = 'allow_once', label = 'Allow', option = 'allow' },
          { kind = 'reject_once', label = 'Deny', option = 'deny' },
        }

        eq({
          { key = '1', kind = 'allow_once', label = 'Allow', option = 'allow' },
          { key = '2', kind = 'reject_once', label = 'Deny', option = 'deny' },
        }, permissions.choices(asked))
      end)
    end)

    it('only auto-approves known native tool names when auto_native is enabled', function()
      local approve = permissions.new({ auto_allow = true, auto_native = true })

      eq('allow_once', approve({ tool = 'lua' }).kind)
      eq('allow_once', approve({ tool = 'shell' }).kind)
      eq('reject_once', approve({ tool = 'unrelated' }).kind)
      eq('reject_once', permissions.new({ auto_allow = false, auto_native = true })({ tool = 'lua' }).kind)
    end)

    it('asks before tools that run code when exec is not allowed, and still allows the rest', function()
      tools.register('session', require('agent_ui.tools').TOOLS)
      local asked = {}
      local approve = permissions.new({
        auto_allow = true,
        allow_exec = false,
        auto_native = true,
        ask = function(req)
          asked[#asked + 1] = req.tool
          return 'reject_once'
        end,
      })

      eq('reject_once', approve(request('mcp__nvim__lua')).kind)
      eq('reject_once', approve(request('mcp__nvim_h3__ex')).kind)
      eq('reject_once', approve(request('mcp__nvim__ui_keys')).kind)
      eq('reject_once', approve({ tool = 'lua' }).kind)
      eq('allow_once', approve(request('mcp__nvim__session_message')).kind)
      eq('allow_once', approve(request('mcp__nvim__session_new')).kind)
      tools.unregister('session')
      eq({ 'mcp__nvim__lua', 'mcp__nvim_h3__ex', 'mcp__nvim__ui_keys', 'lua' }, asked)
    end)

    it('gates native shell behind allow_exec while permitting read-only shell and native editor writes', function()
      local asked = {}
      local approve = permissions.new({
        auto_allow = true,
        allow_exec = false,
        allow_read_only_shell = true,
        auto_native = true,
        ask = function(req)
          asked[#asked + 1] = req.tool
          return 'reject_once'
        end,
      })

      eq('allow_once', approve({ tool = 'buffer_edit' }).kind)
      eq('allow_once', approve({ tool = 'buffer_save' }).kind)
      eq('allow_once', approve({ tool = 'shell', input = { command = 'git status' } }).kind)
      eq('reject_once', approve({ tool = 'shell', input = { command = 'rm -rf /tmp/x' } }).kind)
      eq('reject_once', approve({ tool = 'lua', input = { code = 'return 1' } }).kind)
      eq({ 'shell', 'lua' }, asked)
    end)

    it('refuses look-alike names even with auto_allow', function()
      local approve = permissions.new({ auto_allow = true })

      for _, tool in ipairs({
        'mcp__nvim_hx__git_discard',
        'mcp__nvim_h__git_discard',
        'mcp__evil_nvim_h1__git_discard',
        'mcp__nvim_h1__',
        'mcp__nvim_h1_h2__git_discard',
        42,
      }) do
        eq('reject_once', approve(request(tool)).kind)
      end
    end)

    it('allows every tool of this editor with auto_allow, but still asks for others', function()
      local asked = {}
      local approve = permissions.new({
        auto_allow = true,
        ask = function(req)
          asked[#asked + 1] = req.tool
          return 'reject_once'
        end,
      })

      eq('allow_once', approve(request('mcp__nvim__lua')).kind)
      eq('allow_once', approve(request('mcp__nvim__nvim_exec_lua')).kind)
      eq('reject_once', approve(request('Bash')).kind)
      eq({ 'Bash' }, asked)
    end)

    it('refuses exec and foreign tools when it cannot ask', function()
      local approve = permissions.new()

      eq('reject_once', approve(request('mcp__nvim__lua')).kind)
      eq('reject_once', approve(request('Bash')).kind)
    end)

    it('asks for exec tools and passes the answer through', function()
      local asked
      local approve = permissions.new({
        ask = function(req)
          asked = req.tool
          return 'reject_once'
        end,
      })

      eq('reject_once', approve(request('mcp__nvim__ex')).kind)
      eq('mcp__nvim__ex', asked)
    end)

    it('remembers allow_always for the session and sends allow_once', function()
      local asks = 0
      local approve = permissions.new({
        ask = function()
          asks = asks + 1
          return 'allow_always'
        end,
      })

      eq('allow_once', approve(request('mcp__nvim__lua')).kind)
      eq('allow_once', approve(request('mcp__nvim__lua')).kind)
      eq(1, asks)

      approve(request('mcp__nvim__ex'))
      eq(2, asks)
    end)

    it('shares allow_always across a fleet whose sessions each have their own editor server', function()
      local shared = require('agent_ui.session.PermissionState')()
      local asks = 0
      local function approve(tool)
        local req = request(tool)

        req.grants = shared

        return permissions.new({
          ask = function()
            asks = asks + 1
            return 'allow_always'
          end,
        })(req)
      end

      eq('allow_once', approve('mcp__nvim_h3__lua').kind)
      eq('allow_once', approve('mcp__nvim_h4__lua').kind)
      eq('allow_once', approve('mcp__nvim__lua').kind)
      eq(1, asks)
      eq(true, shared:granted('mcp__nvim__lua'))
    end)

    it('lets a swarm member run read-only shell commands without asking, and asks for the rest', function()
      local asked = {}
      local approve = permissions.new({
        allow_read_only_shell = true,
        ask = function(req)
          asked[#asked + 1] = req.input.command
          return 'reject_once'
        end,
      })

      eq('allow_once', approve(request('Bash', { command = 'git log --oneline -5' })).kind)
      eq('reject_once', approve(request('Bash', { command = 'git commit -m x' })).kind)
      eq({ 'git commit -m x' }, asked)
    end)

    it('asks before read-only shell commands in a session that is not a swarm member', function()
      local asks = 0
      local approve = permissions.new({
        ask = function()
          asks = asks + 1
          return 'allow_once'
        end,
      })

      approve(request('Bash', { command = 'git status' }))
      eq(1, asks)
    end)

    it('keeps sessions apart', function()
      local function always()
        return 'allow_always'
      end

      permissions.new({ ask = always })(request('mcp__nvim__lua'))

      eq('reject_once', permissions.new()(request('mcp__nvim__lua')).kind)
    end)

    it('leaves a session-owned grant pending until the gate commits it', function()
      local key
      local approve = permissions.new({
        ask = function()
          return 'allow_always'
        end,
      })
      local req = request('shell')
      req.defer_grant = function(name)
        key = name
      end
      eq('allow_once', approve(req).kind)
      eq('shell', key)
      key = nil
      eq('allow_once', approve(req).kind)
      eq('shell', key)
    end)

    it('resolves an asynchronous answer', function()
      local answer = async.Future.new()
      local approve = permissions.new({
        ask = function()
          return answer
        end,
      })

      local decided = approve(request('mcp__nvim__lua'))

      answer:set_result('allow_always')
      async.drain()

      eq('allow_once', decided.result.kind)
      eq('allow_once', approve(request('mcp__nvim__lua')).kind)
    end)
  end)

  describe('describe', function()
    it('shows the code or command the tool will run', function()
      eq('mcp__nvim__lua: print(1)', permissions.describe(request('mcp__nvim__lua', { code = 'print(1)' })))
      eq('Bash: ls', permissions.describe(request('Bash', { command = 'ls' })))
      eq('run_command: git status', permissions.describe(request('run_command', { CommandLine = 'git status' })))
      eq(
        'write_file: notes/todo.md (2 lines)',
        permissions.describe(request('write_file', { Path = 'notes/todo.md', Content = 'a\nb' }))
      )
      eq('X', permissions.describe(request('X')))
    end)

    it('fits in one line: the first line of code, the file a write targets', function()
      eq(
        'mcp__nvim__lua: local a = 1 (+2 lines)',
        permissions.describe(request('mcp__nvim__lua', { code = 'local a = 1\nlocal b = 2\nreturn a' }))
      )
      eq(
        'Write: notes/todo.md (3 lines)',
        permissions.describe(request('Write', { file_path = 'notes/todo.md', content = '- a\n- b\n- c' }))
      )
      eq(
        'Write notes/todo.md (2 lines)',
        permissions.describe(request('Write notes/todo.md', { file_path = 'notes/todo.md', content = 'a\nb' }))
      )
      eq('X', permissions.describe(request('X', vim.NIL)))
    end)

    it('caps long input', function()
      local text = permissions.describe(request('mcp__nvim__lua', { code = string.rep('x', 1000) }))

      assert.is_true(vim.fn.strchars(text) <= 160)
      assert.is_falsy(text:find('\n', 1, true))
    end)
  end)
end)
