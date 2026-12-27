local Document = require('agent_ui.transcript.view.Document')
local indicators = require('ui.pixel.indicators')
local EditLog = require('agent_ui.edits.EditLog')
local buffers = require('core.editor.buffers')
local theme = require('agent_ui.transcript.theme')
local blocks = require('agent_ui.transcript.model.BlockBuilder')
local events = require('agent_ui.types.events')

local Block = blocks.Block

local eq = assert.are.same

local function lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

local function marks(buf, ns)
  return vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
end

describe('agent_ui.transcript.view.Document:', function()
  local buf, document, history

  before_each(function()
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].modifiable = false
    vim.api.nvim_win_set_buf(0, buf)
    document = Document(buf)
    history = {}
  end)

  after_each(function()
    vim.cmd('enew!')
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  local function emit(event)
    events.append(history, event)
    document:write(blocks.build(history))
  end

  it('reports the rows a write touched, and none when nothing changed', function()
    emit(events.prompt('hello'))

    local first = document.touched

    assert.is_truthy(first)
    eq(#document.lines - 1, first.to)

    emit({ kind = 'message', text = 'a reply' })

    assert.is_true(document.touched.from >= first.from)
    eq(#document.lines - 1, document.touched.to)

    document:write(blocks.build(history))

    eq(nil, document.touched)
  end)

  it('swaps to a shorter list of blocks, or none at all, without error', function()
    emit(events.prompt('hello'))
    emit({ kind = 'message', text = 'a reply' })
    emit(events.prompt('and again'))
    emit({ kind = 'message', text = 'another reply' })

    local long = #document.blocks

    document:write(blocks.build({ events.prompt('short') }))

    assert.is_true(#document.blocks < long)
    assert.is_truthy(table.concat(lines(buf), '\n'):find('short', 1, true))
    assert.is_nil(table.concat(lines(buf), '\n'):find('hello', 1, true))

    document:write({})

    eq({ '' }, lines(buf))
    eq(0, #document.blocks)
  end)

  it('leaves a prompt as typed, with no markdown drawn over it', function()
    emit(events.prompt('see [x] and `code`'))

    local prompt = document.blocks[2]
    local drawn = vim.api.nvim_buf_get_extmarks(
      buf,
      require('ui.markdown.Renderer').NAMESPACE,
      { prompt.start, 0 },
      { prompt.finish - 1, -1 },
      {}
    )

    eq({}, drawn)
  end)

  it('refreshes all visible commands once when their shared language becomes ready', function()
    local renderer = require('ui.markdown.Renderer')
    local ready, code = renderer.ready, renderer.code
    local callbacks, highlighted = {}, {}
    renderer.ready = function(lang, callback)
      if lang ~= 'bash' then return ready(lang, callback) end
      callbacks[#callbacks + 1] = callback
      return false
    end
    renderer.code = function(_, command)
      highlighted[#highlighted + 1] = command
    end

    local ok, err = pcall(function()
      for _, command in ipairs({ 'pwd', 'ls' }) do
        emit({
          kind = 'tool_call',
          id = command,
          name = 'Bash',
          category = 'execute',
          input = { command = command },
          diffs = {},
        })
      end
      eq({}, highlighted)
      eq(1, #callbacks)
      callbacks[1]()
      eq({ 'pwd', 'ls' }, highlighted)
    end)
    renderer.ready, renderer.code = ready, code
    if not ok then error(err, 0) end
  end)

  it('colours a command once its syntax is loaded, without holding up the first draw', function()
    local saved = Document.COMMAND_LANG[Block.CATEGORY.execute]

    Document.COMMAND_LANG[Block.CATEGORY.execute] = 'lua'
    emit({
      kind = 'tool_call',
      id = 't',
      name = 'Bash',
      category = 'execute',
      input = { command = 'local x = 1' },
      diffs = {},
    })

    local tool = document.blocks[#document.blocks]

    local function keywords()
      local found = 0

      for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
        if mark[2] == tool.start and mark[4].hl_group == '@keyword.lua' then found = found + 1 end
      end

      return found
    end

    vim.wait(200, function()
      return keywords() > 0
    end)
    Document.COMMAND_LANG[Block.CATEGORY.execute] = saved
    eq(1, keywords())
  end)

  it('writes the transcript and leaves the buffer read-only and unmodified', function()
    emit(events.prompt('hi'))

    eq({ '# untitled', '', '> hi', '' }, lines(buf))
    eq(false, vim.bo[buf].modifiable)
    eq(false, vim.bo[buf].modified)
  end)

  it('only rewrites from the first line that changed', function()
    emit(events.prompt('hi'))
    emit({ kind = 'message', text = 'one\ntw' })

    local written = {}

    vim.api.nvim_buf_attach(buf, false, {
      on_lines = function(_, _, _, first, last_old, last_new)
        written[#written + 1] = { first, last_old, last_new }
      end,
    })

    emit({ kind = 'message', text = 'o' })

    eq({ '# untitled', '', '> hi', '', 'one', 'two' }, lines(buf))
    eq({ { 5, 6, 6 } }, written)
  end)

  it('rewrites only the lines that changed when a long tail changes at both ends', function()
    local limit = Document.SPLICE_LINES

    Document.SPLICE_LINES = 0

    for i = 1, 5 do
      emit(events.prompt('ask ' .. i))
      emit({ kind = 'message', text = 'reply ' .. i })
      emit(events.stop('end_turn'))
    end

    local written = {}

    vim.api.nvim_buf_attach(buf, false, {
      on_lines = function(_, _, _, first, last_old, last_new)
        written[#written + 1] = { first, last_old, last_new }
      end,
    })

    history[2].text = 'reply one'
    emit(events.prompt('ask 6'))
    Document.SPLICE_LINES = limit

    local expected = blocks.lines(blocks.build(history))

    eq(lines(buf)[#lines(buf)], '')
    eq(vim.list_slice(lines(buf), 1, #lines(buf) - 1), vim.list_slice(expected, 1, #lines(buf) - 1))
    eq(2, #written)
    eq({ 4, 5, 5 }, written[2])
  end)

  it('lays out edits as one replacement when short, and as hunks from the bottom up when long', function()
    local old, new = { 'a', 'b', 'c', 'd' }, { 'a', 'B', 'c', 'd', 'e' }

    eq({ { lines = new, from = 3, to = 7 } }, Document.edits(old, new, 3))

    local limit = Document.SPLICE_LINES

    Document.SPLICE_LINES = 0

    local edits = Document.edits(old, new, 3)

    Document.SPLICE_LINES = limit

    eq({ { lines = { 'e' }, from = 7, to = 7 }, { lines = { 'B' }, from = 4, to = 5 } }, edits)
  end)

  it('does not touch the buffer when nothing changed', function()
    emit(events.prompt('hi'))

    local tick = vim.api.nvim_buf_get_changedtick(buf)

    document:write(blocks.build(history))

    eq(tick, vim.api.nvim_buf_get_changedtick(buf))
  end)

  it('shows a tool call\'s status as an extmark, and updates it without rewriting the text', function()
    emit({ kind = 'tool_call', id = 't1', title = 'Read a.lua', status = Block.STATUS.pending, diffs = {} })

    local icon = function()
      for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
        if mark[4].virt_text then return mark[4].virt_text[1][1] end
      end
    end

    eq(theme.TOOL_ICONS[Block.STATUS.pending][1], icon())

    local tick = vim.api.nvim_buf_get_changedtick(buf)

    emit({ kind = 'tool_update', id = 't1', status = Block.STATUS.completed, diffs = {} })

    eq(tick, vim.api.nvim_buf_get_changedtick(buf))
    eq(theme.TOOL_ICONS[Block.STATUS.completed][1], icon())
  end)

  describe('a streaming reply', function()
    local Renderer = require('ui.markdown.Renderer')

    local function drawn(bufnr)
      local out = {}

      for _, mark in ipairs(marks(bufnr, Renderer.NAMESPACE)) do
        out[#out + 1] = vim.inspect({ mark[2], mark[3], mark[4] })
      end

      table.sort(out)

      return out
    end

    local function stream(text, size)
      for i = 1, #text, size do
        emit({ kind = 'message', text = text:sub(i, i + size - 1) })
      end
    end

    it('redraws only the block still being written', function()
      local annotated = {}
      local annotate = document.renderer.annotate

      document.renderer.annotate = function(renderer, rows, offset, from)
        annotated[#annotated + 1] = #rows
        return annotate(renderer, rows, offset, from)
      end

      emit(events.prompt('hi'))
      stream('para one\n\npara two\n\npara th', 100)
      emit({ kind = 'message', text = 'ree' })

      eq(1, annotated[#annotated])
      eq('para three', lines(buf)[#lines(buf)])
    end)

    it('draws a live thought\'s preview the same as one written in one go', function()
      local text =
        'First thought with `code`.\n\n- a list\n- of points\n\n```lua\nlocal a = 1\n\nreturn a\n```\n\nLast thought.'
      local running = { running = true }
      local annotated = {}
      local annotate = document.renderer.annotate

      document.renderer.annotate = function(renderer, rows, offset, from)
        annotated[#annotated + 1] = (from or offset) - offset
        return annotate(renderer, rows, offset, from)
      end

      events.append(history, events.prompt('hi'))

      for i = 1, #text, 5 do
        events.append(history, { kind = 'thought', text = text:sub(i, i + 4) })
        document:write(blocks.build(history, nil, running))

        local thought = document.blocks[#document.blocks]
        local hidden = {}

        for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
          if mark[4].conceal_lines then hidden[mark[2]] = true end
        end

        for row = thought.start + 1, thought.start + #thought.lines - 1 do
          assert.is_true(hidden[row], 'Visible thought row ' .. row .. ' at chunk ' .. i)
        end
      end

      assert.is_true(#annotated > 0)

      local streamed = drawn(buf)
      local whole = vim.api.nvim_create_buf(false, true)

      vim.api.nvim_win_set_buf(0, whole)
      Document(whole):write(blocks.build(history, nil, running))

      eq(drawn(whole), streamed)
      vim.api.nvim_win_set_buf(0, buf)
      vim.api.nvim_buf_delete(whole, { force = true })
    end)

    it('draws a half-written inline span, so its raw markers never show', function()
      emit(events.prompt('hi'))
      emit({ kind = 'message', text = 'a **bold' })

      local block = document.blocks[#document.blocks]
      local strong, concealed = false, false

      for _, mark in ipairs(marks(buf, Renderer.NAMESPACE)) do
        if mark[2] == block.start and mark[4].hl_group == '@markup.strong.markdown_inline' then strong = true end

        if mark[2] == block.start and mark[3] == 2 and mark[4].conceal ~= nil then concealed = true end
      end

      assert.is_true(strong)
      assert.is_true(concealed)
    end)

    it('draws only the header of a collapsed thought, and the rest once it is revealed', function()
      local running = { running = true }

      events.append(history, events.prompt('hi'))

      for _, piece in ipairs({ 'One `a`.\n\n', '- two\n\n', 'three **b**' }) do
        events.append(history, { kind = 'thought', text = piece })
        document:write(blocks.build(history, nil, running))
      end

      local thought = document.blocks[#document.blocks]
      local function rows()
        local out = {}

        for _, mark in ipairs(marks(buf, Renderer.NAMESPACE)) do
          if mark[2] >= thought.start then out[mark[2] - thought.start] = true end
        end

        return out
      end

      eq({ [0] = true }, rows())

      local ids = vim.tbl_map(function(mark)
        return mark[1]
      end, marks(buf, Renderer.NAMESPACE))

      document:decorate_visible()

      eq(
        ids,
        vim.tbl_map(function(mark)
          return mark[1]
        end, marks(buf, Renderer.NAMESPACE))
      )
      assert.is_true(document:has_pending(thought.start, thought.finish))

      assert.is_true(document:toggle_reveal(thought))

      local streamed = drawn(buf)
      local whole = vim.api.nvim_create_buf(false, true)
      local whole_document = Document(whole)

      whole_document.revealed[thought.first_event] = true

      vim.api.nvim_win_set_buf(0, whole)
      whole_document:write(blocks.build(history, nil, running))

      eq(drawn(whole), streamed)
      assert.is_false(document:has_pending(thought.start, thought.finish))
      vim.api.nvim_win_set_buf(0, buf)
      vim.api.nvim_buf_delete(whole, { force = true })
    end)

    it('shows a live thought without an icon, then its finished label', function()
      local running = { running = true }

      events.append(history, events.prompt('hi'))
      events.append(history, { kind = 'thought', text = 'thinking' })
      document:write(blocks.build(history, nil, running), running)
      document:decorate_visible()

      local thought = document.blocks[#document.blocks]
      local function header()
        for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
          if mark[2] == thought.start and mark[4].virt_text_pos == 'inline' then return mark[4].virt_text end
        end
      end

      local live = header()

      local label = live

      eq(
        'Thinking',
        table.concat(vim.tbl_map(function(chunk)
          return chunk[1]
        end, label))
      )

      for _, chunk in ipairs(label) do
        assert.is_truthy(chunk[2] == 'UiThought' or chunk[2]:match('^UiShimmerThought%d$'), chunk[2])
      end

      eq(
        {},
        vim.tbl_filter(function(mark)
          return mark[2] == thought.start and mark[4].virt_text_pos == 'inline'
        end, marks(buf, require('ui.markdown.Renderer').NAMESPACE))
      )

      events.append(history, { kind = 'message', text = 'done' })
      document:write(blocks.build(history, nil, running), running)
      document:decorate_visible()

      eq({ { 'Thought', 'UiMuted' }, { ' ▸', 'UiMuted' } }, header())
    end)

    it('keeps a settled thought\'s markdown as drawn, and redraws only its decorations', function()
      local running = { running = true }
      local Renderer = require('ui.markdown.Renderer')

      events.append(history, events.prompt('hi'))
      events.append(history, { kind = 'thought', text = 'thinking **hard**\n\nabout `it`' })
      document:write(blocks.build(history, nil, running), running)
      document:decorate_visible()

      local thought = document.blocks[#document.blocks]
      local function ids()
        local out = {}

        for _, mark in
          ipairs(
            vim.api.nvim_buf_get_extmarks(buf, Renderer.NAMESPACE, { thought.start, 0 }, { thought.finish - 1, -1 }, {})
          )
        do
          out[#out + 1] = mark[1]
        end

        return out
      end

      local drawn = ids()

      assert.truthy(#drawn > 0)

      events.append(history, { kind = 'message', text = 'done' })
      document:write(blocks.build(history, nil, running), running)
      document:decorate_visible()

      eq(drawn, ids())
      assert.truthy(vim.iter(marks(buf, Document.NAMESPACE)):find(function(mark)
        return mark[2] == thought.start
          and vim.deep_equal(mark[4].virt_text, { { 'Thought', 'UiMuted' }, { ' ▸', 'UiMuted' } })
      end))
    end)

    it('shows a live thought\'s body once it is revealed, and hides it again', function()
      local running = { running = true }

      events.append(history, events.prompt('hi'))
      events.append(history, { kind = 'thought', text = 'one\ntwo\nthree\nfour\nfive' })
      document:write(blocks.build(history, nil, running), running)
      document:decorate_visible()

      local thought = document.blocks[#document.blocks]

      local function concealed()
        local rows = {}

        for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
          if mark[2] >= thought.start and mark[4].conceal_lines ~= nil then rows[#rows + 1] = mark[2] end
        end

        return rows
      end

      local hidden = {}

      for row = thought.start + 1, thought.start + 5 do
        hidden[#hidden + 1] = row
      end

      eq(hidden, concealed())

      local preview

      for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
        if mark[2] == thought.start and mark[4].virt_lines then preview = mark[4].virt_lines end
      end

      eq(3, #preview)
      assert.is_true(document:toggle_reveal(thought))
      eq({}, concealed())
      assert.is_false(document:toggle_reveal(thought))
      eq(hidden, concealed())
    end)

    it('keeps a finished thought to its preview until it is revealed', function()
      events.append(history, events.prompt('hi'))
      events.append(history, { kind = 'thought', text = 'one\ntwo\nthree\nfour\nfive' })
      events.append(history, { kind = 'message', text = 'done' })
      document:write(blocks.build(history), { running = false })
      document:decorate_visible()

      local thought

      for _, block in ipairs(document.blocks) do
        if block.kind == Block.KIND.thought then thought = block end
      end

      local function concealed()
        local rows = {}

        for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
          if mark[2] >= thought.start and mark[4].conceal_lines ~= nil then rows[#rows + 1] = mark[2] end
        end

        return rows
      end

      local hidden = {}

      for row = thought.start + 1, thought.start + 5 do
        hidden[#hidden + 1] = row
      end

      eq(hidden, concealed())

      local preview

      for _, mark in ipairs(marks(buf, Document.NAMESPACE)) do
        if mark[2] == thought.start and mark[4].virt_lines then preview = mark[4].virt_lines end
      end

      eq(3, #preview)
      assert.is_true(document:toggle_reveal(thought))
      eq({}, concealed())
      assert.is_false(document:toggle_reveal(thought))
      eq(hidden, concealed())
    end)

    it('drops a table\'s box from above once the table grows past the settled line', function()
      emit(events.prompt('hi'))
      stream('intro\n\n| a | b |\n| - | - |', 100)
      stream('\n| 1 | 2 |', 100)

      local streamed = drawn(buf)
      local whole = vim.api.nvim_create_buf(false, true)

      vim.api.nvim_win_set_buf(0, whole)
      Document(whole):write(blocks.build(history))

      eq(drawn(whole), streamed)
      vim.api.nvim_win_set_buf(0, buf)
      vim.api.nvim_buf_delete(whole, { force = true })
    end)

    it('draws the same marks as a reply written in one go, fences and all', function()
      local text = table.concat({
        '# Heading',
        '',
        'Some **bold** and `code`.',
        '',
        '- one',
        '- two',
        '',
        '```lua',
        'local a = 1',
        '',
        'return a',
        '```',
        '',
        '| a | b |',
        '| - | - |',
        '| 1 | 2 |',
        '',
        '> quoted',
        '',
        '| c | d |',
        '| - | - |',
        '| 3 | 4 |',
        '',
        'after the table',
        '',
        'last line',
      }, '\n')

      emit(events.prompt('hi'))
      stream(text, 7)

      local streamed = drawn(buf)
      local whole = vim.api.nvim_create_buf(false, true)

      vim.api.nvim_win_set_buf(0, whole)
      Document(whole):write(blocks.build(history))

      eq(drawn(whole), streamed)
      vim.api.nvim_win_set_buf(0, buf)
      vim.api.nvim_buf_delete(whole, { force = true })
    end)
  end)

  it('drops what it drew for a block once it scrolls out of view, and draws it again on return', function()
    local Renderer = require('ui.markdown.Renderer')

    for i = 1, 6 do
      emit(events.prompt('ask ' .. i))
      emit({ kind = 'message', text = 'reply **' .. i .. '**' })
    end

    local prompt, reply, last = document.blocks[2], document.blocks[3], document.blocks[#document.blocks]
    local ranges = { { 0, #document.lines } }

    document.visible_ranges = function()
      return ranges
    end

    document:decorate_visible()

    local function drawn(namespace, block)
      return #vim.api.nvim_buf_get_extmarks(buf, namespace, { block.start, 0 }, { block.finish - 1, -1 }, {})
    end

    assert.is_true(drawn(Document.NAMESPACE, prompt) > 0)
    assert.is_true(drawn(Renderer.NAMESPACE, reply) > 0)

    ranges = { { last.start, last.finish } }
    document:decorate_visible()

    eq(0, drawn(Document.NAMESPACE, prompt))
    eq(0, drawn(Renderer.NAMESPACE, reply))
    assert.is_true(document:has_pending(prompt.start, prompt.finish))

    ranges = { { prompt.start, reply.finish } }
    document:decorate_visible()

    assert.is_true(drawn(Document.NAMESPACE, prompt) > 0)
    assert.is_true(drawn(Renderer.NAMESPACE, reply) > 0)
    assert.is_false(document:has_pending(prompt.start, prompt.finish))

    ranges = {}
    document:decorate_visible()

    eq(0, drawn(Document.NAMESPACE, prompt))
    eq(0, drawn(Renderer.NAMESPACE, reply))
  end)

  it('leaves what it drew in place while a write sees a view that has not settled', function()
    local Renderer = require('ui.markdown.Renderer')

    for i = 1, 6 do
      emit(events.prompt('ask ' .. i))
      emit({ kind = 'message', text = 'reply **' .. i .. '**' })
    end

    local reply, last = document.blocks[3], document.blocks[#document.blocks]
    local ranges = { { 0, #document.lines } }

    document.visible_ranges = function()
      return ranges
    end

    document:decorate_visible()

    local renders = 0
    local render = document.renderer.render

    document.renderer.render = function(...)
      renders = renders + 1
      return render(...)
    end

    local function drawn()
      return #vim.api.nvim_buf_get_extmarks(buf, Renderer.NAMESPACE, { reply.start, 0 }, { reply.finish - 1, -1 }, {})
    end

    for i = 1, 3 do
      ranges = { { last.start, last.finish } }
      emit({ kind = 'message', text = ' more ' .. i })
      ranges = { { 0, #document.lines } }
      document:decorate_visible()
    end

    assert.is_true(drawn() > 0)
    eq(3, renders)

    ranges = { { last.start, last.finish } }
    document:decorate_visible()

    eq(0, drawn())
  end)

  it('keeps only the marks near the viewport as it scrolls through a long transcript', function()
    for i = 1, 30 do
      emit(events.prompt('ask ' .. i))
      emit({ kind = 'message', text = 'reply **' .. i .. '**' })
    end

    local ranges

    document.visible_ranges = function()
      return ranges
    end

    local peak = 0

    for i = 2, #document.blocks do
      ranges = { { document.blocks[i].start, document.blocks[i].finish } }
      document:decorate_visible()

      peak = math.max(peak, #vim.api.nvim_buf_get_extmarks(buf, Document.NAMESPACE, 0, -1, {}))
    end

    assert.is_true(peak < 50)
  end)

  it('rewrites everything after reset', function()
    emit(events.prompt('hi'))
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
    vim.bo[buf].modifiable = false

    document:reset()
    document:write(blocks.build(history))

    eq({ '# untitled', '', '> hi', '' }, lines(buf))
  end)

  it('after reset rewrites only from the first line the buffer gets wrong', function()
    emit(events.prompt('one'))
    emit(events.prompt('two'))

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, -2, -1, false, { 'edited' })
    vim.bo[buf].modifiable = false

    local writes = {}

    vim.api.nvim_buf_attach(buf, false, {
      on_lines = function(_, _, _, first)
        writes[#writes + 1] = first
      end,
    })

    document:reset()
    document:write(blocks.build(history))

    eq({ #lines(buf) - 1 }, writes)
    eq('', lines(buf)[#lines(buf)])
  end)

  it('finds the block under a row', function()
    emit(events.prompt('hi'))
    emit({ kind = 'tool_call', id = 't1', title = 'Read', diffs = {} })

    eq(Block.KIND.prompt, document:block_at(2).kind)
    eq('t1', document:block_at(4).id)
  end)

  local function texts(row)
    local out = {}

    for _, mark in
      ipairs(vim.api.nvim_buf_get_extmarks(buf, Document.NAMESPACE, { row, 0 }, { row, -1 }, { details = true }))
    do
      for _, chunk in ipairs(mark[4].virt_text or {}) do
        out[#out + 1] = chunk[1]
      end
    end

    return table.concat(out, '|')
  end

  local function diff_rows(path, status)
    local edits = EditLog(buffers.lines_of)

    history = history or {}

    local function build()
      document:write(blocks.build(history, nil, { edits = edits }))

      local block = document.blocks[3]
      local rows = {}

      for offset, line in ipairs(block.lines) do
        rows[line] = block.start + offset - 1
      end

      return { block = block, rows = rows }
    end

    events.append(history, {
      kind = 'tool_call',
      id = 't1',
      name = 'Edit',
      status = status,
      diffs = { { path = path, old = 'local a = 1\nlocal b = 2\n', new = 'local a = 1\nlocal c = 2\n' } },
    })

    local rendered = build()
    return { build = build, block = rendered.block, rows = rendered.rows }
  end

  it('numbers an edit by where it sits in the file, coloured by its language', function()
    local path = vim.fn.tempname() .. '.lua'

    vim.fn.writefile({ '-- a', '', '', '', 'local a = 1', 'local c = 2' }, path)

    local build_result = diff_rows(path, Block.STATUS.completed)
    local block, rows = build_result.block, build_result.rows

    assert.is_truthy(texts(rows['local b = 2']):find('  6 ', 1, true))
    assert.is_truthy(texts(rows['local c = 2']):find('  6 ', 1, true))
    assert.is_truthy(texts(rows['local a = 1']):find('  5 ', 1, true))
    eq(6, Block.file_line(block, rows['local c = 2']))

    local syntax = vim.tbl_filter(
      function(mark)
        return mark[4].hl_group and mark[4].hl_group:sub(1, 1) == '@'
      end,
      vim.api.nvim_buf_get_extmarks(
        buf,
        Document.NAMESPACE,
        { rows['local c = 2'], 0 },
        { rows['local c = 2'], -1 },
        { details = true }
      )
    )

    assert.is_true(#syntax > 0)
    assert.is_truthy(texts(document.blocks[2].start):find('+1', 1, true))
    vim.fn.delete(path)
  end)

  it('numbers an edit from the file before it lands while it waits for permission, then from after', function()
    local path = vim.fn.tempname() .. '.lua'

    vim.fn.writefile({ '-- a', '', 'local a = 1', 'local b = 2' }, path)

    local build_result = diff_rows(path)
    local build, rows = build_result.build, build_result.rows

    assert.is_truthy(texts(rows['local c = 2']):find('  4 ', 1, true))

    vim.fn.writefile({ '-- a', '', '', 'local a = 1', 'local c = 2' }, path)
    events.append(history, { kind = 'tool_update', id = 't1', status = Block.STATUS.completed, diffs = {} })

    local block_result = build()
    local after = block_result.rows

    assert.is_truthy(texts(after['local c = 2']):find('  5 ', 1, true))
    vim.fn.delete(path)
  end)

  it('leaves an edit unnumbered when it cannot be found in the file', function()
    local build_result = diff_rows('/nowhere/a.lua')
    local block, rows = build_result.block, build_result.rows

    assert.is_falsy(texts(rows['local c = 2']):find('%d'))
    assert.is_nil(Block.file_line(block, rows['local c = 2']))
  end)

  it('folds long output but leaves thoughts to their preview', function()
    local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 10)), '\n')

    emit({ kind = 'thought', text = 'a\nb' })
    emit({ kind = 'tool_call', id = 't1', name = 'Grep', category = 'search', diffs = {} })
    emit({ kind = 'tool_update', id = 't1', status = Block.STATUS.completed, output = output, diffs = {} })

    local thought, tool = document.blocks[2], document.blocks[3]

    eq('0', document:fold_level(thought.start))
    eq('0', document:fold_level(thought.start + 1))
    eq('0', document:fold_level(thought.start + 2))
    eq('>1', document:fold_level(tool.start + 2 + require('agent_ui.settings.transcript'):get('preview_lines')))
    eq('0', document:fold_level(tool.start + 2))
  end)

  it('ends a turn with what happened, how long it took and how many tools ran', function()
    local history_times = { 0, 1000, 13000 }

    history = {}
    events.append(history, events.prompt('go'))
    events.append(history, { kind = 'tool_call', id = 't1', name = 'Read', diffs = {} })
    events.append(history, events.stop('end_turn'))
    document:write(blocks.build(history, nil, { times = history_times }))

    assert.is_truthy(texts(document.blocks[4].start):find(' 13s · 1 tool| |──', 1, true))
  end)

  it('shows a working line only while the turn runs', function()
    local status = function()
      local marks = vim.api.nvim_buf_get_extmarks(buf, Document.STATUS_NAMESPACE, 0, -1, { details = true })
      if not marks[1] then return nil end

      local parts = {}

      for _, chunk in ipairs(marks[1][4].virt_lines[2]) do
        parts[#parts + 1] = chunk[1]
      end

      return table.concat(parts)
    end

    history = { events.prompt('go') }
    document:write(blocks.build(history), { running = true, started = vim.uv.now() })
    assert.is_truthy(status():find('interrupt', 1, true))

    document:write(blocks.build(history), { running = false })
    eq(nil, status())
  end)

  it('marks each prompt with the prompt icon and says when one steered the turn', function()
    local function overlay(row)
      for _, mark in
        ipairs(vim.api.nvim_buf_get_extmarks(buf, Document.NAMESPACE, { row, 0 }, { row, -1 }, { details = true }))
      do
        if mark[4].virt_text_pos == 'overlay' then return mark[4].virt_text[1][1] end
      end
    end

    history = {}
    events.append(history, events.prompt('one'))
    events.append(history, { kind = 'message', text = 'reply' })
    events.append(history, events.prompt('change course', { steered = true }))
    document:write(blocks.build(history))

    local first, reply, steered = document.blocks[2], document.blocks[3], document.blocks[4]

    eq(theme.PROMPT_ICON, overlay(first.start))
    eq(reply.start, first.finish)
    assert.is_truthy(texts(steered.start):find('steered', 1, true))
  end)

  it('says when a running turn is waiting for permission, on the tool and the working line', function()
    history = {
      events.prompt('go'),
      { kind = 'tool_call', id = 't1', name = 'Edit', title = 'Edit a.lua', status = Block.STATUS.pending, diffs = {} },
    }
    document:write(blocks.build(history), {
      running = true,
      started = vim.uv.now(),
      waiting = { { id = 't1', tool = 'Edit', title = 'Edit a.lua' } },
    })

    local status = vim.api.nvim_buf_get_extmarks(buf, Document.STATUS_NAMESPACE, 0, -1, { details = true })[1]
    local line = vim.tbl_map(function(chunk)
      return chunk[1]
    end, status[4].virt_lines[2])

    local waiting = vim.tbl_map(function(glyph)
      return glyph .. ' '
    end, indicators.GLYPHS.waiting)

    assert.truthy(vim.tbl_contains(indicators.GLYPHS.waiting, line[2]))
    eq('UiWarn', status[4].virt_lines[2][2][2])
    eq('waiting for you: ', line[4])
    eq('Edit a.lua', line[5])
    assert.truthy(vim.tbl_filter(function(glyph)
      return texts(document.blocks[3].start):find(glyph, 1, true)
    end, waiting)[1])
    assert.is_truthy(texts(document.blocks[3].start):find('waiting for you', 1, true))
  end)

  it('draws a sub-agent\'s work with a gutter, folded as one under its tool, with deeper folds inside', function()
    local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 10)), '\n')

    history = {}
    events.append(history, { kind = 'tool_call', id = 'task1', name = 'Task', diffs = {} })
    events.append(
      history,
      { kind = 'tool_call', id = 'inner', name = 'Grep', category = 'search', parent = 'task1', diffs = {} }
    )
    events.append(
      history,
      { kind = 'tool_update', id = 'inner', status = Block.STATUS.completed, output = output, diffs = {} }
    )
    events.append(history, { kind = 'message', text = 'report', parent = 'task1' })
    events.append(history, { kind = 'tool_update', id = 'task1', status = Block.STATUS.completed, diffs = {} })
    events.append(history, { kind = 'message', text = 'parent done' })
    document:write(blocks.build(history))

    local task, inner, report = document.blocks[2], document.blocks[3], document.blocks[4]

    assert.is_truthy(texts(inner.start):find(theme.BRANCH, 1, true))
    assert.is_truthy(texts(report.start):find(theme.GUTTER, 1, true))
    assert.is_falsy(texts(task.start):find(theme.GUTTER, 1, true))
    assert.is_truthy(texts(task.start):find('1 tool', 1, true))

    history[#history + 1] =
      { kind = 'tool_call', id = 'read', name = 'Read', category = 'read', parent = 'task1', diffs = {} }
    history[#history + 1] =
      { kind = 'tool_update', id = 'read', status = Block.STATUS.completed, output = 'a\nb', diffs = {} }
    document:write(blocks.build(history))

    local read

    for _, block in ipairs(document.blocks) do
      if block.id == 'read' then read = block end
    end

    eq('parent done', document.blocks[#document.blocks].lines[1])
    eq(1, read.depth)

    assert.is_truthy(texts(read.start):find(theme.BRANCH_END, 1, true))
    assert.is_truthy(texts(read.start):find('2 lines', 1, true))

    eq('>1', document:fold_level(inner.start))
    eq('1', document:fold_level(inner.start + 1))
    eq('>2', document:fold_level(inner.start + 2 + require('agent_ui.settings.transcript'):get('preview_lines')))
    eq('1', document:fold_level(report.start))
    eq('0', document:fold_level(document.blocks[#document.blocks].start))
  end)

  it('folds a running sub-agent\'s children to level 0 while its own output folds stay open', function()
    local output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 10)), '\n')

    history = {}
    events.append(history, { kind = 'tool_call', id = 'task1', name = 'Task', diffs = {} })
    events.append(
      history,
      { kind = 'tool_call', id = 'inner', name = 'Grep', category = 'search', parent = 'task1', diffs = {} }
    )
    events.append(
      history,
      { kind = 'tool_update', id = 'inner', status = Block.STATUS.completed, output = output, diffs = {} }
    )
    events.append(history, { kind = 'message', text = 'report', parent = 'task1' })
    document:write(blocks.build(history))

    local inner, report = document.blocks[3], document.blocks[4]

    eq('0', document:fold_level(inner.start))
    eq('0', document:fold_level(inner.start + 1))
    eq('>1', document:fold_level(inner.start + 2 + require('agent_ui.settings.transcript'):get('preview_lines')))
    eq('0', document:fold_level(report.start))
  end)

  it('keeps a held row in place when a subagent writes above it in a short transcript', function()
    local Following = require('agent_ui.transcript.view.Following')

    emit(events.prompt('go'))
    emit({ kind = 'tool_call', id = 'task', title = 'Task', status = 'in_progress' })
    emit({ kind = 'message', text = 'line a\n\nline b\n\nline c\n\nline d' })

    local row

    for i, line in ipairs(lines(buf)) do
      if line:find('line c', 1, true) then row = i - 1 end
    end

    local held = lines(buf)[row + 1]
    local id = vim.api.nvim_buf_set_extmark(buf, Following.ANCHOR, row, 0, {})

    emit({ kind = 'message', text = 'from the child', parent = 'task' })

    local now = vim.api.nvim_buf_get_extmark_by_id(buf, Following.ANCHOR, id, {})[1]

    eq(held, lines(buf)[now + 1])
    assert.is_true(now > row)
    vim.api.nvim_buf_del_extmark(buf, Following.ANCHOR, id)
  end)

  it('redecorates one decorated block on demand, and ignores an index with no block', function()
    emit(events.prompt('hello'))

    local calls = {}

    document._decorate = function(_, block)
      calls[#calls + 1] = block
    end

    document:redecorate(99)
    eq({}, calls)

    document:redecorate(1)
    eq(1, #calls)
  end)
end)
