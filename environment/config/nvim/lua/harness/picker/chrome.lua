local lazy = require('core.lazy')

local client = lazy('harness.client')

local chrome = {}

function chrome:_draw_input()
  local body = self._body

  if not body or not body.elements.input then return end

  local input = body.elements.input

  if not input:is_valid() then return end

  local prompt = self:_prompt()
  local value = self._compose and self._compose.draft or self._query

  input:set_lines({ prompt .. value })
  input:set_cursor({ 1, #prompt + #value })
  input:clear_extmark_highlights()
  input:place_extmark_highlight({ hl = 'UiAccent', row = 0, col_range = { from = 0, to = #prompt } })
  self:_draw_count()
end

function chrome:_draw_count()
  local body = self._body

  if not body or not body.elements.input then return end

  local input = body.elements.input
  local text

  if self._compose then
    text = self._compose.session:running() and 'steers its turn' or 'starts a turn'
  elseif self._loading then
    text = 'loading'
  elseif self._listing then
    text = 'scanning'
  elseif self._mode == 'agents' then
    text = #client.agents() .. ' agents'
  else
    text = string.format('%d live', #self._live)
  end

  input:clear_extmark_texts()
  input:place_extmark_text({ text = text, hl = 'UiMuted', row = 0, col = 0, pos = 'right_align' })
end

function chrome:_draw_tabs()
  local body = self._body

  if not body then return end

  local title = body.elements.title

  if not title:is_valid() then return end

  local sessions_label = 'Sessions ' .. #self._live
  local agents_label = 'New session ' .. #client.agents()
  local line = ' Harness  ' .. sessions_label .. '    ' .. agents_label
  local sessions_from = #' Harness  '
  local agents_from = sessions_from + #sessions_label + 4

  title:set_lines({ line })
  title:clear_extmark_highlights()
  title:clear_extmark_texts()
  title:place_extmark_highlight({ hl = 'UiTitle', row = 0, col_range = { from = 1, to = 8 } })
  title:place_extmark_highlight({
    hl = self._mode == 'sessions' and 'UiAccent' or 'UiMuted',
    row = 0,
    col_range = { from = sessions_from, to = sessions_from + #sessions_label },
  })
  title:place_extmark_highlight({
    hl = self._mode == 'agents' and 'UiAccent' or 'UiMuted',
    row = 0,
    col_range = { from = agents_from, to = agents_from + #agents_label },
  })
  title:place_extmark_text({
    text = self._mode == 'sessions' and 'transcripts are buffers' or 'on any ACP agent',
    hl = 'UiMuted',
    row = 0,
    col = 0,
    pos = 'right_align',
  })
end

chrome.HINT_GAP = 2

function chrome:_footer_hints()
  if self._compose then
    return {
      { '<CR>', 'send to ' .. self._compose.session.key, essential = true },
      { '<Esc>', 'back to search', essential = true },
    }
  end

  if self._mode == 'sessions' then
    return {
      { '<CR>', 'open', essential = true },
      { self:_fork_key(), 'fork' },
      { self:_delete_key(), 'delete' },
      { self:_message_key(), 'message' },
      { self:_mail_key(), 'mail' },
      { self:_fold_key(), 'fold' },
      { '<Tab>', 'new', essential = true },
      { '<Esc>', 'close', essential = true },
    }
  end

  return {
    { '<CR>', 'start', essential = true },
    { '<Tab>', 'back' },
    { '<C-n>/<C-p>', 'move' },
    { '<Esc>', 'close', essential = true },
  }
end

local function hint_width(hint)
  return #hint[1] + 1 + #hint[2]
end

-- Whole hints only: a hint that does not fit is dropped, never cut in half. The essentials
-- survive every width, and the least used hints go first.
function chrome:_fit_hints(hints, budget)
  local kept = {}

  for i, hint in ipairs(hints) do
    kept[i] = hint
  end

  local function measure()
    local width = 1

    for i, hint in ipairs(kept) do
      width = width + (i > 1 and chrome.HINT_GAP or 0) + hint_width(hint)
    end

    return width
  end

  for i = #hints, 1, -1 do
    if measure() <= budget then break end
    if not kept[i].essential then table.remove(kept, i) end
  end

  return kept, measure()
end

function chrome:_draw_footer()
  local body = self._body

  if not body or not body.elements.footer then return end

  local footer = body.elements.footer

  if not footer:is_valid() then return end

  local window = footer:get_window()
  local budget = window and window:is_valid() and window:get_width() or self:width()
  local hints = self:_fit_hints(self:_footer_hints(), budget)

  local line = ' '
  local highlights = {}

  for i, hint in ipairs(hints) do
    if i > 1 then line = line .. string.rep(' ', chrome.HINT_GAP) end

    local from = #line
    line = line .. hint[1]
    highlights[#highlights + 1] = { hl = 'UiAccent', row = 0, col_range = { from = from, to = #line } }

    from = #line + 1
    line = line .. ' ' .. hint[2]
    highlights[#highlights + 1] = { hl = 'UiMuted', row = 0, col_range = { from = from, to = #line } }
  end

  footer:set_lines({ line })
  footer:clear_extmark_highlights()

  for _, mark in ipairs(highlights) do
    footer:place_extmark_highlight(mark)
  end
end

return chrome
