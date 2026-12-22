local lazy = require('core.lazy')

local ElementComponent = lazy('ui.ElementComponent')
local CompositeComponent = lazy('ui.CompositeComponent')

local declare = {}

function declare._resolve(value, props)
  if type(value) == 'function' then return value(props) end

  return value
end

function declare._build_element(config)
  local Class = ElementComponent:extend()

  function Class:get_buf_options()
    return declare._resolve(config.buf_options, self.props)
  end

  function Class:get_win_options()
    return declare._resolve(config.win_options, self.props)
  end

  function Class:get_win_plot()
    return config.win_plot
  end

  function Class:get_layout_opts()
    return config.layout_opts or { flex = 1 }
  end

  return Class
end

function declare._build_composite(config)
  local Class = CompositeComponent:extend()

  function Class:get_child_classes()
    return config.children
  end

  return Class
end

function declare.create(config)
  config = config or {}

  local Class = config.children ~= nil and declare._build_composite(config) or declare._build_element(config)

  if config.on_mount then
    function Class:on_mount()
      config.on_mount(self)
    end
  end

  if config.on_props then
    function Class:on_props(prev_props)
      config.on_props(self, prev_props)
    end
  end

  if config.on_unmount then
    function Class:on_unmount()
      config.on_unmount(self)
    end
  end

  return Class
end

setmetatable(declare, {
  __call = function(_, config)
    return declare.create(config)
  end,
})

return declare
