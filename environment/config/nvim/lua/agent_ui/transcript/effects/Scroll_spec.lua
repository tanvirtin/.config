local Window = require('core.editor.Window')
local settings = require('agent_ui.settings')
local Scroll = require('agent_ui.transcript.effects.Scroll')

local eq = assert.are.same

describe('agent_ui.transcript.effects.Scroll:', function()
  local win, bufnr, watched, view, scroller, saved_reduced, saved_ms

  local function get_window()
    return Window(win)
  end

  local function get_top()
    return get_window():get_view().topline
  end

  before_each(function()
    saved_reduced = settings.theme:get('motion').reduced
    saved_ms = settings.transcript:get('scroll_ms')
    settings.theme:set('motion', { reduced = false })
    settings.transcript:set('scroll_ms', 150)

    vim.cmd('silent! tabonly!')
    vim.cmd('silent! only!')
    vim.cmd('enew!')
    win = vim.api.nvim_get_current_win()
    bufnr = vim.api.nvim_get_current_buf()
    vim.wo[win].wrap = false

    local lines = {}

    for i = 1, 200 do
      lines[i] = 'line ' .. i
    end

    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.fn.winrestview({ topline = 1, lnum = 1 })

    watched = 0
    view = {
      bufnr = bufnr,
      watch = function()
        watched = watched + 1
      end,
    }
    scroller = Scroll(view)
  end)

  after_each(function()
    settings.theme:set('motion', { reduced = saved_reduced })
    settings.transcript:set('scroll_ms', saved_ms)
  end)

  it('eases smoothly from the start to the target row over its duration', function()
    eq(true, scroller:scroll(get_window(), 20))
    scroller.started = 1000

    eq(true, scroller:step(1000))
    local first = get_top()
    assert.is_true(first > 1 and first < 21)

    eq(true, scroller:step(1050))
    local mid = get_top()
    assert.is_true(mid > first and mid < 21)

    eq(false, scroller:step(1150))
    eq(21, get_top())
    assert.is_true(watched >= 3)
  end)

  it('adds new deltas onto the remaining travel when triggered mid-scroll', function()
    eq(true, scroller:scroll(get_window(), 12))
    scroller.started = 1000
    eq(true, scroller:step(1040))

    eq(true, scroller:scroll(get_window(), 12))
    scroller.started = 1040
    eq(false, scroller:step(1200))
    eq(25, get_top())
  end)

  it('cancels immediately if the window view moves externally', function()
    eq(true, scroller:scroll(get_window(), 20))
    scroller.started = 1000
    eq(true, scroller:step(1000))

    vim.cmd('normal! G')

    eq(false, scroller:step(1050))
    assert.is_nil(scroller.window)
  end)

  it('scrolls synchronously in one step when reduced motion is enabled', function()
    settings.theme:set('motion', { reduced = true })

    eq(false, scroller:scroll(get_window(), 15))
    eq(16, get_top())
    eq(1, watched)
  end)

  it('stops cleanly when hitting the top boundary of the buffer', function()
    vim.fn.winrestview({ topline = 3, lnum = 3 })

    eq(true, scroller:scroll(get_window(), -20))
    scroller.started = 1000
    eq(true, scroller:step(1000))
    eq(false, scroller:step(1150))
    eq(1, get_top())
    assert.is_nil(scroller.window)
  end)
end)
