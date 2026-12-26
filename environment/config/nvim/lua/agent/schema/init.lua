local types = require('agent.schema.types')
local Model = require('agent.schema.Model')
local errors = require('agent.schema.errors')
local default_env = require('agent.schema.env')
local TaggedUnion = require('agent.schema.TaggedUnion')

local schema = {}

schema.str = types.str
schema.int = types.int
schema.float = types.float
schema.bool = types.bool
schema.any = types.any
schema.datetime = types.datetime
schema.duration = types.duration
schema.bytes = types.bytes
schema.literal = types.literal
schema.nullable = types.nullable
schema.optional = types.optional
schema.list = types.list
schema.dict = types.dict
schema.union = types.union
schema.descriptor = types.build_descriptor
schema.is_object = types.is_object
schema.is_array = types.is_array
schema.tag = types.tag
schema.empty = types.create_empty
schema.now = types.now
schema.ROOT = math.huge
schema.Model = Model
schema.TaggedUnion = TaggedUnion

function schema.tagged(key, classes, report_first)
  return TaggedUnion(key, classes, report_first)
end

function schema.load(descriptor, doc, env)
  local found = { env = env or default_env }
  local loaded = descriptor:load(doc, {}, found)
  local ok, value = loaded and loaded.valid, loaded and loaded.value

  if ok then return value end

  return nil, errors.convert_paths(found)
end

function schema.dump(descriptor, value)
  return descriptor:dump(value)
end

return schema
