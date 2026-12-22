local lazy = require('core.lazy')

local event = require('core.event')
local Buffer = require('core.editor.Buffer')
local keymap = require('core.editor.keymap')
local agent_ui = lazy('agent_ui')

local composer = {}
local keys = { '<leader>a', '<leader>i' }
local supported = {
  agent_ui = true,
  agent_ui_composer = true,
  ['neo-tree'] = true,
  snacks_picker_input = true,
  snacks_picker_list = true,
}

function composer.open()
  agent_ui.compose()
end

function composer.attach(args)
  if not Buffer.exists(args.buf) then return end
  local buffer = Buffer(args.buf)
  if not buffer:is_loaded() then return end

  local kind = buffer:get_option('buftype')
  local ft = buffer:get_option('filetype')
  local terminal = kind == 'terminal' and (ft == '' or ft == 'terminal')
  local file = kind == '' and buffer:is_listed() and not buffer:get_name():match('^%w+://')
  local desc = 'Compose a prompt'

  keymap.sync_buffer(buffer, 'n', keys, composer.open, desc, file or terminal or supported[ft])
  keymap.sync_buffer(buffer, 'x', keys, composer.open, desc, file)
  keymap.sync_buffer(buffer, 't', keys, composer.open, desc, terminal)
end

function composer.setup()
  local group = event.augroup('config.composer')
  group.on({ 'BufEnter', 'BufWinEnter', 'FileType', 'TermOpen' }, composer.attach)
  group.on('OptionSet', composer.attach, { pattern = { 'buftype', 'buflisted', 'filetype' } })
end

return composer
