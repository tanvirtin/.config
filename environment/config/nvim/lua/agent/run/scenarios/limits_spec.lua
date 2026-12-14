local env = require('agent.testing.env')
local testing = require('agent.testing')
local summary = require('agent.testing.summary')

local eq = assert.are.same

local function play(scenario, options)
  return summary.build_runs(testing.play(scenario, env.freeze()), options)
end

describe('Run limit scenarios:', function()
  describe('deferrable text output', function()
    it(
      'fails with LimitExceeded (Exceeded the input_tokens_limit of 40 (input_tokens=51).) when model gives call ap2, text x2; tools: t1 returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 input_tokens_limit 40; run 2 continues previous history; resolving deny; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { input_tokens_limit = 40 } },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the input_tokens_limit of 40 (input_tokens=51).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 2 (output_tokens=401).) when model gives call t1 + call dx + call ap2, text x2; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 output_tokens_limit 2; starting usage; run 2 continues previous history; resolving approve with args, result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
                usage = { input = 10, output = 1 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { output_tokens_limit = 2 },
            },
            {
              deferred_results = {
                approvals = { a1 = { approve = { override_args = { a = 5, b = 5 } } } },
                calls = { d1 = 'external answer' },
              },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=10,output_tokens=1}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=401).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 2 (output_tokens=406).) when model gives call ap2, text x2; tools: t1 returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 output_tokens_limit 2; starting usage; run 2 continues previous history; resolving deny; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { output_tokens_limit = 2 },
            },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=406).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 2 (output_tokens=6).) when model gives call ap, text; tools: t1 returns; ap asks approval then returns; output_tokens_limit 2',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { output_tokens_limit = 2 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=6).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the per_request_input_tokens_limit of 40 (request_input_to...) when model gives call ap3, text; tools: t1 returns; ap3 returns (checks args to ask approval); per_request_input_tokens_limit 40; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                usage = { input = 70, output = 4 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 70, output = 4 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { per_request_input_tokens_limit = 40 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=70,output_tokens=4}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            error = 'LimitExceeded: Exceeded the per_request_input_tokens_limit of 40 (request_input_tokens=70).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the per_request_input_tokens_limit of 40 (request_input_to...) when model gives call t1 + call dx + call ap2, text; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); per_request_input_tokens_limit 40',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
                usage = { input = 70, output = 4 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 70, output = 4 } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { per_request_input_tokens_limit = 40 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=70,output_tokens=4}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the per_request_input_tokens_limit of 40 (request_input_tokens=70).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the total_tokens_limit of 100 (total_tokens=124).) when model gives call t1 + call dx + call ap2, text x2; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 total_tokens_limit 100; starting usage; run 2 continues previous history; resolving deny, result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
                usage = { input = 10, output = 4 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { total_tokens_limit = 100 },
            },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = { d1 = 'external answer' } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=4}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            usage = { input_tokens = 40, output_tokens = 8, requests = 2, tool_calls = 2 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=4}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="denied" content="not allowed"',
              'response interrupted model_name="model-0" run_id="run-2" usage={input_tokens=57,output_tokens=19}',
              '  text content="resumed"',
            },
            error = 'LimitExceeded: Exceeded the total_tokens_limit of 100 (total_tokens=124).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the total_tokens_limit of 70 (total_tokens=106).) when model gives call ap, text x2; tools: t1 returns; ap asks approval then returns; graceful end, 2 runs; run 1 total_tokens_limit 70; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                usage = { input = 45, output = 1 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { total_tokens_limit = 70 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=1}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 45, output_tokens = 1, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=1}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="success" content="approved result"',
              'response interrupted model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            error = 'LimitExceeded: Exceeded the total_tokens_limit of 70 (total_tokens=106).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the total_tokens_limit of 70 (total_tokens=71).) when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 total_tokens_limit 70; run 2 continues previous history; resolving fail; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 70, output = 1 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { total_tokens_limit = 70 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { fail = 'external failed' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=70,output_tokens=1}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the total_tokens_limit of 70 (total_tokens=71).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the input_tokens_limit of 60 (input_t...) when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 input_tokens_limit 60; starting usage; run 2 continues previous history; resolving fail; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { input_tokens_limit = 60 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { fail = 'external failed' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the input_tokens_limit of 60 (input_tokens=500).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 1.) when model gives call ap3, text; tools: t1 returns; ap3 returns (checks args to ask approval); request_limit 1; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { request_limit = 1 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the request_limit of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 2.) when model gives call ap, text x2; tools: t1 returns; ap asks approval then returns; graceful end, 2 runs; run 1 request_limit 2; starting usage; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                usage = { input = 70, output = 1 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { request_limit = 2 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=1}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 100, output_tokens = 5, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=1}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="success" content="approved result"',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 2.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 2.) when model gives call ap3, text x2; tools: t1 returns; ap3 returns (checks args to ask approval); graceful end, 2 runs; run 1 request_limit 2; starting usage; run 2 continues previous history; resolving deny; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                usage = { input = 45, output = 1 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { request_limit = 2 },
            },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the request_limit of 2.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 2.) when model gives call dx, text x2; tools: t1 returns; dx defers external then returns; graceful end, 2 runs; run 1 request_limit 2; starting usage; run 2 continues previous history; resolving fail; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 70, output = 9 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { request_limit = 2 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { fail = 'external failed' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="failed" content="external failed"',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 2.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 2.) when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 request_limit 2; starting usage; run 2 continues previous history; resolving retry; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { request_limit = 2 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { retry = 'ask again' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="retried" content="ask again" retry={cause="model_retry"}',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 2.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the total_tokens_limit of 200 (total_...) when model gives call t1 + call dx + call ap2, text x2; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 total_tokens_limit 200; starting usage; run 2 continues previous history; resolving approve, retry; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { total_tokens_limit = 200 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = { d1 = { retry = 'ask again' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the total_tokens_limit of 200 (total_tokens=900).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 0 (tool_...) when model gives call ap, text; tools: t1 returns; ap asks approval then returns; tool_calls_limit 0; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { tool_calls_limit = 0 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=3).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 0 (tool_...) when model gives call dx, text; tools: t1 returns; dx defers external then returns; tool_calls_limit 0',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 10, output = 4 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 70, output = 4 } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=4}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=1).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 0 (tool_...) when model gives call t1 + call dx + call ap2, text; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); tool_calls_limit 0; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
                usage = { input = 10, output = 4 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 10, output = 9 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { tool_calls_limit = 0 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=4}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=3).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 1 (tool_...) when model gives call dx, text x2; tools: t1 returns; dx defers external then returns; graceful end, 2 runs; run 1 tool_calls_limit 1; starting usage; run 2 continues previous history; resolving result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { tool_calls_limit = 1 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = 'external answer' } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 1 (tool_calls=3).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 1 (tool_...) when model gives call t1 + call dx + call ap2, text x2; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 tool_calls_limit 1; starting usage; run 2 continues previous history; resolving approve, fail; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { tool_calls_limit = 1 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = { d1 = { fail = 'external failed' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 1 (tool_calls=4).',
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap, text; tools: t1 returns; ap asks approval then returns; per_request_input_tokens_limit 80',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                usage = { input = 10, output = 9 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 45, output = 1 } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { per_request_input_tokens_limit = 80 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 10, output_tokens = 9, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap2, text; tools: t1 returns; ap2 returns (needs approval); per_request_input_tokens_limit 40; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } },
                usage = { input = 10, output = 9 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 70, output = 4 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { per_request_input_tokens_limit = 40 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 40, output_tokens = 13, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap2, text; tools: t1 returns; ap2 returns (needs approval); tool_calls_limit 0; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { tool_calls_limit = 0 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 81, output_tokens = 10, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap3, text x2; tools: t1 returns; ap3 returns (checks args to ask approval); graceful end, 2 runs; run 1 starting usage; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = { input_tokens = 81, output_tokens = 10, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = {},
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap3, text x2; tools: t1 returns; ap3 returns (checks args to ask approval); graceful end, 2 runs; run 1 tool_calls_limit 1; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                usage = { input = 10, output = 9 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { tool_calls_limit = 1 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = { input_tokens = 10, output_tokens = 9, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = {},
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap3, text x2; tools: t1 returns; ap3 returns then fails (checks args to ask approval); exhaustive end, 2 runs; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' }, { fail = 'f' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                usage = { input = 70, output = 1 },
              },
              { blocks = { { text = 'A, B: "c"' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go' },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=1}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = { input_tokens = 70, output_tokens = 1, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=1}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = {},
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call ap3, text; tools: t1 returns; ap3 returns (checks args to ask approval); total_tokens_limit 200',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              args_check = { approval = { why = 'needs review' } },
              calls = { { ['return'] = 'validated result' } },
              name = 'ap3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { total_tokens_limit = 200 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = { input_tokens = 51, output_tokens = 6, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call dx, text; tools: t1 returns; dx defers external then returns; per_request_input_tokens_limit 52; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { per_request_input_tokens_limit = 52 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 81, output_tokens = 10, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call dx, text; tools: t1 returns; dx defers external then returns; request_limit 1',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 70, output = 1 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 45, output = 1 } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=1}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 70, output_tokens = 1, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'pauses for deferred tools when model gives call dx, text; tools: t1 returns; dx defers question then returns; per_request_input_tokens_limit 52',
      function()
        local runs = play({
          agent = { output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 45, output = 9 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 70, output = 9 } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { per_request_input_tokens_limit = 52 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 45, output_tokens = 9, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call ap, text x2; tools: t1 returns; ap asks approval then returns; graceful end, 2 runs; run 1 input_tokens_limit 120; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { input_tokens_limit = 120 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 51, output_tokens = 6, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="success" content="approved result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call ap, text x2; tools: t1 returns; ap asks approval then returns; graceful end, 2 runs; run 1 starting usage; run 2 continues previous history; resolving deny; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 } },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 81, output_tokens = 10, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="denied" content="not allowed"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call ap, text x2; tools: t1 returns; ap asks approval then returns; graceful end, 2 runs; run 1 tool_calls_limit 1; run 2 continues previous history; resolving approve with args; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { approval = { why = 'risky' } }, { ['return'] = 'approved result' } },
              name = 'ap',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                usage = { input = 70, output = 9 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { tool_calls_limit = 1 } },
            {
              deferred_results = {
                approvals = { a1 = { approve = { override_args = { a = 5, b = 5 } } } },
                calls = vim.empty_dict(),
              },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=9}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 70, output_tokens = 9, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=9}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="success" content="approved result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call ap2, text x2; tools: t1 returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 request_limit 2; run 2 continues previous history; resolving approve; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { request_limit = 2 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 51, output_tokens = 6, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call ap2, text x2; tools: t1 returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 starting usage; run 2 continues previous history; resolving approve with args; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } },
                usage = { input = 10, output = 4 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 } },
            {
              deferred_results = {
                approvals = { a1 = { approve = { override_args = { a = 5, b = 5 } } } },
                calls = vim.empty_dict(),
              },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=4}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 510, output_tokens = 404, requests = 4, tool_calls = 2 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=4}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call ap2, text x2; tools: t1 returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 total_tokens_limit 200; starting usage; run 2 continues previous history; resolving approve with args; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } },
                usage = { input = 70, output = 4 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { total_tokens_limit = 200 },
            },
            {
              deferred_results = {
                approvals = { a1 = { approve = { override_args = { a = 5, b = 5 } } } },
                calls = vim.empty_dict(),
              },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=4}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 100, output_tokens = 8, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=4}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns x2; dx defers external then returns; exhaustive end, 2 runs; run 1 tool_calls_limit 41; run 2 continues previous history; resolving retry; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { deferred = true, mode = 'text' } },
          tools = {
            {
              calls = { { ['return'] = 'normal ok' }, { ['return'] = 1 } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } } },
              { blocks = { { text = 'x y z' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { tool_calls_limit = 41 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { retry = 'ask again' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { requests = 1, tool_calls = 0 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="retried" content="ask again" retry={cause="model_retry"}',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=56,output_tokens=9}',
              '  text content="x y z"',
            },
            output = '{kind="text",value="x y z"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns; dx defers external then returns; graceful end, 2 runs; run 1 starting usage; run 2 continues previous history; resolving fail; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 10, output = 9 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { fail = 'external failed' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="failed" content="external failed"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=56,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns; dx defers external then returns; graceful end, 2 runs; run 1 total_tokens_limit 200; run 2 continues previous history; resolving result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external', metadata = { job = 7 } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 45, output = 9 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { total_tokens_limit = 200 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = 'external answer' } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 45, output_tokens = 9, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 input_tokens_limit 120; starting usage; run 2 continues previous history; resolving result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 10, output = 1 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { input_tokens_limit = 120 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = 'external answer' } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=1}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 40, output_tokens = 5, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=1}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 output_tokens_limit 20; run 2 continues previous history; resolving result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } } },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { output_tokens_limit = 20 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = 'external answer' } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 51, output_tokens = 6, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=53,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 53, output_tokens = 7, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 starting usage; run 2 continues previous history; resolving retry; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 70, output = 4 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { retry = 'ask again' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=4}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { requests = 4, tool_calls = 2 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=4}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="retried" content="ask again" retry={cause="model_retry"}',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=56,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call dx, text x2; tools: t1 returns; dx defers question then returns; graceful end, 2 runs; run 1 tool_calls_limit 1; run 2 continues previous history; resolving retry; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'question', metadata = { q = 'which?' } } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                usage = { input = 45, output = 9 },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { tool_calls_limit = 1 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { retry = 'ask again' } } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { requests = 1, tool_calls = 0 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=45,output_tokens=9}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="retried" content="ask again" retry={cause="model_retry"}',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=56,output_tokens=7}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call dx + call ap2, text x2; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 request_limit 2; run 2 continues previous history; resolving approve with args, result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go', usage_limits = { request_limit = 2 } },
            {
              deferred_results = {
                approvals = { a1 = { approve = { override_args = { a = 5, b = 5 } } } },
                calls = { d1 = 'external answer' },
              },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            usage = { input_tokens = 51, output_tokens = 18, requests = 1, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=57,output_tokens=19}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 57, output_tokens = 19, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call dx + call ap2, text x2; tools: t1 returns; dx defers external then returns; ap2 returns (needs approval); graceful end, 2 runs; run 2 continues previous history; resolving approve, result; no prompt',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { deferred = true, mode = 'text' } },
          tools = {
            { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } },
            {
              calls = { { defer = { kind = 'external' } }, { ['return'] = 'done' } },
              name = 'dx',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 'flagged result' } },
              name = 'ap2',
              requires_approval = true,
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } },
                },
              },
              { blocks = { { text = 'resumed' } } },
              { blocks = { { text = 'resumed again' } } },
            },
          },
          runs = {
            { prompt = 'go' },
            {
              deferred_results = { approvals = { a1 = true }, calls = { d1 = 'external answer' } },
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            usage = { input_tokens = 51, output_tokens = 18, requests = 1, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=57,output_tokens=19}',
              '  text content="resumed"',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 57, output_tokens = 19, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('text output', function()
    it(
      'fails with LimitExceeded (Exceeded the input_tokens_limit of 120 (input_tokens=138).) when model gives 3 t1 calls, text; tools: t1 returns; input_tokens_limit 120; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
                },
              },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { input_tokens_limit = 120 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok"',
              'response interrupted model_name="model-0" usage={input_tokens=57,output_tokens=19}',
              '  text content="finished"',
            },
            error = 'LimitExceeded: Exceeded the input_tokens_limit of 120 (input_tokens=138).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 20 (output_tokens=409).) when model gives text x2; tools: t1 returns; output_tokens_limit 20; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              { blocks = { { text = 'no tools needed' } }, usage = { input = 70, output = 9 } },
              { blocks = { { text = 'finished' } }, usage = { input = 10, output = 1 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { output_tokens_limit = 20 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=70,output_tokens=9}',
              '  text content="no tools needed"',
            },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 20 (output_tokens=409).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 5 (output_tokens=18).) when model gives 3 t1 calls, text; tools: t1 returns; output_tokens_limit 5',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
                },
              },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { output_tokens_limit = 5 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
            },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 5 (output_tokens=18).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the per_request_input_tokens_limit of 52 (request_input_to...) when model gives 3 t1 calls, text; tools: t1 returns; per_request_input_tokens_limit 52; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
                },
              },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { per_request_input_tokens_limit = 52 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok"',
              'response interrupted model_name="model-0" usage={input_tokens=57,output_tokens=19}',
              '  text content="finished"',
            },
            error = 'LimitExceeded: Exceeded the per_request_input_tokens_limit of 52 (request_input_tokens=57).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the total_tokens_limit of 100 (total_tokens=117).) when model gives call t1, text; tools: t1 returns; total_tokens_limit 100',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } } } },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { total_tokens_limit = 100 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'response interrupted model_name="model-0" usage={input_tokens=53,output_tokens=7}',
              '  text content="finished"',
            },
            error = 'LimitExceeded: Exceeded the total_tokens_limit of 100 (total_tokens=117).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the input_tokens_limit of 60 (input_t...) when model gives text x2; tools: t1 returns; input_tokens_limit 60; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              { blocks = { { text = 'no tools needed' } }, usage = { input = 45, output = 4 } },
              { blocks = { { text = 'finished' } }, usage = { input = 10, output = 1 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { input_tokens_limit = 60 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the input_tokens_limit of 60 (input_tokens=500).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 1.) when model gives 3 t1 calls, text; tools: t1 returns; request_limit 1; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
                },
              },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { request_limit = 1 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the request_limit of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the total_tokens_limit of 70 (total_t...) when model gives text x2; tools: t1 returns; total_tokens_limit 70; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              { blocks = { { text = 'no tools needed' } }, usage = { input = 45, output = 1 } },
              { blocks = { { text = 'finished' } }, usage = { input = 45, output = 1 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { total_tokens_limit = 70 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            error = 'LimitExceeded: The next request would exceed the total_tokens_limit of 70 (total_tokens=900).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 0 (tool_...) when model gives 3 t1 calls, text; tools: t1 returns; tool_calls_limit 0',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
                },
              },
              { blocks = { { text = 'finished' } } },
            },
          },
          runs = { { prompt = 'go', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=3).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 1 (tool_...) when model gives 3 t1 calls, text; tools: t1 returns; tool_calls_limit 1; starting usage',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
                },
                usage = { input = 10, output = 9 },
              },
              { blocks = { { text = 'finished' } }, usage = { input = 70, output = 1 } },
            },
          },
          runs = {
            {
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { tool_calls_limit = 1 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 1 (tool_calls=4).',
          },
        }, runs)
      end
    )

    it('returns text when model gives 3 t1 calls, text; tools: t1 returns', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = {
          turns = {
            {
              blocks = {
                { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } },
                { tool_call = { args = { a = 1, b = 2 }, id = 'n2', name = 't1' } },
                { tool_call = { args = { a = 1, b = 2 }, id = 'n3', name = 't1' } },
              },
            },
            { blocks = { { text = 'finished' } } },
          },
        },
        runs = { { prompt = 'go' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=51,output_tokens=18}',
            '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
            '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
            '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
            'request complete',
            '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            '  tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok"',
            '  tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok"',
            'response complete model_name="model-0" usage={input_tokens=57,output_tokens=19}',
            '  text content="finished"',
          },
          output = '{kind="text",value="finished"}',
          usage = { input_tokens = 108, output_tokens = 37, requests = 2, tool_calls = 3 },
        },
      }, runs)
    end)

    it('returns text when model gives text x2; tools: t1 returns', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = { turns = { { blocks = { { text = 'no tools needed' } } }, { blocks = { { text = 'finished' } } } } },
        runs = { { prompt = 'go' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=51,output_tokens=3}',
            '  text content="no tools needed"',
          },
          output = '{kind="text",value="no tools needed"}',
          usage = { input_tokens = 51, output_tokens = 3, requests = 1 },
        },
      }, runs)
    end)

    it('returns text when model gives text x2; tools: t1 returns; per_request_input_tokens_limit 52', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = { turns = { { blocks = { { text = 'no tools needed' } } }, { blocks = { { text = 'finished' } } } } },
        runs = { { prompt = 'go', usage_limits = { per_request_input_tokens_limit = 52 } } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=51,output_tokens=3}',
            '  text content="no tools needed"',
          },
          output = '{kind="text",value="no tools needed"}',
          usage = { input_tokens = 51, output_tokens = 3, requests = 1 },
        },
      }, runs)
    end)

    it('returns text when model gives text x2; tools: t1 returns; request_limit 1', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = {
          turns = {
            { blocks = { { text = 'no tools needed' } }, usage = { input = 10, output = 9 } },
            { blocks = { { text = 'finished' } }, usage = { input = 70, output = 1 } },
          },
        },
        runs = { { prompt = 'go', usage_limits = { request_limit = 1 } } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=10,output_tokens=9}',
            '  text content="no tools needed"',
          },
          output = '{kind="text",value="no tools needed"}',
          usage = { input_tokens = 10, output_tokens = 9, requests = 1 },
        },
      }, runs)
    end)

    it('returns text when model gives text x2; tools: t1 returns; request_limit 2; starting usage', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = {
          turns = {
            { blocks = { { text = 'no tools needed' } }, usage = { input = 45, output = 4 } },
            { blocks = { { text = 'finished' } }, usage = { input = 70, output = 4 } },
          },
        },
        runs = {
          {
            prompt = 'go',
            usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
            usage_limits = { request_limit = 2 },
          },
        },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=45,output_tokens=4}',
            '  text content="no tools needed"',
          },
          output = '{kind="text",value="no tools needed"}',
          usage = { input_tokens = 75, output_tokens = 8, requests = 2, tool_calls = 1 },
        },
      }, runs)
    end)
  end)
end)
