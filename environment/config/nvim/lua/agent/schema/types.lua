local json = require('core.utils.json')
local str = require('core.utils.str')
local object = require('core.utils.object')
local errors = require('agent.schema.errors')
local datetime = require('agent.schema.datetime')

local types = {}

local NIL = json.null

function types._fail(errs, path)
  errors.add(errs, path)

  return false
end

function types._keep_value(value)
  return value
end

function types.is_array(doc)
  return type(doc) == 'table' and doc ~= NIL and (doc[1] ~= nil or (next(doc) == nil and getmetatable(doc) == nil))
end

function types.is_object(doc)
  return type(doc) == 'table' and doc ~= NIL and not types.is_array(doc)
end

function types.is_owned_by(value, class)
  local meta = type(value) == 'table' and getmetatable(value)

  while meta do
    if meta == class then return true end

    meta = getmetatable(meta)
  end

  return false
end

types.now = datetime.get_now

types.tag = {}

function types.create_empty()
  return {}
end

function types.build_descriptor(name, load, dump, owns)
  return {
    name = name,
    load = function(_, doc, path, errs)
      return load(doc, path, errs)
    end,
    dump = function(_, value)
      return dump(value)
    end,
    is_instance = function(_, value)
      return owns(value)
    end,
  }
end

function types._build_scalar(name, accepts)
  local out = types.build_descriptor(name, function(doc, path, errs)
    if accepts(doc) then return { valid = true, value = doc } end

    return types._fail(errs, path)
  end, types._keep_value, accepts)

  out.accepts = accepts
  out.plain_dump = true

  return out
end

function types._is_string(value)
  return type(value) == 'string'
end

function types._is_integer(value)
  return type(value) == 'number' and value % 1 == 0
end

function types._is_number(value)
  return type(value) == 'number'
end

function types._is_boolean(value)
  return type(value) == 'boolean'
end

types.str = types._build_scalar('str', types._is_string)
types.int = types._build_scalar('int', types._is_integer)
types.float = types._build_scalar('float', types._is_number)
types.bool = types._build_scalar('bool', types._is_boolean)

types.any = types.build_descriptor(
  'any',
  function(doc)
    return { valid = true, value = doc }
  end,
  types._keep_value,
  function()
    return true
  end
)

function types._build_converted(name, parse, format, owns)
  return types.build_descriptor(name, function(doc, path, errs)
    local value = parse(doc)

    if value ~= nil then return { valid = true, value = value } end

    return types._fail(errs, path)
  end, format, owns)
end

types.datetime = types._build_converted('datetime', datetime.parse, datetime.format, datetime.is_instant)
types.duration = types._build_converted('duration', datetime.parse_duration, datetime.format_duration, types._is_number)

function types._decode_base64(doc)
  if type(doc) ~= 'string' then return nil end

  local ok, decoded = pcall(str.decode_base64, (doc:gsub('-', '+'):gsub('_', '/')))

  return ok and decoded or nil
end

types.bytes = types._build_converted('bytes', types._decode_base64, str.encode_base64, types._is_string)

function types.literal(...)
  local allowed = {}

  for _, value in ipairs({ ... }) do
    allowed[value] = true
  end

  local function is_allowed(value)
    return allowed[value] == true
  end

  local out = types.build_descriptor('literal', function(doc, path, errs)
    if allowed[doc] then return { valid = true, value = doc } end

    return types._fail(errs, path)
  end, types._keep_value, is_allowed)

  out.accepts = is_allowed
  out.plain_dump = true

  return out
end

function types.nullable(inner, has_default)
  local out = types.build_descriptor('nullable', function(doc, path, errs)
    if doc == NIL then return { valid = true } end

    return inner:load(doc, path, errs)
  end, function(value)
    if value == nil then return NIL end

    return inner:dump(value)
  end, function(value)
    return value == nil or inner:is_instance(value)
  end)

  out.optional = has_default
  out.accepts_inner = inner.accepts
  out.plain_dump = inner.plain_dump

  return out
end

function types.optional(inner)
  return types.nullable(inner, true)
end

function types._load_items(doc, path, errs, inner, pairs_of)
  local out, ok = {}, true

  for key, item in pairs_of(doc) do
    local loaded = inner:load(item, errors.build_child_path(path, key), errs)
    local item_ok, value = loaded and loaded.valid, loaded and loaded.value

    if item_ok then
      out[key] = value == nil and NIL or value
    else
      ok = false
    end
  end

  return { valid = ok, value = out }
end

function types._dump_items(value, inner, pairs_of)
  local out = {}

  for key, item in pairs_of(value) do
    out[key] = item == NIL and NIL or inner:dump(item)
  end

  return out
end

function types.list(inner)
  return types.build_descriptor('list', function(doc, path, errs)
    if not types.is_array(doc) then return types._fail(errs, path) end

    return types._load_items(doc, path, errs, inner, ipairs)
  end, function(value)
    return types._dump_items(value, inner, ipairs)
  end, types.is_array)
end

function types.dict(inner)
  return types.build_descriptor('dict', function(doc, path, errs)
    if not types.is_object(doc) then return types._fail(errs, path) end

    return types._load_items(doc, path, errs, inner, pairs)
  end, function(value)
    local out = types._dump_items(value, inner, pairs)

    if next(out) == nil then return json.empty_object() end

    return out
  end, function(value)
    return type(value) == 'table' and getmetatable(value) == nil and (next(value) == nil or not types.is_array(value))
  end)
end

function types._find_deepest(failures)
  local best, depth

  for _, arm_errors in ipairs(failures) do
    local reach = 0

    for _, path in ipairs(arm_errors) do
      reach = math.max(reach, #path)
    end

    if not depth or reach > depth then
      best, depth = arm_errors, reach
    end
  end

  return best
end

function types.union(...)
  local arms = { ... }

  return types.build_descriptor('union', function(doc, path, errs)
    local failures = {}

    for _, arm in ipairs(arms) do
      local arm_errors = { env = errs.env }
      local loaded = arm:load(doc, path, arm_errors)
      local ok, value = loaded and loaded.valid, loaded and loaded.value

      if ok then return { valid = true, value = value } end

      failures[#failures + 1] = arm_errors
    end

    errors.merge(errs, types._find_deepest(failures))

    return { valid = false }
  end, function(value)
    for _, arm in ipairs(arms) do
      if arm:is_instance(value) then return arm:dump(value) end
    end

    error('no union arm owns ' .. object.inspect(value))
  end, function(value)
    for _, arm in ipairs(arms) do
      if arm:is_instance(value) then return true end
    end

    return false
  end)
end

return types
