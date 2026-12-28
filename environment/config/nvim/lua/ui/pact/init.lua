local loader = require('ui.pact.loader')
local render = require('ui.pact.render')

local pact = {}

function pact.load(name, opts)
  return loader.load(name, opts)
end

function pact.clear_cache(name)
  return loader.clear_cache(name)
end

function pact.get_view(module_name, view_name)
  local mod, err = loader.load(module_name)
  if not mod then return nil, err end

  local view_def = mod[view_name]
  if not view_def then return nil, 'unknown pact view ' .. tostring(view_name) .. ' in ' .. tostring(module_name) end

  return view_def
end

function pact.render(module_name, view_name, opts)
  local view_def, err = pact.get_view(module_name, view_name)
  if not view_def then return nil, err end

  return render.build_view(view_def, opts)
end

pact.build_highlights = render.build_highlights
pact.build_extmarks = render.build_extmarks
pact.build_chunks = render.build_chunks
pact.build_spans = render.build_spans
pact.dispatch_row = render.dispatch_row

return pact
