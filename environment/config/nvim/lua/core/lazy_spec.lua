local lazy = require('core.lazy')

local eq = assert.are.same

describe('lazy:', function()
  describe('basic functionality', function()
    it('should return a proxy table', function()
      local proxy = lazy('core.Object')
      assert.is_table(proxy)
      assert.is_true(getmetatable(proxy) ~= nil)
    end)

    it('should return same proxy for same module path', function()
      local proxy1 = lazy('core.Object')
      local proxy2 = lazy('core.Object')
      eq(proxy1, proxy2)
    end)
  end)

  describe('deferred loading', function()
    it('should not require module until first property access', function()
      local module_path = 'core.testing.assertion'

      package.loaded[module_path] = nil

      local proxy = lazy(module_path)

      assert.is_nil(package.loaded[module_path])

      local _ = proxy.assert

      assert.is_not_nil(package.loaded[module_path])
    end)

    it('invokes function-returning modules when called', function()
      local module_path = 'core.lazy.function_fixture'

      package.loaded[module_path] = function(a, b)
        return a + b
      end

      local proxy = lazy(module_path)

      eq(7, proxy(3, 4))
      package.loaded[module_path] = nil
    end)
  end)
end)
