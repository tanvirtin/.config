local port = require('ui.pact.port')
local loader = require('ui.pact.loader')

local pact = {}

function pact.load(name, opts)
  return loader.load(name, opts)
end

function pact.load_bundle(opts)
  return loader.load_bundle(opts)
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
  local out = {}
  for _, item in ipairs(plan and plan.highlights or {}) do
    if item.fill then
      out[#out + 1] = {
        row = item.row,
        from = item.col_start,
        to = item.col_end,
        hl = item.fill,
      }
    end
  end
  return out
end

function pact.build_extmarks(plan)
  if plan and plan.extmarks then return plan.extmarks end
  local out = {}
  for _, item in ipairs(plan and plan.highlights or {}) do
    if item.fill then
      out[#out + 1] = {
        hl = item.fill,
        row = item.row,
        col_range = { from = item.col_start, to = item.col_end },
      }
    end
  end
  return out
end

function pact.build_chunks(plan)
  return plan and plan.chunks or {}
end

function pact.build_spans(chunks)
  local out = {}
  for index, chunk in ipairs(chunks or {}) do
    out[#out + 1] = {
      id = tostring(index),
      text = tostring(chunk[1] or ''),
      has_hl = chunk[2] ~= nil,
      hl = chunk[2] or '',
    }
  end
  return out
end

function pact.dispatch_row(plan, row, event_name, payload)
  if plan and type(plan.dispatch) == 'function' then return plan.dispatch(event_name, row, payload) end
  return false
end

return pact
