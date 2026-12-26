local async = require('core.async')
local env = require('agent.testing.env')
local Tool = require('agent.tools.Tool')
local errors = require('agent.errors')
local Usage = require('agent.Usage')
local ToolReturn = require('agent.tools.ToolReturn')
local ToolManager = require('agent.tools.ToolManager')
local VirtualScheduler = require('agent.testing.VirtualScheduler')

local eq = assert.are.same
local tools_scheduler

local function build_manager(tools, options)
  local scheduler = VirtualScheduler()

  options = options or {}

  return {
    manager = ToolManager({
      tools = tools,
      default_max_retries = options.retries or 1,
      tool_timeout = options.timeout,
      scheduler = scheduler,
      usage = Usage(),
      env = env.freeze(),
    }),
    scheduler = scheduler,
  }
end

local function call(name, args, id)
  return { tool_name = name, raw_arguments = args, tool_call_id = id or 'c1' }
end

local function execute(tools, validated, scheduler)
  local task = async.run(function()
    return tools:call(validated)
  end)

  scheduler:drive(task)

  local _, result = task:pwait(0)

  return result
end

describe('ToolManager:', function()
  it('rejects contradictory tool declarations at registration', function()
    assert.has_error(function()
      Tool({ name = 'probe', requires_approval = true, requires_external_result = true })
    end)
    assert.has_error(function()
      Tool({ name = 'probe', declaration = { name = 'different', parameters = {} } })
    end)

    local approved = Tool({ name = 'probe', requires_approval = true })
    eq('approval', approved:get_required_resolution_kind())
  end)

  it('rejects duplicate tool names in both Agent and ToolManager', function()
    local Agent = require('agent.Agent')
    local first = Tool({ name = 'dup', declaration = { name = 'dup', parameters = {} }, run = function() end })
    local second = Tool({ name = 'dup', declaration = { name = 'dup', parameters = {} }, run = function() end })

    assert.has_error(function()
      build_manager({ first, second })
    end, 'Duplicate tool name: \'dup\'')

    assert.has_error(function()
      Agent({ tools = { first, second } })
    end, 'Duplicate tool name: \'dup\'')
  end)

  it('refuses to execute when a tool check changes approved arguments', function()
    local executed = false
    local manager_result = build_manager({
      Tool({
        name = 'probe',
        check = function(arguments)
          arguments.target = 'different'
        end,
        run = function()
          executed = true
        end,
      }),
    })
    local tools, scheduler = manager_result.manager, manager_result.scheduler
    local approved = { target = 'approved' }
    local validated = tools:validate(call('probe', '{}'), { approved_arguments = approved })
    local returns = execute(tools, validated, scheduler).blocks

    eq('denied', returns[1].outcome)
    eq({ target = 'approved' }, approved)
    assert.is_false(executed)
  end)

  it('answers an unknown tool with a retry that lists the available tools', function()
    local tools =
      build_manager({ Tool({ name = 'b', run = function() end }), Tool({ name = 'a', run = function() end }) }).manager
    local validated = tools:validate(call('ghost', '{}'))
    local block = validated.failure

    eq('Unknown tool name: \'ghost\'. Available tools: \'a\', \'b\'', block.content)
    eq('unknown_tool', block.retry.cause)
    eq(1, block.retry.attempt)
  end)

  it('names an agent without tools', function()
    local tools = build_manager({}).manager

    eq('Unknown tool name: \'x\'. No tools available.', tools:validate(call('x', '{}')).failure.content)
  end)

  it('turns malformed arguments into a validation retry', function()
    local tools = build_manager({ Tool({ name = 't', run = function() end }) }).manager
    local block = tools:validate(call('t', '{"a": 1, "b')).failure

    eq('validation_error', block.retry.cause)
    eq('json_invalid', block.content[1].type)
  end)

  it('ends the run once the retry budget is spent, and counts a step later', function()
    local tools = build_manager({ Tool({ name = 't', run = function() end }) }, { retries = 1 }).manager

    tools:validate(call('t', 'nope'))

    local ok = pcall(tools.validate, tools, call('t', 'nope', 'c2'))

    eq(true, ok)

    tools:advance_tool_retry_state()

    local failed, raised = pcall(tools.validate, tools, call('t', 'nope', 'c3'))

    eq(false, failed)
    eq('Tool \'t\' exceeded max retries count of 1.', raised.message)
  end)

  it('resets the retries of a tool that succeeded', function()
    local flaky = Tool({
      name = 't',
      run = function()
        return 1
      end,
    })
    local manager_result = build_manager({ flaky })
    local tools, scheduler = manager_result.manager, manager_result.scheduler

    tools:validate(call('t', 'nope'))
    tools:advance_tool_retry_state()
    execute(tools, tools:validate(call('t', '{}')), scheduler)
    tools:advance_tool_retry_state()

    local block = tools:validate(call('t', 'nope')).failure

    eq(1, block.retry.attempt)
  end)

  it('returns the value, metadata and user content of a tool', function()
    local tool = Tool({
      name = 't',
      run = function()
        return ToolReturn({ value = 5, content = 'more', metadata = { k = 1 } })
      end,
    })
    local manager_result = build_manager({ tool })
    local tools, scheduler = manager_result.manager, manager_result.scheduler
    local execution = execute(tools, tools:validate(call('t', '{}')), scheduler)
    local parts, user = execution.blocks, execution.prompt

    eq(5, parts[1].content)
    eq({ k = 1 }, parts[1].metadata)
    eq('more', user.content)
    eq(1, tools.usage.tool_calls)
  end)

  it('maps retry and failure signals to outcomes', function()
    local tool = Tool({
      name = 't',
      run = function(args)
        if args.fail then errors.raise('ToolFailed', 'broke') end

        errors.raise('RetryRequested', 'again')
      end,
    })
    local manager_result = build_manager({ tool })
    local tools, scheduler = manager_result.manager, manager_result.scheduler
    local failed = execute(tools, tools:validate(call('t', '{"fail":true}')), scheduler).blocks
    local retried = execute(tools, tools:validate(call('t', '{}')), scheduler).blocks

    eq('failed', failed[1].outcome)
    eq('retried', retried[1].outcome)
    eq('model_retry', retried[1].retry.cause)
  end)

  it('turns a timeout into a retry', function()
    local sleeper = Tool({
      name = 't',
      timeout = 0.5,
      run = function()
        tools_scheduler:sleep(2)
      end,
    })
    local manager_result = build_manager({ sleeper })
    local tools, scheduler = manager_result.manager, manager_result.scheduler

    tools_scheduler = scheduler

    local parts = execute(tools, tools:validate(call('t', '{}')), scheduler).blocks

    eq('Timed out after 0.5 seconds.', parts[1].content)
    eq(0, tools.usage.tool_calls)
  end)

  it('lets an unexpected error escape as a raised tool error', function()
    local manager_result = build_manager({
      Tool({
        name = 't',
        run = function()
          error('kaput', 0)
        end,
      }),
    })
    local tools, scheduler = manager_result.manager, manager_result.scheduler
    local task = async.run(function()
      local ok, err = pcall(tools.call, tools, tools:validate(call('t', '{}')))
      if not ok then return nil, err end
      return true
    end)

    scheduler:drive(task)

    local _, ok, err = task:pwait(0)

    eq(nil, ok)
    eq('ToolRaised', err.kind)
    eq('kaput', err.message)
  end)
end)
