local port = require('ui.pact.port')
local loader = require('ui.pact.loader')
local render = require('ui.pact.render')

local pact = {}

function pact.load(name, opts)
  return loader.load(name, opts)
end

function pact.clear_cache(name)
  return loader.clear_cache(name)
end

function pact.get_view(module_name, view_name, opts)
  local mod, err = loader.load(module_name, opts)
  if not mod then return nil, err end

  local view_def = mod[view_name]
  if not view_def then return nil, 'unknown pact view ' .. tostring(view_name) .. ' in ' .. tostring(module_name) end

  return view_def
end

function pact.render(module_name, view_name, opts)
  opts = opts or {}
  local view_def, err = pact.get_view(module_name, view_name, { target = 'nvim' })
  if not view_def then return nil, err end

  local resolved_ports = {}
  for _, binding in ipairs(view_def.ports or {}) do
    local channel, port_err = port.resolve(binding, view_def.manifest, {
      ports = opts.ports,
      initial_ports = opts.initial_ports,
      intent_handlers = opts.intent_handlers,
      on_intent = opts.on_intent,
      strict_ports = opts.strict_ports,
    })
    if not channel then return nil, port_err end
    resolved_ports[binding.param] = channel
  end

  local props = {}
  for key, value in pairs(opts.props or {}) do
    props[key] = value
  end
  for param_name, channel in pairs(resolved_ports) do
    props[param_name] = channel
  end

  local plan = view_def.project(props, {
    pixels = opts.pixels == true,
    width = opts.width,
  })

  return {
    plan = plan,
    ports = resolved_ports,
  }
end

function pact.mount(module_name, view_name, opts)
  local view_def, err = pact.get_view(module_name, view_name, { target = 'nvim' })
  if not view_def then return nil, err end

  return view_def.mount(opts)
end

function pact.build_highlights(plan)
  return render.build_highlights(plan)
end

function pact.build_extmarks(plan)
  if plan and plan.extmarks then return plan.extmarks end
  return render.build_extmarks(plan)
end

function pact.build_chunks(plan)
  if plan and plan.chunks then return plan.chunks end
  return render.build_chunks(plan)
end

function pact.build_spans(chunks)
  return render.build_spans(chunks)
end

function pact.dispatch_row(plan, row, event_name, payload)
  if plan and type(plan.dispatch) == 'function' then return plan.dispatch(event_name, row, payload) end
  return render.dispatch_row(plan, row, event_name, payload)
end

return pact
