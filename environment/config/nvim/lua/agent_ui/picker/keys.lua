local lazy = require('core.lazy')

local event = lazy('core.event')
local str = lazy('core.utils.str')
local keymaps = lazy('agent_ui.settings.keymaps')

local keys = {}

function keys:_fork_key()
  return keymaps:get('sessions').fork
end

function keys:_delete_key()
  return keymaps:get('sessions').delete
end

function keys:_fold_key()
  return keymaps:get('sessions').fold
end

function keys:_message_key()
  return keymaps:get('sessions').message
end

function keys:_mail_key()
  return keymaps:get('sessions').mail
end

function keys:bind_controls(element, mode)
  element:set_keymap(mode, '<CR>', function()
    self:select()
  end, 'Choose')
  for _, key in ipairs({ '<Tab>', '<S-Tab>' }) do
    element:set_keymap(mode, key, function()
      self:set_mode(self._mode == 'sessions' and 'agents' or 'sessions')
    end, 'Switch between sessions and agents')
  end
  for _, key in ipairs(mode == 'n' and { '<Esc>', '<C-c>', 'q' } or { '<Esc>', '<C-c>' }) do
    element:set_keymap(mode, key, function()
      self:close_layer()
    end, 'Back or close')
  end
  for _, key in ipairs(mode == 'n' and { '<C-n>', '<Down>', 'j' } or { '<C-n>', '<Down>' }) do
    element:set_keymap(mode, key, function()
      self:move('down')
    end, 'Move down')
  end
  for _, key in ipairs(mode == 'n' and { '<C-p>', '<Up>', 'k' } or { '<C-p>', '<Up>' }) do
    element:set_keymap(mode, key, function()
      self:move('up')
    end, 'Move up')
  end
  element:set_keymap(mode, '<C-d>', function()
    self:_scroll_preview('down')
  end, 'Scroll the preview down')
  element:set_keymap(mode, '<C-u>', function()
    self:_scroll_preview('up')
  end, 'Scroll the preview up')
  for _, key in ipairs(mode == 'n' and { '<C-k>', '?' } or { '<C-k>' }) do
    element:set_keymap(mode, key, function()
      self._footer_full = not self._footer_full
      self:_draw_footer()
    end, 'Show every key')
  end
  element:set_keymap(mode, self:_fork_key(), function()
    self:fork()
  end, 'Fork the session')
  element:set_keymap(mode, self:_delete_key(), function()
    self:delete()
  end, 'Delete the session (press twice)')
  element:set_keymap(mode, self:_message_key(), function()
    self:compose()
  end, 'Message the selected session')
  element:set_keymap(mode, self:_mail_key(), function()
    self:mail()
  end, 'Read the mail of the selected session')
  for _, key in ipairs(mode == 'n' and { self:_fold_key(), 'za' } or { self:_fold_key() }) do
    element:set_keymap(mode, key, function()
      self:fold()
    end, 'Fold or unfold the swarm under this session')
  end
  if mode ~= 'n' then return end

  for _, key in ipairs({ 'zo', 'l' }) do
    element:set_keymap(mode, key, function()
      self:fold(true)
    end, 'Unfold the swarm under this session')
  end
  for _, key in ipairs({ 'zc', 'h' }) do
    element:set_keymap(mode, key, function()
      self:fold(false)
    end, 'Fold the swarm this row is in')
  end
end

function keys:bind_keys(body)
  local input, list = body.elements.input, body.elements.list

  self:bind_controls(input, 'i')
  self:bind_controls(input, 'n')
  self:bind_controls(list, 'n')

  input:attach_to_changes({
    on_lines = event.async(function()
      event.await()

      if not input:is_valid() then return end

      local line = (input:get_lines()[1] or '')
      local prompt = self:_prompt()

      if not str.starts_with(line, prompt) then
        input:set_lines({ prompt })
        input:set_cursor({ 1, #prompt })

        return
      end

      local value = line:sub(#prompt + 1)

      if self._compose then
        self._compose.draft = value
      elseif value ~= self._query then
        self:set_query(value)
      end
    end),
  })

  list:on('CursorMoved', function()
    if self._compose or body.drawing or not list:is_valid() then return end

    local cursor = list:get_cursor()

    if not cursor then return end

    local row = self._rows_at[cursor[1]]

    if row and row ~= self._selected and self._filtered[row] then
      self._pending_delete = nil
      self._selected = row
      self:_draw_list()
      self:_draw_detail()
    end
  end)
end

return keys
