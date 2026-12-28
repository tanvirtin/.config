local port = require('ui.pact.port')
local state = require('ui.pact.state')
local project = require('ui.pact.project')

local render = {}

function render.build_view(view_def, opts)
  opts = opts or {}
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

  local instance = state.create_instance(view_def, {
    capability = { pixels = opts.pixels == true },
  })
  local resolved, render_err = instance:render(props)
  if render_err then return nil, render_err end

  local plan = project.build_plan(resolved, {
    pixels = opts.pixels == true,
    width = opts.width,
  })

  return {
    plan = plan,
    ports = resolved_ports,
    instance = instance,
  }
end

function render.build_highlights(plan)
  local out = {}
  for _, item in ipairs(plan.highlights or {}) do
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

function render.build_extmarks(plan)
  local out = {}
  for _, item in ipairs(plan.highlights or {}) do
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

function render.build_chunks(plan)
  return project.build_chunks(plan)
end

function render.build_spans(chunks)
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

function render.dispatch_row(plan, row, event_name, payload)
  if not plan then return false end

  for index = #plan.hits, 1, -1 do
    local hit = plan.hits[index]
    if row >= hit.row_start and row <= hit.row_end and hit.events[event_name] then
      local target = hit.events[event_name]
      target.instance:run_event(target.handler, event_name, payload)
      return true
    end
  end

  return false
end

return render
