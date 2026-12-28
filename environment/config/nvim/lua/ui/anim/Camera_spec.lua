local Camera = require('ui.anim.Camera')
local object = require('core.utils.object')

local eq = assert.are.same

describe('ui.anim.Camera:', function()
  it('captures the cursor at the first eligible frame and ignores invalid windows', function()
    local window = { valid = true, cursor = { 2, 1 }, reads = 0, writes = {} }

    function window:is_valid()
      return self.valid
    end

    function window:get_cursor()
      self.reads = self.reads + 1
      return self.cursor
    end

    function window:set_cursor(position)
      table.insert(self.writes, position)
    end

    local camera = Camera({ move = 'cursor', from_ms = 10, ms = 100, ease = 'linear', to = { 9 } }, window)
    camera:update(9)
    window.valid = false
    camera:update(10)
    eq(0, window.reads)
    eq({}, window.writes)

    window.valid = true
    window.cursor = { 4, 5 }
    camera:update(60)
    window.cursor = { 100, 100 }
    camera:update(85)
    window.valid = false
    camera:update(110)

    eq(1, window.reads)
    eq({ { 7, 3 }, { 8, 1 } }, window.writes)
  end)

  it('preserves the current view while scrolling from the original topline', function()
    local window = { view = { topline = 11, leftcol = 1 } }

    function window:is_valid()
      return true
    end

    function window:get_view()
      return object.deep_copy(self.view)
    end

    function window:set_view(view)
      self.view = view
    end

    local camera = Camera({ move = 'scroll', to = -1, ms = 100 }, window)
    camera:update(0)
    window.view = { topline = 30, leftcol = 8 }
    camera:update(50)
    eq({ topline = 5, leftcol = 8 }, window.view)
    camera:update(100)
    eq({ topline = 1, leftcol = 8 }, window.view)
  end)

  it('holds the start size on a zero-duration first tick and bounds each dimension at one', function()
    local window = { width = 80, height = 24 }

    function window:is_valid()
      return true
    end

    function window:get_width()
      return self.width
    end

    function window:get_height()
      return self.height
    end

    function window:set_width(width)
      self.width = width
    end

    function window:set_height(height)
      self.height = height
    end

    for _, move in ipairs({ 'width', 'height' }) do
      local camera = Camera({ move = move, to = 0, ms = 0 }, window)
      local initial = window[move]
      camera:update(0)
      eq(initial, window[move])
      camera:update(1)
      eq(1, window[move])
    end
  end)
end)
