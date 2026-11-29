local utils = require('core.utils')

local eq = assert.are.same
local matches = assert.matches

describe('utils.math:', function()
  describe('round', function()
    it('should round pi to 3', function()
      eq(utils.math.round(3.14159265359), 3)
    end)

    it('should round 2.5 to 3', function()
      eq(utils.math.round(2.5), 3)
    end)

    it('should round 2.4 to 2', function()
      eq(utils.math.round(2.4), 2)
    end)

    it('should round -2.5 to -3', function()
      eq(utils.math.round(-2.5), -3)
    end)

    it('should round -2.4 to -2', function()
      eq(utils.math.round(-2.4), -2)
    end)
  end)
end)
