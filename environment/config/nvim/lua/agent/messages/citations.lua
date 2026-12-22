local Model = require('agent.schema.Model')
local types = require('agent.schema.types')
local schema = require('agent.schema')

local str, int, optional, list = types.str, types.int, types.optional, types.list

local citations = {}

function citations._has_text(value)
  return value ~= nil and value ~= ''
end

---@class agent.messages.CitationSource : agent.schema.Model
---@field kind string
local CitationSource = Model:extend()

CitationSource.fields = {
  kind = types.tag,
}

---@class agent.messages.WebCitationSource : agent.messages.CitationSource
---@field url string
---@field title? string
---@field excerpts string[]
---@field kind 'web'
local WebCitationSource = CitationSource:extend()

WebCitationSource.kind = 'web'
WebCitationSource.fields = {
  url = str,
  title = optional(str),
  excerpts = { list(str), default_factory = types.create_empty },
}

---@class agent.messages.DocumentCitationSource : agent.messages.CitationSource
---@field document_id? string
---@field title? string
---@field excerpts string[]
---@field kind 'document'
local DocumentCitationSource = CitationSource:extend()

DocumentCitationSource.kind = 'document'
DocumentCitationSource.fields = {
  document_id = optional(str),
  title = optional(str),
  excerpts = { list(str), default_factory = types.create_empty },
}

function DocumentCitationSource:check()
  return citations._has_text(self.document_id) or citations._has_text(self.title) or #self.excerpts > 0
end

---@class agent.messages.CitationAnchor : agent.schema.Model
---@field start integer
---@field end integer
---@field kind string
local CitationAnchor = Model:extend()

CitationAnchor.fields = {
  start = int,
  ['end'] = int,
  kind = types.tag,
}

function CitationAnchor:check()
  return self.start >= 0 and self['end'] > self.start
end

---@class agent.messages.ContentCitationAnchor : agent.messages.CitationAnchor
---@field kind 'content'
local ContentCitationAnchor = CitationAnchor:extend()

ContentCitationAnchor.kind = 'content'

---@class agent.messages.MarkerCitationAnchor : agent.messages.CitationAnchor
---@field kind 'marker'
local MarkerCitationAnchor = CitationAnchor:extend()

MarkerCitationAnchor.kind = 'marker'

local sources = schema.tagged('kind', { WebCitationSource, DocumentCitationSource })
local anchors = schema.tagged('kind', { ContentCitationAnchor, MarkerCitationAnchor })

---@class agent.messages.Citation : agent.schema.Model
---@field sources agent.schema.Model[]
---@field anchor? agent.messages.CitationAnchor
local Citation = Model:extend()

Citation.fields = {
  sources = list(sources),
  anchor = optional(anchors),
}

function Citation:check()
  return #self.sources > 0
end

citations.WebCitationSource = WebCitationSource
citations.DocumentCitationSource = DocumentCitationSource
citations.ContentCitationAnchor = ContentCitationAnchor
citations.MarkerCitationAnchor = MarkerCitationAnchor
citations.sources = sources
citations.anchors = anchors
citations.Citation = Citation

return citations
