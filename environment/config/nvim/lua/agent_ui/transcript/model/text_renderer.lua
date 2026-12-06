local client = require('agent_ui.client')
local buffers = require('core.editor.buffers')
local BlockBuilder = require('agent_ui.transcript.model.BlockBuilder')

local text_renderer = {}

function text_renderer.render(history, title, opts)
  opts = opts or {}

  return BlockBuilder.lines(BlockBuilder.build(history, title, {
    outputs = false,
    output_tail = opts.output_tail,
    edits = opts.edits or client.edit_log(buffers.lines_of),
  }))
end

return text_renderer
