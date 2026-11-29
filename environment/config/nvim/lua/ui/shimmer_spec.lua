require('ui.hl')

local clock = require('ui.clock')
local motion = require('ui.design.motion')
local shimmer = require('ui.shimmer')
local Buffer = require('core.editor.Buffer')

local eq = assert.are.same

local function joined(chunks)
  return table.concat(vim.tbl_map(function(chunk)
    return chunk[1]
  end, chunks))
end

local function lit(chunks, base)
  local count = 0

  for _, chunk in ipairs(chunks) do
    if chunk[2] ~= base then count = count + vim.fn.strchars(chunk[1]) end
  end

  return count
end

describe('ui.shimmer:', function()
  after_each(function()
    clock.stop()
  end)

  it('keeps the text whole and its base group outside the band', function()
    for now = 0, shimmer.PERIOD, 100 do
      local chunks = shimmer.chunks('working', 'Accent', now, 'UiMuted')

      eq('working', joined(chunks))
      assert.is_true(lit(chunks, 'UiMuted') <= shimmer.BAND)
    end
  end)

  it('sweeps its band across the text over one period, and repeats', function()
    local seen = {}

    for now = 0, shimmer.PERIOD - 100, 100 do
      seen[vim.inspect(shimmer.chunks('working', 'Accent', now, 'UiMuted'))] = true
    end

    assert.is_true(vim.tbl_count(seen) > 4)
    eq(
      shimmer.chunks('working', 'Accent', 0, 'UiMuted'),
      shimmer.chunks('working', 'Accent', shimmer.PERIOD, 'UiMuted')
    )
  end)

  it('moves one cell per clock step, never stalling between frames', function()
    local previous = shimmer.chunks('Thinking', 'Accent', 0, 'UiMuted')

    for now = motion.STEP_MS, motion.STEP_MS * 24, motion.STEP_MS do
      local chunks = shimmer.chunks('Thinking', 'Accent', now, 'UiMuted')

      assert.are_not.same(previous, chunks)
      previous = chunks
    end
  end)

  it('walks every ramp step, the peak included, as the band passes', function()
    local seen = {}

    for now = 0, motion.STEP_MS * (8 + shimmer.BAND), motion.STEP_MS do
      for _, chunk in ipairs(shimmer.chunks('Thinking', 'Accent', now, 'UiMuted')) do
        local step = chunk[2]:match('^UiShimmerAccent(%d)$')

        if step then seen[tonumber(step)] = true end
      end
    end

    for step = 1, shimmer.STEPS do
      assert.is_true(seen[step], 'step ' .. step .. ' never shows')
    end
  end)

  it('only draws with its own ramp groups', function()
    for now = 0, shimmer.PERIOD, 100 do
      for _, chunk in ipairs(shimmer.chunks('loading', 'Warn', now, 'UiMuted')) do
        assert.is_truthy(chunk[2] == 'UiMuted' or chunk[2]:match('^UiShimmerWarn%d$'), chunk[2])
      end
    end
  end)

  it('steps a wide character as one cell, without splitting its bytes', function()
    for now = 0, shimmer.PERIOD, 100 do
      local chunks = shimmer.chunks('見て', 'Accent', now, 'UiMuted')

      eq('見て', joined(chunks))

      for _, chunk in ipairs(chunks) do
        eq(0, vim.fn.strdisplaywidth(chunk[1]) % 2)
      end
    end
  end)

  it('defines every ramp group from the colour scheme', function()
    for _, tint in ipairs({ 'Accent', 'Warn', 'Error', 'Info', 'Thought' }) do
      for step = 1, shimmer.STEPS do
        eq(false, vim.tbl_isempty(vim.api.nvim_get_hl(0, { name = shimmer.group(tint, step) })))
      end
    end
  end)

  describe('over buffer text', function()
    local buffer

    before_each(function()
      buffer = Buffer():create(false, true)
      buffer:set_lines({ ' loading something' })
    end)

    after_each(function()
      pcall(buffer.delete, buffer, { force = true })
    end)

    local function marks()
      return vim.api.nvim_buf_get_extmarks(buffer.bufnr, shimmer.NAMESPACE, 0, -1, { details = true })
    end

    it('only places highlight marks in its namespace, on its line, never text over the text', function()
      local mark = shimmer.Shimmer(buffer, { row = 0, from = 1, to = 8, tint = 'Accent' }):start(500)

      assert.is_true(#marks() > 0)

      for _, found in ipairs(marks()) do
        eq(0, found[2])
        eq(nil, found[4].virt_text)
        assert.is_truthy(found[4].hl_group:match('^UiShimmerAccent'))
      end

      assert.is_true(mark:running())
    end)

    it('steps on the clock, and stops itself when its range is gone', function()
      local mark = shimmer.Shimmer(buffer, { row = 0, from = 1, to = 8, tint = 'Accent' }):start(500)

      clock.step(600)
      assert.is_true(mark:running())

      buffer:set_lines({ ' lo' })
      clock.step(700)

      eq(false, mark:running())
      eq({}, marks())
    end)

    it('clears its marks when stopped', function()
      local mark = shimmer.Shimmer(buffer, { row = 0, from = 1, to = 8, tint = 'Accent' }):start(500)

      mark:stop()

      eq({}, marks())
      eq(0, clock.count())
    end)

    it('stops and warns when a frame errors', function()
      local console = require('core.console')
      local notify = console.notify_now
      local warned
      local mark = shimmer.Shimmer(buffer, { row = 0, from = 1, to = 8, tint = 'Accent' }):start(500)

      console.notify_now = function(message)
        warned = message
      end
      mark.tint = nil
      clock.step(600)
      console.notify_now = notify

      eq(false, mark:running())
      assert.is_truthy(warned and warned:find('shimmer stopped', 1, true))
    end)
  end)
end)
