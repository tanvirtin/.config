local object = require('core.utils.object')

local scene = {}

scene.INHERITED_ATTRS = {
  fill = true,
  stroke = true,
  ['stroke-width'] = true,
  opacity = true,
  ['font-weight'] = true,
  ['text-anchor'] = true,
}

function scene.copy_defs(defs)
  local copy = {}
  if not defs then return copy end

  for id, entry in pairs(defs) do
    copy[id] = entry
  end

  return copy
end

function scene.build_element(kind, spec)
  spec = spec or {}
  return {
    node_type = 'element',
    kind = kind,
    tag = spec.tag or kind,
    attrs = spec.attrs or {},
    events = spec.events or {},
    children = spec.children or {},
  }
end

function scene.build_text(value)
  if value == nil then return { node_type = 'text', value = '' } end
  return { node_type = 'text', value = tostring(value) }
end

function scene.build_fragment(children)
  return {
    node_type = 'fragment',
    children = children or {},
  }
end

function scene.build_keyed(key, children)
  return {
    node_type = 'keyed',
    key = key,
    children = children or {},
  }
end

function scene.build_repeat(items, render_item)
  local entries = {}
  local seen = {}

  if type(items) ~= 'table' then return { node_type = 'error', message = 'for loop iterable must be a list' } end

  for index, item in ipairs(items) do
    local rendered = render_item(item, index)
    local key = rendered and rendered.key
    local key_type = type(key)

    if (key_type ~= 'string' and key_type ~= 'number') or key == '' then
      return { node_type = 'error', message = 'for loop key must be a non-empty string or number' }
    end

    local key_str = tostring(key)
    if seen[key_str] then return { node_type = 'error', message = 'duplicate key: ' .. key_str } end

    seen[key_str] = true
    rendered.key = key_str
    entries[#entries + 1] = rendered
  end

  return {
    node_type = 'repeat',
    entries = entries,
  }
end

function scene.build_branch(condition, render_then, render_else)
  if condition then return scene.build_fragment(render_then()) end
  if render_else then return scene.build_fragment(render_else()) end
  return scene.build_fragment({})
end

function scene.build_component(definition, props, children, key)
  return {
    node_type = 'component',
    definition = definition,
    props = props or {},
    children = children or {},
    key = key,
  }
end

function scene.resolve_style(attrs, inherited, defs)
  local resolved = {}

  if inherited then
    for name, value in pairs(inherited) do
      resolved[name] = value
    end
  end

  if attrs and type(attrs.style) == 'string' and attrs.style:sub(1, 1) == '#' and defs then
    local def_node = defs[attrs.style:sub(2)]
    if def_node and def_node.attrs then
      for name, value in pairs(def_node.attrs) do
        if name ~= 'id' then resolved[name] = value end
      end
    end
  end

  if attrs then
    for name, value in pairs(attrs) do
      if name ~= 'style' then resolved[name] = value end
    end
  end

  local next_inherited = {}
  for name in pairs(scene.INHERITED_ATTRS) do
    if resolved[name] ~= nil then next_inherited[name] = resolved[name] end
  end

  return { attrs = resolved, inherited = next_inherited }
end

function scene.expand_use(node, defs)
  local href = node.attrs and node.attrs.href
  if type(href) ~= 'string' or href:sub(1, 1) ~= '#' or not defs then return nil, 'invalid <use> href' end

  local target = defs[href:sub(2)]
  if not target then return nil, 'unknown <defs> target ' .. href end

  local merged_attrs = object.deep_copy(target.attrs or {})
  merged_attrs.id = nil
  for name, value in pairs(node.attrs or {}) do
    if name ~= 'href' then merged_attrs[name] = value end
  end

  return scene.build_element(target.kind, {
    tag = target.tag,
    attrs = merged_attrs,
    events = object.extend(target.events or {}, node.events or {}),
    children = target.children or {},
  })
end

return scene
