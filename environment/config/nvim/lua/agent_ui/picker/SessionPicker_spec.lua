local object = require('core.utils.object')
local hub = require('agent_ui.session.hub')
local surfaces = require('surfaces')
local Tile = require('ui.pixel.Tile')
local agent = require('agent_ui.agents')
local async = require('agent_ui.async')
local graphics = require('core.editor.graphics')
local clock = require('ui.clock')
local indicators = require('ui.pixel.indicators')
local jsonrpc = require('acp.jsonrpc')
local SessionPicker = require('agent_ui.picker.SessionPicker')
local fake_agent = require('agent_ui.servers.acp.fake_agent')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)

local FORKABLE = {
  initialize = function(message)
    return {
      jsonrpc.result(message.id, {
        protocolVersion = 1,
        agentCapabilities = {
          loadSession = true,
          sessionCapabilities = { list = {}, close = {}, resume = {}, delete = {}, fork = {}, systemPrompt = {} },
        },
      }),
    }
  end,
}

local function settle(predicate)
  vim.wait(1000, predicate, 10)
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local function stub_pixels(available)
  Tile.available = function()
    return available
  end
  graphics.upload = function() end
  graphics.delete = function() end
end

local function open()
  local picker = SessionPicker.launch({ dir = '/w' })

  settle(function()
    return #picker._stored > 0 and picker._listing == nil
  end)

  return picker
end

local function record_extmarks(element)
  local placed = {}
  local original = element.place_extmark_text

  element.place_extmark_text = function(self, opts)
    placed[#placed + 1] = opts

    return original(self, opts)
  end

  return placed
end

local function overlays(placed)
  local out = {}

  for _, opts in ipairs(placed) do
    if opts.pos == 'overlay' then out[#out + 1] = opts end
  end

  return out
end

local function glitches(element)
  local namespace = vim.api.nvim_get_namespaces()['agent_ui.session_picker.glitch']

  if not namespace then return {} end

  local buffer = element:get_buffer()
  local marks = vim.api.nvim_buf_get_extmarks(buffer.bufnr, namespace, 0, -1, { details = true })

  return vim.tbl_filter(function(mark)
    local text = mark[4].virt_text

    return text and text[1] and text[1][1]:find('[░▒▓▚▞]') ~= nil
  end, marks)
end

describe('agent_ui.picker.SessionPicker:', function()
  local fake, original, agent_names

  local function list_lines(picker)
    return picker._body.elements.list:get_lines()
  end

  local function line_with(picker, needle)
    for _, line in ipairs(list_lines(picker)) do
      if line:find(needle, 1, true) then return line end
    end
  end

  before_each(function()
    async.drain()
    hub.shutdown()
    surfaces.close_all()
    require('agent_ui.picker.stored_cache').clear()
    agent.load('/nonexistent')
    hub.config = object.deep_copy(defaults)
    hub.config.agent = 'claude'
    hub.config.spawn = function()
      fake = fake_agent.new(FORKABLE)
      fake.stored = { { sessionId = 'old', cwd = '/w', title = 'Yesterday', updatedAt = '2026-10-17T09:30:00Z' } }

      return fake
    end
    agent_names = agent.get_names
    agent.get_names = function()
      return { 'claude' }
    end
    original = { available = Tile.available, upload = graphics.upload, delete = graphics.delete }
    vim.cmd('silent! tabonly!')
    vim.cmd('silent! only!')
  end)

  after_each(function()
    indicators.stop()
    clock.stop()
    Tile.drain()
    Tile.available, graphics.upload, graphics.delete = original.available, original.upload, original.delete
    agent.get_names = agent_names
    surfaces.close_all()
    async.drain()
    hub.shutdown()
    agent.load('/nonexistent')
    hub.config = object.deep_copy(defaults)
  end)

  describe('as a swarm tree', function()
    local function swarm()
      local lead = hub.start({ dir = '/w' }):wait()
      local scout = hub.start({ dir = '/w', parent = lead.key }):wait()
      local loner = hub.start({ dir = '/w' }):wait()

      lead.subagents.children.t1 = { id = 't1', title = 'grep the rows', state = 'running', tool = 't1' }
      lead.subagents.seen.t1 = 1
      scout:transition('running')

      return { lead = lead, scout = scout, loner = loner }
    end

    it('nests a session\'s children and subagents under it, in the order they started', function()
      local lead_result = swarm()
      local lead, scout, loner = lead_result.lead, lead_result.scout, lead_result.loner
      local picker = open()
      local labels = vim.tbl_map(function(row)
        return row.subagent and row.subagent.id or (row.session and row.session.key) or row.action
      end, picker._filtered)

      eq({ 'new', lead.key, scout.key, 't1', loner.key }, vim.list_slice(labels, 1, 5))
      assert.is_truthy(line_with(picker, '├ '):find(require('agent_ui.types.session').label(scout), 1, true))
      assert.is_truthy(line_with(picker, '└ '):find('grep the rows', 1, true))
      assert.is_truthy(line_with(picker, 'Live 3'))
      assert.is_truthy(line_with(picker, '▾ '))
    end)

    it('keeps every row in place while the sessions change state', function()
      local lead_result = swarm()
      local lead, scout, loner = lead_result.lead, lead_result.scout, lead_result.loner
      local picker = open()

      local function order()
        return vim.tbl_map(function(row)
          return row.subagent and row.subagent.id or (row.session and row.session.key) or row.action
        end, picker._filtered)
      end

      local before = order()

      loner:transition('running')
      lead.subagents.children.t2 = { id = 't2', title = 'read the spec', state = 'running', tool = 't2' }
      lead.subagents.seen.t2 = 2
      picker:refresh()

      local after = order()

      lead.subagents.seen.t1 = 9
      scout:transition('idle')
      picker:refresh()

      eq({ 'new', lead.key, scout.key, 't1', 't2', loner.key }, vim.list_slice(after, 1, 6))
      eq(after, order())
      eq(vim.list_slice(before, 1, 4), vim.list_slice(after, 1, 4))
    end)

    it('folds a swarm into its lead, saying what runs inside, and unfolds it again', function()
      local lead_result = swarm()
      local lead, scout = lead_result.lead, lead_result.scout
      local picker = open()

      picker._selected = 3
      picker:fold()

      eq(lead, picker._filtered[picker._selected].session)
      assert.is_nil(line_with(picker, 'grep the rows'))
      assert.is_truthy(line_with(picker, '▸ '):find('1 inside', 1, true))
      assert.is_truthy(picker._filtered[picker._selected].meta:find('^1 inside · 1 working · claude'))

      picker:fold(true)

      assert.is_truthy(line_with(picker, 'grep the rows'))
      eq(scout, picker._filtered[3].session)
    end)

    it('keeps the selected row selected when the tree changes under it', function()
      local lead = swarm().lead
      local picker = open()

      picker._selected = 4
      lead.subagents.children.t0 = { id = 't0', title = 'newer one', state = 'running', tool = 't0' }
      lead.subagents.seen.t0 = 2
      picker:refresh()

      eq('t1', picker._filtered[picker._selected].subagent.id)
    end)

    it('lists sessions flat while searching', function()
      swarm()

      local picker = open()

      picker:query('grep')

      assert.is_nil(line_with(picker, '├ '))
    end)
  end)

  describe('messaging a session', function()
    local inbox = require('agent_ui.picker.inbox')

    local function pick(picker, session)
      for i, row in ipairs(picker._filtered) do
        if row.session == session and not row.subagent then picker._selected = i end
      end
    end

    local function input_line(picker)
      return picker._body.elements.input:get_lines()[1]
    end

    it('sends an idle session a plain prompt and steers a busy one, then goes back to search', function()
      local idle = hub.start({ dir = '/w' }):wait()
      local busy = hub.start({ dir = '/w' }):wait()

      busy:transition('running')

      local picker = open()

      pick(picker, idle)
      picker:compose()

      eq('to ' .. idle.key .. ' > ', input_line(picker))
      assert.is_truthy(picker._body.elements.footer:get_lines()[1]:find('send to ' .. idle.key, 1, true))

      picker:send('look at the picker')

      assert.is_nil(picker._compose)
      eq('> ', input_line(picker))
      settle(function()
        return #idle.history > 0
      end)
      eq('look at the picker', idle.history[1].text)

      pick(picker, busy)
      picker:compose()
      picker:send('stop and run the specs')

      local last = busy.history[#busy.history]

      eq({ 'stop and run the specs', true }, { last.text, last.steered })
      assert.is_truthy(busy:steering():take()[1]:find('stop and run the specs', 1, true))
    end)

    it('keeps the recipient and draft through navigation and reads the final edit on Enter', function()
      local idle = hub.start({ dir = '/w' }):wait()
      local picker = open()
      pick(picker, idle)
      local selected = picker._selected
      picker:compose()
      local input = picker._body.elements.input
      local prompt = input_line(picker)
      input:set_lines({ prompt .. 'hello' })
      picker:compose()
      picker:move('down')
      picker:set_mode('agents')
      eq(selected, picker._selected)
      press('<Esc>')
      picker:compose()
      eq(prompt .. 'hello', input_line(picker))
      input:set_lines({ prompt .. 'hello world' })
      picker:select()
      settle(function()
        return #idle.history > 0
      end)
      eq('hello world', idle.history[1].text)
      pick(picker, idle)
      picker:compose()
      eq(prompt, input_line(picker))
    end)

    it('leaves message mode on <Esc> without closing', function()
      hub.start({ dir = '/w' }):wait()

      local picker = open()

      pick(picker, picker._live[1])
      picker:compose()
      press('<Esc>')

      eq(true, picker:is_open())
      assert.is_nil(picker._compose)
      eq('> ', input_line(picker))
    end)

    it('lifts a session that answered while you were away above idle ones, saying so', function()
      local answered = hub.start({ dir = '/w' }):wait()
      local quiet = hub.start({ dir = '/w' }):wait()

      inbox.seen = {}
      answered.turn_ended = require('core.Timer').now()

      local picker = open()
      local first, second = picker._filtered[2], picker._filtered[3]

      eq({ answered, quiet }, { first.session, second.session })
      eq(true, first.unread)
      assert.is_truthy(first.meta:find('^new reply'))

      inbox.read(answered)
      picker:refresh()

      for _, row in ipairs(picker._filtered) do
        if row.session == answered then assert.is_nil(row.unread) end
      end
    end)
  end)

  describe('previewing a transcript', function()
    local function preview_text(picker)
      return table.concat(picker._body.elements.preview:get_lines(), '\n')
    end

    local function pick(picker, session)
      for i, row in ipairs(picker._filtered) do
        if row.session == session and not row.subagent then picker._selected = i end
      end

      picker:_draw_detail()
    end

    it(
      'renders the selected session\'s latest turns with the transcript\'s own renderer, and follows the selection',
      function()
        local first = hub.start({ dir = '/w' }):wait()
        local second = hub.start({ dir = '/w' }):wait()

        for _, text in ipairs({ 'an old turn', 'the middle turn', 'the newest turn' }) do
          hub.send(first, text)
          settle(function()
            return not first:running()
          end)
        end

        hub.send(second, 'something else')
        settle(function()
          return not second:running()
        end)

        local picker = open()

        pick(picker, first)

        local text = preview_text(picker)

        assert.is_truthy(text:find('the newest turn', 1, true))
        assert.is_truthy(text:find('the middle turn', 1, true))
        assert.is_nil(text:find('an old turn', 1, true))
        assert.is_nil(text:find('something else', 1, true))

        pick(picker, second)

        assert.is_truthy(preview_text(picker):find('something else', 1, true))
        assert.is_nil(preview_text(picker):find('the newest turn', 1, true))
      end
    )

    it('folds long tool output in the preview pane and divides it from the list', function()
      local session = hub.start({ dir = '/w' }):wait()

      hub.send(session, 'inspect')
      settle(function()
        return not session:running()
      end)

      local picker = open()
      pick(picker, session)

      local preview_win = picker._body.elements.preview:get_window()
      local border = preview_win:get_config().border

      eq('expr', preview_win:get_option('foldmethod'))
      eq(true, preview_win:get_option('foldenable'))
      eq('│', type(border[8]) == 'table' and border[8][1] or border[8])
    end)

    it('keeps up with a turn that lands while the picker is open, scrolled to its end', function()
      local session = hub.start({ dir = '/w' }):wait()
      local picker = open()

      pick(picker, session)
      hub.send(session, 'arrived late')
      settle(function()
        return not session:running()
      end)
      picker:refresh()

      local element = picker._body.elements.preview

      assert.is_truthy(preview_text(picker):find('arrived late', 1, true))
      eq(#element:get_lines(), element:get_cursor()[1])
    end)

    it('streams a message as its chunks merge into one event, without waiting for a refresh', function()
      local EVENT = require('agent_ui.types.events').KIND
      local session = hub.start({ dir = '/w' }):wait()

      hub.send(session, 'first')
      settle(function()
        return not session:running()
      end)

      local picker = open()

      pick(picker, session)
      session:emit({ kind = EVENT.message, text = 'streamed ' })
      assert.is_true(vim.wait(500, function()
        return preview_text(picker):find('streamed', 1, true) ~= nil
      end, 5))

      local count = #session.history

      session:emit({ kind = EVENT.message, text = 'and merged' })

      eq(count, #session.history)
      assert.is_true(vim.wait(500, function()
        return preview_text(picker):find('streamed and merged', 1, true) ~= nil
      end, 5))
    end)

    it('reuses the older turn from its cache while the last turn streams', function()
      local EVENT = require('agent_ui.types.events').KIND
      local session = hub.start({ dir = '/w' }):wait()

      for _, text in ipairs({ 'turn one', 'turn two', 'turn three' }) do
        hub.send(session, text)
        settle(function()
          return not session:running()
        end)
      end

      local picker = open()

      pick(picker, session)

      local starts = session.log.turns.starts
      local cached = picker._preview_cache[starts[#starts - 1]]

      assert.is_not_nil(cached)

      session:emit({ kind = EVENT.message, text = 'streaming more' })
      picker:_draw_detail()

      eq(cached, picker._preview_cache[starts[#starts - 1]])
      assert.is_truthy(preview_text(picker):find('streaming more', 1, true))
    end)

    it('does not reuse another session\'s cached turns', function()
      local first = hub.start({ dir = '/w' }):wait()
      local second = hub.start({ dir = '/w' }):wait()

      for _, text in ipairs({ 'first one', 'first two', 'first three' }) do
        hub.send(first, text)
        settle(function()
          return not first:running()
        end)
      end

      for _, text in ipairs({ 'second one', 'second two', 'second three' }) do
        hub.send(second, text)
        settle(function()
          return not second:running()
        end)
      end

      local picker = open()

      pick(picker, first)

      local cached = picker._preview_cache
      local starts = first.log.turns.starts

      assert.is_not_nil(cached[starts[#starts - 1]])

      pick(picker, second)

      assert.are_not.equal(cached, picker._preview_cache)
      assert.are_not.equal(cached[starts[#starts - 1]], picker._preview_cache[starts[#starts - 1]])
      assert.is_truthy(preview_text(picker):find('second three', 1, true))
      assert.is_nil(preview_text(picker):find('first three', 1, true))
    end)

    it('shows a stored session\'s details in the same pane, and the transcript again on a live one', function()
      local session = hub.start({ dir = '/w' }):wait()

      hub.send(session, 'live words')
      settle(function()
        return not session:running()
      end)

      local picker = open()

      picker:query('Yesterday')

      assert.is_truthy(preview_text(picker):find('Yesterday', 1, true))
      eq(nil, picker._unwatch)

      picker:query('')
      pick(picker, session)

      local element = picker._body.elements.preview

      assert.is_truthy(preview_text(picker):find('live words', 1, true))
      assert.is_nil(preview_text(picker):find('Yesterday', 1, true))
      local titles = vim.tbl_filter(function(mark)
        return mark[4].hl_group == 'UiTitle'
      end, vim.api.nvim_buf_get_extmarks(element:get_buffer().bufnr, -1, 0, -1, { details = true }))

      eq(0, #titles)
    end)

    it('describes the new-session row instead of a transcript', function()
      hub.start({ dir = '/w' }):wait()

      local picker = open()

      picker._selected = 1
      picker:_draw_detail()

      assert.is_truthy(preview_text(picker):find('Start a conversation', 1, true))
      eq(nil, picker._unwatch)
    end)
  end)

  it('shows the scoped directory in the title bar and keeps the footer short behind <C-k>', function()
    local picker = open()
    local title_marks = vim.api.nvim_buf_get_extmarks(picker._body.elements.title:get_buffer().bufnr, -1, 0, -1, {
      details = true,
    })
    local has_dir = false
    for _, mark in ipairs(title_marks) do
      for _, chunk in ipairs(mark[4].virt_text or {}) do
        if chunk[1]:find('/w', 1, true) then has_dir = true end
      end
    end
    assert.is_true(has_dir)

    local footer = picker._body.elements.footer:get_lines()[1]

    assert.is_truthy(footer:find('<C-k> keys', 1, true))
    assert.is_falsy(footer:find('<C-f> fork', 1, true))

    press('<C-k>')
    footer = picker._body.elements.footer:get_lines()[1]

    assert.is_truthy(footer:find('<C-f> fork', 1, true))
    assert.is_truthy(footer:find('<C-x> delete', 1, true))
  end)

  it('lets the user type a question mark into the filter', function()
    local picker = open()
    local input = picker._body.elements.input:get_buffer().bufnr
    local mapped = vim.tbl_filter(function(map)
      return map.lhs == '?'
    end, vim.api.nvim_buf_get_keymap(input, 'i'))

    eq({}, mapped)
  end)

  it('forks the selected stored session through its agent', function()
    local picker = open()

    picker:query('Yesterday')
    press('<C-f>')
    settle(function()
      return fake.forked ~= nil
    end)

    eq('old', fake.forked.source)
  end)

  it('does not fork the new-session row', function()
    local picker = open()

    picker:fork()

    eq(nil, fake.forked)
    assert.is_truthy(picker:snapshot():find('New session', 1, true))
  end)

  it('requires fresh confirmation when another agent has the same session id', function()
    local picker = open()
    picker:query('Yesterday')
    picker:delete()
    local other = object.deep_copy(picker._stored[1])
    other.agent = 'other'
    picker._stored = { other }
    picker:refresh()
    picker:delete()
    eq(nil, (fake:sent_method('session/delete')))
    eq(other, picker._pending_delete.entry)
  end)

  it('deletes a stored session only on a second press of the delete key', function()
    local picker = open()

    picker:query('Yesterday')
    press('<C-x>')

    assert.is_truthy(picker:snapshot():find('Yesterday', 1, true))
    eq(nil, (fake:sent_method('session/delete')))

    press('<C-x>')
    settle(function()
      return fake:sent_method('session/delete') ~= nil
    end)

    eq('old', fake:sent_method('session/delete').params.sessionId)
    settle(function()
      return #picker._stored == 0
    end)
    eq(0, #picker._stored)
  end)

  it('does not delete the new-session row', function()
    local picker = open()

    press('<C-x>')
    press('<C-x>')
    vim.wait(50, function()
      return false
    end)

    eq(nil, (fake:sent_method('session/delete')))
    assert.is_truthy(picker:snapshot():find('New session', 1, true))
  end)

  it('overlays the state indicator on an idle live row when pixels are available', function()
    stub_pixels(true)

    hub.start({ dir = '/w' }):wait()

    local picker = open()
    local placed = record_extmarks(picker._body.elements.list)

    picker._drawn = nil
    picker:refresh()

    local found = overlays(placed)

    eq(1, #found)
    eq({ row = 2, col = 1, pos = 'overlay' }, { row = found[1].row, col = found[1].col, pos = found[1].pos })
    eq({ indicators.chunk('idle', 'muted') }, found[1].texts)
  end)

  it('places no overlay without pixels', function()
    stub_pixels(false)

    local live = hub.start({ dir = '/w' }):wait()

    live.running = function()
      return true
    end

    local picker = open()
    local placed = record_extmarks(picker._body.elements.list)

    picker._drawn = nil
    picker:refresh()

    eq({}, overlays(placed))
  end)

  local function talk(live, prompt, reply)
    live.log:append({ kind = 'prompt', text = prompt })
    live.log:append({ kind = 'message', text = reply })
  end

  it('aligns a live row\'s state, model, cost and time with the table header in display cells', function()
    local columns = vim.o.columns
    local lead = hub.start({ dir = '/w' }):wait()

    hub.start({ dir = '/w', parent = lead.key }):wait()
    hub.start({ dir = '/w' }):wait()

    vim.o.columns = 160

    local picker = open()
    local lines = list_lines(picker)

    vim.o.columns = columns

    local function span(line, value, from)
      local at = assert(line:find(value, from or 1, true))
      local start = vim.fn.strdisplaywidth(line:sub(1, at - 1))

      return { line = at, start = start, finish = start + vim.fn.strdisplaywidth(value) }
    end

    local header = line_with(picker, 'SESSION')
    local heads = {
      { label = 'STATE' },
      { label = 'MODEL' },
      { label = 'COST', right = true },
      { label = 'TIME', right = true },
    }

    for _, head in ipairs(heads) do
      local line_result = span(header, head.label)
      local start, stop = line_result.start, line_result.finish

      head.start, head.stop = start, stop
    end

    local live = vim.tbl_filter(function(row)
      return row.columns ~= nil
    end, picker._filtered)

    eq(3, #live)
    eq(
      { '—', '—', '—' },
      vim.tbl_map(function(cell)
        return cell.text
      end, vim.list_slice(live[1].columns, 2))
    )

    for i, row in ipairs(picker._filtered) do
      if row.columns then
        local line = lines[picker._line_of[i]]
        local from = 1

        for k, cell in ipairs(row.columns) do
          local line_result = span(line, cell.text, from)
          local at, start, stop = line_result.line, line_result.start, line_result.finish

          from = at + #cell.text

          if heads[k].right then
            eq(heads[k].stop, stop)
          else
            eq(heads[k].start, start)
          end
        end
      end
    end
  end)

  it('counts nested members in the Live section line', function()
    local lead = hub.start({ dir = '/w' }):wait()

    hub.start({ dir = '/w', parent = lead.key }):wait()
    hub.start({ dir = '/w', parent = lead.key }):wait()

    local picker = open()

    eq('Live 3', vim.trim(line_with(picker, 'Live 3')))
  end)

  it('groups the rows under Live and age headers, and moves past them', function()
    hub.start({ dir = '/w' }):wait()

    local picker = open()
    local lines = list_lines(picker)

    eq({ 'New session', 'Live 1', 'Older 1' }, {
      vim.trim(lines[1]:gsub('^%s*%+', '')),
      vim.trim(lines[2]),
      vim.trim(lines[4]),
    })

    eq(2, picker._selected)
    eq({ 3, 5 }, { picker._line_of[2], picker._line_of[3] })

    picker:move('down')

    eq(3, picker._selected)
    eq(5, picker._body.elements.list:get_cursor()[1])

    picker:query('Yesterday')
    eq(
      {},
      vim.tbl_filter(function(line)
        return line:find('Older', 1, true) ~= nil
      end, list_lines(picker))
    )
  end)

  it('ranks the best match first, and highlights what matched in the label', function()
    local picker = open()
    local list = picker._body.elements.list
    local marks = {}
    local place = list.place_extmark_highlight

    list.place_extmark_highlight = function(self, opts)
      marks[#marks + 1] = opts

      return place(self, opts)
    end

    picker:query('yest')

    eq(1, #picker._filtered)
    eq({ 1, 2, 3, 4 }, picker._filtered[1].match)

    local matched = vim.tbl_filter(function(mark)
      return mark.hl == 'UiAccent' and mark.col_range.to - mark.col_range.from == 4
    end, marks)

    eq(1, #matched)
  end)

  it('finds a live session by what was said in it, ranked below title matches', function()
    local live = hub.start({ dir = '/w' }):wait()

    talk(live, 'please untangle the scroll pin', 'it is the sticky bottom')

    local picker = open()

    picker:query('sticky')

    eq(1, #picker._filtered)
    eq(live, picker._filtered[1].session)

    picker:query('zzzzzz')
    eq(0, #picker._filtered)
    assert.is_truthy(list_lines(picker)[1]:find('no matches', 1, true))
  end)

  it('leaves the list alone when a refresh changes nothing', function()
    hub.start({ dir = '/w' }):wait()

    local picker = open()
    local list = picker._body.elements.list
    local writes = 0
    local set_lines = list.set_lines

    list.set_lines = function(self, lines)
      writes = writes + 1

      return set_lines(self, lines)
    end

    picker:refresh()
    picker:refresh()

    eq(0, writes)
  end)

  it('moves the selection immediately, without static overlays', function()
    hub.start({ dir = '/w' }):wait()

    local picker = open()
    local placed = record_extmarks(picker._body.elements.list)

    picker:move('down')

    local flickers = vim.tbl_filter(function(mark)
      return mark.pos == 'overlay' and mark.texts[1][1]:find('[░▒▓▚▞]') ~= nil
    end, placed)

    eq(0, #flickers)
  end)

  it('keeps autocompletion out of its search line', function()
    local picker = open()

    eq(false, vim.b[picker._body.elements.input:get_buffer().bufnr].completion)
  end)

  it('gives up on listing when an agent never answers', function()
    local picker = SessionPicker.launch({ dir = '/w' })

    picker._listing.pending = 99
    picker._listing.gives_up = require('core.Timer').now()

    settle(function()
      return picker._listing == nil
    end)

    eq(nil, picker._listing)
  end)

  it('lists stored sessions without static overlays', function()
    local picker = SessionPicker.launch({ dir = '/w' })
    local body = picker._body.elements

    assert.is_not_nil(picker._listing)
    assert.is_truthy(body.title:get_lines()[1]:find('Agent', 1, true))
    assert.is_truthy(table.concat(list_lines(picker), '\n'):find('New session', 1, true))
    eq(0, #glitches(body.list))

    settle(function()
      return picker._listing == nil
    end)

    eq(nil, picker._listing)
    eq(0, #glitches(body.list))
    assert.is_truthy(table.concat(list_lines(picker), '\n'):find('Older', 1, true))
  end)

  it('navigates both panes and returns focus after cancelling a delete', function()
    local origin = vim.api.nvim_get_current_win()
    local picker = open()
    vim.cmd('stopinsert')
    local selected = picker._selected
    press('<Down>')
    assert.is_true(selected ~= picker._selected)
    picker._body.elements.list:get_window():focus()
    press('<C-p>')
    eq(selected, picker._selected)
    picker:query('Yesterday')
    picker:delete()
    assert.is_truthy(picker._pending_delete)
    press('<Esc>')
    assert.is_nil(picker._pending_delete)
    eq(true, picker:is_open())
    press('<Esc>')
    eq(false, picker:is_open())
    eq(origin, vim.api.nvim_get_current_win())
  end)

  it('keeps idle rows and coalesces live updates', function()
    local picker = open()
    local now = require('core.Timer').now()
    local rows = picker._rows
    for i = 1, 10 do
      picker:_tick(now + i * 500)
    end
    assert.is_true(rows == picker._rows)
    hub.start({ dir = '/w' }):wait()
    picker:_tick(now + 5100)
    assert.is_true(rows ~= picker._rows)
  end)

  it('opens the transcript while history is still pending', function()
    local picker = open()
    local view = require('agent_ui.transcript.view')
    local original = view.open
    local loading
    view.open = function(session)
      loading = session:loading()
    end
    local request
    FORKABLE['session/load'] = function(message)
      request = message.id
      return {}
    end
    picker:query('Yesterday')
    picker:select()
    settle(function()
      return loading ~= nil
    end)
    view.open = original
    FORKABLE['session/load'] = nil
    if request then fake:push(jsonrpc.result(request, {})) end
    async.drain()
    eq(true, loading)
    eq('closed', picker.state)
  end)

  it('shows a clean loading title and row while a stored session loads, then opens it', function()
    local picker = open()

    picker:query('Yesterday')
    picker:select()

    assert.is_not_nil(picker._loading)

    local body = picker._body.elements
    local title = body.title:get_lines()[1]

    assert.is_truthy(title:find('loading', 1, true))
    assert.is_truthy(title:find('Yesterday', 1, true))
    assert.is_truthy(table.concat(list_lines(picker), '\n'):find('Yesterday', 1, true))
    eq(0, #glitches(body.list))
    eq(0, #glitches(body.preview))

    picker:select()
    eq('old', picker._loading.id)

    settle(function()
      return picker.state == 'closed'
    end)

    eq('closed', picker.state)
    eq(nil, picker._loading)
  end)

  it('leaves insert mode when it closes, so the transcript it opens is normal', function()
    local Window = require('core.editor.Window')
    local picker = open()
    local stopped = false
    local original = Window.stop_insert

    Window.stop_insert = function()
      stopped = true
    end

    picker:close()

    Window.stop_insert = original

    eq(true, stopped)
  end)

  it('stops its refresh timer and stops watching the previewed session on close', function()
    hub.start({ dir = '/w' }):wait()

    local picker = open()

    assert.is_not_nil(picker._unwatch)
    eq(true, clock.has(picker._beat))

    picker:close()

    eq(nil, picker._unwatch)
    eq(false, clock.has(picker._beat))
  end)
end)
