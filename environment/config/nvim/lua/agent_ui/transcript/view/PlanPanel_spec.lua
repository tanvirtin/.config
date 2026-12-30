local PlanPanel = require('agent_ui.transcript.view.PlanPanel')
local Window = require('core.editor.Window')

local eq = assert.are.same

local function history(statuses)
  local entries = {}

  for i, status in ipairs(statuses) do
    entries[i] = { content = 'step ' .. i, status = status }
  end

  return { { kind = 'plan', entries = entries } }
end

local function floats()
  return vim.tbl_filter(function(win)
    return vim.api.nvim_win_get_config(win).relative ~= ''
  end, vim.api.nvim_tabpage_list_wins(0))
end

describe('agent_ui.transcript.view.PlanPanel:', function()
  local panel, window

  before_each(function()
    vim.cmd('silent! only!')
    panel = PlanPanel()
    window = Window.get_current()
  end)

  after_each(function()
    panel:hide()
  end)

  it('floats an open plan at the top right of the window', function()
    panel:update(history({ 'completed', 'pending' }), window)

    local wins = floats()

    eq(1, #wins)

    local config = vim.api.nvim_win_get_config(wins[1])

    eq({ 'win', window.win_id, 'NE' }, { config.relative, config.win, config.anchor })
    eq(
      ' Plan  1/2 ▰▰▰▰▱▱▱▱',
      vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(wins[1]), 0, 1, false)[1]
    )
  end)

  it('renders the status icons and mutes completed text', function()
    panel:update(history({ 'completed', 'in_progress', 'pending' }), window)
    local plan = panel.handle.plan

    eq({ ' Plan  1/3 ▰▰▰▱▱▱▱▱', ' ✓ step 1', ' ◐ step 2', ' ○ step 3' }, plan.lines)
    eq('UiTitle', plan.spans[1].hl)
    eq('UiMuted', plan.spans[3].hl)
  end)

  it('hides once every entry is done, or there is no plan', function()
    panel:update(history({ 'pending' }), window)
    panel:update(history({ 'completed' }), window)

    eq(0, #floats())

    panel:update({}, window)
    eq(0, #floats())
  end)

  it('toggles: hiding an open plan keeps it hidden, showing a finished one keeps it shown', function()
    panel:update(history({ 'pending' }), window)
    panel:toggle(history({ 'pending' }), window)
    panel:update(history({ 'pending' }), window)

    eq(0, #floats())

    panel:toggle(history({ 'completed' }), window)
    panel:update(history({ 'completed' }), window)

    eq(1, #floats())
  end)

  it('repaints when the plan changes, in the same window', function()
    panel:update(history({ 'pending', 'pending' }), window)

    local win = floats()[1]

    panel:update(history({ 'completed', 'pending' }), window)

    eq({ win }, floats())
    eq(' Plan  1/2 ▰▰▰▰▱▱▱▱', vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, 1, false)[1])
  end)

  describe('flashing a finished step', function()
    local Animator = require('agent_ui.transcript.effects.Animator')
    local animator

    before_each(function()
      animator = Animator()
      panel = PlanPanel(animator)
    end)

    after_each(function()
      animator:close()
    end)

    it('pulses the step that just completed, and nothing on the first showing', function()
      panel:update(history({ 'completed', 'in_progress', 'pending' }), window)
      eq(0, animator:count())

      panel:update(history({ 'completed', 'completed', 'in_progress' }), window)
      eq(1, animator:count())

      local float = vim.api.nvim_win_get_buf(floats()[1])

      animator:step(require('core.Timer').now())

      local rows = {}

      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(float, -1, 0, -1, { details = true })) do
        if mark[4].hl_group and mark[4].hl_group:match('^UiFlashAccent') then
          eq(nil, mark[4].virt_text)
          rows[#rows + 1] = mark[2]
        end
      end

      eq({ 2 }, rows)
    end)

    it('lets the flash finish and leaves the panel painted as before', function()
      panel:update(history({ 'in_progress', 'pending' }), window)
      panel:update(history({ 'completed', 'in_progress' }), window)
      animator:step(require('core.Timer').now() + 10000)

      eq(0, animator:count())
    end)
  end)

  describe('finding the latest plan', function()
    it('scans only the events it has not seen, and starts over when the history is replaced', function()
      local events = { { kind = 'message' }, { kind = 'plan', entries = { { content = 'a', status = 'pending' } } } }

      eq(1, #(panel:_latest(events) or {}).entries)

      events[3] = { kind = 'message' }
      eq(1, #(panel:_latest(events) or {}).entries)

      events[4] = { kind = 'plan', entries = { { content = 'a' }, { content = 'b' } } }
      eq(2, #(panel:_latest(events) or {}).entries)

      eq(nil, (panel:_latest({ { kind = 'message' } }) or {}).entries)

      local rewritten = { { kind = 'plan', entries = { { content = 'z' } } } }

      eq(1, #(panel:_latest(rewritten) or {}).entries)
      rewritten[1] = { kind = 'message' }
      rewritten[2] = { kind = 'message' }
      eq(nil, (panel:_latest(rewritten) or {}).entries)
    end)

    it('clears prior dismissal when a new turn emits a new plan', function()
      local History = require('agent_ui.session.history.History')
      local log = History()

      log:append({ kind = 'prompt', text = 'turn 1' })
      log:append({ kind = 'plan', entries = { { content = 'a', status = 'pending' } } })

      panel:update(log, window)
      eq(1, #floats())

      panel:toggle(log, window)
      eq(0, #floats())

      log:append({ kind = 'prompt', text = 'turn 2' })
      log:append({ kind = 'plan', entries = { { content = 'b', status = 'pending' } } })
      panel:update(log, window)
      eq(1, #floats())
    end)
  end)
end)
