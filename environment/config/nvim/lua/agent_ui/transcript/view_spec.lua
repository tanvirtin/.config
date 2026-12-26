local acp_config = require('agent_ui.servers.acp.config')
local Connection = require('agent_ui.servers.acp.Connection')
local Session = require('agent_ui.session.Session')
local events = require('agent_ui.types.events')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local jsonrpc = require('acp.jsonrpc')
local transcript = require('agent_ui.transcript.view')
local blocks_preview = require('agent_ui.settings.transcript'):get('preview_lines')

local eq = assert.are.same

local function lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

describe('agent_ui.transcript.view:', function()
  describe('render', function()
    it('shows prompts, replies, thoughts, tool calls and the end of a turn', function()
      eq(
        {
          '# untitled',
          '',
          '> what is here?',
          '> be brief',
          '',
          'Looking',
          '',
          '-> buffer_read',
          '',
          '> [!thought]',
          '> checking',
          '',
          'It has two',
          'lines.',
          '',
          '*end_turn*',
          '',
        },
        transcript.render({
          events.prompt('what is here?\nbe brief'),
          { kind = 'message', text = 'Looking' },
          { kind = 'tool_call', id = 't1', title = 'buffer_read', diffs = {} },
          { kind = 'thought', text = 'checking' },
          { kind = 'message', text = 'It has two\nlines.' },
          events.stop('end_turn'),
        })
      )
    end)

    it('shows a new file\'s diff', function()
      local out = table.concat(
        transcript.render({
          {
            kind = 'tool_call',
            id = 't1',
            title = 'Write',
            diffs = { { path = '/new.lua', old = '', new = 'x = 1' } },
          },
        }),
        '\n'
      )

      assert.is_truthy(out:find('--- /new.lua', 1, true))
      assert.is_truthy(out:find('+x = 1', 1, true))
    end)

    it('notes each question the agent asked and what became of it', function()
      local elicitation = require('agent_ui.types.elicitation')
      local translate = require('agent_ui.servers.acp.translate')
      local form = translate.elicitation_request(fake_agent.QUESTION)
      local url =
        translate.elicitation_request({ mode = 'url', message = 'Sign in', url = 'https://x', elicitationId = 'e' })
      local out = transcript.render({
        events.prompt('set it up'),
        events.elicitation(form, elicitation.accept({ question_0 = 'Postgres' })),
        events.elicitation(form, elicitation.accept({ question_0_custom = 'MySQL 8' })),
        events.elicitation(form, elicitation.decline()),
        events.elicitation(form, elicitation.cancel()),
        events.elicitation(url, elicitation.accept()),
        events.elicitation(url, elicitation.accept(), { completed = true }),
      })
      local notes = vim.tbl_filter(function(line)
        return line:find(': ', 1, true) ~= nil
      end, out)

      eq({
        'answered: Which database? Database → Postgres',
        'answered: Which database? Database → MySQL 8',
        'declined: Which database?',
        'cancelled: Which database?',
        'opened: Sign in',
        'done: Sign in',
      }, notes)
    end)

    it('never puts a newline inside a buffer line', function()
      local lines = transcript.render({
        { kind = 'tool_call', id = 't1', title = 'Bash: for f in *; do\n  echo $f\ndone', diffs = {} },
        { kind = 'tool_update', id = 't2', title = 'Read\nfile', status = 'failed', diffs = {} },
        { kind = 'plan', entries = { { content = 'first\nsecond', status = 'completed' } } },
        events.permission('Bash\nrm', false),
        events.error('boom\nstack traceback:\n  here'),
      }, 'Two\nlines')

      for _, line in ipairs(lines) do
        assert.is_falsy(line:find('\n', 1, true), line)
      end

      eq('# Two lines', lines[1])
      assert.is_truthy(vim.tbl_contains(lines, '-> Bash: for f in *; do echo $f done'))
      assert.is_truthy(vim.tbl_contains(lines, 'stack traceback:'))

      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.api.nvim_buf_delete(buf, { force = true })
    end)

    it('titles the transcript and drops the context from replayed prompts', function()
      eq(
        { '# Rename x', '', '> rename x', '' },
        transcript.render(
          { { kind = 'user', text = '<editor-context>at a.lua</editor-context>\n\nrename x' } },
          'Rename x'
        )
      )
    end)

    it('shows diffs once per tool call, plans, refusals, failures and errors', function()
      local diff = { path = '/a.lua', old = 'local x = 1', new = 'local y = 1' }
      local out = table.concat(
        transcript.render({
          { kind = 'plan', entries = { { content = 'rename', status = 'completed' }, { content = 'test' } } },
          { kind = 'tool_call', id = 't1', title = 'Edit a.lua', diffs = { diff } },
          { kind = 'tool_update', id = 't1', status = 'completed', diffs = { diff } },
          events.permission('Bash', false),
          events.permission('Read', true),
          { kind = 'tool_update', id = 't2', title = 'Bash', status = 'failed', diffs = {} },
          events.error('not logged in'),
        }),
        '\n'
      )

      assert.is_truthy(out:find('plan\n- [x] rename\n- [ ] test', 1, true))
      assert.is_truthy(out:find('```diff\n--- /a.lua', 1, true))
      assert.is_truthy(out:find('-local x = 1\n+local y = 1', 1, true))
      eq(1, select(2, out:gsub('```diff', '')))
      assert.is_truthy(out:find('refused: Bash', 1, true))
      eq(nil, out:find('Read', 1, true))
      assert.is_truthy(out:find('failed: Bash', 1, true))
      assert.is_truthy(out:find('error: not logged in', 1, true))
    end)
  end)

  describe('open', function()
    local session
    local seq = 0

    local function new_session()
      seq = seq + 1
      return Session({ key = 'h' .. seq, id = 's1', connection = Connection(fake_agent.new()) })
    end

    before_each(function()
      vim.cmd('silent! tabonly!')
      vim.cmd('silent! only!')
      vim.cmd('enew!')
      session = new_session()
    end)

    it('shows the session full screen in the current window and follows its events', function()
      local win = vim.api.nvim_get_current_win()
      local buf = transcript.open(session)

      eq(1, #vim.api.nvim_tabpage_list_wins(0))
      eq(win, vim.api.nvim_get_current_win())
      eq(buf, vim.api.nvim_win_get_buf(win))
      eq(true, vim.bo[buf].buflisted)
      eq(true, vim.wo[win].wrap)
      eq(session, transcript.view(buf).session)
      eq(transcript.view(buf), transcript.last())

      session:emit(events.prompt('hi'))
      vim.wait(1000, function()
        return lines(buf)[3] == '> hi'
      end)

      eq({ '# untitled', '', '> hi', '' }, lines(buf))
    end)

    it('opens on the end of the transcript', function()
      for i = 1, 30 do
        session:emit(events.prompt('earlier ' .. i))
      end

      local buf = transcript.open(session)

      eq(vim.api.nvim_buf_line_count(buf), vim.api.nvim_win_get_cursor(0)[1])
    end)

    it('follows the end once the cursor is there', function()
      for i = 1, 30 do
        session:emit(events.prompt('earlier ' .. i))
      end

      local buf = transcript.open(session)

      vim.cmd('normal! G')
      session:emit({ kind = 'message', text = 'streaming\nmore\nlines' })
      vim.wait(1000, function()
        return lines(buf)[#lines(buf)] == 'lines'
      end)

      eq(vim.api.nvim_buf_line_count(buf), vim.api.nvim_win_get_cursor(0)[1])
    end)

    it('leaves the cursor alone when the user has scrolled up to read', function()
      for i = 1, 30 do
        session:emit(events.prompt('earlier ' .. i))
      end

      local buf = transcript.open(session)

      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      session:emit({ kind = 'message', text = 'new text' })
      vim.wait(1000, function()
        return lines(buf)[#lines(buf)] == 'new text'
      end)

      eq(5, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it('is a buffer like any other: switching back restores the window', function()
      local code = vim.api.nvim_get_current_buf()
      local buf = transcript.open(session)

      vim.cmd('buffer ' .. code)
      eq(code, vim.api.nvim_get_current_buf())

      vim.cmd('buffer ' .. buf)
      eq(buf, vim.api.nvim_get_current_buf())

      local other = transcript.open(new_session())

      assert.is_true(other ~= buf)
      eq(other, vim.api.nvim_get_current_buf())
      eq(1, #vim.api.nvim_tabpage_list_wins(0))
    end)

    it('names the buffer after the session and its title', function()
      local buf = transcript.open(session)

      assert.is_truthy(vim.api.nvim_buf_get_name(buf):find('agent://' .. session.key .. ' untitled', 1, true))

      session:emit({ kind = 'title', title = 'Fix the picker' })
      session.title = 'Fix the picker'
      session:emit({ kind = 'title', title = 'Fix the picker' })

      assert.is_truthy(vim.api.nvim_buf_get_name(buf):find('Fix the picker', 1, true))
    end)

    it('is read-only, and its insert keys open the composer for it', function()
      local buf = transcript.open(session)

      eq(false, vim.bo[buf].modifiable)
      assert.is_truthy(vim.wo.winbar:find('write to this session', 1, true))

      for _, key in ipairs({ 'i', 'a', 'o', 'I', 'A', 'O' }) do
        eq('Write to this session', vim.fn.maparg(key, 'n', false, true).desc)
      end
    end)

    it('only creates the buffer in the background', function()
      local buf = transcript.open(session, { background = true })

      eq(1, #vim.api.nvim_tabpage_list_wins(0))
      eq(nil, (transcript.window()))
      eq(true, vim.api.nvim_get_current_buf() ~= buf)
      eq(session, transcript.view(buf).session)
    end)

    it('rebuilds the buffer from history when it is shown again', function()
      session:emit(events.prompt('earlier'))

      local buf = transcript.open(session)

      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
      vim.cmd('enew')
      transcript.open(session)

      eq('> earlier', lines(buf)[3])
    end)

    it('keeps the session when its buffer is wiped', function()
      local buf = transcript.open(session)

      vim.api.nvim_buf_delete(buf, { force = true })

      eq(nil, transcript.view(buf))
      eq({}, session._listeners)
      eq('idle', session.state)

      local again = transcript.open(session)

      assert.is_truthy(again ~= buf)
      eq(session, transcript.view(again).session)
    end)

    it('comes back working after :bdelete, which strips buffer keymaps', function()
      session:emit(events.prompt('before the delete'))

      local buf = transcript.open(session)

      vim.cmd('enew')
      vim.cmd('bdelete ' .. buf)
      vim.wait(50)

      eq(false, vim.api.nvim_buf_is_valid(buf))
      eq({}, session._listeners)

      local again = transcript.open(session)

      eq('Write to this session', vim.fn.maparg('i', 'n', false, true).desc)
      eq('> before the delete', lines(again)[3])
      assert.is_truthy(vim.api.nvim_buf_get_name(again):find('agent://' .. session.key, 1, true))
    end)

    it('shows the session state, context use and cost in the winbar', function()
      transcript.open(session)
      session:emit({ kind = 'usage', used = 250, size = 1000, cost = 1.5 })
      vim.wait(1000, function()
        return vim.wo.winbar:find('ctx', 1, true) ~= nil
      end)

      assert.is_truthy(vim.wo.winbar:find('○ idle', 1, true))
      assert.is_truthy(vim.wo.winbar:find('ctx 25%%', 1, true))
      assert.is_truthy(vim.wo.winbar:find('$1.50', 1, true))
    end)

    it('dismisses just the queued message under the cursor with dd', function()
      session:transition('running')
      session:emit(events.prompt('working'))
      session:submit('first')
      session:submit('second\ncontinued')
      session:submit('third')
      local buf = transcript.open(session)
      local row
      for i, line in ipairs(lines(buf)) do
        if line == '> continued' then row = i end
      end
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.api.nvim_feedkeys('dd', 'x', false)
      eq(3, #session:queued())
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      vim.api.nvim_feedkeys('dd', 'x', false)
      eq({ 'first', 'third' }, session:queued())
      eq(true, session:running())
      assert.is_true(vim.wait(500, function()
        return not vim.tbl_contains(lines(buf), '> continued')
      end))
      session:transition('idle')
    end)

    it('opens the file a reply names in a new tab on <CR>, and jumps between turns', function()
      local dir = vim.fn.tempname()

      vim.fn.mkdir(dir, 'p')
      vim.fn.writefile({ 'a', 'b', 'c' }, dir .. '/x.lua')
      session.dir = dir
      session:emit(events.prompt('first'))
      session:emit({ kind = 'message', text = 'see `x.lua:2`' })
      session:emit(events.stop('end_turn'))
      session:emit(events.prompt('second'))

      local buf = transcript.open(session)
      local row

      for i, line in ipairs(lines(buf)) do
        if line == 'see `x.lua:2`' then row = i end
      end

      vim.api.nvim_win_set_cursor(0, { row, 6 })
      vim.api.nvim_feedkeys(vim.keycode('<CR>'), 'x', false)

      eq(vim.uv.fs_realpath(dir .. '/x.lua'), vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0)))
      eq(2, vim.api.nvim_win_get_cursor(0)[1])

      vim.cmd('bwipeout')
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.api.nvim_feedkeys(']]', 'x', false)
      eq('> first', vim.api.nvim_get_current_line())
      vim.api.nvim_feedkeys(']]', 'x', false)
      eq('> second', vim.api.nvim_get_current_line())
      vim.api.nvim_feedkeys('[[', 'x', false)
      eq('> first', vim.api.nvim_get_current_line())
      vim.fn.delete(dir, 'rf')
    end)

    it('folds long output closed, and keeps the fold in place when the whole buffer is rewritten', function()
      local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 20)), '\n')
      local buf = transcript.open(session)

      session:emit({ kind = 'tool_call', id = 't1', name = 'Grep', category = 'search', diffs = {} })
      session:emit({ kind = 'tool_update', id = 't1', status = 'completed', output = output, diffs = {} })

      local function fold_start()
        vim.wait(1000, function()
          return #lines(buf) > 20
        end)

        for i, line in ipairs(lines(buf)) do
          if vim.fn.foldclosed(i) == i then return line end
        end
      end

      eq(tostring(blocks_preview + 1), fold_start())

      session.title = 'Renamed'
      session:emit({ kind = 'title', title = 'Renamed' })
      vim.wait(1000, function()
        return lines(buf)[1] == '# Renamed'
      end)

      eq(tostring(blocks_preview + 1), fold_start())
    end)

    it('animates a running turn without errors, and clears the working line when it ends', function()
      local errors = {}
      local notify = vim.notify

      vim.notify = function(msg)
        errors[#errors + 1] = msg
      end

      local buf = transcript.open(session)
      local Document = require('agent_ui.transcript.view.Document')
      local function status()
        return #vim.api.nvim_buf_get_extmarks(buf, Document.STATUS_NAMESPACE, 0, -1, {})
      end

      session.state = 'running'
      session:emit(events.prompt('go'))
      session:emit({ kind = 'tool_call', id = 't1', name = 'Bash', status = 'pending', diffs = {} })

      local ok, err = pcall(vim.wait, require('ui.clock').STEP_MS * 4, function()
        return false
      end)

      eq(true, ok, err)
      eq(1, status())

      session.state = 'idle'
      session:emit(events.stop('end_turn'))
      vim.wait(require('ui.clock').STEP_MS * 3, function()
        return status() == 0
      end)

      vim.notify = notify
      eq(0, status())
      eq({}, errors)
    end)

    it('yanks the code block under the cursor without its fences, or else the whole block', function()
      session:emit(events.prompt('show me'))
      session:emit({ kind = 'message', text = 'Here:\n\n```lua\nlocal x = 1\nreturn x\n```\n\nDone.' })
      session:emit(events.stop('end_turn'))

      local buf = transcript.open(session)
      local rows = {}

      for i, line in ipairs(lines(buf)) do
        rows[line] = i
      end

      vim.api.nvim_win_set_cursor(0, { rows['return x'], 0 })
      vim.api.nvim_feedkeys('gy', 'x', false)
      eq({ 'local x = 1', 'return x' }, vim.fn.getreg('"', 1, true))
      eq('V', vim.fn.getregtype('"'))

      local yanked = transcript.view(buf):yank('a')
      local text, kind = yanked and yanked.text, yanked and yanked.kind
      eq({ 'local x = 1', 'return x' }, text)
      eq('code block', kind)

      vim.api.nvim_win_set_cursor(0, { rows['Done.'], 0 })
      local second_yank = transcript.view(buf):yank('a')
      text, kind = second_yank and second_yank.text, second_yank and second_yank.kind
      eq({ 'Here:', '', '```lua', 'local x = 1', 'return x', '```', '', 'Done.' }, text)
      eq('block', kind)

      vim.api.nvim_win_set_cursor(0, { rows['> show me'], 0 })
      local third_yank = transcript.view(buf):yank('a')
      text, kind = third_yank and third_yank.text, third_yank and third_yank.kind
      eq({ 'show me' }, text)
      eq('block', kind)
    end)

    it('shows a link as its label alone, so lines wrap where they look, and opens and yanks it whole', function()
      local dir = vim.fn.tempname()

      vim.fn.mkdir(dir, 'p')
      vim.fn.writefile({ 'one', 'two', 'three' }, dir .. '/a.lua')
      session.dir = dir
      session:emit(events.prompt('where?'))
      session:emit({ kind = 'message', text = 'It is at [a.lua:2](nvim://file/a.lua#L2), see `[x](y)`.' })
      session:emit(events.stop('end_turn'))

      local buf = transcript.open(session)
      local row

      for i, line in ipairs(lines(buf)) do
        if line:find('It is at', 1, true) then row = i end
      end

      eq('It is at a.lua:2, see `[x](y)`.', lines(buf)[row])

      vim.api.nvim_win_set_cursor(0, { row, 10 })

      local view = transcript.view(buf)
      local target =
        require('agent_ui.transcript.view.commands').target_at(view, require('core.editor.Window').get_current())

      eq({ vim.fs.normalize(dir .. '/a.lua'), 2 }, { vim.fs.normalize(target.path), target.line })

      local icons = 0

      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, { row - 1, 0 }, { row - 1, -1 }, { details = true })) do
        if mark[4].virt_text and mark[4].virt_text_pos == 'inline' and mark[3] == 9 then icons = icons + 1 end
      end

      eq(1, icons)

      local text = (view:yank('a') or {}).text

      eq('It is at [a.lua:2](nvim://file/a.lua#L2), see `[x](y)`.', text[1])
    end)

    it('shows when the session is also being driven by another program', function()
      local follow = require('agent_ui.follow')

      transcript.open(session)
      follow.start(session)
      session.external = vim.uv.now()
      session:notify({ kind = 'external' })
      vim.wait(500, function()
        return vim.wo.winbar:find('external', 1, true) ~= nil
      end)

      assert.is_truthy(vim.wo.winbar:find('⇄ external', 1, true))
      follow.stop(session)
    end)

    it('tells you a session is waiting for permission only when its transcript is out of sight', function()
      local notifier = require('ui.notifier')
      local original = notifier.notify
      local shown = {}

      notifier.notify = function(message, level, opts)
        shown[#shown + 1] = { message = message, level = level, opts = opts }
      end

      local async = require('agent_ui.async')
      local gate = async.Future.new()
      local saved_approve = session.approve
      session.approve = function()
        return gate
      end

      local buf = transcript.open(session)

      session.permissions:request({ tool = 'Edit', id = 't1', title = 'Edit a.lua' })
      transcript.announce_waiting(session, buf)
      eq({}, shown)

      vim.cmd('enew')
      transcript.announce_waiting(session, buf)

      notifier.notify = original
      session.approve = saved_approve
      session.permissions:dismiss_all()
      eq(1, #shown)
      eq('warn', shown[1].level)
      eq('Agent', shown[1].opts.title)
      eq(session.key .. ': waiting for permission: Edit a.lua', shown[1].message)
    end)

    it('shows the mode and model in the winbar, and cycles the mode with <S-Tab>', function()
      local buf = transcript.open(session)
      local cycled = 0

      session:configure(acp_config.options({
        { id = 'mode', category = 'mode', currentValue = 'plan', options = { { value = 'plan', name = 'Plan' } } },
        { id = 'model', category = 'model', currentValue = 'opus', options = { { value = 'opus', name = 'Opus' } } },
      }))
      session.cycle_mode = function()
        cycled = cycled + 1
      end
      vim.wait(500, function()
        return vim.wo.winbar:find('Plan', 1, true) ~= nil
      end)

      assert.is_truthy(vim.wo.winbar:find('[Plan]', 1, true))
      assert.is_truthy(vim.wo.winbar:find('Opus', 1, true))

      vim.api.nvim_set_current_buf(buf)
      vim.api.nvim_feedkeys(vim.keycode('<S-Tab>'), 'x', false)
      eq(1, cycled)
    end)

    it('picks the model with gm, or says the agent offers none', function()
      local buf = transcript.open(session)
      local set = {}
      local original = vim.ui.select

      session:configure(acp_config.options({
        {
          id = 'model',
          category = 'model',
          currentValue = 'opus',
          options = {
            { value = 'opus', name = 'Opus' },
            { value = 'sonnet', name = 'Sonnet' },
          },
        },
      }))
      session.set_option = function(_, id, value)
        set[#set + 1] = { id, value }
      end

      vim.ui.select = function(items, _, on_choice)
        on_choice(items[2])
      end

      vim.api.nvim_set_current_buf(buf)
      vim.api.nvim_feedkeys(vim.keycode('gm'), 'x', false)

      vim.wait(500, function()
        return #set == 1
      end)

      eq({ { 'model', 'sonnet' } }, set)

      vim.ui.select = original
    end)

    describe('asking for permission in the transcript', function()
      local permissions = require('agent_ui.permissions')
      local Document = require('agent_ui.transcript.view.Document')
      local async = require('agent_ui.async')
      local prompt_id, agent

      local function asking_session()
        agent = fake_agent.new({
          ['session/prompt'] = function(message)
            prompt_id = message.id
            return { fake_agent.permission('s1', 'Edit') }
          end,
          reply = function(message)
            if message.id ~= 'perm-1' then return {} end
            return { jsonrpc.result(prompt_id, { stopReason = 'end_turn' }) }
          end,
        })

        return Session({
          key = 'hp' .. math.random(1e6),
          id = 's1',
          connection = Connection(agent),
          approve = permissions.new({ ask = transcript.ask }),
        }):attach()
      end

      local function status_text(buf)
        local out = {}

        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, Document.STATUS_NAMESPACE, 0, -1, { details = true })) do
          for _, line in ipairs(mark[4].virt_lines or {}) do
            for _, chunk in ipairs(line) do
              out[#out + 1] = chunk[1]
            end
            out[#out + 1] = '\n'
          end
        end

        return table.concat(out)
      end

      it('asks under the transcript with the agent\'s own options, and sends the one picked by number', function()
        local asked = asking_session()
        local buf = transcript.open(asked)
        local task = asked:prompt('edit it')

        vim.wait(1000, function()
          return status_text(buf):find('Allow Edit', 1, true) ~= nil
        end)

        local shown = status_text(buf)

        assert.is_truthy(shown:find('Allow Edit?', 1, true))
        for _, choice in ipairs({ '1 Allow', '2 Always allow', '3 Reject', '<C-c> interrupt' }) do
          assert.is_truthy(shown:find('▎  ' .. choice, 1, true))
        end

        vim.api.nvim_set_current_buf(buf)
        vim.api.nvim_feedkeys('2', 'x', false)
        vim.wait(1000, function()
          return task.done
        end)

        local reply = agent:find(function(message)
          return message.id == 'perm-1' and message.result ~= nil
        end)

        eq('always', reply.result.outcome.optionId)
        eq({ kind = 'permission', tool = 'Edit', allowed = true, id = 't1' }, asked.history[2])
        eq({}, transcript.asks_of(asked))
      end)

      it('sends the exact option picked when the agent offers several of one kind', function()
        local asked = asking_session()
        local buf = transcript.open(asked)

        agent:push(jsonrpc.request('perm-plan', 'session/request_permission', {
          sessionId = 's1',
          toolCall = {
            toolCallId = 't9',
            title = 'Ready to code?',
            _meta = { claudeCode = { toolName = 'ExitPlanMode' } },
          },
          options = {
            { optionId = 'clearAuto', kind = 'allow_always', name = 'Yes, clear context and use auto mode' },
            { optionId = 'bypassPermissions', kind = 'allow_always', name = 'Yes, and bypass permissions' },
            { optionId = 'acceptEdits', kind = 'allow_always', name = 'Yes, auto-accept edits' },
            { optionId = 'default', kind = 'allow_once', name = 'Yes, manually approve edits' },
            { optionId = 'plan', kind = 'reject_once', name = 'No, keep planning' },
          },
        }))

        vim.wait(1000, function()
          return status_text(buf):find('3 Yes, auto-accept edits', 1, true) ~= nil
        end)
        vim.api.nvim_set_current_buf(buf)
        vim.api.nvim_feedkeys('3', 'x', false)
        vim.wait(1000, function()
          return agent:selected('perm-plan') ~= nil
        end)

        eq('acceptEdits', agent:selected('perm-plan'))
      end)

      it('asks again for a tool whose always the agent keeps, rather than allowing all its uses', function()
        local asked = asking_session()
        local buf = transcript.open(asked)

        local function bash(id, command)
          agent:push(jsonrpc.request(id, 'session/request_permission', {
            sessionId = 's1',
            toolCall = {
              toolCallId = id,
              title = command,
              rawInput = { command = command },
              _meta = { claudeCode = { toolName = 'Bash' } },
            },
            options = {
              { optionId = 'allow', kind = 'allow_once', name = 'Yes' },
              { optionId = 'always', kind = 'allow_always', name = 'Yes, and don\'t ask again for ' .. command },
              { optionId = 'reject', kind = 'reject_once', name = 'No' },
            },
          }))
        end

        bash('perm-a', 'npm test')
        vim.wait(1000, function()
          return status_text(buf):find('Allow Bash', 1, true) ~= nil
        end)
        vim.api.nvim_set_current_buf(buf)
        vim.api.nvim_feedkeys('2', 'x', false)
        vim.wait(1000, function()
          return agent:selected('perm-a') ~= nil
        end)

        bash('perm-b', 'rm -rf build')
        vim.wait(200, function()
          return agent:selected('perm-b') ~= nil
        end)

        eq('always', agent:selected('perm-a'))
        assert.is_nil(agent:selected('perm-b'))
        eq(1, #transcript.asks_of(asked))
      end)

      it('lets 1, 2 and 3 be counts when nothing is being asked', function()
        transcript.open(session)

        eq('2', vim.fn.maparg('2', 'n', false, true).callback())
      end)

      it('closes the question when the turn is interrupted', function()
        local asked = asking_session()
        local buf = transcript.open(asked)

        asked:prompt('edit it')
        vim.wait(1000, function()
          return #transcript.asks_of(asked) == 1
        end)
        asked:cancel()
        vim.wait(500, function()
          return not status_text(buf):find('Allow Edit', 1, true)
        end)

        eq({}, transcript.asks_of(asked))
        assert.is_falsy(status_text(buf):find('Allow Edit', 1, true))
      end)

      it('opens the transcript in the background when a session without one asks', function()
        local asked = asking_session()

        transcript.ask({ session = asked, tool = 'Bash', params = {} })
        vim.wait(500, function()
          return transcript.buffer_of(asked) ~= nil
        end)

        assert.is_truthy(transcript.buffer_of(asked))
        assert.is_truthy(require('agent_ui.composer').winbar(asked):find('answer in the transcript', 1, true))
        transcript.asks_of(asked)[1].future:set_result('reject_once')
        async.drain()
      end)

      describe('a question from the agent', function()
        local composer = require('agent_ui.composer')
        local console = require('core.console')

        local function questioning_session(params, opts)
          opts = opts or {}
          agent = fake_agent.new({
            ['session/prompt'] = function(message)
              prompt_id = message.id
              return { fake_agent.elicitation('s1', params) }
            end,
            reply = function(message)
              if message.id ~= 'ask-1' then return {} end
              return { jsonrpc.result(prompt_id, { stopReason = 'end_turn' }) }
            end,
          })

          return Session({
            key = 'he' .. math.random(1e6),
            id = 's1',
            connection = Connection(agent),
            approve = permissions.new({ ask = transcript.ask }),
            elicit = opts.elicit or transcript.elicit,
          }):attach()
        end

        local function press(buf, keys)
          vim.api.nvim_set_current_buf(buf)
          vim.api.nvim_feedkeys(keys, 'x', false)
        end

        local function asked_in(buf, text)
          vim.wait(1000, function()
            return status_text(buf):find(text, 1, true) ~= nil
          end)

          return status_text(buf)
        end

        local function answered()
          vim.wait(1000, function()
            return agent:reply_to('ask-1') ~= nil
          end)

          return agent:reply_to('ask-1')
        end

        local function written(buf, text)
          vim.wait(1000, function()
            return table.concat(lines(buf), '\n'):find(text, 1, true) ~= nil
          end)

          return table.concat(lines(buf), '\n'):find(text, 1, true) ~= nil
        end

        after_each(function()
          composer.close(true)
        end)

        it('asks under the transcript and sends the option picked by number', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)
          local task = asked:prompt('pick a database')
          local shown = asked_in(buf, 'Which database?')

          assert.is_truthy(shown:find('1 Postgres  relational', 1, true))
          assert.is_truthy(shown:find('3 Other…', 1, true))
          assert.is_truthy(shown:find('0 decline', 1, true))

          press(buf, '1')

          eq({ action = 'accept', content = { question_0 = 'Postgres' } }, answered().result)
          vim.wait(1000, function()
            return task.done
          end)
          eq({}, transcript.asks_of(asked))
          assert.is_true(written(buf, 'answered: Which database? Database → Postgres'))
        end)

        it('takes a written answer from the composer, keeping the draft already there', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)

          composer.open(asked, { display = require('agent_ui.ui.display') })
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'my unsent draft' })
          composer.close()

          asked:prompt('pick a database')
          asked_in(buf, 'Which database?')
          press(buf, '3')

          vim.wait(1000, function()
            return composer.is_open()
          end)

          assert.is_true(composer.is_open())
          eq({ '' }, composer.view(asked):lines())
          assert.is_truthy(composer.winbar():find('answering: Other', 1, true))
          assert.is_truthy(asked_in(buf, 'write Other in the composer'):find('write Other', 1, true))

          vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'MySQL 8' })
          composer.send()

          eq({ action = 'accept', content = { question_0_custom = 'MySQL 8' } }, answered().result)
          assert.is_false(composer.is_open())

          composer.open(asked, { display = require('agent_ui.ui.display') })
          eq({ 'my unsent draft' }, composer.view(asked):lines())
        end)

        it('keeps the composer open and says why when a written answer does not fit', function()
          local asked = questioning_session({
            mode = 'form',
            message = 'How many?',
            requestedSchema = { properties = { n = { type = 'integer', maximum = 5 } }, required = { 'n' } },
          })
          local buf = transcript.open(asked)
          local warned = {}
          local original = console.notify

          console.notify = function(message)
            warned[#warned + 1] = message
          end

          asked:prompt('count')
          asked_in(buf, 'How many?')
          press(buf, '1')
          vim.wait(1000, function()
            return composer.is_open()
          end)
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { '9' })
          composer.send()
          console.notify = original

          assert.is_true(composer.is_open())
          eq('Agent: write at most 5', warned[1])
          assert.is_nil(agent:reply_to('ask-1'))

          vim.api.nvim_buf_set_lines(0, 0, -1, false, { '4' })
          composer.send()

          eq({ action = 'accept', content = { n = 4 } }, answered().result)
        end)

        it('goes back to the choices when the composer is closed without an answer', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)

          asked:prompt('pick a database')
          asked_in(buf, 'Which database?')
          press(buf, '3')
          vim.wait(1000, function()
            return composer.is_open()
          end)
          composer.close()

          assert.is_truthy(asked_in(buf, '1 Postgres'):find('1 Postgres', 1, true))
          press(buf, '2')
          eq({ action = 'accept', content = { question_0 = 'Redis' } }, answered().result)
        end)

        it('declines on 0', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)

          asked:prompt('pick a database')
          asked_in(buf, 'Which database?')
          press(buf, '0')

          eq({ action = 'decline' }, answered().result)
          assert.is_true(written(buf, 'declined: Which database?'))
        end)

        it('lets 0 move to the start of the line when nothing is asked', function()
          transcript.open(session)

          eq('0', vim.fn.maparg('0', 'n', false, true).callback())
        end)

        it('cancels the question when the turn is interrupted', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)

          asked:prompt('pick a database')
          asked_in(buf, 'Which database?')
          asked:cancel()

          eq({ action = 'cancel' }, agent:reply_to('ask-1').result)
          vim.wait(1500, function()
            return not status_text(buf):find('Which database?', 1, true)
          end)
          assert.is_falsy(status_text(buf):find('Which database?', 1, true))
        end)

        it('closes the question when the agent withdraws it', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)

          asked:prompt('pick a database')
          asked_in(buf, 'Which database?')
          agent:push(jsonrpc.notification('$/cancel_request', { requestId = 'ask-1' }))

          eq({ action = 'cancel' }, agent:reply_to('ask-1').result)
          eq({}, transcript.asks_of(asked))
        end)

        it('opens a sign-in link that arrives while idle, and notes when it is done', function()
          local asked = questioning_session()
          local opened
          local original = console.open_url

          console.open_url = function(url)
            opened = url
          end

          agent:push(fake_agent.url_elicitation('s1'))

          vim.wait(1000, function()
            return transcript.buffer_of(asked) ~= nil
          end)

          local buf = transcript.buffer_of(asked)

          assert.is_truthy(
            asked_in(buf, 'Authenticate with MCP server linear'):find('https://example.com/oauth', 1, true)
          )
          press(buf, '1')

          local reply = answered()

          console.open_url = original

          eq('https://example.com/oauth', opened)
          eq('accept', reply.result.action)

          agent:push(jsonrpc.notification('elicitation/complete', { elicitationId = 'mcp-oauth-1' }))

          assert.is_true(written(buf, 'opened: Authenticate with MCP server linear'))
          assert.is_true(written(buf, 'done: Authenticate with MCP server linear'))
        end)

        it('answers questions and permissions in the order they came', function()
          local asked = questioning_session()
          local buf = transcript.open(asked)

          agent:push(fake_agent.permission('s1', 'Edit'))
          agent:push(fake_agent.elicitation('s1'))
          assert.is_truthy(asked_in(buf, 'Allow Edit'):find('Allow Edit', 1, true))

          press(buf, '1')
          assert.is_truthy(asked_in(buf, 'Which database?'):find('Which database?', 1, true))
          press(buf, '2')

          eq({ action = 'accept', content = { question_0 = 'Redis' } }, answered().result)
          eq('allow', agent:selected())
        end)
      end)
    end)
  end)

  describe('activate on a tool head', function()
    it('opens and closes the tool\'s folded output, also inside a sub-agent', function()
      vim.cmd('enew!')

      local session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(fake_agent.new()) })
      local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 12)), '\n')

      session:emit(events.prompt('go'))
      session:emit({ kind = 'tool_call', id = 'task', name = 'Task', category = 'other', diffs = {} })
      session:emit({
        kind = 'tool_call',
        id = 'kid',
        parent = 'task',
        name = 'Bash',
        category = 'execute',
        input = { command = 'ls' },
        diffs = {},
      })
      session:emit({
        kind = 'tool_update',
        id = 'kid',
        parent = 'task',
        status = 'completed',
        output = output,
        diffs = {},
      })
      session:emit({ kind = 'tool_update', id = 'task', status = 'completed', diffs = {} })

      transcript.open(session)
      vim.cmd('redraw')

      local rows = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      local head

      for i, line in ipairs(rows) do
        if line:find('-> Bash', 1, true) then head = i end
      end

      local function closed()
        local n = 0

        for i = head, #rows do
          if vim.fn.foldclosed(i) ~= -1 then n = n + 1 end
        end

        return n
      end

      local function press()
        vim.api.nvim_win_set_cursor(0, { head, 0 })
        transcript.view():activate()
      end

      assert.is_true(closed() > 0)
      press()
      press()
      eq(0, closed())
      press()
      assert.is_true(closed() > 0)
    end)

    it('fades the rows of an output fold it opens', function()
      vim.cmd('enew!')

      local session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(fake_agent.new()) })
      local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 12)), '\n')

      session:emit(events.prompt('go'))
      session:emit({
        kind = 'tool_call',
        id = 'a',
        name = 'Bash',
        category = 'execute',
        input = { command = 'ls' },
        diffs = {},
      })
      session:emit({ kind = 'tool_update', id = 'a', status = 'completed', output = output, diffs = {} })
      transcript.open(session)
      vim.cmd('redraw')

      local view = transcript.view()
      local head

      for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
        if line:find('-> Bash', 1, true) then head = i end
      end

      vim.api.nvim_win_set_cursor(0, { head, 0 })
      view:activate()

      eq(1, #view.effects.fade.chunks)
      eq(false, view.animator:count() == 0)
    end)
  end)

  describe('foldtext', function()
    local Fold = require('core.editor.Fold')
    local original

    before_each(function()
      original = Fold.range
      vim.cmd('enew!')
    end)

    after_each(function()
      Fold.range = original
    end)

    local function text()
      return table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
      end, transcript.foldtext()))
    end

    it(
      'counts tools when a fold hides only grouped tools, and lines otherwise, closing the tree when it takes its end',
      function()
        local session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(fake_agent.new()) })

        session:emit(events.prompt('look'))

        for _, id in ipairs({ 'a', 'b' }) do
          session:emit({ kind = 'tool_call', id = id, name = 'Read', category = 'read', diffs = {} })
          session:emit({ kind = 'tool_update', id = id, status = 'completed', output = 'x', diffs = {} })
        end

        transcript.open(session)

        local blocks = transcript.view().document.blocks
        local header

        for _, block in ipairs(blocks) do
          if block.grouped then header = block end
        end

        local last = blocks[header.index + 2]

        Fold.range = function()
          return { first = header.finish + 1, last = last.finish }
        end
        eq(require('agent_ui.transcript.theme').BRANCH_END .. '⋯ 2 tools', text())

        Fold.range = function()
          return { first = 1, last = 3 }
        end
        eq('  ⋯ 3 more lines · "# untitled"', text())
      end
    )

    it('sums up a folded sub-agent by its tools and replies', function()
      local session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(fake_agent.new()) })

      session:emit(events.prompt('delegate'))
      session:emit({ kind = 'tool_call', id = 'A', name = 'Agent', diffs = {} })
      session:emit({ kind = 'tool_call', id = 'r', name = 'Bash', parent = 'A', diffs = {} })
      session:emit({ kind = 'message', text = 'found it', parent = 'A' })
      transcript.open(session)

      local blocks = transcript.view().document.blocks
      local agent

      for _, block in ipairs(blocks) do
        if block.id == 'A' then agent = block end
      end

      Fold.range = function()
        return { first = agent.finish + 1, last = blocks[agent.index + 2].finish }
      end
      eq(require('agent_ui.transcript.theme').GUTTER .. '⋯ 1 tool · 1 reply', text())
    end)
  end)

  describe('code blocks', function()
    local session, agent, src, buf

    local function row_of(text)
      for i, line in ipairs(lines(buf)) do
        if line == text then return i end
      end
    end

    before_each(function()
      vim.cmd('silent! tabonly!')
      vim.cmd('silent! only!')
      vim.cmd('enew!')
      src = vim.api.nvim_get_current_buf()
      vim.api.nvim_buf_set_name(src, vim.fn.tempname() .. '.lua')
      vim.api.nvim_buf_set_lines(src, 0, -1, false, { 'a', 'b', 'c' })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })

      agent = fake_agent.new()
      session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(agent) })
      session:emit(events.prompt('show me'))
      session:emit({
        kind = 'message',
        text = 'First:\n```lua\nlocal one = 1\n```\nSecond:\n```lua\nlocal two = 2\nreturn two\n```',
      })
      session:emit(events.stop('end_turn'))
      buf = transcript.open(session, { source_win = vim.api.nvim_get_current_win(), source_buf = src })
    end)

    it('yanks a block\'s body with ib and the whole block with ab', function()
      vim.api.nvim_win_set_cursor(0, { row_of('local two = 2'), 0 })
      vim.api.nvim_feedkeys('yib', 'x', false)
      eq({ 'local two = 2', 'return two' }, vim.fn.getreg('"', 1, true))

      vim.api.nvim_feedkeys('yab', 'x', false)
      eq({ '```lua', 'local two = 2', 'return two', '```' }, vim.fn.getreg('"', 1, true))
    end)

    it('jumps between blocks, with a count', function()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      vim.api.nvim_feedkeys('2]b', 'x', false)
      eq(row_of('local two = 2'), vim.api.nvim_win_get_cursor(0)[1])

      vim.api.nvim_feedkeys('[b', 'x', false)
      eq(row_of('local one = 1'), vim.api.nvim_win_get_cursor(0)[1])
    end)

    it('inserts a block below the cursor in your code as one undo step', function()
      vim.api.nvim_win_set_cursor(0, { row_of('local two = 2'), 0 })
      vim.api.nvim_feedkeys('gi', 'x', false)

      eq({ 'a', 'b', 'local two = 2', 'return two', 'c' }, vim.api.nvim_buf_get_lines(src, 0, -1, false))

      vim.api.nvim_buf_call(src, function()
        vim.cmd('silent undo')
      end)

      eq({ 'a', 'b', 'c' }, vim.api.nvim_buf_get_lines(src, 0, -1, false))
    end)

    it('asks the agent to apply a block to your code, sending the block along', function()
      vim.api.nvim_win_set_cursor(0, { row_of('local one = 1'), 0 })
      vim.api.nvim_feedkeys('ga', 'x', false)
      vim.wait(1000, function()
        return agent:find(function(message)
          return message.method == 'session/prompt'
        end) ~= nil
      end)

      local sent = agent:find(function(message)
        return message.method == 'session/prompt'
      end).params.prompt
      local text = table.concat(
        vim.tbl_map(function(block)
          return block.text or ''
        end, sent),
        '\n'
      )

      assert.is_truthy(text:find('Apply the attached code block to', 1, true))
      assert.is_truthy(text:find('```lua\nlocal one = 1\n```', 1, true))
    end)
  end)

  describe('fork', function()
    it('forks from the reply under the cursor, or from the reply before a prompt', function()
      vim.cmd('enew!')

      local session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(fake_agent.new()) })

      session:emit(events.prompt('one'))
      session:emit({ kind = 'message', text = 'first', message_id = 'm1' })
      session:emit(events.prompt('two'))
      session:emit({ kind = 'message', text = 'second', message_id = 'm2' })
      transcript.open(session)

      local view = transcript.view()
      local blocks = view.document.blocks

      eq('m2', view:fork_point(blocks[5].start))
      eq('m1', view:fork_point(blocks[4].start))
      assert.is_nil(view:fork_point(blocks[2].start))
      eq({ false, 'this agent cannot fork sessions' }, { transcript.view():fork() })
    end)
  end)

  describe('vgit views', function()
    local path, session, vgit, shown, saved_show

    before_each(function()
      vim.cmd('silent! tabonly!')
      vim.cmd('enew!')
      vgit = require('agent_ui.vgit')
      saved_show = vgit.show
      shown = nil
      vgit.show = function(files)
        shown = files
        return true
      end
      path = vim.fn.tempname() .. '.lua'
      vim.fn.writefile({ 'local z = 2' }, path)
      session = Session({ key = 'h' .. math.random(1e6), id = 's1', connection = Connection(fake_agent.new()) })
      session:emit(events.prompt('edit'))
      session:emit({
        kind = 'tool_call',
        id = 't1',
        name = 'Edit',
        category = 'edit',
        status = 'completed',
        locations = { { path = path } },
        diffs = { { path = path, old = 'local y = 2', new = 'local z = 2' } },
      })
      transcript.open(session)

      for _, block in ipairs(transcript.view().document.blocks) do
        if block.kind == 'diff' then vim.api.nvim_win_set_cursor(0, { block.start + 3, 0 }) end
      end
    end)

    after_each(function()
      vgit.show = saved_show
      pcall(vim.api.nvim_del_user_command, 'VGit')
      os.remove(path)
    end)

    it('opens the edit under the cursor, as the whole file before and after', function()
      assert.is_true(require('agent_ui.transcript.view.edits').show_edit(transcript.view()))
      eq({ { filename = path, old_lines = { 'local y = 2' }, new_lines = { 'local z = 2' } } }, shown)

      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      eq({ false, 'no edit here' }, { require('agent_ui.transcript.view.edits').show_edit(transcript.view()) })
    end)

    it('opens every file the session changed, from before its first edit to now', function()
      assert.is_true(require('agent_ui.transcript.view.edits').show_changes(transcript.view()))
      eq({ { filename = path, old_lines = { 'local y = 2' }, new_lines = { 'local z = 2' } } }, shown)

      vim.fn.writefile({ 'local y = 2' }, path)
      eq(
        { false, 'this session has not changed any file' },
        { require('agent_ui.transcript.view.edits').show_changes(transcript.view()) }
      )
    end)

    it('hands the file under the cursor to :VGit diff for its git diff', function()
      local ran

      vim.api.nvim_create_user_command('VGit', function(args)
        ran = args.fargs
      end, { nargs = '*' })

      assert.is_true(transcript.view():git_diff())
      eq({ 'diff', '--', path }, ran)
    end)

    it('says why when there is no file or no vgit', function()
      eq({ false, 'vgit is not available' }, { transcript.view():git_diff() })

      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      eq({ false, 'no file here' }, { transcript.view():git_diff() })
    end)

    it('yanks an edit as a patch', function()
      local yanked = transcript.view():yank()
      local text, kind = yanked and yanked.text, yanked and yanked.kind

      eq({ '--- ' .. path, '+++ ' .. path, '@@ -1 +1 @@', '-local y = 2', '+local z = 2' }, text)
      eq('patch', kind)
    end)
  end)
end)
