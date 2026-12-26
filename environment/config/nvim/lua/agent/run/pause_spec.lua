local object = require('core.utils.object')
local fs = require('core.system.fs')
local async = require('core.async')
local Agent = require('agent.Agent')
local Tool = require('agent.tools.Tool')
local store = require('agent.store')
local process = require('core.system.process')
local messages = require('agent.messages')
local outputs = require('agent.output')
local pause = require('agent.run.pause')
local env = require('agent.testing.env')
local deferral = require('agent.tools.deferral')
local FakeModel = require('agent.models.FakeModel')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local eq = assert.are.same

local BRANCHES = { type = 'string', enum = { 'main', 'dev' } }

local function build_call_turn(...)
  local blocks = {}

  for _, call in ipairs({ ... }) do
    blocks[#blocks + 1] = { tool_call = { name = call[1], args = '{}', id = call[2] } }
  end

  return { blocks = blocks }
end

local function build_process(turns, executed)
  local frozen = env.freeze()
  local scheduler = VirtualScheduler()
  local agent = Agent({
    model = FakeModel({ name = 'fixture', script = { requests = 0 }, leader = true, env = frozen, turns = turns }),
    scheduler = scheduler,
    env = frozen,
    output = outputs.build_text({ allows_pause = true }),
    tools = {
      Tool({
        name = 'read_title',
        run = function()
          executed[#executed + 1] = 'read_title'
          return 'Quarterly report'
        end,
      }),
      Tool({
        name = 'read_report',
        requires_approval = true,
        run = function()
          executed[#executed + 1] = 'read_report'
          return 'revenue rose 8%'
        end,
      }),
      Tool({
        name = 'pick_branch',
        check = function()
          deferral.request_user_answer('Which branch?', BRANCHES)
        end,
        run = function() end,
      }),
    },
  })

  return {
    run = function(fn)
      local task = async.run(function()
        return fn(agent)
      end)
      scheduler:drive(task)
      local ok, result = task:pwait(0)
      assert.is_true(ok, tostring(result))
      return result
    end,
  }
end

describe('agent.run.pause:', function()
  local root
  local original = store.get_root

  before_each(function()
    root = fs.tmpname()
    os.remove(root)
    fs.make_dir(root)
    store.get_root = function()
      return root
    end
  end)

  after_each(function()
    fs.remove_dir(root)
    store.get_root = original
  end)

  local function pause_and_save(executed, usage_limits)
    local first = build_process({
      build_call_turn({ 'read_title', 'A' }, { 'read_report', 'B' }, { 'pick_branch', 'C' }),
    }, executed)
    local paused = first.run(function(agent)
      return agent:run('Summarize the report.', { usage_limits = usage_limits })
    end)

    eq('paused', paused.status)
    assert.is_true(store.create_session('s1', { cwd = '/w' }))
    assert.is_true(store.save_pause('s1', paused, 0))

    return paused
  end

  it('resumes a pause in a new process from the store, running each tool once', function()
    local executed = {}
    local paused = pause_and_save(executed)
    eq({ 'read_title' }, executed)

    local path = fs.joinpath(root, 's1', 'history.jsonl')
    local rows = assert(fs.read_file(path))
    eq(1, #rows)
    local saved = vim.json.decode(rows[1])
    eq('run_paused', saved.record_kind)
    eq(#paused.history, #saved.messages)
    eq(paused.pending_tool_calls, saved.pending_tool_calls)
    eq(paused.usage, saved.usage)
    assert.is_nil(saved.resume_state.usage)
    eq(false, fs.exists(fs.joinpath(root, 's1', 'pause.json')))

    local resolved_saved = store.load_session('s1', '/w')
    local meta, history, waiting =
      resolved_saved and resolved_saved.meta,
      resolved_saved and resolved_saved.history,
      resolved_saved and resolved_saved.paused
    eq('/w', meta.cwd)
    eq(messages.dump(paused.history), messages.dump(history))
    eq(paused.pending_tool_calls, waiting.pending_tool_calls)
    eq({ nil, 'the saved pause changed for s1' }, { store.take_pause('s1', 'another-pause') })

    local restored = assert(store.read_pause('s1'))
    eq(paused.pending_tool_calls, restored.pending_tool_calls)
    eq(paused.resume_state, restored.resume_state)
    local claims = 0
    local options = {
      consume_pause = function(pause_id)
        claims = claims + 1
        assert(store.take_pause('s1', pause_id))
      end,
    }

    local second = build_process({ { blocks = { { text = 'Main: revenue rose 8%.' } } } }, executed)
    local rejected = second.run(function(agent)
      return agent:resume(restored, {
        B = { kind = 'approval', approved = true },
        C = { kind = 'user_answer', value = 'trunk' },
      }, options)
    end)
    eq(0, claims)
    eq(true, store.has_pause('s1'))
    eq(paused.usage, rejected.usage)
    eq('Invalid resolution for tool call C (user_answer): answer must be one of ["main","dev"]', rejected.error.message)

    local completed = second.run(function(agent)
      return agent:resume(restored, {
        B = { kind = 'approval', approved = true },
        C = { kind = 'user_answer', value = 'main' },
      }, options)
    end)

    eq(1, claims)
    local consumed = assert(fs.read_file(path))
    eq({
      record_kind = 'pause_consumed',
      owner_pid = process.pid(),
      pause_id = paused.resume_state.pause_id,
    }, vim.json.decode(consumed[2]))
    eq(false, store.has_pause('s1'))
    eq({ nil, 'no pause for s1' }, { store.take_pause('s1') })
    eq('completed', completed.status)
    eq({ kind = 'text', value = 'Main: revenue rose 8%.' }, completed.output)
    eq({ 'read_title', 'read_report' }, executed)
    eq(paused.resume_state.conversation_id, completed.history[#completed.history].conversation_id)
    eq(paused.history[2].run_id, completed.history[#completed.history].run_id)
    eq(2, completed.usage.requests)
    eq(2, completed.usage.tool_calls)
  end)

  it('hydrates a dead owner’s claimed pause as an interrupted tool outcome', function()
    local paused = pause_and_save({})
    assert(store.take_pause('s1', paused.resume_state.pause_id))

    local snapshot = store.read_history('s1')
    local live, pending, claimed =
      snapshot and snapshot.history, snapshot and snapshot.paused, snapshot and snapshot.claimed
    eq(#paused.history, #live)
    assert.is_nil(pending)
    assert.is_true(claimed)

    local is_running = process.is_running
    process.is_running = function()
      return false
    end
    local ok, history, problem = pcall(store.read_history, 's1')
    process.is_running = is_running
    assert.is_true(ok, tostring(history))
    assert.is_table(history, problem)

    local interrupted = history.history[#history.history]
    eq('interrupted', interrupted.state)
    eq('failed', interrupted.blocks[1].outcome)
    eq(paused.pending_tool_calls[1].tool_call_id, interrupted.blocks[1].tool_call_id)
    assert.is_truthy(interrupted.blocks[1].content:find('outcome is unknown', 1, true))
    eq(#paused.history + 1, #assert((store.read_history('s1') or {}).history))
    assert.is_false(store.has_pause('s1'))
    assert.is_nil(store.take_pause('s1'))
  end)

  it('migrates a legacy pause.json when the pause is consumed', function()
    local paused = pause_and_save({})
    local path = fs.joinpath(root, 's1', 'pause.json')
    local history_path = fs.joinpath(root, 's1', 'history.jsonl')
    local state = object.deep_copy(paused.resume_state)
    state.usage = paused.usage
    local pending = object.deep_copy(paused.pending_tool_calls)
    pending[1].tool_name, pending[2].tool_name = 'read_report', 'pick_branch'
    state.failed_tools, state.tools_failed_this_round = state.tools_failed_this_round, nil
    state.succeeded_tools, state.tools_succeeded_this_round = state.tools_succeeded_this_round, nil

    assert.is_true(store._put(history_path, messages.dump_json(paused.history) .. '\n'))
    local sidecar = vim.json.encode({
      history_length = #paused.history,
      pending = pending,
      resume_state = state,
    })
    assert.is_true(store._put(path, sidecar))

    eq(paused.pending_tool_calls, assert(store.read_pause('s1')).pending_tool_calls)
    local restored = assert(store.take_pause('s1'))
    eq(paused.pending_tool_calls, restored.pending_tool_calls)
    eq(paused.resume_state, restored.resume_state)
    eq(paused.usage, restored.usage)
    eq(false, fs.exists(path))
    assert.is_true(store._put(path, sidecar))
    eq(false, store.has_pause('s1'))

    local records = assert(fs.read_file(history_path))
    eq('run_paused', vim.json.decode(records[2]).record_kind)
    eq('pause_consumed', vim.json.decode(records[3]).record_kind)
  end)

  it('keeps enforcing the original limits after a restart', function()
    local paused = pause_and_save({}, { request_limit = 1 })
    eq(1, paused.resume_state.limits.request_limit)

    local second = build_process({ { blocks = { { text = 'never sent' } } } }, {})
    local result = second.run(function(agent)
      return agent:resume(assert(store.take_pause('s1')), {
        B = { kind = 'approval', approved = false },
        C = { kind = 'user_answer', value = 'dev' },
      })
    end)

    eq('failed', result.status)
    eq({ kind = 'LimitExceeded', message = 'The next request would exceed the request_limit of 1.' }, result.error)
    eq({
      requests = 1,
      tool_calls = 1,
      input_tokens = result.usage.input_tokens,
      output_tokens = result.usage.output_tokens,
    }, result.usage)
    assert.is_true(result.usage.input_tokens > 0)
  end)

  it('refuses to save a pause the stored history does not cover', function()
    local first = build_process({ build_call_turn({ 'read_report', 'B' }) }, {})
    local paused = first.run(function(agent)
      return agent:run('Summarize the report.')
    end)

    assert.is_true(store.create_session('s1', { cwd = '/w' }))
    eq({ nil, 'the pause does not match the stored history of s1' }, { store.save_pause('s1', paused) })
  end)

  it('refuses a pause that does not match its history, its version, or the agent', function()
    local paused = pause_and_save({})
    local restored = assert(store.take_pause('s1'))

    local function reject(mutate)
      local copy = object.deep_copy(restored)
      mutate(copy)
      local ok, err = pcall(pause.validate, copy)
      eq(false, ok)
      return err.message
    end

    eq(
      'Unsupported pause version 2; expected 1.',
      reject(function(copy)
        copy.resume_state.version = 2
      end)
    )
    eq(
      'Pending tool call B already has a result in history.',
      reject(function(copy)
        table.insert(copy.history[3].blocks, object.deep_copy(copy.history[3].blocks[1]))
        copy.history[3].blocks[2].tool_call_id = 'B'
      end)
    )
    eq(
      'Pending tool call C: Unknown tool requirement kind: question',
      reject(function(copy)
        copy.pending_tool_calls[2].requirement = { kind = 'question' }
      end)
    )

    local stranger = Agent({ model = FakeModel({ name = 'x', turns = {} }), output = outputs.build_text() })
    local result = stranger:resume(paused, {})
    eq('This agent has no tool named read_report to resume the pause with.', result.error.message)
  end)
end)
