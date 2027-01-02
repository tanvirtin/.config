local object = require('core.utils.object')
local EditLog = require('agent_ui.edits.EditLog')
local blocks = require('agent_ui.transcript.model.BlockBuilder')
local events = require('agent_ui.servers.acp.updates')

local Block = blocks.Block

local eq = assert.are.same

local function kinds(list)
  return vim.tbl_map(function(block)
    return block.kind
  end, list)
end

describe('agent_ui.transcript.model.BlockBuilder:', function()
  it('streams consecutive text into one block, even across events it does not show', function()
    local list = blocks.build({
      { kind = 'message', text = 'Look' },
      { kind = 'usage', used = 1, size = 2 },
      { kind = 'message', text = 'ing' },
    })

    eq({ Block.KIND.title, Block.KIND.message }, kinds(list))
    eq({ 'Looking' }, list[2].lines)
  end)

  it('draws a local note as a note block with its label and text', function()
    local list = blocks.build({
      events.prompt('go'),
      events.note('restarting', 'agent exited with code 1; restarting'),
    })

    eq({ Block.KIND.title, Block.KIND.prompt, Block.KIND.note }, kinds(list))
    eq({ 'restarting: agent exited with code 1; restarting' }, list[3].lines)
    eq('restarting', list[3].label)
  end)

  it('frames each artifact once: a tool with output, or a tool line with the diffs attached under it', function()
    local list = blocks.frame({
      Block.make(Block.KIND.message, { 'text' }),
      Block.make(Block.KIND.tool, { '-> Bash ls', '```output', 'a', '```' }),
      Block.make(Block.KIND.message, { 'text' }),
      Block.make(Block.KIND.tool, { '-> Edit a.lua' }),
      Block.make(Block.KIND.diff, { '```edit', '--- a.lua', 'x', '```' }, { attached = true }),
      Block.make(Block.KIND.diff, { '```edit', '--- b.lua', 'y', '```' }, { attached = true }),
      Block.make(Block.KIND.tool, { '-> Read a.lua' }),
      Block.make(Block.KIND.diff, { '```edit', '--- c.lua', 'z', '```' }),
    })

    eq(
      {
        { nil, nil },
        { true, true },
        { nil, nil },
        { true, nil },
        { nil, nil },
        { nil, true },
        { nil, nil },
        { true, true },
      },
      vim.tbl_map(function(block)
        return { block.frame_top, block.frame_bottom }
      end, list)
    )
  end)

  it('rules only the first of a run of artifacts', function()
    local list = blocks.frame({
      Block.make(Block.KIND.message, { 'text' }),
      Block.make(Block.KIND.tool, { '-> Bash ls', '```output', 'a', '```' }),
      Block.make(Block.KIND.tool, { '-> Bash pwd', '```output', 'b', '```' }),
      Block.make(Block.KIND.tool, { '-> Edit a.lua' }),
      Block.make(Block.KIND.diff, { '```edit', '--- a.lua', 'x', '```' }, { attached = true }),
    })

    eq(
      { { nil, nil }, { true, true }, { nil, true }, { nil, nil }, { nil, true } },
      vim.tbl_map(function(block)
        return { block.frame_top, block.frame_bottom }
      end, list)
    )
  end)

  it('totals a turn\'s edits on its stop', function()
    local list = blocks.build({
      events.prompt('go'),
      {
        kind = 'tool_call',
        id = 't1',
        name = 'Edit',
        diffs = { { path = '/a.lua', old = 'a\nb\n', new = 'a\nc\nd\n' } },
      },
      { kind = 'tool_call', id = 't2', name = 'Edit', diffs = { { path = '/a.lua', old = 'x\n', new = 'y\n' } } },
      { kind = 'tool_call', id = 't3', name = 'Edit', diffs = { { path = '/b.lua', old = '', new = 'z\n' } } },
      events.stop('end_turn'),
    }, nil, { times = { 0, 1, 2, 3, 5000 } })
    local stop = list[#list]

    eq({ 4, 2, 2, 5000 }, { stop.added, stop.removed, stop.files, stop.finished })
  end)

  it('shows thoughts as a callout', function()
    local list = blocks.build({ { kind = 'thought', text = 'first\n\nsecond' } })

    eq({ '> [!thought]', '> first', '>', '> second' }, list[2].lines)
  end)

  it('shows only the latest plan of a turn', function()
    local list = blocks.build({
      events.prompt('go'),
      { kind = 'plan', entries = { { content = 'a', status = Block.STATUS.pending } } },
      { kind = 'message', text = 'working' },
      { kind = 'plan', entries = { { content = 'a', status = Block.STATUS.completed } } },
      events.prompt('again'),
      { kind = 'plan', entries = { { content = 'b' } } },
    })

    eq({
      Block.KIND.title,
      Block.KIND.prompt,
      Block.KIND.message,
      Block.KIND.plan,
      Block.KIND.prompt,
      Block.KIND.plan,
    }, kinds(list))
    eq({ 'plan', '- [x] a' }, list[4].lines)
    eq({ Block.STATUS.completed }, list[4].statuses)
  end)

  it('puts a refusal on its tool, keeps a cancel quiet, and notes a refusal with no tool', function()
    local list = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 'a', name = 'Edit', diffs = {} },
      events.permission('Edit', false, { id = 'a' }),
      { kind = 'tool_call', id = 'b', name = 'Bash', diffs = {} },
      events.permission('Bash', false, { id = 'b', cancelled = true }),
      events.permission('mcp__nvim__lua', false),
    })

    eq({ 'refused', 'cancelled' }, { list[3].denied, list[4].denied })
    eq({ 'refused: nvim:lua' }, list[5].lines)
    eq('refused', list[5].label)
  end)

  it('marks tools a finished turn left unfinished, but not those of the turn still running', function()
    local ended = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 'a', name = 'Bash', status = 'in_progress', diffs = {} },
      events.stop('cancelled'),
    })
    local running = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 'a', name = 'Bash', status = 'in_progress', diffs = {} },
    })
    local idle_hydrated = blocks.build({
      events.new({ kind = 'user', text = 'go' }),
      { kind = 'tool_call', id = 'a', name = 'Bash', status = 'in_progress', diffs = {} },
    }, nil, { running = false, loading = false })
    local still_loading = blocks.build({
      events.new({ kind = 'user', text = 'go' }),
      { kind = 'tool_call', id = 'a', name = 'Bash', status = 'in_progress', diffs = {} },
    }, nil, { running = false, loading = true })

    eq(true, ended[3].interrupted)
    assert.is_nil(running[3].interrupted)
    eq(true, idle_hydrated[3].interrupted)
    assert.is_nil(still_loading[3].interrupted)
  end)

  it('treats a stop without a reason as done, and keeps a failed turn\'s stop', function()
    local list = blocks.build({ events.prompt('go'), events.stop(nil), events.prompt('again'), events.stop('error') })

    eq({ 'end_turn', 'error' }, { list[3].reason, list[5].reason })
  end)

  it('gives a tool block the latest title and status of its call', function()
    local list = blocks.build({
      { kind = 'tool_call', id = 't1', title = 'Read', status = Block.STATUS.pending, diffs = {} },
      { kind = 'tool_update', id = 't1', title = 'Read a.lua', status = Block.STATUS.completed, diffs = {} },
    })

    eq({ '-> Read a.lua' }, list[2].lines)
    eq('t1', list[2].id)
    eq(Block.STATUS.completed, list[2].status)
  end)

  it('closes a fence a finished message left open, so it cannot swallow the next block', function()
    local list = blocks.build({
      { kind = 'message', text = '```lua\nlocal x = 1' },
      events.stop('end_turn'),
    })

    eq({ '```lua', 'local x = 1', '```' }, list[2].lines)
  end)

  it('leaves the fence of a message that is still streaming alone', function()
    local list = blocks.build({ { kind = 'message', text = '```lua\nlocal x = 1' } })

    eq({ '```lua', 'local x = 1' }, list[2].lines)
  end)

  it('records where each block sits in the lines', function()
    local list = blocks.build({ events.prompt('hi'), { kind = 'message', text = 'a\nb' } })
    local lines = blocks.lines(list)

    eq({ '# untitled', '', '> hi', '', 'a', 'b' }, lines)
    eq({ 0, 2 }, { list[1].start, list[1].finish })
    eq({ 2, 4 }, { list[2].start, list[2].finish })
    eq({ 4, 6 }, { list[3].start, list[3].finish })
  end)

  it('labels a tool by its name and main argument', function()
    local list = blocks.build({
      {
        kind = 'tool_call',
        id = 't1',
        name = 'Bash',
        title = 'Terminal',
        input = { command = 'make test' },
        diffs = {},
      },
      { kind = 'tool_call', id = 't2', name = 'mcp__nvim__buffer_read', input = { path = '/repo/a.lua' }, diffs = {} },
    }, nil, { dir = '/repo' })

    eq({ '-> Bash make test' }, list[2].lines)
    eq({ 'Bash', 'make test' }, { list[2].name, list[2].argument })
    eq({ '-> nvim:buffer_read a.lua' }, list[3].lines)
  end)

  it('shows command output in a fence, folded after its preview', function()
    local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 10)), '\n')
    local list = blocks.build({
      { kind = 'tool_call', id = 't1', name = 'Bash', category = 'execute', input = { command = 'seq' }, diffs = {} },
      { kind = 'tool_update', id = 't1', status = Block.STATUS.completed, output = output, diffs = {} },
    })
    local tool = list[2]

    eq('```terminal', tool.lines[2])
    eq('10', tool.lines[12])
    eq('```', tool.lines[13])
    eq({ { 2 + require('agent_ui.settings.transcript'):get('preview_lines'), #tool.lines - 2 } }, tool.folds)
  end)

  it('folds a single output line that would wrap and keeps the full text', function()
    local output = string.rep('x', 60)
    local history = {
      { kind = 'tool_call', id = 't1', name = 'Bash', category = 'execute', input = {}, diffs = {} },
      { kind = 'tool_update', id = 't1', status = Block.STATUS.completed, output = output, diffs = {} },
    }

    local narrow = blocks.build(history, nil, { width = 40 })[2]
    local wide = blocks.build(history, nil, { width = 100 })[2]

    eq({ { 1, #narrow.lines - 1 } }, narrow.folds)
    eq(output, narrow.lines[3])
    eq({}, wide.folds)
  end)

  it('folds a long search result after its preview', function()
    local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 10)), '\n')
    local list = blocks.build({
      { kind = 'tool_call', id = 's', name = 'Grep', category = 'search', input = { pattern = 'x' }, diffs = {} },
      { kind = 'tool_update', id = 's', status = Block.STATUS.completed, output = output, diffs = {} },
    })
    local tool = list[2]

    eq({ { 2 + require('agent_ui.settings.transcript'):get('preview_lines'), #tool.lines - 2 } }, tool.folds)
  end)

  it('leaves reads and agent transcripts without output', function()
    local history = {
      { kind = 'tool_call', id = 't1', name = 'Read', category = 'read', diffs = {} },
      { kind = 'tool_update', id = 't1', status = Block.STATUS.completed, output = 'file text', diffs = {} },
      { kind = 'tool_call', id = 't2', name = 'Bash', category = 'execute', diffs = {} },
      { kind = 'tool_update', id = 't2', status = Block.STATUS.completed, output = 'out', diffs = {} },
    }

    eq(1, #blocks.build(history)[2].lines)
    eq(4, #blocks.build(history)[3].lines)
    eq(1, #blocks.build(history, nil, { outputs = false })[3].lines)
  end)

  it('counts a tool\'s diff lines', function()
    local list = blocks.build({
      {
        kind = 'tool_call',
        id = 't1',
        name = 'Edit',
        diffs = { { path = '/a.lua', old = 'a\nb\n', new = 'a\nc\nd\n' } },
      },
    })

    eq({ 2, 1 }, { list[2].added, list[2].removed })
    eq(Block.KIND.diff, list[3].kind)
  end)

  it('times turns and thoughts, and marks the thought still streaming', function()
    local history = {
      events.prompt('go'),
      { kind = 'thought', text = 'hmm' },
      { kind = 'message', text = 'ok' },
      events.stop('end_turn'),
    }
    local times = { 1000, 2000, 6000, 9000 }
    local list = blocks.build(history, nil, { times = times })

    eq({ 2000, 6000 }, { list[3].started, list[3].finished })
    eq(8000, list[5].duration)
    eq('end_turn', list[5].reason)
    eq(true, blocks.build({ { kind = 'thought', text = 'hmm' } }, nil, { running = true })[2].live)
  end)

  it('marks a tail thought finished while the turn waits for an ask', function()
    eq(
      false,
      blocks.build({ { kind = 'thought', text = 'hmm' } }, nil, { running = true, waiting = { { id = 't' } } })[2].live
    )
    eq(true, blocks.build({ { kind = 'thought', text = 'hmm' } }, nil, { running = true })[2].live)
  end)

  it('leaves a thought unfolded, so its preview can expand it', function()
    local list = blocks.build({ { kind = 'thought', text = 'a\nb' } })

    assert.is_nil(list[2].folds)
  end)

  it('labels command output with the language it is in, and strips colour codes into spans', function()
    local list = blocks.build({
      {
        kind = 'tool_call',
        id = 'j',
        name = 'Bash',
        category = 'execute',
        input = { command = 'curl -s x | jq .' },
        diffs = {},
      },
      { kind = 'tool_update', id = 'j', status = Block.STATUS.completed, output = '{"a": 1}', diffs = {} },
      {
        kind = 'tool_call',
        id = 'c',
        name = 'Bash',
        category = 'execute',
        input = { command = 'make test' },
        diffs = {},
      },
      { kind = 'tool_update', id = 'c', status = Block.STATUS.completed, output = '\27[32mok\27[0m done', diffs = {} },
    })

    eq('```terminal_json', list[2].lines[2])
    eq('json', list[2].lang)
    eq('```terminal', list[3].lines[2])
    eq('ok done', list[3].lines[3])
    eq({ { 1, 0, 2, 'UiAnsi2' } }, list[3].ansi)
    eq(nil, list[3].lang)
  end)

  it('bounds very long single-line terminal JSON display and leaves raw output and other text intact', function()
    local payload = '{"ab":"' .. string.rep('é', 1000) .. '"}'
    local plain = string.rep('x', 2000)
    local list = blocks.build({
      {
        kind = 'tool_call',
        id = 'j',
        name = 'Bash',
        category = 'execute',
        input = { command = 'cat out.json' },
        diffs = {},
      },
      { kind = 'tool_update', id = 'j', status = Block.STATUS.completed, output = payload, diffs = {} },
      {
        kind = 'tool_call',
        id = 'p',
        name = 'Bash',
        category = 'execute',
        input = { command = 'seq' },
        diffs = {},
      },
      { kind = 'tool_update', id = 'p', status = Block.STATUS.completed, output = plain, diffs = {} },
    })
    local json, other = list[2], list[3]
    local limit = require('agent_ui.transcript.model.block_text').JSON_LINE_MAX
    local keep = limit

    while payload:byte(keep + 1) >= 128 and payload:byte(keep + 1) < 192 do
      keep = keep - 1
    end

    eq('```terminal_json', json.lines[2])
    eq(payload:sub(1, keep) .. string.format(' [... %d bytes omitted ...]', #payload - keep), json.lines[3])
    assert.is_true(keep < limit)
    eq(payload, json.output)
    eq(plain, other.lines[3])
  end)

  it('bounds a streamed then completed terminal JSON result and keeps raw data', function()
    local payload = '{"session":"h2","state":"idle","transcript":"' .. string.rep('é', 1000) .. '","next":1}'
    local history = {
      {
        kind = 'tool_call',
        id = 'j',
        name = 'Bash',
        category = 'execute',
        input = { command = 'cat out.json' },
        diffs = {},
      },
      {
        kind = 'tool_update',
        id = 'j',
        status = Block.STATUS.in_progress,
        output = payload:sub(1, 2048),
        diffs = {},
      },
    }
    local streaming = blocks.build(history)[2]
    local limit = require('agent_ui.transcript.model.block_text').JSON_LINE_MAX
    local streaming_fence

    for index, line in ipairs(streaming.lines) do
      if line == '```terminal_json' then streaming_fence = index end
    end

    assert.is_not_nil(streaming_fence)

    for _, line in ipairs(streaming.lines) do
      assert.is_true(#line <= limit + 64)
    end

    history[#history + 1] = {
      kind = 'tool_update',
      id = 'j',
      status = Block.STATUS.completed,
      output = payload,
      diffs = {},
    }

    local tool = blocks.build(history)[2]
    local keep = limit

    while payload:byte(keep + 1) >= 128 and payload:byte(keep + 1) < 192 do
      keep = keep - 1
    end

    local fence

    for index, line in ipairs(tool.lines) do
      if line == '```terminal_json' then fence = index end
    end

    assert.is_not_nil(fence)
    eq(payload:sub(1, keep) .. string.format(' [... %d bytes omitted ...]', #payload - keep), tool.lines[fence + 1])
    assert.is_true(#tool.lines[fence + 1] < #payload)
    eq(payload, tool.output)
    eq(payload, history[#history].output)
  end)

  local native = require('core.system.vt').available() and it or pending

  native('draws a command from its terminal, as it streams and once it exits', function()
    local history = {
      { kind = 'tool_call', id = 'c', name = 'Bash', category = 'execute', input = { command = 'make' }, diffs = {} },
      { kind = 'tool_update', id = 'c', terminals = { { id = 'c', chunk = 'build 10%' } }, diffs = {} },
    }
    local list = blocks.build(history)

    eq({ '-> Bash make', '```terminal', 'build 10%', '```' }, list[2].lines)

    history[#history + 1] = {
      kind = 'tool_update',
      id = 'c',
      status = Block.STATUS.completed,
      terminals = { { id = 'c', chunk = '\rbuild \27[32mdone\27[0m\n' }, { id = 'c', exit = { code = 0 } } },
      diffs = {},
    }
    list = blocks.build(history)

    eq({ '-> Bash make', '```terminal', 'build done', '```' }, list[2].lines)
    eq({ { 1, 6, 10, 'UiAnsi2' } }, list[2].ansi)
    eq('build 10%\rbuild \27[32mdone\27[0m\n', list[2].output)
  end)

  it('packs runs of tools and diffs tight, and attaches a diff to its tool', function()
    local list = blocks.build({
      events.prompt('one'),
      { kind = 'tool_call', id = 't1', name = 'Read', diffs = {} },
      { kind = 'tool_call', id = 't2', name = 'Edit', diffs = { { path = 'a.txt', old = 'x', new = 'y' } } },
      { kind = 'message', text = 'done' },
      events.prompt('two'),
    })

    eq(
      { 'title', 'prompt', 'tool', 'tool', 'diff', 'message', 'prompt' },
      vim.tbl_map(function(block)
        return block.kind
      end, list)
    )
    eq({ true, true }, { list[3].tight, list[4].tight })
    assert.is_nil(list[5].tight)
    assert.is_nil(list[6].tight)
    eq(true, list[5].attached)
  end)

  it('keeps a gap after a tool that shows an output box, and packs one-line tools tight', function()
    local list = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 't1', name = 'Bash', category = 'execute', input = { command = 'seq' }, diffs = {} },
      { kind = 'tool_update', id = 't1', status = Block.STATUS.completed, output = '1\n2', diffs = {} },
      { kind = 'tool_call', id = 't2', name = 'Read', diffs = {} },
      { kind = 'tool_call', id = 't3', name = 'Read', diffs = {} },
      { kind = 'tool_call', id = 't4', name = 'Bash', category = 'execute', input = { command = 'seq' }, diffs = {} },
      { kind = 'tool_update', id = 't4', status = Block.STATUS.completed, output = '1', diffs = {} },
    })

    eq('```terminal', list[3].lines[2])
    assert.is_nil(list[3].tight)
    eq(true, list[4].tight)
    eq(true, list[5].tight)
    assert.is_nil(list[6].tight)
  end)

  it('keeps a gap after a diff before the next tool, while the diff hangs tight under its tool', function()
    local list = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 'e', name = 'Edit', diffs = { { path = 'a.txt', old = 'x', new = 'y' } } },
      { kind = 'tool_call', id = 'b', name = 'Bash', diffs = {} },
    })

    eq(
      { 'title', 'prompt', 'tool', 'diff', 'tool' },
      vim.tbl_map(function(block)
        return block.kind
      end, list)
    )
    eq(true, list[3].tight)
    assert.is_nil(list[4].tight)
  end)

  it('keeps a gap after a group of tools or a sub-agent, whose members are folded away', function()
    local list = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 'r1', name = 'Read', category = 'read', status = 'completed', diffs = {} },
      { kind = 'tool_call', id = 'r2', name = 'Read', category = 'read', status = 'completed', diffs = {} },
      { kind = 'tool_call', id = 'b', name = 'Bash', diffs = {} },
    }, nil, { groups = true })

    eq(
      { 'title', 'prompt', 'tool', 'tool', 'tool', 'tool' },
      vim.tbl_map(function(block)
        return block.kind
      end, list)
    )
    eq(true, list[3].tight)
    eq(true, list[4].tight)
    eq(true, list[5].last_child)
    assert.is_nil(list[5].tight)
  end)

  it('closes each sub-agent on its last child and indents the sub-agent\'s prose', function()
    local list = blocks.build({
      events.prompt('go'),
      { kind = 'tool_call', id = 'A', name = 'Agent', diffs = {} },
      { kind = 'tool_call', id = 'r', name = 'Read', parent = 'A', diffs = {} },
      { kind = 'message', text = 'found it\n\nall done', parent = 'A' },
    })

    eq({ true, true }, { list[3].tight, list[4].tight })
    eq({ true, nil }, { list[4].first_child, list[4].last_child })
    eq({ nil, true }, { list[5].first_child, list[5].last_child })
    eq(true, list[5].indented)
    eq({ '  found it', '', '  all done' }, list[5].lines)
  end)

  it('labels tools from standard ACP fields, whatever agent sent them', function()
    local list = blocks.build({
      {
        kind = 'tool_call',
        id = 'a',
        title = 'Run ls -la',
        category = 'execute',
        input = { command = { 'ls', '-la' } },
        diffs = {},
      },
      {
        kind = 'tool_call',
        id = 'b',
        title = 'Reading',
        category = 'read',
        locations = { { path = '/repo/x.lua' } },
        diffs = {},
      },
      { kind = 'tool_call', id = 'c', title = 'Searching for foo in src', category = 'search', diffs = {} },
    }, nil, { dir = '/repo' })

    eq({ '-> Run ls -la' }, list[2].lines)
    eq({ '-> Reading x.lua' }, list[3].lines)
    eq({ '-> Searching for foo in src' }, list[4].lines)
  end)

  describe('diffs', function()
    local function diff(new)
      return { path = '/a.lua', old = 'local x = 1\n', new = new }
    end

    local function diff_blocks(list)
      return vim.tbl_filter(function(block)
        return block.kind == Block.KIND.diff
      end, list)
    end

    it('shows the latest diff a tool reported, right under the tool', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 't1', name = 'Edit', diffs = { diff('local x = 2\n') } },
        { kind = 'message', text = 'thinking it over' },
        { kind = 'tool_update', id = 't1', diffs = { diff('local x = 3\n') } },
      })
      local shown = diff_blocks(list)

      eq(1, #shown)
      eq(Block.KIND.diff, list[3].kind)
      assert.is_truthy(vim.tbl_contains(shown[1].lines, 'local x = 3'))
      assert.is_falsy(vim.tbl_contains(shown[1].lines, 'local x = 2'))
      eq(
        { 'remove', 'add' },
        vim.tbl_map(function(row)
          return row.kind
        end, shown[1].patch.rows)
      )
    end)

    it('leaves syntax highlighting of a diff until the diff is drawn', function()
      local edits = EditLog(function()
        return { 'local x = 3' }
      end)
      local shown = diff_blocks(blocks.build({
        {
          kind = 'tool_call',
          id = 't1',
          name = 'Edit',
          status = Block.STATUS.completed,
          diffs = { diff('local x = 3\n') },
        },
      }, nil, { edits = edits }))[1]
      local edit = edits:get(diff('local x = 3\n'), 't1:1', true)

      assert.is_nil(edit._syntax)
      assert.is_true(#shown.patch.syntax() > 0)
      eq(edit._syntax, shown.patch.syntax())
    end)

    it('lays an edit out against the whole file when it can find it, with vgit\'s rows', function()
      local edits = EditLog(function()
        return { 'local a = 0', 'local x = 3', 'return x' }
      end)
      local shown = diff_blocks(blocks.build({
        {
          kind = 'tool_call',
          id = 't1',
          name = 'Edit',
          status = Block.STATUS.completed,
          diffs = { diff('local x = 3\n') },
        },
      }, nil, { edits = edits }))[1]

      eq({ '```edit', '--- /a.lua', 'local a = 0', 'local x = 1', 'local x = 3', 'return x', '```' }, shown.lines)
      eq(true, shown.whole)
      eq({ 2, 2 }, { shown.patch.rows[2].old_lnum, shown.patch.rows[3].new_lnum })
      eq({
        filename = '/a.lua',
        old_lines = { 'local a = 0', 'local x = 1', 'return x' },
        new_lines = {
          'local a = 0',
          'local x = 3',
          'return x',
        },
      }, shown.edit)
    end)

    it('folds a long diff after its preview, like long output', function()
      local lines = {}

      for i = 1, 40 do
        lines[i] = 'n = ' .. i
      end

      local shown = diff_blocks(blocks.build({
        {
          kind = 'tool_call',
          id = 't1',
          name = 'Write',
          diffs = { { path = '/n.py', old = '', new = table.concat(lines, '\n') } },
        },
      }))[1]
      local preview = require('agent_ui.settings.transcript'):get('diff_preview_lines')

      eq({ { Block.DIFF_HEADER + preview, #shown.lines - 2 } }, shown.folds)
      eq(
        {},
        diff_blocks(blocks.build({
          { kind = 'tool_call', id = 't1', name = 'Edit', diffs = { diff('local x = 3\n') } },
        }))[1].folds
      )
    end)

    it('gives agents a classic +/- diff when building text', function()
      local shown = diff_blocks(blocks.build({
        { kind = 'tool_call', id = 't1', name = 'Edit', diffs = { diff('local x = 3\n') } },
      }, nil, { outputs = false }))[1]

      eq({ '```diff', '--- /a.lua', '@@ -1 +1 @@', '-local x = 1', '+local x = 3', '```' }, shown.lines)
      eq({ 1, 1 }, { shown.added, shown.removed })
    end)

    it('shows a diff that only arrives with a later update under the tool', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 't1', name = 'Edit', diffs = {} },
        { kind = 'message', text = 'between' },
        { kind = 'tool_update', id = 't1', diffs = { diff('local x = 2\n') } },
      })

      eq({ Block.KIND.title, Block.KIND.tool, Block.KIND.diff, Block.KIND.message }, kinds(list))
      eq(1, list[2].added)
    end)

    it('keeps the attempted diff when a later update carries only text', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 't1', name = 'Edit', diffs = { diff('local x = 2\n') } },
        { kind = 'tool_update', id = 't1', status = Block.STATUS.failed, output = 'refused', diffs = {} },
      })

      eq(1, #diff_blocks(list))
    end)

    it('shows every file of a multi-file edit', function()
      local list = blocks.build({
        {
          kind = 'tool_call',
          id = 't1',
          name = 'Edit',
          diffs = { diff('local x = 2\n'), { path = '/b.lua', old = '', new = 'y = 1\n' } },
        },
      })

      eq(2, #diff_blocks(list))
      eq({ 2, 1 }, { list[2].added, list[2].removed })
    end)
  end)

  describe('sub-agents', function()
    it('nests a sub-agent\'s work under the tool call that started it, counting its tools', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 'task1', name = 'Task', input = { description = 'list files' }, diffs = {} },
        { kind = 'tool_call', id = 'inner', name = 'Bash', parent = 'task1', input = { command = 'ls' }, diffs = {} },
        { kind = 'message', text = 'two ', parent = 'task1' },
        { kind = 'message', text = 'files', parent = 'task1' },
        { kind = 'tool_update', id = 'task1', status = Block.STATUS.completed, diffs = {} },
        { kind = 'message', text = 'parent done' },
      })

      eq({ Block.KIND.title, Block.KIND.tool, Block.KIND.tool, Block.KIND.message, Block.KIND.message }, kinds(list))
      eq({ nil, 'task1', 'task1', nil }, { list[2].parent, list[3].parent, list[4].parent, list[5].parent })
      eq({ nil, 1, 1, nil }, { list[2].depth, list[3].depth, list[4].depth, list[5].depth })
      eq({ '  two files' }, list[4].lines)
      eq(1, list[2].nested)
    end)

    it('settles the tools a finished sub-agent never reported as done', function()
      local function inner(status)
        local list = blocks.build({
          { kind = 'tool_call', id = 'task1', name = 'Task', input = { description = 'x' }, diffs = {} },
          { kind = 'tool_call', id = 'inner', name = 'Bash', parent = 'task1', input = { command = 'ls' }, diffs = {} },
          { kind = 'tool_update', id = 'task1', status = status, diffs = {} },
        })

        return list[3]
      end

      eq(
        { Block.STATUS.completed, true },
        { inner(Block.STATUS.completed).status, inner(Block.STATUS.completed).settled }
      )
      eq(true, inner(Block.STATUS.failed).settled)
      eq(nil, inner(Block.STATUS.in_progress).settled)
    end)

    it('numbers the children of a running sub-agent among its siblings, as open to the parent', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 'task1', name = 'Task', input = { description = 'x' }, diffs = {} },
        { kind = 'tool_call', id = 'a', name = 'Bash', parent = 'task1', input = { command = 'ls' }, diffs = {} },
        { kind = 'tool_call', id = 'b', name = 'Bash', parent = 'task1', input = { command = 'pwd' }, diffs = {} },
      })

      eq({ true, true }, { list[3].open_parent, list[4].open_parent })
      eq({ 1, 2, 2 }, { list[3].sibling, list[4].sibling, list[4].siblings })
    end)

    it('leaves the children of a finished sub-agent closed', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 'task1', name = 'Task', input = { description = 'x' }, diffs = {} },
        { kind = 'tool_call', id = 'a', name = 'Bash', parent = 'task1', input = { command = 'ls' }, diffs = {} },
        { kind = 'tool_update', id = 'task1', status = Block.STATUS.completed, diffs = {} },
      })

      eq({ nil }, { list[3].open_parent })
    end)
  end)

  it('lists a replayed prompt\'s selections the same way, hiding the agent_ui\'s own blocks', function()
    local history = {}

    for _, update in ipairs({
      { type = 'text', text = '<agent-instructions>be brief</agent-instructions>' },
      { type = 'text', text = '<editor-context>in a.lua</editor-context>' },
      { type = 'resource', resource = { uri = 'file:///w/a.lua#L3-5', text = 'x' } },
      { type = 'text', text = 'Selected lines 9-9 of b.lua:\n```lua\nlocal y\n```' },
      { type = 'text', text = 'explain' },
    }) do
      events.append(history, events.from_update({ sessionUpdate = 'user_message_chunk', content = update }))
    end

    local list = blocks.build(history)

    eq({ '> explain', '> + /w/a.lua:3-5', '> + b.lua:9' }, list[2].lines)
  end)

  it('lists the selections sent with a prompt under its text', function()
    local list = blocks.build({ events.prompt('explain', { selections = { 'a.lua:3-5', 'b.lua:9' } }) })

    eq({ '> explain', '> + a.lua:3-5', '> + b.lua:9' }, list[2].lines)
    eq(2, list[2].selections)
  end)

  it('shows mail from another session as its body, with who sent it', function()
    local list = blocks.build({ events.prompt(require('agent_ui.types.mail').wrap('h5', 'take the picker')) })

    eq({ '> take the picker' }, list[2].lines)
    eq('h5', list[2].from)
  end)

  it('shows a swarm brief as the /swarm line that sent it, marked as leading', function()
    local swarm = require('agent_ui.types.swarm')
    local list =
      blocks.build({ events.prompt(swarm.brief('split the picker work')), events.prompt(swarm.expand('/swarm')) })

    eq({ '> /swarm split the picker work' }, list[2].lines)
    eq(true, list[2].lead)
    eq({ '> /swarm' }, list[3].lines)
  end)

  describe('steering and late tool updates', function()
    it('keeps a steered prompt in the turn it steered, timing the turn from its first prompt', function()
      local history = {
        events.prompt('run the long thing'),
        { kind = 'tool_call', id = 't1', name = 'Bash', status = Block.STATUS.pending, diffs = {} },
        events.prompt('skip it', { steered = true }),
        { kind = 'tool_update', id = 't1', status = Block.STATUS.completed, diffs = {} },
        { kind = 'message', text = 'skipped' },
        events.stop('end_turn'),
      }
      local list = blocks.build(history, nil, { times = { 0, 1000, 5000, 6000, 7000, 9000 } })

      eq({
        Block.KIND.title,
        Block.KIND.prompt,
        Block.KIND.tool,
        Block.KIND.prompt,
        Block.KIND.message,
        Block.KIND.stop,
      }, kinds(list))
      eq(true, list[4].steered)
      eq(Block.STATUS.completed, list[3].status)
      eq(9000, list[6].duration)
    end)

    it('shows a steer as waiting only while the agent has not taken it', function()
      local waiting = events.prompt('skip it', { steered = true })
      local taken = events.prompt('skip it', { steered = true })

      waiting.steer_waiting = true

      eq(true, blocks.build({ events.prompt('go'), waiting })[3].steer_waiting)
      eq(nil, blocks.build({ events.prompt('go'), taken })[3].steer_waiting)
    end)

    it('rebuilds a finished turn whose tool completes during a later turn', function()
      local cache = {}
      local history = {
        events.prompt('start a background job'),
        { kind = 'tool_call', id = 'bg', name = 'Bash', status = Block.STATUS.in_progress, diffs = {} },
        events.stop('end_turn'),
        events.prompt('anything new?'),
      }

      eq(Block.STATUS.in_progress, blocks.build(history, nil, { cache = cache })[3].status)

      history[#history + 1] = { kind = 'tool_update', id = 'bg', status = Block.STATUS.completed, diffs = {} }

      eq(Block.STATUS.completed, blocks.build(history, nil, { cache = cache })[3].status)
    end)
  end)

  describe('with a turn index', function()
    local TurnIndex = require('agent_ui.session.history.TurnIndex')

    local function history()
      return {
        events.prompt('first'),
        { kind = 'tool_call', id = 'bg', name = 'Bash', status = Block.STATUS.in_progress, diffs = {} },
        events.stop('end_turn'),
        events.prompt('second'),
        { kind = 'message', text = 'working' },
        { kind = 'tool_update', id = 'bg', status = Block.STATUS.completed, diffs = {} },
        events.stop('end_turn'),
        events.prompt('third'),
        { kind = 'message', text = 'now' },
      }
    end

    it('builds what a build without one builds', function()
      local list = history()
      local index = TurnIndex():rebuild(list)

      eq(blocks.build(list), blocks.build(list, nil, { index = index }))
      eq(blocks.build(list, nil, { cache = {} }), blocks.build(list, nil, { cache = {}, index = index }))
    end)

    it('does not read the events of turns it has cached', function()
      local list, reads = history(), 0

      for i, event in ipairs(list) do
        list[i] = setmetatable({}, {
          __index = function(_, key)
            if i <= 3 then reads = reads + 1 end

            return event[key]
          end,
        })
      end

      local index, cache = TurnIndex():rebuild(list), {}

      blocks.build(list, nil, { cache = cache, index = index })

      reads = 0
      blocks.build(list, nil, { cache = cache, index = index })

      eq(0, reads)
    end)

    it('rebuilds a cached turn when a later turn updates its tool', function()
      local list, cache = history(), {}
      local index = TurnIndex():rebuild(list)

      table.remove(list, 6)
      index:rebuild(list)

      eq(Block.STATUS.in_progress, blocks.build(list, nil, { cache = cache, index = index })[3].status)

      table.insert(list, 6, { kind = 'tool_update', id = 'bg', status = Block.STATUS.completed, diffs = {} })
      index:rebuild(list)

      eq(Block.STATUS.completed, blocks.build(list, nil, { cache = cache, index = index })[3].status)
    end)

    it('clears cached turns when epoch or width changes and never mutates cached turn blocks', function()
      local list, cache = history(), {}
      local index = TurnIndex():rebuild(list)

      local first = blocks.build(list, nil, { cache = cache, index = index, width = 80 })
      local cached_block = cache[1].blocks[1]

      first[2].start = 99
      first[2].tight = true
      assert.is_nil(cached_block.start)
      assert.is_nil(cached_block.tight)

      list[1] = events.prompt('rewritten')
      index:rebuild(list)
      local rebuilt = blocks.build(list, nil, { cache = cache, index = index, width = 80 })
      eq('> rewritten', rebuilt[2].lines[1])

      local before = cache[1]
      blocks.build(list, nil, { cache = cache, index = index, width = 40 })
      assert.are_not.equal(before, cache[1])
    end)
  end)

  describe('fenced output', function()
    it('shows tool output verbatim inside a fence it cannot close', function()
      local list = blocks.build({
        { kind = 'tool_call', id = 't1', name = 'Bash', category = 'execute', diffs = {} },
        { kind = 'tool_update', id = 't1', status = 'completed', output = 'before\n```\nafter', diffs = {} },
      })

      eq({ '-> Bash', '````terminal', 'before', '```', 'after', '````' }, list[2].lines)
    end)

    it('closes a finished message\'s open fence with the same marker', function()
      local list = blocks.build({
        { kind = 'message', text = '````md\n```lua\nx\n```' },
        events.stop('end_turn'),
      })

      eq('````', list[2].lines[#list[2].lines])
    end)
  end)

  it('collapses turns older than live_turns into one block, building only the recent ones', function()
    local history = {}

    for i = 1, 5 do
      events.append(history, events.prompt('turn ' .. i))
      events.append(history, { kind = 'message', text = 'reply ' .. i })
    end

    local list = blocks.build(history, nil, { live_turns = 2 })

    eq(Block.KIND.collapsed, list[2].kind)
    eq({ '3 earlier turns · <CR> to show' }, list[2].lines)
    eq('> turn 4', list[3].lines[1])
    eq(#blocks.build(history, nil, {}) - 6 + 1, #list)
  end)

  it('collapses nothing when the session is within live_turns', function()
    local history = {}

    events.append(history, events.prompt('only'))

    for _, block in ipairs(blocks.build(history, nil, { live_turns = 2 })) do
      assert.are_not.equal(Block.KIND.collapsed, block.kind)
    end
  end)

  describe('tool groups', function()
    local function tool(id, category, status)
      return {
        { kind = 'tool_call', id = id, name = id, category = category, diffs = {} },
        { kind = 'tool_update', id = id, status = status or Block.STATUS.completed, output = 'x', diffs = {} },
      }
    end

    local function history_of(...)
      local out = { events.prompt('look') }

      for _, events_of in ipairs({ ... }) do
        vim.list_extend(out, events_of)
      end

      return out
    end

    it('groups a run of finished reads and searches under one header, nesting the tools', function()
      local list = blocks.build(
        history_of(tool('a', 'read'), tool('b', 'read'), tool('c', 'search'), tool('d', 'execute')),
        nil,
        { groups = true }
      )

      eq({ 'title', 'prompt', 'tool', 'tool', 'tool', 'tool', 'tool' }, kinds(list))
      eq('Read 2 files, searched 1 pattern', list[3].name)
      eq(3, list[3].grouped)
      eq({ 1, list[3].id }, { list[4].depth, list[4].parent })
      eq({ nil, true }, { list[5].last_child, list[6].last_child })
      assert.is_nil(list[7].depth)
    end)

    it('leaves single tools, failed tools and other categories ungrouped', function()
      local list = blocks.build(
        history_of(tool('a', 'read'), tool('b', 'execute'), tool('c', 'read'), tool('d', 'read', Block.STATUS.failed)),
        nil,
        { groups = true }
      )

      for _, block in ipairs(list) do
        assert.is_nil(block.grouped)
      end
    end)

    it('waits for a run at the live end of a running turn to finish before grouping it', function()
      local history = history_of(tool('a', 'read'), tool('b', 'read'))

      assert.is_nil(blocks.build(history, nil, { groups = true, running = true })[3].grouped)
      eq(2, blocks.build(history, nil, { groups = true })[3].grouped)
    end)

    it('groups only when asked, so agents reading the session see every tool', function()
      for _, block in ipairs(blocks.build(history_of(tool('a', 'read'), tool('b', 'read')))) do
        assert.is_nil(block.grouped)
      end
    end)
  end)

  it('nests each parallel sub-agent\'s work under its own call, whatever order it arrives in', function()
    local function call(id, name, parent)
      return { kind = 'tool_call', id = id, name = name, category = 'other', parent = parent, diffs = {} }
    end

    local function done(id)
      return { kind = 'tool_update', id = id, status = Block.STATUS.completed, output = 'x', diffs = {} }
    end

    local history = {
      events.prompt('two agents'),
      call('A', 'Agent'),
      call('B', 'Agent'),
      done('A'),
      done('B'),
      call('a1', 'Read', 'A'),
      { kind = 'message', text = 'started both' },
      call('a2', 'Bash', 'A'),
      call('b1', 'Read', 'B'),
      call('b2', 'Bash', 'B'),
      { kind = 'message', text = 'report A', parent = 'A' },
      { kind = 'message', text = 'report B', parent = 'B' },
      events.stop('end_turn'),
    }

    local list = blocks.build(history)
    local order = vim.tbl_map(function(block)
      return block.name or block.lines[1]
    end, vim.list_slice(list, 3))

    eq(
      { 'Agent', 'Read', 'Bash', '  report A', 'Agent', 'Read', 'Bash', '  report B', 'started both', '*end_turn*' },
      order
    )
    eq(2, list[3].nested)
    eq(2, list[7].nested)
    eq({ 'A', 'A', 'A' }, { list[4].parent, list[5].parent, list[6].parent })
  end)

  it('finishes a delegating tool when its nested work last moved, not when the call returned', function()
    local history = {
      events.prompt('go'),
      { kind = 'tool_call', id = 'A', name = 'Agent', category = 'other', diffs = {} },
      { kind = 'tool_update', id = 'A', status = Block.STATUS.completed, diffs = {} },
      { kind = 'tool_call', id = 'a1', name = 'Bash', category = 'execute', parent = 'A', diffs = {} },
      { kind = 'tool_update', id = 'a1', status = Block.STATUS.completed, output = 'x', diffs = {} },
      { kind = 'message', text = 'report', parent = 'A' },
    }
    local times = { 0, 100, 1000, 2000, 9000, 11000 }
    local agent = blocks.build(history, nil, { times = times })[3]

    eq(100, agent.started)
    eq(11000, agent.finished)
  end)

  describe('building from cached turns', function()
    local TurnIndex = require('agent_ui.session.history.TurnIndex')

    local function stages()
      local tool = 0
      local out = {}

      local function prompt(text)
        out[#out + 1] = events.prompt(text)
      end

      local function call(name, category, fields)
        tool = tool + 1

        local id = 't' .. tool

        out[#out + 1] = object.extend(
          { kind = 'tool_call', id = id, name = name, category = category, status = 'completed', diffs = {} },
          fields or {}
        )

        return id
      end

      for turn = 1, 5 do
        prompt('turn ' .. turn)
        out[#out + 1] = { kind = 'message', text = 'reply ' .. turn }
        call('Read', 'read')
        call('Read', 'read')
        call('Edit', 'edit', { diffs = { { path = 'a.txt', old = 'x', new = 'y' } } })
        call('Bash', 'execute', { output = 'one\ntwo\nthree' })

        local parent = call('Agent', 'other')

        call('Read', 'read', { parent = parent })
        call('Bash', 'execute', { parent = parent, output = 'one\ntwo' })
        out[#out + 1] = { kind = 'message', text = 'done ' .. turn }
        out[#out + 1] = events.stop('end_turn')
      end

      return out
    end

    local function shape(list)
      return vim.tbl_map(function(block)
        return {
          block.kind,
          block.lines,
          block.tight,
          block.frame_top,
          block.frame_bottom,
          block.first_child,
          block.last_child,
          block.depth,
          block.parent,
          block.attached,
          block.grouped,
        }
      end, list)
    end

    it('leaves the same tightening and framing as building every turn again', function()
      local all = stages()
      local history, cache = {}, {}

      for count, event in ipairs(all) do
        history[count] = event
        local index = TurnIndex():rebuild(history)

        for _, live in ipairs({ 5, 100 }) do
          local fresh = blocks.build(history, nil, { groups = true, live_turns = live })
          local cached = blocks.build(history, nil, { groups = true, live_turns = live, cache = cache, index = index })

          if count == #all then
            local n_tight, n_frame = 0, 0

            for _, b in ipairs(fresh) do
              if b.tight then n_tight = n_tight + 1 end
              if b.frame_top then n_frame = n_frame + 1 end
            end

            assert(n_tight > 0 and n_frame > 0, 'the fixture must tighten and frame something')
          end

          eq(shape(fresh), shape(cached))
        end
      end
    end)
  end)
end)
