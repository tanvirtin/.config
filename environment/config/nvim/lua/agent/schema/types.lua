local errors = require('agent.schema.errors')
local datetime = require('agent.schema.datetime')

local types = {}

local NIL = vim.NIL

local function fail(errs, path)
  errors.add(errs, path)

  return false
end

local function keep_value(value)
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

local function build_scalar(name, accepts)
  local out = types.build_descriptor(name, function(doc, path, errs)
    if accepts(doc) then return true, doc end

    return fail(errs, path)
  end, keep_value, accepts)

  out.accepts = accepts
  out.plain_dump = true

  return out
end

local function is_string(value)
  return type(value) == 'string'
end

local function is_integer(value)
  return type(value) == 'number' and value % 1 == 0
end

local function is_number(value)
  return type(value) == 'number'
end

local function is_boolean(value)
  return type(value) == 'boolean'
end

types.str = build_scalar('str', is_string)
types.int = build_scalar('int', is_integer)
types.float = build_scalar('float', is_number)
types.bool = build_scalar('bool', is_boolean)

types.any = types.build_descriptor(
  'any',
  function(doc)
    return true, doc
  end,
  keep_value,
  function()
    return true
  end
)

local function build_converted(name, parse, format, owns)
  return types.build_descriptor(name, function(doc, path, errs)
    local value = parse(doc)

    if value ~= nil then return true, value end

    return fail(errs, path)
  end, format, owns)
end

types.datetime = build_converted('datetime', datetime.parse, datetime.format, datetime.is_instant)
types.duration = build_converted('duration', datetime.parse_duration, datetime.format_duration, is_number)

local function decode_base64(doc)
  if type(doc) ~= 'string' then return nil end

  local ok, decoded = pcall(vim.base64.decode, (doc:gsub('-', '+'):gsub('_', '/')))

  return ok and decoded or nil
end

types.bytes = build_converted('bytes', decode_base64, vim.base64.encode, is_string)

function types.literal(...)
  local allowed = {}

  for _, value in ipairs({ ... }) do
    allowed[value] = true
  end

  local function is_allowed(value)
    return allowed[value] == true
  end

  local out = types.build_descriptor('literal', function(doc, path, errs)
    if allowed[doc] then return true, doc end

    return fail(errs, path)
  end, keep_value, is_allowed)

  out.accepts = is_allowed
  out.plain_dump = true

  return out
end

function types.nullable(inner, has_default)
  local out = types.build_descriptor('nullable', function(doc, path, errs)
    if doc == NIL then return true, nil end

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

local function load_items(doc, path, errs, inner, pairs_of)
  local out, ok = {}, true

  for key, item in pairs_of(doc) do
    local item_ok, value = inner:load(item, errors.build_child_path(path, key), errs)

    if item_ok then
      out[key] = value == nil and NIL or value
    else
      ok = false
    end
  end

  return ok, out
end

local function dump_items(value, inner, pairs_of)
  local out = {}

  for key, item in pairs_of(value) do
    out[key] = item == NIL and NIL or inner:dump(item)
  end

  return out
end

function types.list(inner)
  return types.build_descriptor('list', function(doc, path, errs)
    if not types.is_array(doc) then return fail(errs, path) end

    return load_items(doc, path, errs, inner, ipairs)
  end, function(value)
    return dump_items(value, inner, ipairs)
  end, types.is_array)
end

function types.dict(inner)
  return types.build_descriptor('dict', function(doc, path, errs)
    if not types.is_object(doc) then return fail(errs, path) end

    return load_items(doc, path, errs, inner, pairs)
  end, function(value)
    local out = dump_items(value, inner, pairs)

    if next(out) == nil then return vim.empty_dict() end

    return out
  end, function(value)
    return type(value) == 'table' and getmetatable(value) == nil and (next(value) == nil or not types.is_array(value))
  end)
end

local function find_deepest(failures)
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
      local ok, value = arm:load(doc, path, arm_errors)

      if ok then return true, value end

      failures[#failures + 1] = arm_errors
    end

    errors.merge(errs, find_deepest(failures))

    return false
  end, function(value)
    for _, arm in ipairs(arms) do
      if arm:is_instance(value) then return arm:dump(value) end
    end

    error('no union arm owns ' .. vim.inspect(value))
  end, function(value)
    for _, arm in ipairs(arms) do
      if arm:is_instance(value) then return true end
    end

    return false
  end)
end

return types
