local lazy = require('core.lazy')

local fs = lazy('core.system.fs')
local list = lazy('core.utils.list')
local buffers = lazy('core.editor.buffers')
local content = lazy('agent_ui.types.content')

local references = {}

local TRAILING = '[,;:.!?%)%]]'

function references.format(path, range)
  local source = fs.display(path)
  local span = range[1] == range[2] and tostring(range[1]) or (range[1] .. '-' .. range[2])

  if source:find('%s') then source = '"' .. source .. '"' end

  return '@' .. source .. ':' .. span
end

function references.parse(token)
  local path, from, to = token:match('^@"([^"]+)":(%d+)%-(%d+)$')

  if not path then
    path, from = token:match('^@"([^"]+)":(%d+)$')
  end

  if not path then
    path, from, to = token:match('^@([^"]+):(%d+)%-(%d+)$')
  end

  if not path then
    path, from = token:match('^@([^"]+):(%d+)$')
  end

  if not path then
    path = token:match('^@"([^"]+)"$') or token:match('^@([^"]+)$')

    if path then return { path = path, from = 1, to = math.huge, whole = true } end
  end

  if not path then return nil end

  from = tonumber(from)

  return { path = path, from = from, to = tonumber(to) or from, whole = false }
end

function references.get_candidates(path, dir)
  local expanded = fs.expand(path)

  if expanded:sub(1, 1) == '/' then return { expanded } end

  local out = { fs.absolute_path(fs.cwd(), expanded) }

  if dir and dir ~= '' then
    local from_dir = fs.absolute_path(dir, expanded)

    if from_dir ~= out[1] then out[2] = from_dir end
  end

  return out
end

function references.build_attachment(token, dir, max_lines)
  local reference = references.parse(token)
  local path, from, to, whole =
    reference and reference.path,
    reference and reference.from,
    reference and reference.to,
    reference and reference.whole

  if not path then return nil end

  for _, full in ipairs(references.get_candidates(path, dir)) do
    local lines = buffers.lines_of(full)

    if #lines > 0 then
      if from < 1 or from > #lines then
        return nil, string.format('%s is past the end of the file, so it was sent as text', token)
      end

      to = math.min(math.max(to, from), #lines)

      local note

      if max_lines and to - from + 1 > max_lines then
        note = string.format('%s has %d lines; only the first %d were sent', token, to - from + 1, max_lines)
        to = from + max_lines - 1
      end

      return {
        attachment = content.Attachment({
          token = token,
          label = token:sub(2),
          source = path,
          path = full,
          range = { from, to },
          lines = list.slice(lines, from, to),
          language = fs.detect_filetype(full),
        }),
        note = note,
      }
    end
  end

  if whole then return nil end

  return nil, string.format('%s does not name a file, so it was sent as text', token)
end

function references.find_next(text, at)
  local start = text:find('@', at, true)

  if not start then return nil end
  if start > 1 and not text:sub(start - 1, start - 1):match('[%s%(%[{"\'`]') then
    return { token = '@', next_index = start + 1, start = start }
  end

  local quoted = text:match('^@"[^"\n]+":%d+%-%d+', start)
    or text:match('^@"[^"\n]+":%d+', start)
    or text:match('^@"[^"\n]+"', start)

  if quoted then return { token = quoted, next_index = start + #quoted, start = start } end

  local plain = text:match('^@%S+', start)

  if not plain then return { token = '@', next_index = start + 1, start = start } end

  return { token = (plain:gsub(TRAILING .. '+$', '')), next_index = start + #plain, start = start }
end

function references.scan(text)
  local out = {}
  local token_result = references.find_next(text, 1)
  local token, at, start =
    token_result and token_result.token, token_result and token_result.next_index, token_result and token_result.start

  while token do
    if references.parse(token) then out[#out + 1] = { token = token, start = start, finish = start + #token - 1 } end

    token_result = references.find_next(text, at)
    token, at, start =
      token_result and token_result.token, token_result and token_result.next_index, token_result and token_result.start
  end

  return out
end

function references.is_file(token, dir)
  local path = (references.parse(token) or {}).path

  if not path then return false end

  for _, full in ipairs(references.get_candidates(path, dir)) do
    if buffers.find(full) or fs.exists(full) then return not fs.is_dir(full) end
  end

  return false
end

function references.resolve(text, dir, opts)
  opts = opts or {}
  local out, problems, seen = {}, {}, {}
  for _, match in ipairs(references.scan(text)) do
    local token = match.token
    if not seen[token] then
      seen[token] = true

      local built, problem = references.build_attachment(token, dir, opts.max_lines)
      local attachment = built and built.attachment
      if built then problem = built.note end

      if attachment then out[#out + 1] = attachment end
      if problem then problems[#problems + 1] = problem end
    end
  end

  return { items = out, problems = problems }
end

function references.attach(where, text, dir, opts)
  local resolved = references.resolve(text, dir, opts)
  local attachments, problems = resolved.items, resolved.problems

  for _, attachment in ipairs(attachments) do
    where = content.attach(where, attachment)
  end

  return { target = where, problems = problems }
end

return references
