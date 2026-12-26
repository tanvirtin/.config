local str = require('core.utils.str')

local edit_feedback = {}

edit_feedback.MAX_MATCH_LINES = 5
edit_feedback.MAX_EXCERPT_LINES = 8
edit_feedback.MAX_SYNTAX_ERRORS = 5
edit_feedback.MAX_SYNTAX_NODES = 4096

function edit_feedback._count_line(text, byte_index)
  local line = 1
  for _ in text:sub(1, byte_index - 1):gmatch('\n') do
    line = line + 1
  end

  return line
end

function edit_feedback.format_ambiguous(text, matches)
  local shown = {}
  local limit = math.min(#matches, edit_feedback.MAX_MATCH_LINES)

  for i = 1, limit do
    shown[i] = tostring(edit_feedback._count_line(text, matches[i][1]))
  end

  local suffix = #matches > limit and (', +' .. tostring(#matches - limit) .. ' more') or ''
  return string.format(
    'old_string matches %d times (lines %s%s); add surrounding context or set replace_all',
    #matches,
    table.concat(shown, ', '),
    suffix
  )
end

function edit_feedback._find_trimmed_match(lines, needle_lines)
  local count = #needle_lines
  if count == 0 or count > #lines then return nil end

  for start = 1, #lines - count + 1 do
    local matched = true
    for offset = 0, count - 1 do
      if str.trim(lines[start + offset]) ~= needle_lines[offset + 1] then
        matched = false
        break
      end
    end
    if matched then return { first = start, last = start + count - 1 } end
  end

  return nil
end

function edit_feedback._find_anchor_lines(lines, needle_lines)
  local anchor
  for _, line in ipairs(needle_lines) do
    if line ~= '' then
      anchor = line
      break
    end
  end
  if not anchor then return {} end

  local found = {}
  for index, line in ipairs(lines) do
    if str.trim(line) == anchor then
      found[#found + 1] = tostring(index)
      if #found >= 3 then break end
    end
  end

  return found
end

function edit_feedback.format_not_found(lines, old_string, label)
  local base = 'old_string not found in ' .. label
  if type(lines) ~= 'table' or #lines == 0 or type(old_string) ~= 'string' then return base end

  local raw_needle = str.split(old_string, '\n', { plain = true })
  local trimmed = {}
  for index, line in ipairs(raw_needle) do
    trimmed[index] = str.trim(line)
  end

  local span = edit_feedback._find_trimmed_match(lines, trimmed)
  local start, finish = span and span.first, span and span.last
  if start then
    local shown_end = math.min(finish, start + edit_feedback.MAX_EXCERPT_LINES - 1)
    local excerpt = {}
    for lnum = start, shown_end do
      excerpt[#excerpt + 1] = lnum .. '\t' .. lines[lnum]
    end
    if shown_end < finish then excerpt[#excerpt + 1] = '...' end
    return string.format(
      '%s (whitespace/indentation differs at lines %d-%d):\n%s',
      base,
      start,
      finish,
      table.concat(excerpt, '\n')
    )
  end

  local anchors = edit_feedback._find_anchor_lines(lines, trimmed)
  if #anchors > 0 then
    return string.format(
      '%s (first line appears at lines %s; read that range with buffer_read)',
      base,
      table.concat(anchors, ', ')
    )
  end

  return base
end

function edit_feedback.collect_syntax_errors(buffer, limit)
  limit = limit or edit_feedback.MAX_SYNTAX_ERRORS
  local root = buffer:syntax_root()
  if not root or not root:has_error() then return {} end

  local lines = buffer:get_lines()
  local found, seen = {}, {}
  local stack = { root }
  local visited = 0

  while #stack > 0 and #found < limit and visited < edit_feedback.MAX_SYNTAX_NODES do
    local node = stack[#stack]
    stack[#stack] = nil
    visited = visited + 1

    local is_missing = type(node.missing) == 'function' and node:missing() == true
    local is_error = node:type() == 'ERROR'

    if is_error or is_missing then
      local row = node:range()
      local lnum = row + 1
      if not seen[lnum] then
        seen[lnum] = true
        local text = str.trim(lines[lnum] or '')
        found[#found + 1] = {
          line = lnum,
          text = text ~= '' and text:sub(1, 80) or (is_missing and ('missing ' .. node:type()) or 'syntax error'),
        }
      end
    elseif node:has_error() then
      for i = node:child_count() - 1, 0, -1 do
        local child = node:child(i)
        if
          child
          and (child:has_error() or child:type() == 'ERROR' or (type(child.missing) == 'function' and child:missing()))
        then
          stack[#stack + 1] = child
        end
      end
    end
  end

  table.sort(found, function(a, b)
    return a.line < b.line
  end)

  return found
end

function edit_feedback.format_syntax_errors(buffer)
  local errors = edit_feedback.collect_syntax_errors(buffer)
  if #errors == 0 then return nil end

  local out = { 'syntax errors:' }
  for _, entry in ipairs(errors) do
    out[#out + 1] = string.format('  line %d: %s', entry.line, entry.text)
  end

  return table.concat(out, '\n')
end

return edit_feedback
