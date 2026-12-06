local fs = require('core.system.fs')
local vgit = require('agent_ui.vgit')
local context = require('agent_ui.context')
local EditLog = require('agent_ui.edits.EditLog')

local Diff = {}

Diff.NOTE = 'reported edits only: changes made by shell commands or without a reported diff are not included'

Diff.CONTEXT = 3

Diff.LINES = 200

Diff.BUDGET = 20000

local function same(a, b)
  if #a ~= #b then return false end

  for i = 1, #a do
    if a[i] ~= b[i] then return false end
  end

  return true
end

local function clip(value, limit)
  if #value <= limit then return value end

  local cut = value:sub(1, math.max(0, limit - 3))

  while #cut > 0 do
    local byte = cut:byte(-1)

    if byte < 0x80 then break end

    cut = cut:sub(1, -2)

    if byte >= 0xC0 then break end
  end

  return cut .. '...'
end

function Diff.absolute(path, dir)
  return context.absolute(path, dir)
end

function Diff.relative(path, dir)
  if not dir or dir == '' then return path end

  return fs.make_relative(fs.normalize(dir), Diff.absolute(path, dir))
end

function Diff.files(history, edits, dir)
  local order, by_path = {}, {}
  local reverted = {}

  edits:prime(history)

  for _, tool in ipairs(EditLog.tools(history)) do
    for index, diff in ipairs(tool.diffs) do
      if diff.path then
        local file = by_path[diff.path]

        if not file then
          file = { path = diff.path }
          by_path[diff.path] = file
          order[#order + 1] = file
        end

        local edit = edits:get(diff, tool.id .. ':' .. index, true)

        if edit.whole then
          file.old_lines = file.old_lines or edit.resolved.old_lines
          file.new_lines = edit.resolved.new_lines
        end
      end
    end
  end

  local files, unresolved = {}, {}

  for _, file in ipairs(order) do
    file.abs = Diff.absolute(file.path, dir)

    if not (file.old_lines and file.new_lines) then
      unresolved[#unresolved + 1] = file
    elseif same(file.old_lines, file.new_lines) then
      reverted[#reverted + 1] = file
    else
      files[#files + 1] = file
    end
  end

  return files, reverted, unresolved
end

local function block(file, dir)
  local rel = Diff.relative(file.path, dir)
  local patch = vgit.patch_text(
    { filename = file.abs, old_lines = file.old_lines, new_lines = file.new_lines },
    { context = Diff.CONTEXT, header = false }
  )
  local lines = { '--- a/' .. rel, '+++ b/' .. rel }
  local extra = #patch - Diff.LINES

  for i = 1, math.min(#patch, Diff.LINES) do
    lines[#lines + 1] = patch[i]
  end

  if extra > 0 then lines[#lines + 1] = string.format('... %d more lines', extra) end

  return table.concat(lines, '\n')
end

local function omitted(count)
  return string.format('%d file%s with no net change omitted', count, count == 1 and '' or 's')
end

local function unresolved_line(files)
  local names = {}

  for _, file in ipairs(files) do
    names[#names + 1] = file.path
  end

  return 'no net diff available (edit not found in the file): ' .. table.concat(names, ', ')
end

local function more(count)
  return string.format('... %d more file%s', count, count == 1 and '' or 's')
end

function Diff.render(files, opts)
  opts = opts or {}

  local dir = opts.dir
  local wanted = opts.path and Diff.absolute(opts.path, dir)
  local shown, hidden = {}, 0

  for _, file in ipairs(files) do
    if not wanted or Diff.absolute(file.path, dir) == wanted then shown[#shown + 1] = file end
  end

  for _, file in ipairs(opts.reverted or {}) do
    if not wanted or Diff.absolute(file.path, dir) == wanted then hidden = hidden + 1 end
  end

  local lost = {}

  for _, file in ipairs(opts.unresolved or {}) do
    if not wanted or Diff.absolute(file.path, dir) == wanted then lost[#lost + 1] = file end
  end

  if #shown == 0 and hidden == 0 and #lost == 0 then return 'no reported edits' end

  local out = { Diff.NOTE }
  local size = #Diff.NOTE
  local tail = {}

  if hidden > 0 then tail[#tail + 1] = omitted(hidden) end
  if #lost > 0 then tail[#tail + 1] = unresolved_line(lost) end

  local suffix = #tail > 0 and table.concat(tail, '\n') or nil

  for i, file in ipairs(shown) do
    local body = block(file, dir)
    local rest = #shown - i
    local reserve = (rest > 0 and #more(rest) + 1 or 0) + (suffix and (#suffix + 1) or 0)

    if size + #body + 1 + reserve > Diff.BUDGET then
      if i == 1 then
        local room = math.max(0, Diff.BUDGET - size - 1 - reserve)
        body = clip(body, room)
        out[#out + 1] = body
      end

      local count = i == 1 and rest or (#shown - i + 1)

      if count > 0 then
        local marker = more(count)

        out[#out + 1] = marker
      end

      break
    end

    out[#out + 1] = body
    size = size + #body + 1
  end

  if suffix and (#out == 1 or out[#out] ~= suffix) then out[#out + 1] = suffix end

  return clip(table.concat(out, '\n'), Diff.BUDGET)
end

function Diff.of(session, path)
  local files, reverted, unresolved = Diff.files(session.history, session.edits, session.dir)

  return Diff.render(files, { dir = session.dir, path = path, reverted = reverted, unresolved = unresolved })
end

return Diff
