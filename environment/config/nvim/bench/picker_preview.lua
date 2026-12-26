local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')

package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path

local preview_path = os.getenv('PREVIEW_MODULE')

if preview_path and preview_path ~= '' then package.loaded['agent_ui.picker.preview'] = dofile(preview_path) end

vim.o.columns, vim.o.lines = 160, 50

local object = require('core.utils.object')
local events = require('agent_ui.types.events')
local fake_agent = require('agent_ui.servers.acp.fake_agent')
local hub = require('agent_ui.session.hub')
local BlockBuilder = require('agent_ui.transcript.model.BlockBuilder')
local Document = require('agent_ui.transcript.view.Document')
local SessionPicker = require('agent_ui.picker.SessionPicker')

local K = events.KIND
local CHUNKS = tonumber(os.getenv('CHUNKS') or 300)
local TOOLS = tonumber(os.getenv('TOOLS') or 75)
local TURNS = tonumber(os.getenv('TURNS') or 2)
local FORCE_REBUILD = os.getenv('FORCE_REBUILD') == '1'

hub.config.spawn = function()
  return fake_agent.new()
end

local out = {}

local function log(...)
  out[#out + 1] = string.format(...)
end

local session

local PARAGRAPH = 'Here is some **bold** text with `inline code` and a [link](lua/agent_ui/init.lua) to read.\n'
local CODE = '```lua\nlocal x = 1\nfor i = 1, 10 do\n  print(i, x)\nend\nreturn x\n```\n'

local function tool_output(id)
  local lines = {}

  for line = 1, 40 do
    lines[line] = 'output line ' .. line .. ' of tool ' .. id
  end

  return table.concat(lines, '\n')
end

local function tool(turn, index)
  local id = string.format('t%d-%d', turn, index)
  local name = index % 2 == 0 and 'Read' or 'Grep'

  session:_emit(events.new({
    kind = K.tool_call,
    id = id,
    name = name,
    category = name == 'Read' and 'read' or 'search',
    title = 'Tool ' .. id,
    status = 'pending',
    input = { path = 'lua/agent_ui/init.lua' },
  }))

  session:_emit(events.new({
    kind = K.tool_update,
    id = id,
    name = name,
    category = name == 'Read' and 'read' or 'search',
    title = 'Tool ' .. id,
    status = 'completed',
    output = tool_output(id),
  }))
end

local function message_chunks(turn)
  for i = 1, 8 do
    session:_emit(events.new({
      kind = K.message,
      text = '## Heading ' .. turn .. '.' .. i .. '\n\n' .. PARAGRAPH .. '\n- item one\n- item two\n\n' .. CODE .. '\n',
    }))
  end
end

local function previous_turn(turn)
  session:_emit(events.prompt('please do task ' .. turn))

  for index = 1, TOOLS do
    tool(turn, index)
  end

  message_chunks(turn)
  session:_emit(events.stop('end_turn'))
end

local started = hub.start({ dir = root })
local start_err

session, start_err = started:wait()

assert(session, 'failed to start session: ' .. tostring(start_err))

for turn = 1, TURNS do
  previous_turn(turn)
end

local picker = SessionPicker.launch({ dir = root })

vim.wait(5000, function()
  return picker._listing == nil
end, 5)

picker:refresh()

for index, row in ipairs(picker._filtered) do
  if row.session == session then picker._selected = index end
end

picker:refresh()
picker:_draw_preview()

session:_emit(events.prompt('stream a long turn'))
session.state = 'running'

local samples = {}

local rebuilds = 0
local spent = { build = 0, write = 0 }
local calls = { build = 0, write = 0 }

local function measured(tbl, name, key)
  local fn = tbl[name]

  tbl[name] = function(...)
    local start = vim.uv.hrtime()
    local value, err = fn(...)

    spent[key] = spent[key] + (vim.uv.hrtime() - start) / 1e6
    calls[key] = calls[key] + 1

    return value, err
  end
end

measured(BlockBuilder, 'build', 'build')
measured(Document, 'write', 'write')

for chunk = 1, CHUNKS do
  session:_emit({ kind = K.message, text = 'word ' })

  if FORCE_REBUILD then picker._previewed = (picker._previewed or '') .. ':forced' .. chunk end

  local before = picker._previewed
  local start = vim.uv.hrtime()

  picker:_draw_preview()

  local took = (vim.uv.hrtime() - start) / 1e6

  if picker._previewed ~= before then rebuilds = rebuilds + 1 end

  samples[#samples + 1] = took
end

local sorted = object.deep_copy(samples)

table.sort(sorted)

local function at(fraction)
  local index = math.ceil(#sorted * fraction)

  return sorted[math.max(1, math.min(index, #sorted))]
end

local total = 0

for _, sample in ipairs(samples) do
  total = total + sample
end

log(
  'picker preview: %d previous turns, %d tool events each, %d chunks, %d lines',
  TURNS,
  TOOLS * 2,
  CHUNKS,
  vim.api.nvim_buf_line_count(picker._body.elements.preview:get_buffer().bufnr)
)
log(
  '  median %.2f ms, p95 %.2f ms, max %.2f ms, total %.2f ms, chunks %d',
  at(0.5),
  at(0.95),
  sorted[#sorted],
  total,
  #samples
)
log(
  '  rebuilds %d/%d, BlockBuilder.build %d calls %.2f ms, Document.write %d calls %.2f ms',
  rebuilds,
  #samples,
  calls.build,
  spent.build,
  calls.write,
  spent.write
)

picker:close()
hub.shutdown()

io.stdout:write(table.concat(out, '\n') .. '\n')
vim.cmd('qa!')
