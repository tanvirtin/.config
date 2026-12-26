local fs = require('core.system.fs')
local vgit = require('agent_ui.vgit')
local Object = require('core.Object')
local edit_text = require('agent_ui.edits.edit_text')
local settings = require('agent_ui.settings.transcript')
local SyntaxAnnotator = require('ui.annotators.SyntaxAnnotator')

local Edit = Object:extend()

Edit.KIND = { applied = 'applied', pending = 'pending', created = 'created', snippet = 'snippet' }

Edit.OP = { create = 'create', write = 'write', delete = 'delete' }

Edit.REASON = { changed = 'changed since', unknown = 'no record of what it replaced' }

Edit.SOURCE = { remove = 'old', add = 'new', context = 'new' }

local annotator = SyntaxAnnotator()

function Edit.resolve(diff, file, opts)
  local old, new = edit_text.trimmed(diff.old), edit_text.trimmed(diff.new)
  local text = table.concat(file or {}, '\n')

  if opts and opts.failed then
    return { kind = Edit.KIND.snippet, old_lines = edit_text.lines_of(old), new_lines = edit_text.lines_of(new) }
  end

  if type(diff.before) == 'table' and type(diff.after) == 'table' then
    local op = diff.op or (#diff.before == 0 and #diff.after > 0 and Edit.OP.create or Edit.OP.write)
    local kind = op == Edit.OP.create and Edit.KIND.created or Edit.KIND.applied

    return { kind = kind, op = op, old_lines = diff.before, new_lines = diff.after }
  end

  if new ~= '' then
    local at = edit_text.locate(text, new)

    if at then
      if old == '' and at == 1 and #new >= #text then
        return { kind = Edit.KIND.created, op = Edit.OP.create, old_lines = {}, new_lines = edit_text.lines_of(text) }
      end

      return {
        kind = Edit.KIND.applied,
        op = Edit.OP.write,
        old_lines = edit_text.lines_of(edit_text.replace(text, at, #new, old)),
        new_lines = file,
      }
    end
  end

  if old ~= '' then
    local at = edit_text.locate(text, old)

    if at then
      return {
        kind = Edit.KIND.pending,
        op = new == '' and Edit.OP.delete or Edit.OP.write,
        old_lines = file,
        new_lines = edit_text.lines_of(edit_text.replace(text, at, #old, new)),
      }
    end

    if new == '' and (diff.op == Edit.OP.delete or text == '') then
      return { kind = Edit.KIND.applied, op = Edit.OP.delete, old_lines = edit_text.lines_of(old), new_lines = {} }
    end
  end

  return { kind = Edit.KIND.snippet, old_lines = edit_text.lines_of(old), new_lines = edit_text.lines_of(new) }
end

function Edit.undo(text, diff)
  local old, new = edit_text.trimmed(diff.old), edit_text.trimmed(diff.new)

  if type(diff.before) == 'table' and type(diff.after) == 'table' then
    if text == table.concat(diff.after, '\n') then
      if diff.op == Edit.OP.create then return { text = '', op = Edit.OP.delete } end

      return { text = table.concat(diff.before, '\n'), op = Edit.OP.write }
    end

    if new == '' then return nil, Edit.REASON.changed end
  end

  if new == '' then
    if old ~= '' and text == '' then return { text = old, op = Edit.OP.create } end

    return nil, Edit.REASON.unknown
  end

  if old == '' and text == new then return { text = '', op = Edit.OP.delete } end

  local at = edit_text.locate(text, new)

  if not at then return nil, Edit.REASON.changed end

  return { text = edit_text.replace(text, at, #new, old), op = Edit.OP.write }
end

function Edit:constructor(diff, file, opts)
  local resolved = Edit.resolve(diff, file, opts)

  return {
    diff = diff,
    resolved = resolved,
    whole = resolved.kind ~= Edit.KIND.snippet,
    file = { filename = diff.path, old_lines = resolved.old_lines, new_lines = resolved.new_lines },
    _patch = nil,
    _stat = nil,
    _syntax = nil,
    _text = nil,
  }
end

function Edit:patch(width)
  local layout = vgit.layout(settings:get('diff_layout'))
  local overflow = settings:get('diff_overflow')
  local context = settings:get('diff_context')

  if
    (width and width ~= self._width)
    or layout ~= self._layout
    or overflow ~= self._overflow
    or context ~= self._context
  then
    self._width = width or self._width
    self._layout = layout
    self._overflow = overflow
    self._context = context
    self._patch = nil
    self._syntax = nil
  end

  local opts = {
    header = false,
    context = context,
    layout = layout,
    overflow = overflow,
    width = self._width,
    numbers = self.whole,
  }

  self._patch = self._patch or vgit.patch(self.file, opts)

  return self._patch
end

function Edit:stat()
  if self._patch then return self._patch.stat end

  self._stat = self._stat or vgit.stat(self.file)

  return self._stat
end

function Edit:_highlights_by_line(lines, filetype)
  local map = {}

  for _, hl in ipairs(annotator:annotate(lines, filetype)) do
    local line = hl.row + 1

    map[line] = map[line] or {}
    map[line][#map[line] + 1] = hl
  end

  return map
end

function Edit:_find_highlights(maps, file, source, lnum, filetype)
  maps[source] = maps[source]
    or self:_highlights_by_line(source == 'old' and file.old_lines or file.new_lines, filetype)

  return maps[source][lnum] or {}
end

function Edit:_split_syntax(patch, file, filetype)
  local maps, out = {}, {}

  for i, row in ipairs(patch.rows) do
    for _, side in ipairs({ { row.old_code, 'old', row.old_lnum }, { row.new_code, 'new', row.new_lnum } }) do
      local offset, source, lnum = side[1], side[2], side[3]

      if offset and lnum then
        local line = (source == 'old' and file.old_lines or file.new_lines)[lnum] or ''

        for _, hl in ipairs(self:_find_highlights(maps, file, source, lnum, filetype)) do
          out[#out + 1] = {
            row = i - 1,
            col_start = offset + hl.col_start,
            col_end = offset + (hl.col_end >= 0 and hl.col_end or #line),
            hl_group = hl.hl_group,
          }
        end
      end
    end
  end

  return out
end

function Edit:syntax()
  if self._syntax then return self._syntax end

  local patch, file = self:patch(), self.file
  local filetype = file.filename and fs.detect_filetype(file.filename) or ''

  if patch.layout == 'split' then
    self._syntax = self:_split_syntax(patch, file, filetype)

    return self._syntax
  end

  local maps = {}
  local out = {}

  for i, row in ipairs(patch.rows) do
    local source = Edit.SOURCE[row.kind]
    local lnum = source == 'old' and row.old_lnum or row.new_lnum

    if source and lnum then
      maps[source] = maps[source]
        or self:_highlights_by_line(source == 'old' and file.old_lines or file.new_lines, filetype)

      local length = #(patch.lines[i] or '')

      for _, hl in ipairs(maps[source][lnum] or {}) do
        out[#out + 1] = {
          row = i - 1,
          col_start = hl.col_start,
          col_end = hl.col_end >= 0 and hl.col_end or length,
          hl_group = hl.hl_group,
        }
      end
    end
  end

  self._syntax = out

  return out
end

function Edit:text()
  local context = settings:get('diff_context')

  if self._text and self._text_context == context then return self._text end

  self._text_context = context
  self._text = vgit.patch_text(self.file, { header = false, context = context })

  return self._text
end

return Edit
