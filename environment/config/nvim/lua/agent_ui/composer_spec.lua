local object = require('core.utils.object')
local async = require('agent_ui.async')
local composer = require('agent_ui.composer')
local actions = require('agent_ui.ui.actions')
local ComposerView = require('agent_ui.composer.View')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local hub = require('agent_ui.session.hub')
local jsonrpc = require('acp.jsonrpc')
local transcript = require('agent_ui.transcript.view')
local display = require('agent_ui.ui.display')

local eq = assert.are.same

local defaults = object.deep_copy(hub.config)

local function open_composer(session, opts)
  opts = opts or {}
  opts.display = display

  return composer.open(session, opts)
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), 'x', false)
end

local function input(session)
  local view = composer.view(session)

  return view and view:lines() or {}
end

local function marks(buf)
  local bufnr = buf or vim.api.nvim_get_current_buf()

  return vim.api.nvim_buf_get_extmarks(bufnr, ComposerView.NAMESPACE, 0, -1, { details = true })
end

local function composers()
  return vim.tbl_filter(function(win)
    return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)):find('agent://composer', 1, true) ~= nil
  end, vim.api.nvim_list_wins())
end

local function prompts(fake)
  return vim.tbl_map(
    function(message)
      return message.params.prompt[#message.params.prompt].text
    end,
    vim.tbl_filter(function(message)
      return message.method == 'session/prompt'
    end, fake.sent)
  )
end

describe('agent_ui.composer:', function()
  local fake, session, code, script

  before_each(function()
    composer.register_events()
    composer.close(true)
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)
    script = {}
    hub.config.spawn = function()
      fake = fake_agent.new(script)
      return fake
    end
    vim.cmd('silent! tabonly!')
    vim.cmd('silent! only!')
    vim.cmd('enew!')
    code = vim.api.nvim_get_current_buf()
    session = hub.start({ dir = '/w' }):wait()
    transcript.open(session, { source_win = vim.api.nvim_get_current_win(), source_buf = code })
  end)

  after_each(function()
    composer.close(true)
    async.drain()
    hub.shutdown()
    hub.config = object.deep_copy(defaults)

    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf):find('agent://', 1, true) then
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end
    end
  end)

  it('shows and sends the active transcript instead of the empty hidden source', function()
    press('i')
    local view = composer.view(session)
    assert.is_truthy(view:winbar():find('UiChip# @transcript', 1, true))
    local snapshot = view.selection:snapshot()
    assert.is_truthy(snapshot[1]:find(session.key, 1, true))
    assert.is_nil(snapshot[1]:find('no file open', 1, true))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'continue' })
    view:send()
    assert.is_true(vim.wait(1000, function()
      return #prompts(fake) == 1
    end))
    local blocks = fake:sent_method('session/prompt').params.prompt
    eq(require('agent_ui.context').build_prompt(snapshot).where, blocks[#blocks - 1].text)
  end)

  it('sends the original Neo-tree selection to ACP even after the cursor moves', function()
    local previous = package.loaded['neo-tree.sources.manager']
    local node = { type = 'file', path = '/w/my file.lua' }
    local host = vim.api.nvim_get_current_win()

    vim.api.nvim_win_set_buf(host, code)
    vim.bo[code].filetype = 'neo-tree'
    package.loaded['neo-tree.sources.manager'] = {
      get_state_for_window = function(win)
        if win == host then
          return { tree = {
            get_node = function()
              return node
            end,
          } }
        end
      end,
    }
    local ok, err = pcall(actions.compose)
    package.loaded['neo-tree.sources.manager'] = previous
    assert(ok, err)
    assert.is_truthy(composer.view(session):winbar():find('UiChip# @my file.lua', 1, true))
    node.path = '/w/wrong.lua'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'explain this file' })
    composer.view(session):send()
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    local blocks = fake:sent_method('session/prompt').params.prompt
    local where = blocks[#blocks - 1].text

    assert.is_truthy(where:find('<editor-context>', 1, true))
    assert.is_truthy(where:find('/w/my file.lua', 1, true))
    assert.is_nil(where:find('wrong.lua', 1, true))
    eq('explain this file', blocks[#blocks].text)
    display.open(session)
    eq(where, require('agent_ui.context').capture_source(display.get_source()).where)
  end)

  it('starts the default session behind the file and keeps the selection', function()
    vim.api.nvim_win_set_buf(0, code)
    transcript.forget(session)
    hub.shutdown()
    local host = vim.api.nvim_get_current_win()

    vim.api.nvim_buf_set_name(code, '/w/fresh-compose.lua')
    vim.api.nvim_buf_set_lines(code, 0, -1, false, { 'one', 'two' })
    press('Vj')
    actions.compose()
    async.drain()

    assert.is_true(composer.is_open())
    local target = composer.target()

    eq(code, vim.api.nvim_win_get_buf(host))
    eq(code, composer.view(target).source.buf)
    assert.is_truthy(table.concat(input(target), '\n'):find('fresh-compose.lua:1-2', 1, true))
    local existing = composer.view(target)

    actions.compose()
    eq(existing, composer.view(target))
    composer.close(true)
    vim.api.nvim_buf_delete(code, { force = true })
  end)

  describe('dressing', function()
    local function chunks(buf)
      local out = {}

      for _, mark in ipairs(marks(buf)) do
        if mark[4].virt_text then out[#out + 1] = { mark[4].virt_text[1][1], mark[4].virt_text_pos } end
      end

      return out
    end

    it('says what to type while the input is empty', function()
      open_composer(session)

      local buf = vim.api.nvim_get_current_buf()
      local placeholder

      for _, chunk in ipairs(chunks(buf)) do
        if chunk[2] == 'eol' then placeholder = chunk end
      end

      assert.is_truthy(placeholder[1]:find('ask anything', 1, true))
      eq('eol', placeholder[2])
    end)

    it('drops the placeholder once there is text', function()
      open_composer(session)

      local buf = vim.api.nvim_get_current_buf()

      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'hello' })
      vim.wait(200, function()
        return #chunks(buf) == 0
      end)

      eq(0, #chunks(buf))
    end)

    it('counts the characters and lines written in the winbar', function()
      open_composer(session)

      local buf = vim.api.nvim_get_current_buf()

      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'héllo', 'x' })
      vim.wait(100)

      local bar = composer.winbar()

      assert.is_truthy(bar:find('7c 2l', 1, true))
    end)

    it('keeps the key hints in the winbar, out of the text', function()
      open_composer(session)

      local overlays = vim.tbl_filter(function(mark)
        return mark[4].virt_text_pos == 'overlay'
      end, marks())

      eq(0, #overlays)
      eq({ '' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
      assert.is_truthy(composer.winbar():find('send', 1, true))
      assert.is_truthy(composer.winbar():find('send', 1, true) < composer.winbar():find('%=', 1, true))
    end)

    it('draws its markdown like the transcript, and a reference to a file as a chip', function()
      local Renderer = require('ui.markdown.Renderer')
      local path = vim.fn.tempname() .. '.lua'

      vim.fn.writefile({ 'x' }, path)
      open_composer(session)

      local buf = vim.api.nvim_get_current_buf()

      eq('agent_ui_composer', vim.bo[buf].filetype)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'fix **this** in @' .. path .. ' for @someone' })
      vim.wait(200, function()
        return #vim.api.nvim_buf_get_extmarks(buf, Renderer.NAMESPACE, 0, -1, {}) > 0
      end)

      local chips = vim.tbl_filter(function(mark)
        return mark[4].hl_group == 'UiChip'
      end, marks(buf))

      eq(1, #chips)
      eq(('fix **this** in '):len(), chips[1][3])
      assert.is_truthy(#vim.api.nvim_buf_get_extmarks(buf, Renderer.NAMESPACE, 0, -1, {}) > 0)
      vim.fn.delete(path)
    end)

    it('draws only what is in sight and a margin of a long draft, and the rest on scrolling', function()
      local Renderer = require('ui.markdown.Renderer')
      local draft = {}

      for i = 1, 400 do
        draft[i] = '**line ' .. i .. '**'
      end

      open_composer(session)

      local buf = vim.api.nvim_get_current_buf()

      vim.api.nvim_buf_set_lines(buf, 0, -1, false, draft)
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      composer.view(session):_decorate()

      local function drawn()
        local rows = {}

        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, Renderer.NAMESPACE, 0, -1, {})) do
          rows[mark[2]] = true
        end

        return rows
      end

      assert.is_truthy(drawn()[0])
      assert.is_nil(drawn()[300])

      vim.api.nvim_win_set_cursor(0, { 300, 0 })
      vim.cmd('normal! zt')
      composer.view(session):_decorate()
      assert.is_truthy(drawn()[300])
    end)

    it('says how to send from the mode you are in', function()
      local Window = require('core.editor.Window')
      local real = Window.inserting

      open_composer(session)
      Window.inserting = function()
        return true
      end

      local typing = composer.view(session):hints_text()

      Window.inserting = real
      vim.cmd('stopinsert')

      assert.is_truthy(typing:find('<Esc><CR>', 1, true))
      eq(nil, typing:find('close', 1, true))

      local normal = composer.view(session):hints_text()

      eq(nil, normal:find('<Esc>', 1, true))
      assert.is_truthy(normal:find('close', 1, true))
    end)

    for _, case in ipairs({
      { 'clearing it', 'ggdG' },
      { 'deleting the empty line', 'dd' },
      { 'undoing past the start', 'ihi<Esc>uu' },
    }) do
      it('stays an empty input with its placeholder after ' .. case[1], function()
        open_composer(session)
        vim.cmd('stopinsert')
        press(case[2])
        vim.wait(100)

        eq({ '' }, input(session))
        eq({ 1, 0 }, vim.api.nvim_win_get_cursor(0))
        assert.is_truthy(vim.tbl_filter(function(mark)
          return mark[4].virt_text_pos == 'eol'
        end, marks())[1])
      end)
    end

    it('completes a file reference after @ at the start of a word', function()
      local cwd = vim.fn.getcwd()
      local dir = vim.fn.resolve(vim.fn.tempname())

      vim.fn.mkdir(dir .. '/lua', 'p')
      vim.fn.writefile({}, dir .. '/lua/a.lua')
      vim.fn.writefile({}, dir .. '/my file.lua')
      vim.cmd.cd(dir)
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'read @lu' })
      vim.api.nvim_win_set_cursor(0, { 1, 8 })

      eq(5, composer.complete(1, ''))

      local words = vim.tbl_map(function(item)
        return item.word
      end, composer.complete(0, '@lua/').words)

      eq({ '@lua/a.lua' }, words)
      eq(
        { '@"my file.lua"' },
        vim.tbl_map(function(item)
          return item.word
        end, composer.complete(0, '@my').words)
      )

      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'me@lu' })
      vim.api.nvim_win_set_cursor(0, { 1, 5 })
      eq(-3, composer.complete(1, ''))

      vim.cmd.cd(cwd)
      vim.fn.delete(dir, 'rf')
    end)

    it('shows what is typed on the first line', function()
      open_composer(session)
      vim.cmd('stopinsert')
      press('ggihello<Esc>')
      vim.wait(100)

      eq({ 'hello' }, input(session))
      eq(0, #marks())
    end)

    it('sits on its own surface and keeps the counts after the truncation point', function()
      open_composer(session)

      local win = vim.api.nvim_get_current_win()

      assert.is_truthy(vim.wo[win].winhl:find('Normal:UiComposer', 1, true))
      assert.is_truthy(composer.winbar():find('%=%<', 1, true))
    end)

    it('leaves the session name, title and mode to the transcript it sits under', function()
      session.title = 'A session with a long name'
      open_composer(session)

      local bar = composer.view(session):winbar()

      eq(nil, bar:find(session.key, 1, true))
      eq(nil, bar:find('A session with a long name', 1, true))
    end)
  end)

  it('opens as a fileless split along the bottom', function()
    local above = vim.api.nvim_get_current_win()
    local element = open_composer(session)
    local buf = vim.api.nvim_get_current_buf()
    local win = vim.api.nvim_get_current_win()

    eq('', vim.api.nvim_win_get_config(win).relative)
    eq({ 'col', { { 'leaf', above }, { 'leaf', win } } }, vim.fn.winlayout())
    assert.is_true(vim.api.nvim_win_get_height(win) < require('agent_ui.settings.composer'):get('height'))
    vim.wait(1000, function()
      return vim.api.nvim_win_get_height(win) == require('agent_ui.settings.composer'):get('height')
    end)
    eq(require('agent_ui.settings.composer'):get('height'), vim.api.nvim_win_get_height(win))
    eq(true, vim.wo[win].winfixheight)
    eq(true, vim.wo[win].winpinned)

    vim.api.nvim_set_current_win(above)
    vim.cmd('only')

    eq(true, vim.api.nvim_win_is_valid(win))
    eq(composer.WINBAR, vim.wo[win].winbar)
    eq('', vim.go.winbar)
    eq('acwrite', vim.bo[buf].buftype)
    assert.is_truthy(vim.api.nvim_buf_get_name(buf):find('agent://composer', 1, true))
    eq(true, element:is_valid())
  end)

  it('opens at its eased height, focused, so the card never flashes its full size', function()
    local Window = require('core.editor.Window')
    local original = Window.open
    local seen

    Window.open = function(_, buffer, opts)
      seen = opts

      return original(Window, buffer, opts)
    end

    local ok, err = pcall(open_composer, session)

    Window.open = original

    if not ok then error(err) end

    eq(1, seen.height)
    eq(true, seen.focus)
  end)

  it('stops growing when it is closed halfway, and opens at once with no ease', function()
    local settings = require('agent_ui.settings.composer')
    open_composer(session)

    local view = composer.view()

    assert.is_true(view.animator:is_running())
    composer.close(true)
    async.drain()
    eq(0, view.animator:count())
    eq(false, view.animator:is_running())

    settings:assign({ ease_ms = 0 })
    open_composer(session)

    eq(settings:get('height'), vim.api.nvim_win_get_height(vim.api.nvim_get_current_win()))
    settings:assign({ ease_ms = 120 })
  end)

  it('leaves the global window defaults alone', function()
    local number, cursorline = vim.go.number, vim.go.cursorline

    vim.go.number, vim.go.cursorline = true, true
    open_composer(session)

    local after_number, after_cursorline = vim.go.number, vim.go.cursorline

    vim.go.number, vim.go.cursorline = number, cursorline

    eq(true, after_number)
    eq(true, after_cursorline)
  end)

  it('opens without moving a transcript that was scrolled up', function()
    local events = require('agent_ui.types.events')

    for i = 1, 60 do
      session:emit(events.prompt('turn ' .. i))
    end

    local view = transcript.view_of(session)
    local win = vim.api.nvim_get_current_win()

    view:render()
    vim.cmd('normal! 6\25')

    local top = vim.fn.line('w0', win)

    open_composer(session)
    vim.wait(100)

    eq(true, composer.is_open())
    assert.is_true(math.abs(vim.fn.line('w0', win) - top) <= 1)

    composer.close(true)
    vim.wait(100)

    assert.is_true(math.abs(vim.fn.line('w0', win) - top) <= 1)
  end)

  for _, hint in ipairs({ false, true }) do
    it('anchors the transcript on send, hints ' .. tostring(hint), function()
      local events = require('agent_ui.types.events')
      local settings = require('agent_ui.settings.transcript')
      local saved = settings:get('hints')

      settings:assign({ hints = hint })
      for i = 1, 60 do
        session:emit(events.prompt('turn ' .. i))
        session:emit(events.new({ kind = events.KIND.message, text = 'reply ' .. i }))
      end

      local view = transcript.view_of(session)
      local win = vim.api.nvim_get_current_win()

      view:render()
      vim.cmd('normal! G')
      vim.wait(100)
      vim.cmd('normal! 20\25')
      vim.wait(300)

      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'new prompt' })
      press('<CR>')
      vim.wait(1000, function()
        return #prompts(fake) == 1
      end)
      vim.wait(300)

      for i = 1, 40 do
        session:emit(events.new({ kind = events.KIND.message, text = 'streamed line ' .. i .. '\n\n' }))
        vim.wait(40)
      end
      vim.wait(300)

      local last = vim.api.nvim_buf_line_count(view.bufnr)
      local bottom = vim.fn.line('w$', win)

      settings:assign({ hints = saved })
      assert.is_true(last - bottom <= 1)
    end)
  end

  it('anchors a hidden transcript when sending from code', function()
    local events = require('agent_ui.types.events')

    for i = 1, 60 do
      session:emit(events.prompt('turn ' .. i))
      session:emit(events.new({ kind = events.KIND.message, text = 'reply ' .. i }))
    end

    local view = transcript.view_of(session)

    view:render()
    vim.cmd('normal! G')
    vim.cmd('normal! 20\25')
    vim.wait(300)
    vim.cmd('buffer ' .. code)

    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'new prompt' })
    press('<CR>')
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)
    vim.wait(300)

    for i = 1, 40 do
      session:emit(events.new({ kind = events.KIND.message, text = 'streamed line ' .. i .. '\n\n' }))
      vim.wait(40)
    end
    vim.wait(300)

    local win = vim.fn.bufwinid(view.bufnr)
    local last = vim.api.nvim_buf_line_count(view.bufnr)

    assert.is_true(last - vim.fn.line('w$', win) <= 1)
  end)

  it('keeps following when the composer closes over folded output', function()
    local events = require('agent_ui.types.events')

    for i = 1, 60 do
      session:emit(events.prompt('turn ' .. i))
      session:emit(events.new({ kind = events.KIND.message, text = 'reply ' .. i }))
    end

    local view = transcript.view_of(session)
    local win = vim.api.nvim_get_current_win()

    view:render()
    vim.cmd('normal! G')
    vim.wait(100)

    local function tool(i)
      session:emit(events.new({
        kind = events.KIND.tool_call,
        id = 't' .. i,
        name = 'Bash',
        status = 'completed',
        output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 30)), '\n'),
      }))
      vim.wait(60)
    end

    tool(1)
    tool(2)
    open_composer(session)
    vim.wait(100)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'send' })
    press('<CR>')
    vim.wait(300)

    for i = 3, 6 do
      tool(i)
    end

    vim.wait(300)
    eq(vim.api.nvim_buf_line_count(view.bufnr), vim.fn.line('w$', win))
  end)

  describe('anchoring a send', function()
    local events = require('agent_ui.types.events')

    local function reply_lines()
      for i = 1, 60 do
        session:emit(events.prompt('turn ' .. i))
        session:emit(events.new({ kind = events.KIND.message, text = 'reply ' .. i }))
      end
    end

    local function stream(from, to)
      for i = from, to do
        session:emit(events.new({ kind = events.KIND.message, text = 'streamed ' .. i .. '\n\n' }))
        vim.wait(30)
      end
    end

    local function send(text, count)
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
      press('<CR>')
      vim.wait(1000, function()
        return #prompts(fake) == count
      end)
      vim.wait(150)
    end

    local function gap(view)
      local win = vim.fn.bufwinid(view.bufnr)

      return vim.api.nvim_buf_line_count(view.bufnr) - vim.fn.line('w$', win)
    end

    local SCROLLS = {
      { 'a single row up', '1\25' },
      { 'a page up', '\21' },
      { 'to the top', 'gg' },
    }

    for _, scroll in ipairs(SCROLLS) do
      it('lands and follows after scrolling ' .. scroll[1] .. ' before the composer opened', function()
        reply_lines()

        local view = transcript.view_of(session)

        view:render()
        vim.cmd('normal! G')
        vim.wait(100)
        vim.cmd('normal! ' .. scroll[2])
        vim.wait(250)
        send('go', 1)
        stream(1, 20)
        vim.wait(250)

        assert.is_true(gap(view) <= 1)
      end)
    end

    it('lands and follows after a wheel scroll', function()
      reply_lines()

      local view = transcript.view_of(session)

      view:render()
      vim.cmd('normal! G')
      vim.wait(100)
      vim.api.nvim_input_mouse('wheel', 'up', '', 0, 3, 3)
      vim.wait(250)
      send('go', 1)
      stream(1, 20)
      vim.wait(250)

      assert.is_true(gap(view) <= 1)
    end)

    it('lands a second send made while the first reply streams, after the reader scrolled up', function()
      reply_lines()

      local view = transcript.view_of(session)
      local win = vim.api.nvim_get_current_win()

      view:render()
      vim.cmd('normal! G')
      vim.wait(100)
      send('first', 1)
      stream(1, 15)
      vim.api.nvim_win_call(win, function()
        vim.cmd('normal! 10\25')
      end)
      vim.wait(250)
      stream(16, 25)
      send('second', 2)
      stream(26, 45)
      vim.wait(250)

      assert.is_true(gap(view) <= 1)
    end)

    it('keeps following the reply when the composer closes over a wrapped, folded transcript', function()
      for i = 1, 40 do
        session:emit(events.prompt('turn ' .. i))
        session:emit(events.new({ kind = events.KIND.message, text = string.rep('word ', 60) }))
      end

      local view = transcript.view_of(session)

      view:render()
      vim.cmd('normal! G')
      vim.wait(100)
      send('go', 1)

      for i = 1, 6 do
        session:emit(events.new({
          kind = events.KIND.tool_call,
          id = 'w' .. i,
          name = 'Bash',
          status = 'completed',
          output = table.concat(vim.tbl_map(tostring, vim.fn.range(1, 45)), '\n'),
        }))
        vim.wait(60)
      end

      vim.wait(250)
      assert.is_true(gap(view) <= 1)
    end)
  end)

  it('keeps focus where the composer was opened from, not on the transcript', function()
    vim.cmd('vsplit')
    vim.api.nvim_win_set_buf(0, code)

    local origin = vim.api.nvim_get_current_win()

    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'look here' })
    press('<CR>')

    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    eq(origin, vim.api.nvim_get_current_win())
    eq(code, vim.api.nvim_win_get_buf(origin))
  end)

  it('sends on <CR> in normal mode, then clears and closes', function()
    local origin = vim.api.nvim_get_current_win()

    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'rename x', 'to y' })
    press('<CR>')
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    eq({ 'rename x\nto y' }, prompts(fake))
    eq(false, composer.is_open())
    eq(origin, vim.api.nvim_get_current_win())

    open_composer(session)
    eq({ '' }, input(session))
  end)

  describe('a selection', function()
    local file

    before_each(function()
      file = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_name(file, '/w/a.lua')
      vim.api.nvim_buf_set_lines(file, 0, -1, false, { 'local a = 1', 'local b = 2', 'local c = 3' })
      vim.bo[file].filetype = 'lua'
    end)

    after_each(function()
      vim.api.nvim_buf_delete(file, { force = true })
    end)

    it('is not taken when no composer is open', function()
      eq(false, composer.attach(file, { 1, 2 }))
    end)

    it('inserts a reference token at the cursor', function()
      open_composer(session)
      eq(true, composer.attach(file, { 2, 3 }))

      assert.is_truthy(table.concat(input(session), '\n'):find('@/w/a.lua:2-3', 1, true))
    end)

    it('resolves a token from the file when the prompt is sent', function()
      local path = vim.fn.tempname() .. '.lua'

      vim.fn.writefile({ 'one', 'two', 'three' }, path)

      local buffer = vim.fn.bufadd(path)

      vim.fn.bufload(buffer)
      vim.api.nvim_buf_set_lines(buffer, 0, -1, false, { 'one', 'two', 'three' })
      vim.bo[buffer].filetype = 'lua'

      open_composer(session)
      eq(true, composer.attach(buffer, { 2, 3 }))

      local lines = input(session)

      composer.view(session).element:set_lines({ lines[1] .. 'explain' })

      press('<Esc>')
      press('<CR>')
      vim.wait(1000, function()
        return #prompts(fake) == 1
      end)

      local sent = vim.tbl_filter(function(message)
        return message.method == 'session/prompt'
      end, fake.sent)[1].params.prompt
      local text = {}

      for _, block in ipairs(sent) do
        text[#text + 1] = block.text or (block.resource and block.resource.text) or ''
      end

      local written = table.concat(text, '\n')

      assert.is_truthy(written:find('two', 1, true))
      assert.is_truthy(written:find('three', 1, true))
      assert.is_truthy(written:find('explain', 1, true))
      local token = lines[1]:match('@%S+')

      assert.is_truthy(token:find(':2%-3$'))
      assert.is_truthy(written:find(token, 1, true) < written:find('two', 1, true))

      vim.fn.delete(path)
      vim.api.nvim_buf_delete(buffer, { force = true })
    end)

    it('drops a token that is no longer in the text', function()
      open_composer(session)
      composer.attach(file, { 1, 2 })
      composer.view(session).element:set_lines({ 'no reference' })

      press('<Esc>')
      press('<CR>')
      vim.wait(1000, function()
        return #prompts(fake) == 1
      end)

      local sent = vim.tbl_filter(function(message)
        return message.method == 'session/prompt'
      end, fake.sent)[1].params.prompt
      local text = {}

      for _, block in ipairs(sent) do
        text[#text + 1] = block.text or (block.resource and block.resource.text) or ''
      end

      assert.is_nil(table.concat(text, '\n'):find('local a = 1', 1, true))
    end)

    it('opens the composer for the last transcript and attaches there', function()
      vim.api.nvim_win_set_buf(0, file)
      press('Vj')

      eq(true, actions.compose())
      eq(true, composer.is_open())
      eq(session, composer.target())
      assert.is_truthy(table.concat(input(session), '\n'):find('@/w/a.lua:1-2', 1, true))

      press('<Esc>')
      composer.close(true)
    end)
  end)

  it('only talks in normal mode: the composer opens over the cursor line with nothing attached', function()
    local line_file = vim.api.nvim_create_buf(true, false)

    vim.api.nvim_buf_set_name(line_file, '/w/current.lua')
    vim.api.nvim_buf_set_lines(line_file, 0, -1, false, { 'one', 'two' })

    open_composer(session)
    vim.cmd('wincmd k')
    vim.api.nvim_win_set_buf(0, line_file)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })

    assert.is_truthy(actions.compose())
    assert.is_truthy(composer.view(session).place)
    eq(2, composer.view(session).place:current())
    eq({ '' }, input(session))

    vim.api.nvim_buf_delete(line_file, { force = true })
  end)

  it('says why a transcript selection has nothing to reference', function()
    open_composer(session)
    vim.cmd('wincmd k')
    vim.api.nvim_win_set_buf(0, transcript.buffer_of(session))
    press('Vj')

    local console = require('core.console')
    local notify = console.notify_now
    local said

    console.notify_now = function(message)
      said = message
    end

    local attached = actions.compose()

    console.notify_now = notify
    eq(false, attached)
    assert.is_truthy(said and said:find('select lines in a file', 1, true))
    press('<Esc>')
  end)

  it('recalls earlier prompts with <Up> and <Down> at the edges, handing the draft back', function()
    for _, text in ipairs({ 'first', 'second' }) do
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
      press('<CR>')
      vim.wait(1000, function()
        return #prompts(fake) == (text == 'first' and 1 or 2)
      end)
      vim.wait(200)
    end

    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'draft' })
    press('<Up>')
    eq({ 'second' }, input(session))
    press('<C-p>')
    eq({ 'first' }, input(session))
    press('<C-n>')
    press('<Down>')
    eq({ 'draft' }, input(session))
  end)

  it('moves by line, not by prompt, inside a multi-line draft', function()
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'a', 'b', 'c' })
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    press('<Up>')
    eq(2, vim.api.nvim_win_get_cursor(0)[1])
    eq({ 'a', 'b', 'c' }, input(session))
  end)

  it('treats <CR> in insert mode as a newline', function()
    open_composer(session)
    press('ione<CR>two<Esc>')

    eq({ 'one', 'two' }, input(session))
    eq(true, composer.is_open())
    eq({}, prompts(fake))
  end)

  it('submits once and keeps newer text when a write is pending', function()
    open_composer(session)
    local view = composer.view(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first' })
    vim.cmd('write')
    view:send()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'second' })
    vim.wait(1000, function()
      return #prompts(fake) >= 1
    end)
    async.drain()
    eq({ 'first' }, prompts(fake))
    eq(true, composer.is_open(session))
    eq({ 'second' }, input(session))
    composer.close(false, session)
    open_composer(session)
    eq({ 'second' }, input(session))
  end)

  it('updates cached character counts immediately after a change or undo', function()
    open_composer(session)
    local view = composer.view(session)
    press('ihéllo<Esc>')
    eq('5c 1l  ', view:get_stats())
    eq('5c 1l  ', view:get_stats())
    press('u')
    eq('', view:get_stats())
  end)

  it('sends on :w', function()
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'hello' })
    vim.cmd('write')
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    eq({ 'hello' }, prompts(fake))
    eq(false, composer.is_open())
  end)

  it('says where the user was, from the session\'s source buffer', function()
    vim.api.nvim_buf_set_name(code, vim.fn.tempname() .. '.lua')
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'what is this?' })
    press('<CR>')
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    local blocks = fake:sent_method('session/prompt').params.prompt

    assert.is_truthy(blocks[1].text:find('(bufnr ' .. code .. ')', 1, true))
  end)

  it('freezes enabled context at write time before deferred delivery', function()
    local source = {
      buf = code,
      items = {
        { label = '@100% done', text = 'captured at write' },
        { label = '@private', text = 'enabled later', disabled = true },
      },
    }
    open_composer(session, { source = source })
    local view = composer.view(session)
    assert.is_truthy(view:winbar():find('@100%% done', 1, true))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'go' })
    vim.cmd('write')
    view.selection:toggle(1)
    view.selection:toggle(2)
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)
    local blocks = fake:sent_method('session/prompt').params.prompt
    assert.is_truthy(blocks[#blocks - 1].text:find('captured at write', 1, true))
    assert.is_nil(vim.inspect(blocks):find('enabled later', 1, true))
  end)

  it('removes just the selected chip from the actual outgoing prompt', function()
    local surfaces = require('surfaces')
    local pick, menu = surfaces.pick
    local source = {
      buf = code,
      items = {
        { label = '@first', text = 'keep this' },
        { label = '@second', text = 'omit this' },
      },
    }
    open_composer(session, { source = source })
    surfaces.pick = function(opts)
      menu = opts
    end
    press('<C-g>')
    surfaces.pick = pick
    menu.on_select(menu.items[2])
    local view = composer.view(session)
    assert.is_nil(view:winbar():find('@second', 1, true))
    assert.is_nil(source.items[2].disabled)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'go' })
    view:send()
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)
    local blocks = fake:sent_method('session/prompt').params.prompt
    assert.is_truthy(blocks[#blocks - 1].text:find('keep this', 1, true))
    assert.is_nil(vim.inspect(blocks):find('omit this', 1, true))
  end)

  describe('saved prompt text', function()
    local Store = require('agent_ui.composer.Store')
    local dir, original_dir, path

    before_each(function()
      dir, original_dir = vim.fn.tempname(), session.dir
      vim.fn.mkdir(dir)
      session.dir = dir
      path = Store.get_path(dir, session.agent.name, session.id)
    end)

    after_each(function()
      composer.close(true, session)
      vim.fn.delete(path)
      session.dir = original_dir
      vim.fn.delete(dir, 'd')
    end)

    it('recovers the latest edit under a new local key and isolates providers and workspaces', function()
      open_composer(session)
      local lines = { 'unsent', '', 'last line λ' }
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first edit' })
      vim.wait(10)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      assert.is_true(vim.wait(1000, function()
        return vim.fn.filereadable(path) == 1
      end, 10))
      local resumed = { key = 'new', dir = dir, agent = session.agent, id = session.id }
      eq(lines, Store():draft(resumed))
      eq('rw-------', vim.fn.getfperm(path))
      eq(nil, Store():draft({ dir = dir, agent = { name = 'different' }, id = session.id }))
      local other = vim.fn.tempname()
      vim.fn.mkdir(other)
      local unrelated = Store():draft({ dir = other, agent = session.agent, id = session.id })
      vim.fn.delete(other, 'd')
      eq(nil, unrelated)
      eq(nil, Store():draft({ dir = dir, agent = session.agent, id = 'different' }))
    end)

    it('saves the current edit immediately when the agent exits', function()
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'latest edit' })
      fake:exit(1)
      eq({ 'latest edit' }, Store():draft(session))
    end)

    it('restores a crashed turn before queued text and newer edits without resending', function()
      local held = {}
      script['session/prompt'] = fake_agent.defer(held)
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first', 'line two' })
      composer.send()
      assert.is_true(vim.wait(1000, function()
        return #held == 1
      end))
      session:submit('next')
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'editing' })
      local previous = fake
      previous:exit(1)
      local expected = { 'first', 'line two', '', 'next', '', 'editing' }
      eq(expected, input(session))
      eq(expected, Store():draft(session))
      assert.is_true(vim.wait(3000, function()
        return fake ~= previous and session:idle()
      end))
      eq(0, fake:count('session/prompt'))
      eq(expected, input(session))
    end)

    it('does not restore a cancelled turn on disconnect', function()
      local held = {}
      script['session/prompt'] = fake_agent.defer(held)
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'cancel me' })
      composer.send()
      assert.is_true(vim.wait(1000, function()
        return #held == 1
      end))
      session:cancel()
      fake:exit(1)
      eq(nil, Store():draft(session))
    end)

    it('keeps later edits when a pending write succeeds after close', function()
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'send this' })
      vim.cmd('write')
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'keep this' })
      composer.close(false, session)
      assert.is_true(vim.wait(1000, function()
        return #prompts(fake) == 1
      end))
      eq({ 'send this' }, prompts(fake))
      eq({ 'keep this' }, Store():draft(session))
    end)

    it('clears the submitted draft when a pending write succeeds after close', function()
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'send this' })
      vim.cmd('write')
      composer.close(false, session)
      assert.is_true(vim.wait(1000, function()
        return #prompts(fake) == 1
      end))
      eq(nil, Store():draft(session))
    end)

    it('flushes on close and cancels pending saves after sending', function()
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'first draft' })
      composer.close(false, session)
      eq({ 'first draft' }, Store():draft(session))
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'send this' })
      vim.wait(10)
      composer.send()
      vim.wait(200)
      eq(nil, Store():draft(session))
      eq(1, #prompts(fake))
    end)

    it('ignores broken files and keeps a rejected prompt', function()
      Store():set_draft(session, { 'initial' })
      vim.fn.writefile({ '{' }, path)
      eq(nil, Store():draft(session))
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'keep me' })
      session:shutdown()
      composer.send()
      eq({ 'keep me' }, Store():draft(session))
      composer.forget(session)
      eq(nil, Store():draft(session))
    end)

    it('never writes a question response over an existing prompt', function()
      Store():set_draft(session, { 'unsent prompt' })
      open_composer(session, {
        answer = {
          is_open = function()
            return true
          end,
          writing = function()
            return true
          end,
          writing_label = function()
            return 'Name'
          end,
          stop_writing = function() end,
        },
      })
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'private response' })
      vim.wait(200)
      eq({ 'unsent prompt' }, Store():draft(session))
      composer.restore(session, { 'returned' })
      eq({ 'private response' }, input(session))
      composer.close(false, session)
      eq({ 'returned', '', 'unsent prompt' }, Store():draft(session))
    end)
  end)

  it('keeps a draft when closed with q, and an empty send just closes', function()
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'half a thought' })
    press('q')

    eq(false, composer.is_open())

    open_composer(session)
    eq({ 'half a thought' }, input(session))

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '   ' })
    press('<CR>')

    eq(false, composer.is_open())
    eq({}, prompts(fake))
  end)

  describe('one per session', function()
    local other

    local function side_by_side()
      local first = vim.api.nvim_get_current_win()

      vim.cmd('vsplit')
      other = hub.start({ dir = '/w' }):wait()
      transcript.open(other)

      return { first = first, second = vim.api.nvim_get_current_win() }
    end

    it('retargets a draft to another session, merging it and leaving nothing behind', function()
      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second

      vim.api.nvim_set_current_win(other_win)
      open_composer(other)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'theirs' })
      press('q')

      vim.api.nvim_set_current_win(first_win)
      open_composer(session, { source = { win = first_win, buf = code } })
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'mine' })

      composer.view(session).selection:toggle(1)
      composer.retarget(composer.view(session), other)

      eq({}, composer.view(other).selection:snapshot())
      eq(false, composer.is_open(session))
      eq({ 'theirs', '', 'mine' }, input(other))
      eq(code, composer.view(other).source.buf)

      composer.close(false, other)
      open_composer(session)
      eq({ '' }, input(session))
    end)

    it('tells the receiving agent a retargeted draft was written for another session', function()
      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second

      vim.api.nvim_set_current_win(first_win)
      open_composer(session, { source = { win = first_win, buf = code } })
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'explain that' })

      composer.retarget(composer.view(session), other)
      vim.wait(50)
      composer.view(other):send()
      vim.wait(500, function()
        return #prompts(fake) > 0
      end)

      local sent = vim.tbl_filter(function(message)
        return message.method == 'session/prompt' and message.params.sessionId == other.id
      end, fake.sent)

      eq(1, #sent)
      assert.is_truthy(
        vim.json.encode(sent[1].params.prompt):find('drafted for session ' .. session.key .. ' and moved here', 1, true)
      )
      eq(other_win, other_win)
    end)

    it('talks to the current session from a code window, with that window as the context', function()
      local view = display.view_of(session)

      vim.cmd('vsplit')
      vim.api.nvim_win_set_buf(0, code)
      display.set_current(view)

      local here = vim.api.nvim_get_current_win()

      actions.compose()

      eq(true, composer.is_open(session))
      eq(here, composer.view(session).source.win)
      eq(code, composer.view(session).source.buf)
      assert.is_truthy(require('agent_ui.ui.status').current_text():find(session.key, 1, true))
    end)

    describe('inline', function()
      local Lens = require('ui.Lens')
      local geometry = require('agent_ui.composer.geometry')
      local columns, host, path

      local function inline_marks()
        return vim.api.nvim_buf_get_extmarks(code, Lens.NAMESPACE, 0, -1, { details = true })
      end

      before_each(function()
        columns = vim.o.columns
        vim.o.columns = 200

        local text = {}

        for i = 1, 60 do
          text[i] = 'line ' .. i
        end

        vim.cmd('vsplit')
        host = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(host, code)
        vim.api.nvim_buf_set_lines(code, 0, -1, false, text)
        path = '/w/inline_' .. code .. '.lua'
        vim.api.nvim_buf_set_name(code, path)
        vim.wo[host].scrolloff = 0
        vim.api.nvim_win_set_cursor(host, { 15, 0 })
      end)

      after_each(function()
        require('agent_ui.presence').clear_all()
        vim.o.columns = columns
      end)

      it('shows the source file in the inline header without changing the draft', function()
        open_composer(session, { inline = { win = host, line = 15 }, source = { win = host, buf = code } })
        local header = inline_marks()[1][4].virt_lines[1]
        assert.is_truthy(vim.iter(header):any(function(chunk)
          return vim.deep_equal(chunk[2], { Lens.BAND, 'UiChip' })
            and chunk[1]:find('@inline_' .. code .. '.lua', 1, true)
        end))
        eq({ '' }, input(session))
      end)

      it('opens a float over reserved room above the cursor line, and gives the room back on close', function()
        open_composer(session, { inline = { win = host, line = 15 }, source = { win = host, buf = code } })

        local view = composer.view(session)
        local config = vim.api.nvim_win_get_config(view.element:get_window().win_id)

        assert.is_truthy(view.place)
        eq({ 'win', 'SW', host }, { config.relative, config.anchor, config.win })
        eq({ 14, 0 }, config.bufpos)
        eq(1, #inline_marks())
        eq(true, inline_marks()[1][4].virt_lines_above)
        eq('none', config.border)

        local reserved = inline_marks()[1][4].virt_lines

        eq(geometry.inline_height() + Lens.CHROME_ROWS, #reserved)
        assert.is_truthy(reserved[1][1][1]:find(session.key, 1, true))
        eq(geometry.inline_height(), vim.api.nvim_win_get_height(view.element:get_window().win_id))

        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'half a thought' })
        press('q')

        eq(false, composer.is_open(session))
        eq(0, #inline_marks())

        open_composer(session)
        eq({ 'half a thought' }, input(session))
      end)

      it('stays a split under the transcript when no inline spot is given', function()
        open_composer(session)

        eq(nil, composer.view(session).place)
        eq(0, #inline_marks())
      end)

      it('falls back to the split when the window cannot hold it', function()
        vim.api.nvim_win_set_width(host, Lens.MIN_WIDTH - 10)

        open_composer(session, { inline = { win = host, line = 15 } })

        eq(nil, composer.view(session).place)
      end)

      it('moves to the new spot when asked again somewhere else', function()
        open_composer(session, { inline = { win = host, line = 15 } })
        open_composer(session, { inline = { win = host, line = 30 } })

        eq(1, #composers())
        eq(30, composer.view(session).place:current())
        eq(1, #inline_marks())
      end)

      describe('opened again somewhere else', function()
        local function go(line)
          press('<Esc>')
          vim.api.nvim_set_current_win(host)
          vim.api.nvim_win_set_cursor(host, { line, 0 })
          display.set_current(display.view_of(session))
        end

        local function write(text)
          composer.view(session).element:set_lines({ text })
        end

        local function sent_text()
          local sent = vim.tbl_filter(function(message)
            return message.method == 'session/prompt'
          end, fake.sent)[1].params.prompt
          local text = {}

          for _, block in ipairs(sent) do
            text[#text + 1] = block.text or (block.resource and block.resource.text) or ''
          end

          return table.concat(text, '\n')
        end

        local function sent()
          vim.wait(1000, function()
            return #prompts(fake) == 1
          end)

          return sent_text()
        end

        for name, line in pairs({ below = 40, above = 5 }) do
          it('keeps what you wrote when it is opened again ' .. name .. ', and leaves one room behind', function()
            go(15)
            actions.compose()
            write('explain this part')

            go(line)
            actions.compose()

            local view = composer.view(session)

            eq({ 'explain this part' }, input(session))
            eq(line, view.place:current())
            eq(true, view.element:is_focused())
            eq(1, #composers())
            eq(1, #inline_marks())
          end)
        end

        it('keeps a draft of several lines, with its cursor at the end, so you can carry on', function()
          go(15)
          actions.compose()
          composer.view(session).element:set_lines({ 'first', 'second', 'third' })

          go(40)
          actions.compose()

          local element = composer.view(session).element

          eq({ 'first', 'second', 'third' }, input(session))
          eq({ 3, #'third' }, element:get_cursor())
        end)

        it('takes you back to the same composer when it is opened again on the same line', function()
          go(15)
          actions.compose()
          write('still here')

          local view = composer.view(session)

          go(15)
          actions.compose()

          eq(view, composer.view(session))
          eq({ 'still here' }, input(session))
          eq(1, #composers())
          eq(1, #inline_marks())
        end)

        it('keeps what you attached, adds what you attach next, and sends all of it', function()
          go(15)
          press('V2j')
          actions.compose()
          write(input(session)[1] .. 'why these?')

          go(40)
          press('V1j')
          actions.compose()

          local draft = table.concat(input(session), '\n')

          assert.is_truthy(draft:find('@' .. path .. ':15-17', 1, true))
          assert.is_truthy(draft:find('why these?', 1, true))
          assert.is_truthy(draft:find('@' .. path .. ':40-41', 1, true))
          eq(40, composer.view(session).place:current())

          composer.view(session):send()

          local written = sent()

          for _, expected in ipairs({ 'line 15', 'line 16', 'line 17', 'line 40', 'line 41', 'why these?' }) do
            assert.is_truthy(written:find(expected, 1, true), expected)
          end

          assert.is_nil(written:find('line 30', 1, true))
        end)

        it('sends the position of the place you moved to, not the one you started from', function()
          go(15)
          actions.compose()
          write('what is this?')

          go(40)
          actions.compose()
          composer.view(session):send()

          local written = sent()

          assert.is_truthy(written:find('line 40, col 1', 1, true))
          assert.is_nil(written:find('line 15, col', 1, true))
        end)

        it('is still there after being closed and opened again, from anywhere, once it has been moved', function()
          go(15)
          actions.compose()
          write('moved once')

          go(40)
          actions.compose()
          press('<Esc>')
          press('q')

          eq(false, composer.is_open(session))

          go(25)
          actions.compose()

          eq({ 'moved once' }, input(session))
          eq(25, composer.view(session).place:current())
        end)
      end)

      it('stays inline, on the same line, when its draft is retargeted', function()
        local other = hub.start({ dir = '/w' }):wait()

        open_composer(session, { inline = { win = host, line = 15 } })
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'move me' })

        composer.retarget(composer.view(session), other)

        eq(nil, composer.view(session))
        eq(15, composer.view(other).place:current())
        eq(1, #inline_marks())
        eq({ 'move me' }, input(other))
      end)

      describe('sending from it', function()
        local presence = require('agent_ui.presence')

        local function header()
          local mark = inline_marks()[1]

          if not mark then return '' end

          local rows = {}

          for _, line in ipairs(mark[4].virt_lines) do
            rows[#rows + 1] = table.concat(vim.tbl_map(function(chunk)
              return chunk[1]
            end, line))
          end

          return table.concat(rows, '\n')
        end

        local function send(text)
          open_composer(session, { inline = { win = host, line = 15 }, source = { win = host, buf = code } })
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
          composer.view(session):send()
        end

        it('sends, and closes the composer', function()
          send('what does this do?')
          vim.wait(500, function()
            return #prompts(fake) > 0
          end)

          eq(false, composer.is_open(session))
          eq(1, #prompts(fake))
        end)

        it('leaves you in your code, with no transcript taking over the window', function()
          send('what does this do?')

          eq(host, vim.api.nvim_get_current_win())
          eq(code, vim.api.nvim_win_get_buf(host))

          local in_host = vim.tbl_filter(function(window)
            return window.win_id == host
          end, display.view_of(session):windows())

          eq(0, #in_host)
        end)

        it('hands the room to the presence, on the line you asked from', function()
          send('what does this do?')

          assert.is_truthy(presence.get(session.key))
          eq(1, #inline_marks())
          eq(15, inline_marks()[1][2] + 1)
        end)

        it('shows what the agent said once it is done', function()
          send('what does this do?')
          vim.wait(1000, function()
            local shown = presence.get(session.key)

            return shown and shown.phase == 'done'
          end)

          local reply = presence.get(session.key).reply

          assert.is_truthy(reply ~= '')
          assert.is_truthy(header():find(reply, 1, true))
          assert.is_truthy(header():find('✓', 1, true))
        end)

        it('gives the room to a new composer on the same session', function()
          send('what does this do?')
          vim.wait(1000, function()
            local shown = presence.get(session.key)

            return shown and shown.phase == 'done'
          end)

          vim.api.nvim_set_current_win(host)
          vim.api.nvim_win_set_cursor(host, { 30, 0 })
          actions.compose()

          eq(nil, presence.get(session.key))
          eq(30, composer.view(session).place:current())
          eq(1, #inline_marks())
        end)

        it('is not shown for an empty send, which sends nothing', function()
          open_composer(session, { inline = { win = host, line = 15 }, source = { win = host, buf = code } })
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { '   ' })
          composer.view(session):send()

          eq(nil, presence.get(session.key))
          eq(0, #inline_marks())
        end)
      end)

      it('attaches a visual selection from a code window, with the lens above its first line', function()
        vim.api.nvim_set_current_win(host)
        vim.api.nvim_win_set_cursor(host, { 15, 0 })
        display.set_current(display.view_of(session))
        press('V2j')

        eq(true, actions.compose())

        local view = composer.view(session)

        assert.is_truthy(view.place)
        eq(15, view.place:current())
        eq(host, view.source.win)
        eq(code, view.source.buf)
        assert.is_truthy(table.concat(input(session), '\n'):find('@' .. path .. ':15-17', 1, true))
        eq(1, #inline_marks())
      end)

      it('is where actions.compose opens it from a code window', function()
        vim.api.nvim_set_current_win(host)
        display.set_current(display.view_of(session))

        actions.compose()

        assert.is_truthy(composer.view(session).place)
        eq(15, composer.view(session).place:current())
      end)

      it('is not where actions.compose opens it from a transcript', function()
        local view = display.view_of(session)

        vim.api.nvim_set_current_win(view:windows()[1].win_id)
        actions.compose()

        eq(nil, composer.view(session).place)
      end)
    end)

    it('focuses the open one when asked again for the same session', function()
      local first = open_composer(session)

      vim.cmd('wincmd p')
      eq(first, open_composer(session))
      eq(1, #composers())
    end)

    it('gives each visible transcript its own, under it, keeping every draft', function()
      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second
      local Window = require('core.editor.Window')

      vim.api.nvim_set_current_win(first_win)
      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'for the first' })
      vim.wait(50)

      vim.api.nvim_set_current_win(other_win)
      open_composer(other)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'for the other' })
      vim.wait(50)

      eq(2, #composers())
      eq(true, composer.is_open(session))
      eq(true, composer.is_open(other))
      eq(true, Window(composer.view(session).element:get_window().win_id):is_below(Window(first_win)))
      eq(true, Window(composer.view(other).element:get_window().win_id):is_below(Window(other_win)))
      eq({ 'for the first' }, composer.view(session):lines())
      eq({ 'for the other' }, composer.view(other):lines())
    end)

    it('closes only the one whose transcript window closed', function()
      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second

      vim.api.nvim_set_current_win(first_win)
      open_composer(session)
      vim.api.nvim_set_current_win(other_win)
      open_composer(other)

      vim.api.nvim_win_close(first_win, true)
      vim.wait(200, function()
        return not composer.is_open(session)
      end)

      eq(false, composer.is_open(session))
      eq(true, composer.is_open(other))
      eq(1, #composers())
    end)

    it('tells two open composers apart by buffer', function()
      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second

      vim.api.nvim_set_current_win(first_win)
      open_composer(session)
      vim.api.nvim_set_current_win(other_win)
      open_composer(other)

      local names = vim.tbl_map(function(win)
        return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win))
      end, composers())

      table.sort(names)
      eq(2, #names)
      assert.are_not.equal(names[1], names[2])
    end)

    it('asks which session when the current one is out of sight and several others are showing', function()
      local surfaces = require('surfaces')
      local pick = surfaces.pick
      local asked
      local file = vim.api.nvim_create_buf(false, true)

      vim.api.nvim_buf_set_name(file, '/w/b.lua')
      vim.api.nvim_buf_set_lines(file, 0, -1, false, { 'one', 'two', 'three' })

      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second
      local third = hub.start({ dir = '/w' }):wait()

      transcript.open(third, { background = true })
      require('agent_ui.ui.display').set_current(transcript.view_of(third))

      surfaces.pick = function(opts)
        asked = opts
      end

      vim.cmd('botright vsplit')
      vim.api.nvim_win_set_buf(0, file)
      press('Vj')

      eq(true, actions.compose())
      surfaces.pick = pick

      assert.is_truthy(asked)
      eq(2, #asked.items)
      press('<Esc>')
      assert.is_nil(table.concat(input(session), '\n'):find('@', 1, true))

      local chosen = vim.tbl_filter(function(item)
        return item.session == other
      end, asked.items)[1]

      asked.on_select(chosen)
      vim.wait(300, function()
        return table.concat(input(other), '\n'):find('@/w/b.lua:1-2', 1, true) ~= nil
      end)

      assert.is_truthy(table.concat(input(other), '\n'):find('@/w/b.lua:1-2', 1, true))
      assert.is_nil(table.concat(input(session), '\n'):find('@', 1, true))
      eq(other, composer.target())
      assert.is_true(vim.api.nvim_win_is_valid(first_win) and vim.api.nvim_win_is_valid(other_win))
    end)

    it('takes a selection for the session the tab is working with, as it moves between them', function()
      local file = vim.api.nvim_create_buf(false, true)

      vim.api.nvim_buf_set_name(file, '/w/c.lua')
      vim.api.nvim_buf_set_lines(file, 0, -1, false, { 'one', 'two', 'three' })

      local first_result = side_by_side()
      local first_win, other_win = first_result.first, first_result.second

      vim.api.nvim_set_current_win(first_win)
      open_composer(session)
      vim.api.nvim_set_current_win(other_win)
      open_composer(other)

      vim.cmd('botright vsplit')
      vim.api.nvim_win_set_buf(0, file)
      press('Vj')
      eq(true, actions.compose())
      assert.is_truthy(table.concat(input(other), '\n'):find('@/w/c.lua:1-2', 1, true))
      assert.is_nil(table.concat(input(session), '\n'):find('@', 1, true))
      press('<Esc>')

      vim.api.nvim_set_current_win(first_win)
      vim.cmd('botright vsplit')
      vim.api.nvim_win_set_buf(0, file)
      press('Vj')
      eq(true, actions.compose())
      assert.is_truthy(table.concat(input(session), '\n'):find('@/w/c.lua:1-2', 1, true))
      press('<Esc>')
    end)
  end)

  it('stays open when focus leaves, keeping the draft, so a selection can be attached', function()
    open_composer(session)

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'later' })
    vim.cmd('wincmd p')

    local moved = vim.api.nvim_get_current_win()

    vim.wait(300)

    eq(true, composer.is_open())
    eq(1, #composers())
    eq(moved, vim.api.nvim_get_current_win())

    composer.view():focus()
    eq({ 'later' }, input(session))
  end)

  it('keeps its window when the transcript is opened while it has focus', function()
    open_composer(session)

    local composer_win = vim.api.nvim_get_current_win()
    local view = transcript.view_of(session)

    display.open(session)
    vim.wait(100)

    eq(true, composer.is_open())
    eq(composer_win, vim.api.nvim_get_current_win())
    eq(2, #vim.api.nvim_list_wins())

    local showing = vim.tbl_filter(function(win)
      return vim.api.nvim_win_get_buf(win) == view.bufnr
    end, vim.api.nvim_list_wins())

    eq(1, #showing)
  end)

  it('closes its split when another buffer takes the window', function()
    open_composer(session)

    vim.cmd('bnext')
    vim.wait(200)

    eq(false, composer.is_open())
    eq(1, #vim.api.nvim_list_wins())
  end)

  it('closes the split when its buffer was wiped first', function()
    local element = open_composer(session)

    vim.api.nvim_buf_delete(element:get_buffer().bufnr, { force = true })
    composer.close()

    eq(false, composer.is_open())
    eq(1, #vim.api.nvim_list_wins())
  end)

  it('keeps the draft when its window is closed some other way', function()
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'closed with <C-w>c' })
    vim.wait(50)
    vim.cmd('wincmd c')

    eq(false, composer.is_open())
    eq(0, #composers())

    open_composer(session)
    eq({ 'closed with <C-w>c' }, input(session))
  end)

  it('stays open when the transcript beside it is made the only window', function()
    open_composer(session)
    vim.cmd('wincmd p')
    vim.cmd('only')

    eq(true, composer.is_open())
  end)

  describe('attached to its transcript', function()
    local function layout()
      local transcript_win = vim.api.nvim_get_current_win()

      vim.cmd('vertical aboveleft new')

      local code_win = vim.api.nvim_get_current_win()

      vim.api.nvim_set_current_win(transcript_win)

      return { transcript = transcript_win, code = code_win }
    end

    local function composer_win()
      return composers()[1]
    end

    it('opens under the transcript, as wide as it, leaving the code beside it alone', function()
      local transcript_result = layout()
      local transcript_win, code_win = transcript_result.transcript, transcript_result.code
      local code_width = vim.api.nvim_win_get_width(code_win)

      open_composer(session)

      local win = composer_win()

      eq(vim.api.nvim_win_get_width(transcript_win), vim.api.nvim_win_get_width(win))
      eq(vim.api.nvim_win_get_position(transcript_win)[2], vim.api.nvim_win_get_position(win)[2])
      eq(code_width, vim.api.nvim_win_get_width(code_win))
      eq(true, require('core.editor.Window')(win):is_below(require('core.editor.Window')(transcript_win)))
    end)

    it('closes with its transcript window and keeps the draft', function()
      local transcript_win = layout().transcript

      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'kept for later' })
      local height = vim.o.cmdheight
      local animator = composer.view(session).animator
      vim.api.nvim_win_close(transcript_win, true)
      if animator then animator:step(require('core.Timer').now() + 20) end
      eq(height, vim.o.cmdheight)
      vim.wait(200, function()
        return not composer.is_open()
      end)

      eq(false, composer.is_open())
      eq(0, #composers())

      transcript.open(session)
      open_composer(session)
      eq({ 'kept for later' }, input(session))
    end)

    it('closes when another buffer takes the transcript window, leaving focus there', function()
      local transcript_win = layout().transcript

      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'not lost' })
      vim.wait(50)
      vim.api.nvim_set_current_win(transcript_win)
      vim.cmd('enew')
      vim.wait(200, function()
        return not composer.is_open()
      end)

      eq(false, composer.is_open())
      eq(transcript_win, vim.api.nvim_get_current_win())

      transcript.open(session)
      open_composer(session)
      eq({ 'not lost' }, input(session))
    end)

    it('follows its transcript when the window is moved', function()
      local transcript_win = layout().transcript
      local Window = require('core.editor.Window')

      open_composer(session)
      vim.wait(300)

      local height = vim.api.nvim_win_get_height(composer_win())

      vim.api.nvim_exec_autocmds('WinResized', {})
      vim.wait(50)
      vim.api.nvim_set_current_win(transcript_win)
      vim.cmd('wincmd H')
      vim.api.nvim_exec_autocmds('WinResized', {})
      vim.wait(300, function()
        return Window(composer_win()):is_below(Window(transcript_win))
      end)

      eq(true, Window(composer_win()):is_below(Window(transcript_win)))
      eq(height, vim.api.nvim_win_get_height(composer_win()))
    end)

    it('opens along the bottom when its transcript is not in sight', function()
      vim.cmd('enew')
      session.title = 'A session'
      open_composer(session)

      eq(vim.o.columns, vim.api.nvim_win_get_width(composer_win()))

      local bar = composer.view(session):winbar()

      assert.is_truthy(bar:find(session.key, 1, true))
      assert.is_truthy(bar:find('A session', 1, true))
    end)
  end)

  it('stays unmodified while answering, so :wall never submits the answer', function()
    local prompt = {
      is_open = function()
        return true
      end,
      writing = function()
        return true
      end,
      writing_label = function()
        return 'Name'
      end,
      stop_writing = function() end,
    }

    open_composer(session, { answer = prompt })

    local buf = vim.api.nvim_get_current_buf()
    local keys = require('agent_ui.settings.keymaps'):get('composer')
    for _, mode in ipairs({ 'n', 'i' }) do
      for _, key in ipairs({ keys.history, keys.steer, keys.context, keys.retarget }) do
        assert.is_false(vim.fn.maparg(key, mode, false, true).buffer == 1)
      end
    end
    eq(1, vim.fn.maparg(keys.send, 'n', false, true).buffer)

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'Ada' })
    vim.wait(100)

    eq(false, vim.bo[buf].modified)
  end)

  it('sends the reply to the window it came from when that is still open', function()
    local origin = vim.api.nvim_get_current_win()

    vim.cmd('enew')
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'over here' })
    press('<CR>')
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    eq(origin, vim.api.nvim_get_current_win())
    eq(session, transcript.view().session)
    eq({ origin }, vim.api.nvim_list_wins())
  end)

  it('keeps the draft when quit with :q', function()
    open_composer(session)
    press('ccwritten then quit<Esc>')
    vim.cmd('quit')
    vim.wait(200, function()
      return not composer.is_open()
    end)

    eq(false, composer.is_open())

    open_composer(session)
    eq({ 'written then quit' }, input(session))
  end)

  it('quits with :q even with text in it, and sends with :wq', function()
    open_composer(session)
    press('ccunsent<Esc>')

    vim.cmd('quit')
    eq(false, composer.is_open())

    open_composer(session)
    eq({ 'unsent' }, input(session))

    vim.cmd('wq')
    vim.wait(1000, function()
      return #prompts(fake) == 1
    end)

    eq({ 'unsent' }, prompts(fake))
    eq(false, composer.is_open())
  end)

  it('keeps the text and says so when the session has ended', function()
    local notify = vim.notify
    local warned

    vim.notify = function(message)
      warned = message
    end

    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'anyone there?' })
    session.state = 'closed'
    press('<CR>')
    vim.wait(200, function()
      return warned ~= nil
    end)
    vim.notify = notify

    eq(true, composer.is_open())
    eq({ 'anyone there?' }, input(session))
    assert.is_truthy(warned:find('ended; your text is kept', 1, true))
    eq({}, prompts(fake))
  end)

  it('closes and drops the draft when the session is deleted', function()
    open_composer(session)
    press('ccto be dropped<Esc>')
    composer.forget(session)

    eq(false, composer.is_open())

    session.state = 'idle'
    open_composer(session)
    eq({ '' }, input(session))
  end)

  describe('while the agent works', function()
    local prompt_ids

    before_each(function()
      prompt_ids = {}
      hub.config.spawn = function()
        fake = fake_agent.new({
          ['session/prompt'] = function(message)
            prompt_ids[#prompt_ids + 1] = message.id
            return {}
          end,
          ['session/cancel'] = function()
            return { jsonrpc.result(prompt_ids[#prompt_ids], { stopReason = 'cancelled' }) }
          end,
        })
        return fake
      end
      hub.shutdown()
      session = hub.start({ dir = '/w' }):wait()
      transcript.open(session, { source_win = vim.api.nvim_get_current_win(), source_buf = code })
      hub.prompt(session, 'long running')
      vim.wait(500, function()
        return #prompt_ids == 1
      end)
    end)

    it('queues what you send, shows it, and sends it when the turn ends', function()
      open_composer(session)

      assert.is_truthy(composer.view():hints_text():find('queue', 1, true))
      assert.is_truthy(composer.view():hints_text():find('<C-c>', 1, true))

      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'next question' })
      press('<CR>')

      eq(false, composer.is_open())
      eq({ 'next question' }, session:queued())

      local buf = transcript.buffer_of(session)

      local function shown()
        return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
      end

      vim.wait(500, function()
        return shown():find('> next question', 1, true) ~= nil
      end)

      assert.is_truthy(shown():find('> next question', 1, true))

      fake:push(jsonrpc.result(prompt_ids[1], { stopReason = 'end_turn' }))
      vim.wait(1000, function()
        return #prompt_ids == 2
      end)

      eq({ 'long running', 'next question' }, prompts(fake))
      eq({}, session:queued())
    end)

    it('sends a queued message now on <CR> over it, interrupting the turn and keeping the rest queued', function()
      session:enqueue('later one')
      session:enqueue('urgent one')

      local buf = transcript.buffer_of(session)
      local row

      vim.wait(500, function()
        for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
          if line == '> urgent one' then row = i end
        end

        return row ~= nil
      end)

      vim.api.nvim_set_current_win(vim.fn.bufwinid(buf))
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      press('<CR>')

      vim.wait(1000, function()
        return #prompt_ids == 2
      end)

      eq('s1', fake:sent_method('session/cancel').params.sessionId)
      eq({ 'long running', 'urgent one' }, prompts(fake))
      eq({ 'later one' }, session:queued())
    end)

    it('interrupts on <C-c>, moving queued messages back into the composer', function()
      session:enqueue('queued one')

      local notify = vim.notify
      vim.notify = function() end

      open_composer(session)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'my draft' })
      press('<C-c>')
      vim.wait(200)
      vim.notify = notify

      eq('s1', fake:sent_method('session/cancel').params.sessionId)
      eq({ 'queued one', '', 'my draft' }, input(session))
      eq({}, session:queued())
      eq(1, #prompt_ids)
    end)

    it('only leaves insert mode on <C-c> while a turn runs, without cancelling it', function()
      open_composer(session)
      press('i<C-c>')
      vim.wait(100)

      eq('n', vim.api.nvim_get_mode().mode)
      assert.is_nil(fake:sent_method('session/cancel'))
      eq(true, session:running())
    end)

    it('takes back queued messages however the turn is interrupted, even from the agent\'s session_cancel', function()
      local notify = vim.notify
      vim.notify = function() end

      session:enqueue('from the queue')
      session:cancel()
      vim.notify = notify

      open_composer(session)

      eq({ 'from the queue' }, input(session))
    end)

    it('says why queued messages came back: an interrupt, or a failed turn', function()
      local said = {}
      local console = require('core.console')
      local original = console.notify_now

      console.notify_now = function(message)
        said[#said + 1] = message
      end

      composer.on_returned(session, { 'a' }, 'failed')
      composer.on_returned(session, { 'b', 'c' }, 'interrupted')
      console.notify_now = original

      eq({
        'Agent: the turn failed; 1 queued message moved back to the composer',
        'Agent: interrupted; 2 queued messages moved back to the composer',
      }, said)
    end)

    it('steers with <C-s>, holding it for the next tool call when the agent cannot steer', function()
      open_composer(session)

      local view = composer.view()

      assert.truthy(view:hints_text():find('steer', 1, true))

      vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'change course' })
      press('<C-s>')

      eq({}, session:queued())
      eq({ 'prompt', 'change course', true }, {
        session.history[#session.history].kind,
        session.history[#session.history].text,
        session.history[#session.history].steered,
      })
      assert.truthy(session:steering():take()[1]:find('change course', 1, true))
    end)
  end)

  it('completes the agent\'s slash commands at the start of the message', function()
    session.commands = {
      { name = 'review', description = 'review changes', hint = 'branch' },
      { name = 'compact', description = 'summarize' },
    }
    open_composer(session)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '/re' })
    vim.api.nvim_win_set_cursor(0, { 1, 3 })

    eq(0, composer.complete(1, ''))
    eq({ { word = '/review ', abbr = '/review branch', menu = 'review changes' } }, composer.complete(0, '/re'))
    assert.is_truthy(composer.view():hints_text():find('commands', 1, true))

    vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'not /a command' })
    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    eq(-3, composer.complete(1, ''))
  end)

  it('offers /swarm before the agent\'s own commands, even when the agent has none', function()
    session.commands = {}
    open_composer(session)

    eq(
      { { word = '/swarm ', abbr = '/swarm [goal]', menu = require('agent_ui.types.swarm').COMMAND.description } },
      composer.complete(0, '/sw')
    )
    assert.is_truthy(composer.view():hints_text():find('commands', 1, true))
    eq('/<C-x><C-o>', composer.slash())
  end)

  it('keeps / and @ in the order they were typed, however fast', function()
    open_composer(session)
    vim.cmd('stopinsert')
    press('ia/b @lua/core and x@y/z<Esc>')

    eq({ 'a/b @lua/core and x@y/z' }, input(session))
  end)

  it('takes the completion with <CR> and <Tab>, going into a folder', function()
    local Window = require('core.editor.Window')
    local real = Window.completion

    Window.completion = function()
      return nil
    end
    eq('<CR>', composer.accept('<CR>'))
    eq('<Tab>', composer.next_item('<Tab>'))

    Window.completion = function()
      return { items = {} }
    end
    eq('<C-e><CR>', composer.accept('<CR>'))
    eq('<C-n>', composer.next_item('<Tab>'))

    Window.completion = function()
      return { items = { { word = '@lua/a.lua' } } }
    end
    eq('<C-n><C-y>', composer.accept('<CR>'))

    Window.completion = function()
      return { selected = { word = '@lua/' }, items = {} }
    end
    eq('<C-y><C-x><C-o>', composer.accept('<CR>'))

    Window.completion = function()
      return { selected = { word = '@lua/a.lua' }, items = {} }
    end
    eq('<C-y>', composer.accept('<CR>'))

    Window.completion = real
  end)

  it('opens from the session buffer\'s i', function()
    press('i')

    eq(true, composer.is_open())
    eq(session, composer.target())
  end)
end)
