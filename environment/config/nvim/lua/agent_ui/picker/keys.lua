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

function keys:bind_keys(body)
  local input, list = body.elements.input, body.elements.list

  local function choose()
    self:select()
  end

  local function mode_up()
    self:set_mode(self._mode == 'sessions' and 'agents' or 'sessions')
  end

  local function close()
    if self._compose then return self:_end_compose() end

    self:close()
  end

  local function message_row()
    self:compose()
  end

  local function mail_row()
    self:mail()
  end

  local function fork_row()
    self:fork()
  end

  local function delete_row()
    self:delete()
  end

  local function fold_row(open)
    return function()
      self:fold(open)
    end
  end

  local function toggle_hints()
    self._footer_full = not self._footer_full
    self:_draw_footer()
  end

  input:set_keymap('i', self:_fork_key(), fork_row, 'Fork the session')
  input:set_keymap('i', self:_delete_key(), delete_row, 'Delete the session (press twice)')
  input:set_keymap('i', self:_fold_key(), fold_row(nil), 'Fold or unfold the swarm under this session')
  input:set_keymap('i', self:_message_key(), message_row, 'Message the selected session')
  input:set_keymap('i', self:_mail_key(), mail_row, 'Read the mail of the selected session')
  input:set_keymap('i', '<C-k>', toggle_hints, 'Show every key')
  input:set_keymap('i', '<C-d>', function()
    self:_scroll_preview('down')
  end, 'Scroll the preview down')
  input:set_keymap('i', '<C-u>', function()
    self:_scroll_preview('up')
  end, 'Scroll the preview up')
  input:set_keymap('i', '<C-n>', function()
    self:move('down')
  end, 'Move down')
  input:set_keymap('i', '<Down>', function()
    self:move('down')
  end, 'Move down')
  input:set_keymap('i', '<C-p>', function()
    self:move('up')
  end, 'Move up')
  input:set_keymap('i', '<Up>', function()
    self:move('up')
  end, 'Move up')
  input:set_keymap('i', '<CR>', choose, 'Choose')
  input:set_keymap('i', '<Tab>', mode_up, 'Switch between sessions and agents')
  input:set_keymap('i', '<S-Tab>', mode_up, 'Switch between sessions and agents')
  input:set_keymap('i', '<Esc>', close, 'Close')
  input:set_keymap('i', '<C-c>', close, 'Close')

  for _, element in ipairs({ input, list }) do
    element:set_keymap('n', '<CR>', choose, 'Choose')
    element:set_keymap('n', '<Tab>', mode_up, 'Switch between sessions and agents')
    element:set_keymap('n', '<S-Tab>', mode_up, 'Switch between sessions and agents')
    element:set_keymap('n', '<Esc>', close, 'Close')
    element:set_keymap('n', '<C-c>', close, 'Close')
    element:set_keymap('n', 'q', close, 'Close')
    element:set_keymap('n', '?', toggle_hints, 'Show every key')
    element:set_keymap('n', '<C-k>', toggle_hints, 'Show every key')
    element:set_keymap('n', '<C-d>', function()
      self:_scroll_preview('down')
    end, 'Scroll the preview down')
    element:set_keymap('n', '<C-u>', function()
      self:_scroll_preview('up')
    end, 'Scroll the preview up')
    element:set_keymap('n', self:_fork_key(), fork_row, 'Fork the session')
    element:set_keymap('n', self:_delete_key(), delete_row, 'Delete the session (press twice)')
    element:set_keymap('n', self:_fold_key(), fold_row(nil), 'Fold or unfold the swarm under this session')
    element:set_keymap('n', self:_message_key(), message_row, 'Message the selected session')
    element:set_keymap('n', self:_mail_key(), mail_row, 'Read the mail of the selected session')
    element:set_keymap('n', 'za', fold_row(nil), 'Fold or unfold the swarm under this session')
    element:set_keymap('n', 'zo', fold_row(true), 'Unfold the swarm under this session')
    element:set_keymap('n', 'l', fold_row(true), 'Unfold the swarm under this session')
    element:set_keymap('n', 'zc', fold_row(false), 'Fold the swarm this row is in')
    element:set_keymap('n', 'h', fold_row(false), 'Fold the swarm this row is in')
    element:set_keymap('n', 'j', function()
      self:move('down')
    end, 'Move down')
    element:set_keymap('n', 'k', function()
      self:move('up')
    end, 'Move up')
  end

  list:set_keymap('n', '<C-n>', function()
    self:move('down')
  end, 'Move down')
  list:set_keymap('n', '<C-p>', function()
    self:move('up')
  end, 'Move up')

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
    if body.drawing or not list:is_valid() then return end

    local cursor = list:get_cursor()

    if not cursor then return end

    local row = self._rows_at[cursor[1]]

    if row and row ~= self._selected and self._filtered[row] then
      self._selected = row
      self:_draw_list()
      self:_draw_detail()
    end
  end)
end

return keys
