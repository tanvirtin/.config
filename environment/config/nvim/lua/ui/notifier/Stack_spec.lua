local object = require('core.utils.object')
local eq = assert.are.same
local clock = require('ui.clock')
local Timer = require('core.Timer')
local Stack = require('ui.notifier.Stack')
local Window = require('core.editor.Window')
local VirtualClock = require('core.testing.VirtualClock')

describe('ui.notifier.Stack:', function()
  local stack, time, reduced, config

  local function item(fields)
    local value = object.extend({
      id = 1,
      message = 'hello',
      level = 'info',
      count = 1,
      at = 0,
      timeout = 1000,
    }, fields)

    function value:style()
      return { icon = self.icon or 'ℹ', hl = 'UiInfo' }
    end

    return value
  end

  local function show(fields)
    local value = item(fields)

    stack:show(value)

    return value
  end

  local function entry(id)
    for _, value in ipairs(stack.entries) do
      if value.item.id == id then return value end
    end
  end

  local function ids()
    return vim.tbl_map(function(value)
      return value.id
    end, stack:visible())
  end

  local function blend(id)
    return entry(id).window:get_option('winblend')
  end

  before_each(function()
    reduced = false
    config = {
      timeout_ms = 1000,
      width = 30,
      max_visible = 4,
      in_ms = 100,
      out_ms = 200,
      reduced = function()
        return reduced
      end,
    }
    time = VirtualClock.install()
    clock.stop()
    stack = Stack(config)
  end)

  after_each(function()
    stack:dismiss_all()
    clock.stop()
    time:uninstall()
  end)

  it('stacks toasts above the command line, newest at the bottom, one row apart', function()
    show({ id = 1, message = 'one' })
    show({ id = 2, message = 'two', title = 'Two' })
    show({ id = 3, message = 'three' })

    eq({ 1, 2, 3 }, ids())

    local row = Window.screen_height() - Window.command_rows() - Window.split_rows()
    local col = Window.screen_width() - 1

    for index = #stack.entries, 1, -1 do
      local current = stack.entries[index]
      local settings = current.window:get_config()

      eq('editor', settings.relative)
      eq('SE', settings.anchor)
      eq(config.width, settings.width)
      eq(false, settings.focusable)
      eq(Stack.ZINDEX, settings.zindex)
      eq(col, settings.col)
      eq(row, settings.row)
      eq('Normal:UiSurfaceRaised', current.window:get_option('winhl'))

      row = row - current.height - 1
    end
  end)

  it('puts the icon and title on the first row and wraps the message under it', function()
    show({
      id = 1,
      title = 'Build',
      icon = '★',
      message = 'alpha beta gamma delta epsilon zeta eta theta iota kappa',
    })

    local rows = entry(1).buffer:get_lines()

    eq(' ★  Build', rows[1])
    assert.is_true(#rows > 2)

    for index = 2, #rows do
      eq('    ', rows[index]:sub(1, 4))
      assert.is_true(vim.fn.strdisplaywidth(rows[index]) <= config.width - 2)
    end
  end)

  it('puts the first message line on the first row when there is no title', function()
    show({ id = 1, icon = '•', message = 'first part\nsecond part wraps here' })

    local rows = entry(1).buffer:get_lines()

    eq(' •  first part', rows[1])
    eq('    second part wraps here', rows[2])
  end)

  it('wraps a long untitled message from the first row', function()
    show({
      id = 1,
      icon = '✗',
      message = 'lua_ls failed to start: ENOENT: no such file or directory',
    })

    local rows = entry(1).buffer:get_lines()

    eq(' ✗  lua_ls failed to start:', rows[1])
    eq('    ENOENT: no such file or', rows[2])
    eq('    directory', rows[3])
    assert.is_true(#rows > 1)

    for _, row in ipairs(rows) do
      assert.is_true(vim.fn.strdisplaywidth(row) <= config.width)
    end
  end)

  it('caps an untitled message at eight wrapped rows', function()
    show({ id = 1, message = string.rep('word ', 60) })

    local rows = entry(1).buffer:get_lines()

    eq(8, #rows)
    assert.is_truthy(rows[8]:find('…$'))
    assert.is_true(vim.fn.strdisplaywidth(rows[8]) <= config.width - 2)
  end)

  it('stops at eight message rows, ending the eighth with an ellipsis', function()
    show({ id = 1, title = 'Build', message = string.rep('word ', 60) })

    local rows = entry(1).buffer:get_lines()

    eq(9, #rows)
    assert.is_truthy(rows[9]:find('…$'))
    assert.is_true(vim.fn.strdisplaywidth(rows[9]) <= config.width - 2)
  end)

  it('paints a rail on every row and highlights the first row after it', function()
    show({ id = 1, title = 'Build', message = 'alpha beta gamma delta epsilon zeta eta theta iota kappa' })

    local buffer = entry(1).buffer
    local rows = buffer:get_lines()
    local style = entry(1).style
    local rails, highlighted = {}, {}

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buffer.bufnr, -1, 0, -1, { details = true })) do
      local details = mark[4]

      if details.virt_text and details.virt_text[1][1] == Stack.RAIL then
        rails[mark[2] + 1] = details.virt_text[1][2]
      end

      if details.hl_group then highlighted[#highlighted + 1] = mark end
    end

    for row = 1, #rows do
      eq(style.hl, rails[row])
    end

    eq(1, #highlighted)
    eq(0, highlighted[1][2])
    eq(1, highlighted[1][3])
    eq(#rows[1], highlighted[1][4].end_col)
    eq(style.hl, highlighted[1][4].hl_group)
  end)

  it('redraws a repeated id in place, with its count, and restarts its timeout', function()
    show({ id = 1, title = 'Write', message = 'saved' })

    local window = entry(1).window

    time:advance(900)
    eq(Stack.BLEND_SHOWN, blend(1))

    stack:show(item({ id = 1, title = 'Write', message = 'saved', count = 3 }))

    eq(window.win_id, entry(1).window.win_id)
    eq({ 1 }, ids())
    assert.is_truthy(entry(1).buffer:get_lines()[1]:find('  ×3', 1, true))
    eq(Stack.BLEND_SHOWN, blend(1))

    time:advance(500)

    eq(true, stack:has(1))
    eq(Stack.BLEND_SHOWN, blend(1))
  end)

  it('starts the oldest leaving once more than max_visible are live', function()
    config.max_visible = 2

    show({ id = 1, message = 'one' })
    show({ id = 2, message = 'two' })
    time:advance(150)

    show({ id = 3, message = 'three' })

    eq(true, entry(1).leaving)
    eq(false, entry(2).leaving)
    eq({ 1, 2, 3 }, ids())

    time:advance(config.out_ms + clock.FRAME_MS)

    eq(false, stack:has(1))
    eq({ 2, 3 }, ids())
    eq(true, stack:has(2))
    eq(true, stack:has(3))
  end)

  it('fades in, holds, then fades out and closes its window and buffer', function()
    show({ id = 1, message = 'hello', timeout = 1000 })

    eq(Stack.BLEND_HIDDEN, blend(1))

    time:advance(66)
    assert.is_true(blend(1) > Stack.BLEND_SHOWN and blend(1) < Stack.BLEND_HIDDEN)

    time:advance(66)
    eq(Stack.BLEND_SHOWN, blend(1))

    time:advance(900)
    eq(Stack.BLEND_SHOWN, blend(1))
    eq(true, stack:has(1))

    local window, buffer = entry(1).window, entry(1).buffer

    time:advance(100)
    assert.is_true(blend(1) > Stack.BLEND_SHOWN and blend(1) < Stack.BLEND_HIDDEN)

    time:advance(config.out_ms + clock.FRAME_MS)

    eq(false, stack:has(1))
    eq(false, window:is_valid())
    eq(false, vim.api.nvim_buf_is_valid(buffer.bufnr))
    eq(0, clock.count())
    eq(0, time:pending())
  end)

  it('fades out at once when dismissed, then removes itself', function()
    show({ id = 1, message = 'bye' })
    time:advance(200)

    local window = entry(1).window

    stack:dismiss(1)
    eq(true, stack:has(1))

    time:advance(clock.FRAME_MS)
    assert.is_true(blend(1) > Stack.BLEND_SHOWN)

    time:advance(config.out_ms + clock.FRAME_MS)

    eq(false, stack:has(1))
    eq(false, window:is_valid())
    eq(0, clock.count())
  end)

  it('closes every toast at once when dismissed all', function()
    show({ id = 1, message = 'one' })
    show({ id = 2, message = 'two' })

    local windows = { entry(1).window, entry(2).window }

    stack:dismiss_all()

    eq({}, stack:visible())
    eq(false, stack:has(1))
    eq(false, windows[1]:is_valid())
    eq(false, windows[2]:is_valid())
    eq(0, clock.count())
    eq(0, time:pending())
  end)

  it('shows at full strength and closes at the end of the hold under reduced motion', function()
    reduced = true

    show({ id = 1, message = 'calm', timeout = 500 })

    eq(Stack.BLEND_SHOWN, blend(1))

    time:advance(400)
    eq(Stack.BLEND_SHOWN, blend(1))
    eq(true, stack:has(1))

    time:advance(150)

    eq(false, stack:has(1))
    eq(0, clock.count())
  end)

  it('lays out again when the screen is resized', function()
    show({ id = 1, message = 'hello' })

    local width = Window.screen_width

    Window.screen_width = function()
      return width() - 10
    end

    vim.api.nvim_exec_autocmds('VimResized', {})

    eq(width() - 11, entry(1).window:get_config().col)

    Window.screen_width = width
  end)

  it('closes every toast and stops its clock when a frame throws', function()
    show({ id = 1, message = 'one' })
    show({ id = 2, message = 'two' })

    local windows = { entry(1).window, entry(2).window }

    windows[1]['$set_option'] = function()
      error('broken frame')
    end

    time:advance(clock.FRAME_MS)

    eq({}, stack:visible())
    eq(false, stack:has(1))
    eq(false, windows[1]:is_valid())
    eq(false, windows[2]:is_valid())
    eq(0, clock.count())
    eq(0, time:pending())
  end)

  it('does not leave a phantom entry when opening the notification window fails', function()
    local original_open = Window.open
    Window.open = function()
      error('cannot open float', 0)
    end

    local ok = pcall(show, { id = 99, message = 'nope' })
    Window.open = original_open

    eq(false, ok)
    eq(false, stack:has(99))
    eq({}, stack:visible())
  end)
end)
