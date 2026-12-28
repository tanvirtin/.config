local lazy = require('core.lazy')

local text = lazy('core.text')
local client = lazy('agent_ui.client')
local pact_render = require('ui.pact.render')
local format = require('agent_ui.picker.format')
local keymaps = lazy('agent_ui.settings.keymaps')
local picker_detail = require('ui.pact.gen.picker_detail')

local home = format.home

local detail = {}

function detail._wrap_text(value, width)
  local out, line = {}, ''

  for word in value:gmatch('%S+') do
    if line == '' then
      line = word
    elseif text.width(line .. ' ' .. word) <= width then
      line = line .. ' ' .. word
    else
      out[#out + 1] = line
      line = word
    end
  end

  if line ~= '' then out[#out + 1] = line end

  return out
end

function detail._append_field(fields, label, value, tone)
  if value == nil or value == '' then return end

  fields[#fields + 1] = {
    id = tostring(#fields + 1) .. ':' .. label,
    label = label,
    value = tostring(value),
    has_tone = tone ~= nil,
    tone = tone or '',
  }
end

function detail:_preview_columns()
  local element = self._body and self._body.elements.preview

  if element and element:is_valid() then return element:get_width() end

  return 80
end

function detail:_build_detail_model(row)
  local model = {
    id = 'picker-detail',
    has_title = false,
    title = '',
    paragraphs = {},
    fields = {},
    has_warning = false,
    warning = '',
    has_empty = false,
    empty_text = '',
  }

  if row and row.stored then
    local entry = row.stored
    local spec = client.agent(entry.agent)

    model.has_title = true
    model.title = ' ' .. (entry.title or 'untitled')
    detail._append_field(model.fields, 'agent', entry.agent)
    detail._append_field(model.fields, 'used', row.age, 'UiMuted')
    detail._append_field(model.fields, 'dir', home(self._dir))
    detail._append_field(
      model.fields,
      'fork',
      spec and spec.fork_at_message and 'from any message' or 'not supported',
      'UiMuted'
    )

    if self._pending_delete and self._pending_delete.entry == entry then
      model.has_warning = true
      model.warning = ' press ' .. keymaps:get('sessions').delete .. ' again to delete, <Esc> to cancel'
    end
  elseif row and row.action == 'agent' then
    model.has_title = true
    model.title = ' ' .. row.agent

    for index, line in ipairs(detail._wrap_text(row.spec.description or '', math.max(20, self:_preview_columns() - 2))) do
      model.paragraphs[#model.paragraphs + 1] = { id = tostring(index), line = ' ' .. line }
    end

    detail._append_field(model.fields, 'command', row.spec.command)
    detail._append_field(model.fields, 'model', row.spec.model or 'whatever it is set to')
    detail._append_field(model.fields, 'login', row.spec.login, 'UiMuted')
    detail._append_field(
      model.fields,
      'fork',
      row.spec.fork_at_message and 'from any message' or 'not supported',
      'UiMuted'
    )
  elseif row and row.action == 'new' then
    model.has_title = true
    model.title = ' New session'
    model.paragraphs = {
      { id = '1', line = ' Start a conversation on any of the agents you have.' },
      { id = '2', line = ' Press <CR> to see them, then <CR> again to start.' },
    }
  elseif row and row.action == 'back' then
    model.has_title = true
    model.title = ' Sessions'
    model.paragraphs = {
      { id = '1', line = ' Switch between the sessions you have open.' },
      { id = '2', line = ' Each one is a transcript buffer; pick it to switch to it.' },
    }
  else
    model.has_empty = true
    model.empty_text = ' Nothing selected'
  end

  return model
end

function detail:_detail_of(row)
  local projected, err = pact_render.build_view(picker_detail.PickerDetail, {
    initial_ports = { detail = { model = self:_build_detail_model(row) } },
  })
  if err then error(err) end

  return {
    lines = projected.plan.lines,
    highlights = pact_render.build_extmarks(projected.plan),
  }
end

function detail:_draw_detail()
  local row = self._filtered[self._selected]

  if row and row.session then return self:_draw_preview() end

  local body = self._body
  local element = body and body.elements.preview

  if not element or not element:is_valid() or self._loading then return end

  local rendered = self:_detail_of(row)
  local lines, highlights = rendered.lines, rendered.highlights
  local marks = {}

  for _, mark in ipairs(highlights) do
    marks[#marks + 1] = mark.hl .. mark.row .. ':' .. mark.col_range.from .. '-' .. mark.col_range.to
  end

  local key = table.concat(lines, '\n') .. '\0' .. table.concat(marks, ';')

  if key == self._detail_drawn then return end

  self:_unwatch_preview()
  if self._document then self._document:clear() end
  self._previewed = nil
  self._detail_drawn = key

  element:set_lines(lines)
  element:clear_extmark_highlights()
  element:clear_extmark_texts()

  for _, mark in ipairs(highlights) do
    element:place_extmark_highlight(mark)
  end

  element:set_cursor({ 1, 0 })
end

return detail
