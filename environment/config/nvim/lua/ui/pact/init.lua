local loader = require('ui.pact.loader')

local pact = {}

function pact.load(name, opts)
  return loader.load(name, opts)
end

function pact.load_plugin(name_or_path, opts)
  return loader.load_plugin(name_or_path, opts)
end

function pact.load_bundle(opts)
  return loader.load_bundle(opts)
end

function pact.clear_cache(name)
  return loader.clear_cache(name)
end

function pact.get_port()
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return bundle.port
end

function pact.get_view(module_name, view_name, opts)
  if
    not opts or (not opts.dir and not opts.no_bundle and not opts.reload and (not opts.target or opts.target == 'nvim'))
  then
    local bundle = loader.load_bundle()
    if bundle then return bundle.get_view(module_name, view_name) end
  end

  local mod, err = loader.load(module_name, opts)
  if not mod then return nil, err end

  local view_def = mod[view_name]
  if not view_def then return nil, 'unknown pact view ' .. tostring(view_name) .. ' in ' .. tostring(module_name) end

  return view_def
end

function pact.render(module_name, view_name, opts)
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return loader.invoke(bundle.render, module_name, view_name, opts)
end

function pact.mount(module_name, view_name, opts)
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return loader.invoke(bundle.mount, module_name, view_name, opts)
end

function pact.build_highlights(plan)
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return bundle.build_highlights(plan)
end

function pact.build_extmarks(plan)
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return bundle.build_extmarks(plan)
end

function pact.build_chunks(plan)
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return bundle.build_chunks(plan)
end

function pact.build_spans(chunks)
  local bundle, err = loader.load_bundle()
  if not bundle then return nil, err end
  return bundle.build_spans(chunks)
end

function pact.dispatch_row(plan, row, event_name, payload)
  local bundle = loader.load_bundle()
  if not bundle then return false end
  return bundle.dispatch_row(plan, row, event_name, payload)
end

return pact
