local fs = require('core.system.fs')
local events = require('agent_ui.types.events')
local fake = require('agent_ui.session.fake_session')
local Block = require('agent_ui.transcript.model.Block')
local BlockBuilder = require('agent_ui.transcript.model.BlockBuilder')
local BackgroundAgents = require('agent_ui.session.BackgroundAgents')

local eq = assert.are.same

local K = events.KIND

local function encode(value)
  return vim.json.encode(value)
end

local function assistant(content)
  return encode({ type = 'assistant', message = { role = 'assistant', content = content } })
end

local function user(content)
  return encode({ type = 'user', message = { role = 'user', content = content } })
end

local function call(id, name, input)
  return assistant({ { type = 'tool_use', id = id, name = name, input = input or {} } })
end

local function result(id, text, failed)
  return user({ { type = 'tool_result', tool_use_id = id, content = text or 'ok', is_error = failed } })
end

local function launch_text(id, path)
  return table.concat({
    'Async agent launched successfully.',
    'agentId: ' .. id .. ' (internal ID)',
    'output_file: ' .. path,
  }, '\n')
end

describe('agent_ui.session.BackgroundAgents:', function()
  local session, background, dir, path, idle

  local function append(text)
    local fd = io.open(path, 'ab')

    fd:write(text)
    fd:close()
  end

  local function lines(...)
    append(table.concat({ ... }, '\n') .. '\n')
  end

  local function launched(tool_id, id, file)
    background:scan(events.new({
      kind = K.tool_update,
      id = tool_id,
      status = 'completed',
      output = launch_text(id, file or path),
    }))
  end

  local function kinds()
    local out = {}

    for _, event in ipairs(session.emitted) do
      out[#out + 1] = event.kind .. ':' .. (event.id or event.text or '') .. ':' .. (event.status or '')
    end

    return out
  end

  local function children()
    local out = {}

    for _, event in ipairs(session.emitted) do
      if event.parent then out[#out + 1] = event end
    end

    return out
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    path = dir .. '/a1.output'
    idle = BackgroundAgents.IDLE_MS
    BackgroundAgents.POLL_MS = 3600000
    BackgroundAgents.IDLE_MS = 3600000
    session = fake.session()
    session.state = 'running'
    background = BackgroundAgents(session)
    fs.write_file(path, {})
  end)

  after_each(function()
    background:stop()
    BackgroundAgents.IDLE_MS = idle
    BackgroundAgents.POLL_MS = 500
    vim.fn.delete(dir, 'rf')
  end)

  describe('launch detection', function()
    it('reads the agent id and output file out of a launch result', function()
      local id_result = require('agent_ui.session.agent_log').launch(launch_text('a1', '/tmp/x/a1.output'))
      local id, file = id_result and id_result.id, id_result and id_result.path

      eq({ 'a1', '/tmp/x/a1.output' }, { id, file })
    end)

    it('follows a launching tool call and shows it running', function()
      launched('t1', 'a1')

      eq({ 'tool_update:t1:in_progress' }, kinds())
      eq({ t1 = true }, background:tools())
    end)

    it('ignores results without an output file, relative paths, and nested tool calls', function()
      background:scan(events.new({ kind = K.tool_update, id = 't1', output = 'agentId: a1' }))
      background:scan(events.new({ kind = K.tool_update, id = 't2', output = launch_text('a1', 'a1.output') }))
      background:scan(events.new({ kind = K.tool_update, id = 't3', parent = 't0', output = launch_text('a1', path) }))
      background:scan(events.new({ kind = K.tool_update, id = 't4', status = 'completed' }))

      eq({}, session.emitted)
      eq({}, background:tools())
    end)

    it('does not follow while the session is loading', function()
      session.state = 'loading'
      launched('t1', 'a1')

      eq({}, session.emitted)
    end)

    it('follows a launch once however often its result repeats', function()
      launched('t1', 'a1')
      launched('t1', 'a1')

      eq(1, #session.emitted)
    end)
  end)

  describe('following', function()
    it('nests the agent\'s tool calls under the launching block, running until their result', function()
      launched('t1', 'a1')
      lines(user('go'), call('u1', 'Read', { file_path = '/x/y.lua' }))
      background:tick()

      eq('a1:u1', session.emitted[2].id)
      eq({ 't1', 'Read', 'in_progress', '/x/y.lua' }, {
        session.emitted[2].parent,
        session.emitted[2].name,
        session.emitted[2].status,
        session.emitted[2].input.file_path,
      })

      lines(result('u1'))
      background:tick()

      eq({ 'tool_update', 'a1:u1', 'completed', 't1' }, {
        session.emitted[3].kind,
        session.emitted[3].id,
        session.emitted[3].status,
        session.emitted[3].parent,
      })
    end)

    it('marks a failed result as failed', function()
      launched('t1', 'a1')
      lines(call('u1', 'Bash'), result('u1', 'boom', true))
      background:tick()

      eq('failed', session.emitted[#session.emitted].status)
    end)

    it('shows only the latest assistant text of a burst, trimmed', function()
      launched('t1', 'a1')
      lines(assistant({ { type = 'text', text = '  first  ' } }), assistant({ { type = 'text', text = ' second \n' } }))
      background:tick()

      local texts = vim.tbl_filter(function(event)
        return event.kind == K.message
      end, session.emitted)

      eq(
        { 'second' },
        vim.tbl_map(function(event)
          return event.text
        end, texts)
      )
      eq('t1', texts[1].parent)
    end)

    it('skips thinking blocks', function()
      launched('t1', 'a1')
      lines(assistant({ { type = 'thinking', thinking = 'hmm', signature = 'x' } }))
      background:tick()

      eq(1, #session.emitted)
    end)

    it('reads only newly appended bytes, and waits for a partial trailing line', function()
      launched('t1', 'a1')

      local whole = call('u1', 'Read', { file_path = '/a' })

      append(whole:sub(1, 20))
      background:tick()

      eq(1, #session.emitted)

      append(whole:sub(21) .. '\n' .. call('u2', 'Grep', { pattern = 'x' }))
      background:tick()

      eq(
        { 'a1:u1' },
        vim.tbl_map(function(event)
          return event.id
        end, children())
      )

      append('\n')
      background:tick()
      background:tick()

      eq(
        { 'a1:u1', 'a1:u2' },
        vim.tbl_map(function(event)
          return event.id
        end, children())
      )
    end)

    it('ignores malformed lines, unknown line types and unknown fields', function()
      launched('t1', 'a1')
      lines(
        'not json at all',
        '{"type":"user"',
        '[1,2,3]',
        '{"type":"attachment","attachment":{"x":1}}',
        '{"type":"assistant","message":"nope"}',
        '{"type":"assistant","message":{"role":"assistant","content":[{"type":"mystery"},42,{"type":"tool_use","id":7}]}}',
        encode({
          type = 'assistant',
          future = true,
          message = { content = { { type = 'tool_use', id = 'u1', name = 'Read', extra = {} } } },
        })
      )
      background:tick()

      eq(
        { 'a1:u1' },
        vim.tbl_map(function(event)
          return event.id
        end, children())
      )
    end)

    it('attaches a SendMessage resume to the same agent and keeps reading the same file', function()
      BackgroundAgents.IDLE_MS = 0
      launched('t1', 'a1')
      lines(call('u1', 'Read'), result('u1'), assistant({ { type = 'text', text = 'done' } }))
      background:tick()
      eq({}, background:tools())

      background:scan(events.new({
        kind = K.tool_update,
        id = 't2',
        status = 'completed',
        output = '{"success":true,"resumedAgentId":"a1"}',
      }))

      eq({ t1 = true }, background:tools())
      eq('in_progress', session.emitted[#session.emitted].status)
      eq('t1', session.emitted[#session.emitted].id)

      lines(user('more'), call('u2', 'Grep'))
      background:tick()

      eq({ 'a1:u2', 't1' }, { session.emitted[#session.emitted].id, session.emitted[#session.emitted].parent })
    end)

    it('derives the file of an unknown resumed agent from the first launch directory', function()
      launched('t1', 'a1')

      local other = dir .. '/b2.output'
      local fd = io.open(other, 'wb')

      fd:write(call('v1', 'Glob') .. '\n')
      fd:close()

      background:scan(events.new({ kind = K.tool_update, id = 't2', output = [[{\"resumedAgentId\":\"b2\"}]] }))

      eq({ t1 = true, t2 = true }, background:tools())
      eq({ 'b2:v1', 't2' }, { session.emitted[#session.emitted].id, session.emitted[#session.emitted].parent })
    end)
  end)

  describe('completion', function()
    it('completes the launching block once the last message has no pending tool call and the file is idle', function()
      BackgroundAgents.IDLE_MS = 0
      launched('t1', 'a1')
      lines(call('u1', 'Read'), result('u1'), assistant({ { type = 'text', text = 'all done' } }))
      background:tick()

      local last = session.emitted[#session.emitted]

      eq({ 'tool_update', 't1', 'completed' }, { last.kind, last.id, last.status })
      eq({}, background:tools())
      eq(false, background:following())
    end)

    it('keeps following while a tool call has no result', function()
      BackgroundAgents.IDLE_MS = 0
      launched('t1', 'a1')
      lines(call('u1', 'Bash'))
      background:tick()

      eq({ t1 = true }, background:tools())
    end)

    it('keeps following until the file has been idle for a while', function()
      launched('t1', 'a1')
      lines(assistant({ { type = 'text', text = 'done' } }))
      background:tick()

      eq({ t1 = true }, background:tools())
    end)

    it('stops reading when the session closes', function()
      launched('t1', 'a1')
      session.state = 'closed'
      background:tick()
      lines(call('u1', 'Read'))
      background:tick()

      eq({}, background:tools())
      eq(1, #session.emitted)
    end)

    it('gives up on a file that stopped growing for too long', function()
      local stall = BackgroundAgents.STALL_MS

      BackgroundAgents.STALL_MS = 0
      launched('t1', 'a1')
      lines(call('u1', 'Bash'))
      background:tick()
      BackgroundAgents.STALL_MS = stall

      eq({}, background:tools())
    end)
  end)

  describe('bounds', function()
    it('stops adding tool calls past the cap', function()
      local cap = BackgroundAgents.MAX_CALLS

      BackgroundAgents.MAX_CALLS = 3
      launched('t1', 'a1')

      for n = 1, 6 do
        lines(call('u' .. n, 'Read'), result('u' .. n))
      end

      background:tick()
      BackgroundAgents.MAX_CALLS = cap

      local calls = vim.tbl_filter(function(event)
        return event.kind == K.tool_call
      end, session.emitted)

      eq(3, #calls)
    end)
  end)

  describe('in the transcript', function()
    it('nests the agent\'s activity under the launching block, even after the turn moved on', function()
      local History = require('agent_ui.session.history.History')
      local log = History()

      log:append(events.prompt('launch it'))
      log:append(events.new({ kind = K.tool_call, id = 't1', name = 'Agent', status = 'in_progress' }))
      log:append(events.new({ kind = K.tool_update, id = 't1', status = 'completed', output = 'agentId: a1' }))
      log:append(events.stop('end_turn'))
      log:append(events.prompt('next question'))
      log:append(events.new({ kind = K.tool_update, id = 't1', status = 'in_progress' }))
      log:append(events.new({
        kind = K.tool_call,
        id = 'a1:u1',
        parent = 't1',
        name = 'Read',
        status = 'in_progress',
        input = { file_path = '/x/y.lua' },
      }))
      log:append(events.new({ kind = K.message, parent = 't1', text = 'looking' }))

      local list = BlockBuilder.build(log.events, 'x', { index = log.turns, times = log.times, running = false })
      local names = {}

      for _, block in ipairs(list) do
        names[#names + 1] = block.kind .. ':' .. tostring(block.name or '') .. ':' .. tostring(block.parent or '')
      end

      eq({
        'title::',
        'prompt::',
        'tool:Agent:',
        'tool:Read:t1',
        'message::t1',
        'stop::',
        'prompt::',
      }, names)
      eq(Block.STATUS.in_progress, list[3].status)
      eq(1, list[3].nested)
    end)
  end)
end)
