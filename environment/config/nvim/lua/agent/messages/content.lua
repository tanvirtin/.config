local ContentItem = require('agent.messages.ContentItem')
local types = require('agent.schema.types')
local schema = require('agent.schema')
local xml = require('agent.messages.xml')
local media = require('agent.messages.media')
local render = require('agent.messages.render')

local str, optional, dict, any = types.str, types.optional, types.dict, types.any

local content = {}

function content._prefer_stored(compute)
  return function(instance, stored)
    if stored ~= nil and stored ~= '' then return stored end

    return compute(instance)
  end
end

---@class agent.messages.FileUrl : agent.messages.ContentItem
---@field url string
---@field force_download boolean|'allow-local'
---@field vendor_metadata? table<string, any>
---@field media_type? string
---@field identifier? string
---@field kind string
local FileUrl = ContentItem:extend()

FileUrl.fields = {
  url = str,
  force_download = { types.union(types.bool, types.literal('allow-local')), default = false },
  vendor_metadata = optional(dict(any)),
  media_type = {
    optional(str),
    derive = content._prefer_stored(function(instance)
      if instance.kind == 'video-url' and media.is_youtube(instance.url) then return 'video/mp4' end

      return media.guess(instance.url)
    end),
  },
  identifier = {
    optional(str),
    derive = content._prefer_stored(function(instance)
      return media.build_identifier(instance.url)
    end),
  },
}

---@class agent.messages.ImageUrl : agent.messages.FileUrl
---@field kind 'image-url'
local ImageUrl = FileUrl:extend()

ImageUrl.kind = 'image-url'

---@class agent.messages.AudioUrl : agent.messages.FileUrl
---@field kind 'audio-url'
local AudioUrl = FileUrl:extend()

AudioUrl.kind = 'audio-url'

---@class agent.messages.DocumentUrl : agent.messages.FileUrl
---@field kind 'document-url'
local DocumentUrl = FileUrl:extend()

DocumentUrl.kind = 'document-url'

---@class agent.messages.VideoUrl : agent.messages.FileUrl
---@field kind 'video-url'
local VideoUrl = FileUrl:extend()

VideoUrl.kind = 'video-url'

---@class agent.messages.BinaryContent : agent.messages.ContentItem
---@field data string
---@field media_type string
---@field vendor_metadata? table<string, any>
---@field identifier? string
---@field kind 'binary'
local BinaryContent = ContentItem:extend()

BinaryContent.kind = 'binary'
BinaryContent.fields = {
  data = types.bytes,
  media_type = str,
  vendor_metadata = optional(dict(any)),
  identifier = {
    optional(str),
    derive = content._prefer_stored(function(instance)
      return media.build_identifier(instance.data)
    end),
  },
}

---@class agent.messages.UploadedFile : agent.messages.ContentItem
---@field file_id string
---@field provider_name string
---@field vendor_metadata? table<string, any>
---@field media_type? string
---@field identifier? string
---@field kind 'uploaded-file'
local UploadedFile = ContentItem:extend()

UploadedFile.kind = 'uploaded-file'
UploadedFile.fields = {
  file_id = str,
  provider_name = types.literal(
    'anthropic',
    'openai',
    'google',
    'google-cloud',
    'google-gla',
    'google-vertex',
    'bedrock',
    'xai'
  ),
  vendor_metadata = optional(dict(any)),
  media_type = {
    optional(str),
    derive = function(instance, stored)
      if stored ~= nil then return stored end

      return media.guess(instance.file_id) or 'application/octet-stream'
    end,
  },
  identifier = {
    optional(str),
    derive = content._prefer_stored(function(instance)
      return media.build_identifier(instance.file_id)
    end),
  },
}

---@class agent.messages.CachePoint : agent.messages.ContentItem
---@field ttl '5m'|'1h'
---@field kind 'cache-point'
local CachePoint = ContentItem:extend()

CachePoint.kind = 'cache-point'
CachePoint.fields = {
  ttl = { types.literal('5m', '1h'), default = '5m' },
}

---@class agent.messages.TextContent : agent.messages.ContentItem
---@field content string
---@field metadata? any
---@field kind 'text-content'
local TextContent = ContentItem:extend()

TextContent.kind = 'text-content'
TextContent.fields = {
  content = str,
  metadata = optional(any),
}

local FRAMING_TAGS = { system = true, tool_result = true, user = true, assistant = true }

function content._render_instance(instance)
  local text

  if instance.format == 'xml' then
    text = xml.format(instance.value, instance.tag)
  else
    text = render.format_json(instance.value)

    if instance.tag then text = string.format('<%s>%s</%s>', instance.tag, text, instance.tag) end
  end

  if instance.description then text = instance.description .. '\n' .. text end

  return text
end

---@class agent.messages.StructuredContent : agent.messages.TextContent
---@field value any
---@field format? 'json'|'xml'
---@field tag? string
---@field description? string
---@field kind 'structured-content'
local StructuredContent = TextContent:extend()

StructuredContent.kind = 'structured-content'
StructuredContent.fields = {
  value = any,
  content = { str, default = '' },
  format = { optional(types.literal('json', 'xml')), load_only = true },
  tag = optional(str),
  description = optional(str),
}

function StructuredContent:check()
  if self.content ~= '' then return true end

  local tag_name = self.tag

  if tag_name and (FRAMING_TAGS[tag_name] or not tag_name:match('^[a-z][a-z0-9]*[a-z0-9_]*$')) then return false end

  local text = content._render_instance(self)

  if text == '' then return false end

  self.content = text

  return true
end

content.ImageUrl = ImageUrl
content.AudioUrl = AudioUrl
content.DocumentUrl = DocumentUrl
content.VideoUrl = VideoUrl
content.BinaryContent = BinaryContent
content.UploadedFile = UploadedFile
content.CachePoint = CachePoint
content.TextContent = TextContent
content.StructuredContent = StructuredContent

local items = {}

local tool_value = schema.descriptor('tool-value', function(doc, path, errs)
  if schema.is_object(doc) then
    if doc.kind == 'binary' then
      local loaded = content.BinaryContent:load(doc, path, { env = errs.env })
      local ok, binary = loaded and loaded.valid, loaded and loaded.value

      if ok then return { valid = true, value = binary } end
    end

    return items.dict:load(doc, path, errs)
  end

  if schema.is_array(doc) then return items.list:load(doc, path, errs) end

  return { valid = true, value = doc }
end, function(value)
  if content.BinaryContent:is_instance(value) then return content.BinaryContent:dump(value) end

  if schema.is_array(value) then return items.list:dump(value) end

  if schema.is_object(value) then return items.dict:dump(value) end

  return value
end, function()
  return true
end)

items.list = schema.list(tool_value)
items.dict = schema.dict(tool_value)

content.tool_value = tool_value

content.user = schema.union(
  str,
  schema.tagged('kind', {
    content.TextContent,
    content.StructuredContent,
    content.CachePoint,
    content.ImageUrl,
    content.AudioUrl,
    content.DocumentUrl,
    content.VideoUrl,
    content.BinaryContent,
    content.UploadedFile,
  })
)

return content
