local env = require('agent.testing.env')
local testing = require('agent.testing')
local summary = require('agent.testing.summary')

local eq = assert.are.same

local function play(scenario, options)
  return summary.build_runs(testing.play(scenario, env.freeze()), options)
end

describe('Run stream scenarios:', function()
  describe('deferrable text output', function()
    it(
      'fails with LimitExceeded (Exceeded the input_tokens_limit of 40 (input_tokens=50).) when model gives call ap2, text x2; tools: t1 returns; ap2 returns (needs approval); graceful end, 2 runs; run 1 input_tokens_limit 40; run 2 continues previous history; resolving deny; no prompt',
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
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 8 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 8 } } },
            },
          },
          runs = {
            { entry = 'stream', prompt = 'go', usage_limits = { input_tokens_limit = 40 } },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = vim.empty_dict() },
              entry = 'stream',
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
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\""',
            },
            events = {},
            error = 'LimitExceeded: Exceeded the input_tokens_limit of 40 (input_tokens=50).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 2 (output_tokens=4).) when model gives call ap, text; tools: t1 returns; ap asks approval then returns; output_tokens_limit 2',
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
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'go', usage_limits = { output_tokens_limit = 2 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b"',
            },
            events = {},
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=4).',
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                stream = { split = { 2, 11 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 2, 11 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'go', usage_limits = { output_tokens_limit = 2 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":"',
            },
            events = { 'block_start index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"">' },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=6).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 5 (output_tokens=7).) when model gives call ap3, text x2; tools: t1 returns; ap3 returns (checks args to ask approval); graceful end, 2 runs; run 1 output_tokens_limit 5; starting usage; run 2 continues previous history; resolving approve; no prompt',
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
                stream = { split = { 4 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 4 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 4 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { output_tokens_limit = 5 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              entry = 'stream',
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
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\""',
            },
            events = {},
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 5 (output_tokens=7).',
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                stream = { split = { 3, 6, 9 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 3, 6, 9 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 3, 6, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { input_tokens_limit = 60 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { fail = 'external failed' } } },
              entry = 'stream',
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            events = {},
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
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                stream = { split = { 8, 13 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 8, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { request_limit = 1 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            events = {},
            error = 'LimitExceeded: The next request would exceed the request_limit of 1.',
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                stream = { split = { 8, 13 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 8, 13 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 8, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
              usage_limits = { request_limit = 2 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = { retry = 'ask again' } } },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"">',
              'block_delta index=0 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="d1"}',
              'block_end index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 80, output_tokens = 10, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="retried" content="ask again" retry={cause="model_retry"}',
            },
            events = {
              'function_tool_call block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="dx" tool_call_id="d1" outcome="retried" content="ask again" retry={cause="model_retry"}>',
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
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 9, 10 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { total_tokens_limit = 200 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = { d1 = { retry = 'ask again' } } },
              entry = 'stream',
              history = 'previous',
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            events = {},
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                stream = { split = { 4 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 4 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 4 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { tool_calls_limit = 1 },
            },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = 'external answer' } },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\"">',
              'block_delta index=0 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="d1"}',
              'block_end index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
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
                stream = { split = { 1, 7, 8 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 1, 7, 8 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 1, 7, 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { tool_calls_limit = 1 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = { d1 = { fail = 'external failed' } } },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{">',
              'block_delta index=0 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="dx" tool_call_id="d1" args="{">',
              'block_delta index=1 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="d1"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ap2" tool_call_id="a1" args="{">',
              'final_result',
              'block_delta index=2 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=3',
              'block_end index=2 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 1 (tool_calls=4).',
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } },
                stream = { split = { 5, 11 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 5, 11 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":">',
              'final_result',
              'block_delta index=0 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],validated_args={a1={a=1,b=2}}}',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 80, output_tokens = 11, requests = 2, tool_calls = 1 },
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
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                stream = { split = { 5, 6 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 5, 6 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 5, 6 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
            },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="99,\\"b\\":1}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = { input_tokens = 80, output_tokens = 11, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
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
              {
                blocks = { { tool_call = { args = { a = 99, b = 1 }, id = 'a1', name = 'ap3' } } },
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'go', usage_limits = { total_tokens_limit = 200 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="99,\\"b\\":1}",block_delta_kind="tool_call",tool_call_id="a1"}',
              'block_end index=0 block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap3" tool_call_id="a1" args="{\\"a\\":99,\\"b\\":1}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            },
            output = '{approvals=[{args="{\\"a\\":99,\\"b\\":1}",block_kind="tool-call",tool_call_id="a1",tool_name="ap3"}],kind="deferred",metadata={a1={why="needs review"}},validated_args={a1={a=99,b=1}}}',
            usage = { input_tokens = 50, output_tokens = 6, requests = 1 },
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,">',
              'block_delta index=0 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="d1"}',
              'block_end index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",metadata={d1={job=7}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 80, output_tokens = 11, requests = 2, tool_calls = 1 },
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                stream = { split = { 4, 11, 13 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 4, 11, 13 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 4, 11, 13 } } },
            },
          },
          runs = {
            { entry = 'stream', prompt = 'go', usage_limits = { input_tokens_limit = 120 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\"">',
              'block_delta index=0 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 50, output_tokens = 8, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="success" content="approved result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=50,output_tokens=2}',
              '  text content="resumed"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="ap" tool_call_id="a1" outcome="success" content="approved result">',
              'block_start index=0 block=<text content="resu">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="med"}',
              'block_end index=0 block=<text content="resumed">',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 50, output_tokens = 2, requests = 1, tool_calls = 1 },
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap' } } },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 10 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 30, output_tokens = 4, requests = 1, tool_calls = 1 },
            },
            {
              deferred_results = { approvals = { a1 = { deny = 'not allowed' } }, calls = vim.empty_dict() },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="a1"}',
              'block_end index=0 block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap"}],kind="deferred",metadata={a1={why="risky"}},validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 80, output_tokens = 11, requests = 2, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap" tool_call_id="a1" outcome="denied" content="not allowed"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=50,output_tokens=1}',
              '  text content="resumed"',
            },
            events = {
              'function_tool_call block=<tool-call tool_name="ap" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="ap" tool_call_id="a1" outcome="denied" content="not allowed">',
              'block_start index=0 block=<text content="resumed">',
              'final_result',
              'block_end index=0 block=<text content="resumed">',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 50, output_tokens = 1, requests = 1 },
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'a1', name = 'ap2' } } },
                stream = { split = { 10, 12 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 10, 12 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 10, 12 } } },
            },
          },
          runs = {
            { entry = 'stream', prompt = 'go', usage_limits = { request_limit = 2 } },
            {
              deferred_results = { approvals = { a1 = true }, calls = vim.empty_dict() },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\"">',
              'final_result',
              'block_delta index=0 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],validated_args={a1={a=1,b=2}}}',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],kind="deferred",validated_args={a1={a=1,b=2}}}',
            usage = { input_tokens = 50, output_tokens = 8, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=50,output_tokens=1}',
              '  text content="resumed"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result">',
              'block_start index=0 block=<text content="resumed">',
              'final_result',
              'block_end index=0 block=<text content="resumed">',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 50, output_tokens = 1, requests = 1, tool_calls = 1 },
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
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'd1', name = 'dx' } } },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 2 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            { entry = 'stream', prompt = 'go', usage_limits = { output_tokens_limit = 20 } },
            {
              deferred_results = { approvals = vim.empty_dict(), calls = { d1 = 'external answer' } },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="d1"}',
              'block_end index=0 block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            },
            output = '{calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",kinds={d1="question"},metadata={d1={q="which?"}},validated_args={d1={a=1,b=2}}}',
            usage = { input_tokens = 50, output_tokens = 6, requests = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=50,output_tokens=2}',
              '  text content="resumed"',
            },
            events = {
              'function_tool_call block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer">',
              'block_start index=0 block=<text content="re">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="sumed"}',
              'block_end index=0 block=<text content="resumed">',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 50, output_tokens = 2, requests = 1 },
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
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 9, 10 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            { entry = 'stream', prompt = 'go', usage_limits = { request_limit = 2 } },
            {
              deferred_results = {
                approvals = { a1 = { approve = { override_args = { a = 5, b = 5 } } } },
                calls = { d1 = 'external answer' },
              },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="n1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="d1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b">',
              'final_result',
              'block_delta index=2 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="a1"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            usage = { input_tokens = 50, output_tokens = 24, requests = 1, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=50,output_tokens=1}',
              '  text content="resumed"',
            },
            events = {
              'function_tool_call block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer">',
              'function_tool_result block=<tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result">',
              'block_start index=0 block=<text content="resumed">',
              'final_result',
              'block_end index=0 block=<text content="resumed">',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 50, output_tokens = 1, requests = 1, tool_calls = 1 },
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
                stream = { split = { 4 } },
              },
              { blocks = { { text = 'resumed' } }, stream = { split = { 4 } } },
              { blocks = { { text = 'resumed again' } }, stream = { split = { 4 } } },
            },
          },
          runs = {
            { entry = 'stream', prompt = 'go' },
            {
              deferred_results = { approvals = { a1 = true }, calls = { d1 = 'external answer' } },
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\"">',
              'block_delta index=0 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\"">',
              'block_delta index=1 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="d1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\"">',
              'final_result',
              'block_delta index=2 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="a1"}',
              'block_end index=2 block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'deferred_tool_requests requests={approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            },
            output = '{approvals=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="a1",tool_name="ap2"}],calls=[{args="{\\"a\\":1,\\"b\\":2}",block_kind="tool-call",tool_call_id="d1",tool_name="dx"}],kind="deferred",validated_args={a1={a=1,b=2},d1={a=1,b=2}}}',
            usage = { input_tokens = 50, output_tokens = 21, requests = 1, tool_calls = 1 },
          },
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete metadata={__agent__={deferred_pause=true}}',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'request complete run_id="run-2"',
              '  tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer"',
              '  tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result"',
              'response complete model_name="model-0" run_id="run-2" usage={input_tokens=50,output_tokens=2}',
              '  text content="resumed"',
            },
            events = {
              'function_tool_call block=<tool-call tool_name="dx" tool_call_id="d1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="ap2" tool_call_id="a1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="dx" tool_call_id="d1" outcome="success" content="external answer">',
              'function_tool_result block=<tool-return tool_name="ap2" tool_call_id="a1" outcome="success" content="flagged result">',
              'block_start index=0 block=<text content="resu">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="med"}',
              'block_end index=0 block=<text content="resumed">',
            },
            output = '{kind="text",value="resumed"}',
            usage = { input_tokens = 50, output_tokens = 2, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('function output', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives output final_result x3; tools: f1 retries then returns; graceful end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'function' },
            retries = { output = 0, tools = 1 },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives output final_result x3; tools: f1 returns x2; exhaustive end, retries output=0,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'function' },
            retries = { output = 0, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 6 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="one\\"}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives output final_result x3; tools: f1 returns x2; early end, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'function' },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="unlucky number" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="unlucky number" retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives text x3; tools: f1 retries then returns; exhaustive end',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { allows_none = false, mode = 'function' } },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'just words' } }, stream = { split = { 5 } } },
              { blocks = { { text = 'just words' } }, stream = { split = { 5 } } },
              { blocks = { { text = 'just words' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="just words"',
              'request complete',
              '  retry-feedback content="Please include your response in a tool call." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="just words"',
            },
            events = {
              'block_start index=0 block=<text content="just ">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="words"}',
              'block_end index=0 block=<text content="just words">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please include your response in a tool call.",retry={attempt=1,cause="no_output",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=2} |  text content="just words">',
              'block_start index=0 block=<text content="just ">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="words"}',
              'block_end index=0 block=<text content="just words">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please include your response in a tool call.",retry={cause="no_output"},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=2} |  text content="just words">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives output final_result x3; tools: f1 retries then returns; early end, retries output=2,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'function' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 2 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 2 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 2 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_delta index=0 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1b"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_delta index=0 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1b"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives output final_result x3; tools: f1 returns x2; exhaustive end, retries output=2,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'function' },
            retries = { output = 2, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="unlucky number" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="retried" content="unlucky number" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="unlucky number" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="retried" content="unlucky number" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives output final_result + call f1 x3; tools: f1 returns x2; graceful end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'function' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 12 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="success" content="Final result processed."',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2">',
              'block_delta index=1 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="f1"}',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2">',
              'block_delta index=1 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="f1b"}',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="success" content="Final result processed.">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok">',
            },
            output = '{kind="text",value="got 1"}',
            usage = { input_tokens = 100, output_tokens = 18, requests = 2, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + output final_result x3; tools: f1 retries then returns; exhaustive end, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'function' },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="success" content="Final result processed."',
            },
            events = {
              'block_start index=0 block=<text content="here it is">',
              'block_end index=0 next_block_kind="tool-call" block=<text content="here it is">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<text content="here it is">',
              'block_end index=0 next_block_kind="tool-call" block=<text content="here it is">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1b"',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="success" content="Final result processed.">',
            },
            output = '{kind="text",value="got 1"}',
            usage = { input_tokens = 100, output_tokens = 12, requests = 2 },
          },
        }, runs)
      end
    )
  end)

  describe('native output', function()
    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 50.) when model gives text + call f1 x3; tools: f1 returns x2; graceful end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'native' },
            retries = { output = 0, tools = 1 },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { text = '{"x":1}' }, { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } } },
                stream = { split = { 3, 7, 10 } },
              },
              {
                blocks = {
                  { text = '{"x":1}' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 3, 7, 10 } },
              },
              {
                blocks = {
                  { text = '{"x":1}' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 3, 7, 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              '(previous 5 lines x49)',
            },
            events = {
              'block_start index=0 block=<text content="{\\"x">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="\\":1}"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=3',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'block_start index=0 block=<text content="{\\"x">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="\\":1}"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1b"} chunks=3',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok">',
              '(previous 9 lines x49)',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 50.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives text x3; tools: f1 returns x2; graceful end, retries output=0,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'native' },
            retries = { output = 0, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{}' } }, stream = { split = { 13 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 13 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="{}"',
            },
            events = {
              'block_start index=0 block=<text content="{}">',
              'final_result',
              'block_end index=0 block=<text content="{}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{loc=["x"],msg="Field required",type="missing"}],retry={cause="validation_error"},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=1} |  text content="{}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives text x3; tools: f1 retries then returns; exhaustive end, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'native' },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'no json here' } }, stream = { split = { 13 } } },
              { blocks = { { text = 'no json here' } }, stream = { split = { 13 } } },
              { blocks = { { text = 'no json here' } }, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="no json here"',
              'request complete',
              '  retry-feedback content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="no json here"',
            },
            events = {
              'block_start index=0 block=<text content="no json here">',
              'final_result',
              'block_end index=0 block=<text content="no json here">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}],retry={attempt=1,cause="validation_error",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="no json here">',
              'block_start index=0 block=<text content="no json here">',
              'final_result',
              'block_end index=0 block=<text content="no json here">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}],retry={cause="validation_error"},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="no json here">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives text x3; tools: f1 retries then returns; graceful end, retries output=0,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'native' },
            retries = { output = 0, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 10 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 10 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            events = {
              'block_start index=0 block=<text content="{\\"x\\":1}">',
              'final_result',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 3, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('optional function output', function()
    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives 2 output final_results, output final_result x2; tools: f1 returns x2; graceful end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'function' },
            retries = { output = 0, tools = 1 },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2', name = 'final_result' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 2 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 2 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"">',
              'block_delta index=0 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"">',
              'block_delta index=1 delta={args_delta="x\\":2}",block_delta_kind="tool_call",tool_call_id="o2"}',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"">',
              'block_delta index=0 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives call f1 + output final_result, output final_result x2; tools: f1 returns x2; graceful end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'function' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 5, 8 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 5, 8 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 5, 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=11}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":">',
              'block_delta index=1 delta={args_delta="1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":">',
              'block_delta index=0 delta={args_delta="1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives output final_result x3; tools: f1 retries then returns; early end, retries output=0,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'function' },
            retries = { output = 0, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives output final_result x3; tools: f1 retries then returns; exhaustive end, retries output=2,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'function' },
            retries = { output = 2, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'final_result' } } },
                stream = { split = { 4, 7 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 4, 7 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 4, 7 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{}">',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\"">',
              'block_delta index=0 delta={args_delta=":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives text + output final_result, output final_result x2; tools: f1 returns x2; graceful end, retries output=0,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'function' },
            retries = { output = 0, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 3, 7 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 3, 7 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 3, 7 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  text content="here it is"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="her">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="e it is"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="here it is">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x">',
              'block_delta index=1 delta={args_delta="\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x">',
              'block_delta index=0 delta={args_delta="\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )
  end)

  describe('optional image output', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives text x3; tools: f1 retries then returns; graceful end, retries output=0,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'image' },
            retries = { output = 0, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'no image' } }, stream = { split = { 9 } } },
              { blocks = { { text = 'no image' } }, stream = { split = { 9 } } },
              { blocks = { { text = 'no image' } }, stream = { split = { 9 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="no image"',
            },
            events = {
              'block_start index=0 block=<text content="no image">',
              'block_end index=0 block=<text content="no image">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please call a tool or return an image.",retry={cause="no_output"},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=2} |  text content="no image">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )
  end)

  describe('optional native output', function()
    it(
      'returns Answer when model gives text x3; tools: f1 returns x2; early end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'native' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{"x":"one"}' } }, stream = { split = { 5 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 5 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  text content="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  retry-feedback content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  text content="{\\"x\\":1}"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  text content="{\\"x\\":1}"',
            },
            events = {
              'block_start index=0 block=<text content="{\\"x\\":">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="\\"one\\"}"}',
              'block_end index=0 block=<text content="{\\"x\\":\\"one\\"}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}],retry={attempt=1,cause="validation_error",max_retries=2},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=6} |  text content="{\\"x\\":\\"one\\"}">',
              'block_start index=0 block=<text content="{\\"x\\":">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="1}"}',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="bad output",retry={attempt=2,cause="model_retry",max_retries=2},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=4} |  text content="{\\"x\\":1}">',
              'block_start index=0 block=<text content="{\\"x\\":">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="1}"}',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 150, output_tokens = 14, requests = 3 },
          },
        }, runs)
      end
    )
  end)

  describe('optional prompted output', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives text x3; tools: f1 returns x2; graceful end, retries output=0,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'prompted' },
            retries = { output = 0, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{}' } }, stream = { split = { 5, 6, 12 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 5, 6, 12 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 5, 6, 12 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="{}"',
            },
            events = {
              'block_start index=0 block=<text content="{}">',
              'final_result',
              'block_end index=0 block=<text content="{}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{loc=["x"],msg="Field required",type="missing"}],retry={cause="validation_error"},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=1} |  text content="{}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives text x3; tools: f1 retries then returns; exhaustive end',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { allows_none = true, mode = 'prompted' } },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{"x":"one"}' } }, stream = { split = { 1 } } },
              { blocks = { { text = '{"x":"one"}' } }, stream = { split = { 1 } } },
              { blocks = { { text = '{"x":"one"}' } }, stream = { split = { 1 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  text content="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  retry-feedback content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  text content="{\\"x\\":\\"one\\"}"',
            },
            events = {
              'block_start index=0 block=<text content="{">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="\\"x\\":\\"one\\"}"}',
              'block_end index=0 block=<text content="{\\"x\\":\\"one\\"}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}],retry={attempt=1,cause="validation_error",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=5} |  text content="{\\"x\\":\\"one\\"}">',
              'block_start index=0 block=<text content="{">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="\\"x\\":\\"one\\"}"}',
              'block_end index=0 block=<text content="{\\"x\\":\\"one\\"}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}],retry={cause="validation_error"},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=5} |  text content="{\\"x\\":\\"one\\"}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives text x3; tools: f1 returns x2; early end, retries output=2,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'prompted' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'no json here' } }, stream = { split = { 10 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 10 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  text content="no json here"',
              'request complete',
              '  retry-feedback content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            events = {
              'block_start index=0 block=<text content="no json he">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="re"}',
              'block_end index=0 block=<text content="no json here">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}],retry={attempt=1,cause="validation_error",max_retries=2},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=4} |  text content="no json here">',
              'block_start index=0 block=<text content="{\\"x\\":1}">',
              'final_result',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="bad output",retry={attempt=2,cause="model_retry",max_retries=2},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="{\\"x\\":1}">',
              'block_start index=0 block=<text content="{\\"x\\":1}">',
              'final_result',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="bad output",retry={cause="model_retry"},timestamp="2000-01-01T00:00:00Z"} run_step=3 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives text x3; tools: f1 returns x2; graceful end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'prompted' },
            retries = { output = 0, tools = 1 },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 6 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 6 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 6 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  text content="{\\"x\\":1}"',
            },
            events = {
              'block_start index=0 block=<text content="{\\"x\\":1">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="}"}',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 4, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('optional text output', function()
    it(
      'fails with AllModelsFailed (all models failed (2)) when model gives HTTP 503, text; fallback 1 gives HTTP 502; retries output=2,tools=1; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, retries = { output = 2, tools = 1 } },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'http', status = 503 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 7 } } },
            },
          },
          runs = { { entry = 'stream', history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="pending question" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'AllModelsFailed: all models failed (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 50.) when model gives text + call f1 x3; tools: f1 returns x2; exhaustive end, retries output=0,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'text' },
            retries = { output = 0, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 2, 6, 10 } },
              },
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 2, 6, 10 } },
              },
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 2, 6, 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=13}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=13}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              '(previous 5 lines x49)',
            },
            events = {
              'block_start index=0 block=<text content="pl">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ain answer"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="plain answer">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=3',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'block_start index=0 block=<text content="pl">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ain answer"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="plain answer">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1b"} chunks=3',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok">',
              '(previous 9 lines x49)',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 50.',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderConnection (connection lost) when model gives connection failure, text; retries output=0,tools=1; with 2 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, retries = { output = 0, tools = 1 } },
          tools = {},
          model = {
            turns = {
              { raise = { body = 'upstream failure', kind = 'connection', status = 429 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 2, 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
              prompt = 'Say, "hello": please.',
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderConnection: connection lost',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderRateLimit (rate limited) when model gives rate limit 429, text; retries output=0,tools=1, system prompt; with 4 history messages',
      function()
        local runs = play({
          agent = {
            output = { allows_none = true, mode = 'text' },
            retries = { output = 0, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            turns = {
              { raise = { body = 'upstream failure', kind = 'rate_limit', status = 429 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 5 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'earlier question' },
                { assistant_call = { args = { a = 1 }, id = 'h1', name = 'old' } },
                { tool_return = { content = 'old result', id = 'h1', name = 'old' } },
                { assistant = 'earlier answer' },
              },
              prompt = 'Say, "hello": please.',
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="old" tool_call_id="h1" args="{\\"a\\":1}"',
              'request complete conversation_id=null run_id=null timestamp=null',
              '  tool-return tool_name="old" tool_call_id="h1" outcome="success" content="old result"',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderRateLimit: rate limited',
          },
        }, runs)
      end
    )

    it(
      'returns no output when model gives empty reply, text; fallback 1 gives text; retries output=0,tools=1; with 4 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, retries = { output = 0, tools = 1 } },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } }, stream = { split = { 10 } } } } } },
            turns = {
              { blocks = {}, stream = { split = { 10 } } },
              { blocks = { { text = 'second try' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'earlier question' },
                { assistant_call = { args = { a = 1 }, id = 'h1', name = 'old' } },
                { tool_return = { content = 'old result', id = 'h1', name = 'old' } },
                { assistant = 'earlier answer' },
              },
              prompt = 'hi',
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="old" tool_call_id="h1" args="{\\"a\\":1}"',
              'request complete conversation_id=null run_id=null timestamp=null',
              '  tool-return tool_name="old" tool_call_id="h1" outcome="success" content="old result"',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="hi" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50}',
            },
            events = {},
            output = '{kind="none"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns no output when model gives empty reply, thinking; retries output=2,tools=1; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, retries = { output = 2, tools = 1 } },
          tools = {},
          model = {
            turns = {
              { blocks = {}, stream = { split = { 10 } } },
              { blocks = { { thinking = 'again thinking' } }, stream = { split = { 10 } } },
            },
          },
          runs = { { entry = 'stream', history = { { user = 'pending question' } }, prompt = vim.NIL } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50}',
            },
            events = {},
            output = '{kind="none"}',
            usage = { input_tokens = 50, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns no output when model gives thinking, empty reply; fallback 1 gives HTTP 502; retries output=2,tools=1, instructions, system prompt; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = true, mode = 'text' },
            retries = { output = 2, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { blocks = { { thinking = 'only thoughts' } }, stream = { split = { 13 } } },
              { blocks = {}, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  thinking content="only thoughts"',
            },
            events = {
              'block_start index=0 block=<thinking content="only thoughts">',
              'block_end index=0 block=<thinking content="only thoughts">',
            },
            output = '{kind="none"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives HTTP 500, text; fallback 1 gives text; instructions; with 4 history messages',
      function()
        local runs = play({
          agent = { instructions = 'Be brief.', output = { allows_none = true, mode = 'text' } },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } }, stream = { split = { 1, 13 } } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'http', status = 500 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 1, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'earlier question' },
                { assistant_call = { args = { a = 1 }, id = 'h1', name = 'old' } },
                { tool_return = { content = 'old result', id = 'h1', name = 'old' } },
                { assistant = 'earlier answer' },
              },
              prompt = 'hi',
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="old" tool_call_id="h1" args="{\\"a\\":1}"',
              'request complete conversation_id=null run_id=null timestamp=null',
              '  tool-return tool_name="old" tool_call_id="h1" outcome="success" content="old result"',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete instructions="Be brief."',
              '  prompt content="hi" source={source_kind="user"}',
              'response complete failed_attempts=[{duration="PT0S",error="ProviderHttpError: status_code: 500, model_name: model-0, body: upstream failure",kind="fallback",model_name="model-0",outcome="error",timestamp="2000-01-01T00:00:00Z"}] model_name="model-1" usage={input_tokens=50,output_tokens=3}',
              '  text content="from fallback"',
            },
            events = {
              'block_start index=0 block=<text content="f">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="rom fallback"}',
              'block_end index=0 block=<text content="from fallback">',
            },
            output = '{kind="text",value="from fallback"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives rate limit 503, text; fallback 1 gives text; system prompt; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, system_prompt = 'You are a test assistant.' },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } }, stream = { split = { 7 } } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'rate_limit', status = 503 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 7 } } },
            },
          },
          runs = { { entry = 'stream', history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete failed_attempts=[{duration="PT0S",error="ProviderRateLimit: rate limited",kind="fallback",model_name="model-0",outcome="error",timestamp="2000-01-01T00:00:00Z"}] model_name="model-1" usage={input_tokens=50,output_tokens=3}',
              '  text content="from fallback"',
            },
            events = {
              'block_start index=0 block=<text content="from fa">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="llback"}',
              'block_end index=0 block=<text content="from fallback">',
            },
            output = '{kind="text",value="from fallback"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text x2; fallback 1 gives HTTP 502; retries output=2,tools=1, system prompt; with 4 history messages',
      function()
        local runs = play({
          agent = {
            output = { allows_none = true, mode = 'text' },
            retries = { output = 2, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { blocks = { { text = 'hello world' } }, stream = { split = { 1 } } },
              { blocks = { { text = 'unused' } }, stream = { split = { 1 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'earlier question' },
                { assistant_call = { args = { a = 1 }, id = 'h1', name = 'old' } },
                { tool_return = { content = 'old result', id = 'h1', name = 'old' } },
                { assistant = 'earlier answer' },
              },
              prompt = 'hi',
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="old" tool_call_id="h1" args="{\\"a\\":1}"',
              'request complete conversation_id=null run_id=null timestamp=null',
              '  tool-return tool_name="old" tool_call_id="h1" outcome="success" content="old result"',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="hi" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="hello world"',
            },
            events = {
              'block_start index=0 block=<text content="h">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ello world"}',
              'block_end index=0 block=<text content="hello world">',
            },
            output = '{kind="text",value="hello world"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text x3; tools: f1 retries then returns; exhaustive end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'text' },
            retries = { output = 0, tools = 1 },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'plain answer' } }, stream = { split = { 4 } } },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 4 } } },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 4 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="plain answer"',
            },
            events = {
              'block_start index=0 block=<text content="plai">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="n answer"}',
              'block_end index=0 block=<text content="plain answer">',
            },
            output = '{kind="text",value="plain answer"}',
            usage = { input_tokens = 50, output_tokens = 3, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('optional tool or text output', function()
    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives 2 output final_results x3; tools: f1 returns x2; exhaustive end, retries output=2,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'tool_or_text' },
            retries = { output = 2, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2', name = 'final_result' } },
                },
                stream = { split = { 8 } },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
                stream = { split = { 8 } },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
                stream = { split = { 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2b" args="{\\"x\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o2b" args="{\\"x\\":2}">',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o2b" args="{\\"x\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives 2 output final_results, output final_result x2; tools: f1 returns x2; early end, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'tool_or_text' },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2', name = 'final_result' } },
                },
                stream = { split = { 8, 9, 12 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 9, 12 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 9, 12 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives output final_result x3; tools: f1 retries then returns; early end',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { allows_none = true, mode = 'tool_or_text' } },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'final_result' } } },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 9, 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{}">',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives output final_result x3; tools: f1 retries then returns; exhaustive end, retries output=0,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'tool_or_text' },
            retries = { output = 0, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":\\"one\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"">',
              'block_delta index=0 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":\\"one\\"">',
              'block_delta index=0 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="o1b"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":\\"one\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":\\"one\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives text + output final_result, output final_result x2; tools: f1 retries then returns; exhaustive end, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'tool_or_text' },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 5, 8 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 5, 8 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 5, 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  text content="here it is"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="here ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="it is"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="here it is">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":">',
              'block_delta index=1 delta={args_delta="1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=1 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":">',
              'block_delta index=0 delta={args_delta="1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives text x3; tools: f1 retries then returns; exhaustive end, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'tool_or_text' },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'just words' } }, stream = { split = { 5 } } },
              { blocks = { { text = 'just words' } }, stream = { split = { 5 } } },
              { blocks = { { text = 'just words' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="just words"',
            },
            events = {
              'block_start index=0 block=<text content="just ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="words"}',
              'block_end index=0 block=<text content="just words">',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )
  end)

  describe('optional tool output', function()
    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives output final_result + call f1, output final_result x2; tools: f1 retries then returns; graceful end, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'tool' },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 5 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 5 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 5 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":">',
              'block_delta index=0 delta={args_delta="1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"}',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":">',
              'block_delta index=0 delta={args_delta="1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives text, output final_result x2; tools: f1 retries then returns; early end, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'tool' },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'just words' } }, stream = { split = { 6 } } },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 6 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="just words"',
              'request complete',
              '  retry-feedback content="Please include your response in a tool call." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="just w">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ords"}',
              'block_end index=0 block=<text content="just words">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please include your response in a tool call.",retry={attempt=1,cause="no_output",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="just words">',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1">',
              'block_delta index=0 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_result block=<tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1">',
              'block_delta index=0 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )
  end)

  describe('optional two output tools', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives output choice + output answer, output choice x2; tools: f1 returns x2; graceful end, retries output=2,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'tools2' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } },
                  { tool_call = { args = { x = 7 }, id = 'o2', name = 'answer' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 12 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 12 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_kind="output" tool_name="answer" tool_call_id="o2" args="{\\"x\\":7}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_kind="output" tool_name="answer" tool_call_id="o2" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="answer" tool_call_id="o2" args="{\\"x\\":7}">',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="answer" tool_call_id="o2" args="{\\"x\\":7}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="answer" tool_call_id="o2" args="{\\"x\\":7}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="answer" tool_call_id="o2" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives output choice x3; tools: f1 returns x2; graceful end, retries output=2,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'tools2' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 13 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } } },
                stream = { split = { 13 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } } },
                stream = { split = { 13 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}">',
              'final_result tool_name="choice" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}">',
              'final_result tool_name="choice" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives output choice + call f1 x3; tools: f1 returns x2; early end, retries output=0,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'tools2' },
            retries = { output = 0, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 6 } },
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 6 } },
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 6 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=11}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"labe">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="l\\":\\"a\\"}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"}',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it('returns Choice when model gives call f1 + output choice x3; tools: f1 returns x2; exhaustive end', function()
      local runs = play({
        agent = { end_strategy = 'exhaustive', output = { allows_none = true, mode = 'tools2' } },
        tools = {
          {
            calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
            name = 'f1',
            schema = { a = 'int', b = 'int' },
          },
        },
        model = {
          turns = {
            {
              blocks = {
                { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } },
              },
              stream = { split = { 4 } },
            },
            {
              blocks = {
                { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
              },
              stream = { split = { 4 } },
            },
            {
              blocks = {
                { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
              },
              stream = { split = { 4 } },
            },
          },
        },
        runs = { { entry = 'stream', prompt = 'produce output' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="produce output" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=50,output_tokens=12}',
            '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
            '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
            'request complete',
            '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
            '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Final result processed."',
          },
          events = {
            'block_start index=0 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\"">',
            'block_delta index=0 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"}',
            'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
            'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"la">',
            'final_result tool_name="choice" tool_call_id="o1"',
            'block_delta index=1 delta={args_delta="bel\\":\\"a\\"}",block_delta_kind="tool_call",tool_call_id="o1"}',
            'block_end index=1 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
            'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
            'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
            'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
            'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Final result processed.">',
          },
          output = '{kind="object",name="Choice",value={label="a"}}',
          usage = { input_tokens = 50, output_tokens = 12, requests = 1, tool_calls = 1 },
        },
      }, runs)
    end)
  end)

  describe('prompted output', function()
    it(
      'returns Answer when model gives text + call f1, text x2; tools: f1 returns x2; early end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'prompted' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { text = '{"x":1}' }, { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } } },
                stream = { split = { 13 } },
              },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 13 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            events = {
              'block_start index=0 block=<text content="{\\"x\\":1}">',
              'final_result',
              'block_end index=0 next_block_kind="tool-call" block=<text content="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'block_start index=0 block=<text content="{\\"x\\":1}">',
              'final_result',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 100, output_tokens = 11, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives text x3; tools: f1 returns x2; graceful end, retries output=0,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'prompted' },
            retries = { output = 0, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 8 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 8 } } },
              { blocks = { { text = '{"x":1}' } }, stream = { split = { 8 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            events = {
              'block_start index=0 block=<text content="{\\"x\\":1}">',
              'final_result',
              'block_end index=0 block=<text content="{\\"x\\":1}">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 3, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('text output', function()
    it(
      'fails with AllModelsFailed (all models failed (2)) when model gives connection failure, text; fallback 1 gives HTTP 502; instructions, system prompt; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = false, mode = 'text' },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'connection', status = 500 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 1, 2, 3 } } },
            },
          },
          runs = { { entry = 'stream', history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'AllModelsFailed: all models failed (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with AllModelsFailed (all models failed (2)) when model gives rate limit 429, text; fallback 1 gives HTTP 502; retries output=2,tools=1, instructions; with 2 history messages',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = false, mode = 'text' },
            retries = { output = 2, tools = 1 },
          },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'rate_limit', status = 429 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 6, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
              prompt = 'hi',
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete instructions="Be brief."',
              '  prompt content="hi" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'AllModelsFailed: all models failed (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the input_tokens_limit of 120 (input_tokens=130).) when model gives 3 t1 calls, text; tools: t1 returns; input_tokens_limit 120; starting usage',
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
                stream = { split = { 8, 9 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 8, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok"',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="finished"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"">',
              'block_delta index=0 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"">',
              'block_delta index=1 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="n2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"">',
              'block_delta index=2 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="n3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok">',
            },
            error = 'LimitExceeded: Exceeded the input_tokens_limit of 120 (input_tokens=130).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 2 (output_tokens=4).) when model gives call t1, text; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); early end, sequential, validator retries then accepts; output_tokens_limit 2',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { mode = 'text' },
            parallel = 'sequential',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                stream = { split = { 2, 5 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 2 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":"',
            },
            events = { 'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">' },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=4).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 2 (output_tokens=4).) when model gives thinking + call t1 breaking after chunk 1000, text; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); exhaustive end, ordered; output_tokens_limit 2',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = { { thinking = 'hmm' }, { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1000,
                stream = { split = { 2, 5 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 2 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  thinking content="hmm"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\""',
            },
            events = {
              'block_start index=0 block=<thinking content="hm">',
              'block_delta index=0 delta={block_delta_kind="thinking",content_delta="m"}',
            },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 2 (output_tokens=4).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 5 (output_tokens=6).) when model gives 3 t1 calls, text; tools: t1 returns; output_tokens_limit 5',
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
                stream = { split = { 2, 11 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 2, 11 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'go', usage_limits = { output_tokens_limit = 5 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":"',
            },
            events = { 'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"">' },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 5 (output_tokens=6).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the output_tokens_limit of 5 (output_tokens=8).) when model gives text + call t1, text; tools: t1 returns x2; t2 returns; graceful end, parallel, validator retries then accepts; output_tokens_limit 5',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'let me check' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 5 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  text content="let me check"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = { 'block_start index=0 block=<text content="let me check">', 'final_result' },
            error = 'LimitExceeded: Exceeded the output_tokens_limit of 5 (output_tokens=8).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the total_tokens_limit of 100 (total_tokens=107).) when model gives call t1, text; tools: t1 returns; total_tokens_limit 100',
      function()
        local runs = play({
          agent = { output = { deferred = false, mode = 'text' } },
          tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'n1', name = 't1' } } },
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'go', usage_limits = { total_tokens_limit = 100 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="finis"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok">',
            },
            error = 'LimitExceeded: Exceeded the total_tokens_limit of 100 (total_tokens=107).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (Exceeded the total_tokens_limit of 100 (total_tokens=110).) when model gives thinking + call t1, text; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); early end, parallel; total_tokens_limit 100',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = { { thinking = 'hmm' }, { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                stream = { split = { 3, 8 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 100 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  thinking content="hmm"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="again" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="wrapped up"',
            },
            events = {
              'block_start index=0 block=<thinking content="hmm">',
              'block_end index=0 next_block_kind="tool-call" block=<thinking content="hmm">',
              'block_start index=1 previous_block_kind="thinking" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="again" retry={attempt=1,cause="model_retry",max_retries=1}>',
            },
            error = 'LimitExceeded: Exceeded the total_tokens_limit of 100 (total_tokens=110).',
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
                stream = { split = { 8, 9 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 8, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { request_limit = 1 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            events = {},
            error = 'LimitExceeded: The next request would exceed the request_limit of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 1.) when model gives call t1, text; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); exhaustive end, ordered, validator retries then accepts; request_limit 1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'ordered',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                stream = { split = { 3, 8 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="again" retry={attempt=1,cause="model_retry",max_retries=1}',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a">',
              'block_delta index=0 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="again" retry={attempt=1,cause="model_retry",max_retries=1}>',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the request_limit of 1.) when model gives native call + native return + text; tools: t1 returns x2 (takes 2 ticks); t2 returns (takes 1 ticks); early end, parallel, validator retries then accepts; request_limit 1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { native_call = { args = { q = 'z' }, id = 'n1', name = 'search' } },
                  { native_return = { content = 'found', id = 'n1', name = 'search' } },
                  { text = 'after search' },
                },
                stream = { split = { 1, 4, 9 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}"',
              '  native-tool-return tool_name="search" tool_call_id="n1" outcome="success" content="found"',
              '  text content="after search"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}',
            },
            events = {
              'block_start index=0 block=<native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}">',
              'block_end index=0 next_block_kind="native-tool-return" block=<native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}">',
              'block_start index=1 previous_block_kind="native-tool-call" block=<native-tool-return tool_name="search" tool_call_id="n1" outcome="success" content="found">',
              'block_start index=2 previous_block_kind="native-tool-return" block=<text content="a">',
              'final_result',
              'block_delta index=2 delta={block_delta_kind="text",content_delta="fter search"} chunks=3',
              'block_end index=2 block=<text content="after search">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="bad output",retry={attempt=1,cause="model_retry",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=10} |  native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}" |  native-tool-return tool_name="search" tool_call_id="n1" outcome="success" content="found" |  text content="after search">',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next request would exceed the total_tokens_limit of 200 (total_...) when model gives 3 t1 calls, text; tools: t1 returns; total_tokens_limit 200; starting usage',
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
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 5 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              prompt = 'go',
              usage = { input_tokens = 500, output_tokens = 400, requests = 3, tool_calls = 2 },
              usage_limits = { total_tokens_limit = 200 },
            },
          },
        }, { tokens = true })

        eq({
          {
            history = { 'request complete', '  prompt content="go" source={source_kind="user"}' },
            events = {},
            error = 'LimitExceeded: The next request would exceed the total_tokens_limit of 200 (total_tokens=900).',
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
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'go', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="go" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=3).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 0 (tool_...) when model gives call t1 + call t2, text; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); exhaustive end, sequential, validator retries then accepts; tool_calls_limit 0',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'sequential',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                },
                stream = { split = { 3, 8 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a">',
              'block_delta index=0 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=2).',
          },
        }, runs)
      end
    )

    it(
      'fails with LimitExceeded (The next tool call(s) would exceed the tool_calls_limit of 0 (tool_...) when model gives text + call t1, text; tools: t1 retries then returns; t2 returns; graceful end, parallel, validator retries then accepts; tool_calls_limit 0',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'let me check' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
                stream = { split = { 2, 5 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=12}',
              '  text content="let me check"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="le">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="t me check"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="let me check">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'LimitExceeded: The next tool call(s) would exceed the tool_calls_limit of 0 (tool_calls=1).',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives empty reply, thinking; fallback 1 gives text; retries output=0,tools=1, instructions, system prompt; with 4 history messages',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = false, mode = 'text' },
            retries = { output = 0, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } }, stream = { split = { 4, 6 } } } } } },
            turns = {
              { blocks = {}, stream = { split = { 4, 6 } } },
              { blocks = { { thinking = 'again thinking' } }, stream = { split = { 4, 6 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'earlier question' },
                { assistant_call = { args = { a = 1 }, id = 'h1', name = 'old' } },
                { tool_return = { content = 'old result', id = 'h1', name = 'old' } },
                { assistant = 'earlier answer' },
              },
              prompt = 'Say, "hello": please.',
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="old" tool_call_id="h1" args="{\\"a\\":1}"',
              'request complete conversation_id=null run_id=null timestamp=null',
              '  tool-return tool_name="old" tool_call_id="h1" outcome="success" content="old result"',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete instructions="Be brief."',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50}',
            },
            events = {
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please return text.",retry={cause="no_output"},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50}>',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives empty reply x2; instructions; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = { instructions = 'Be brief.', output = { allows_none = false, mode = 'text' } },
          tools = {},
          model = {
            turns = { { blocks = {}, stream = { split = { 6 } } }, { blocks = {}, stream = { split = { 6 } } } },
          },
          runs = { { entry = 'stream', history = { { user = 'pending question' } }, prompt = vim.NIL } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50}',
              'request complete instructions="Be brief."',
              '  retry-feedback content="Please return text." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50}',
            },
            events = {
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please return text.",retry={attempt=1,cause="no_output",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50}>',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please return text.",retry={cause="no_output"},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50}>',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives empty reply, text; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); exhaustive end, parallel, validator retries then accepts; tool_calls_limit 0',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = { turns = { { blocks = {} }, { blocks = { { text = 'wrapped up' } } } } },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50}',
              'request complete',
              '  retry-feedback content="Please return text or call a tool." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="wrapped up"',
            },
            events = {
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please return text or call a tool.",retry={attempt=1,cause="no_output",max_retries=1},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50}>',
              'block_start index=0 block=<text content="wrapped up">',
              'final_result',
              'block_end index=0 block=<text content="wrapped up">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="bad output",retry={cause="model_retry"},timestamp="2000-01-01T00:00:00Z"} run_step=2 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=2} |  text content="wrapped up">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + call t2 + call t3, text; tools: t1 fails then returns (takes 1 ticks); t2 returns x2 (takes 2 ticks); t3 returns x2 (takes 3 ticks); ordered, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { fail = 'it broke' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 11 }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 6 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + call t2 + call t3, text; tools: t1 returns x2 (max_retries 3, takes 3 ticks); t2 raises then returns (sequential, max_retries 3, takes 2 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); ordered',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 10 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 3 },
            },
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=17}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=0 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=1 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1}">',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + call t2 + call t3, text; tools: t1 returns x2 (takes 1 ticks); t2 fails x2 (takes 1 ticks); t3 returns x2 (takes 1 ticks); parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 7, 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.">',
              'block_delta index=0 delta={args_delta="5}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.">',
              'block_delta index=1 delta={args_delta="5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x">',
              'block_delta index=2 delta={args_delta="\\",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + call t2 + call t3, text; tools: t1 returns x2 (takes 1 ticks); t2 returns x2; t3 returns x2; parallel, retries output=1,tools=2, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'int', b = 'int' },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + call t2 + unknown tool ghost, text; tools: t1 returns x2 (sequential, max_retries 3, takes 1 ticks); t2 returns x2 (max_retries 3, takes 2 ticks); sequential, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 10 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + unknown tool ghost + call t3, text; tools: t1 retries then returns (max_retries 3, takes 1 ticks); t3 retries then returns (max_retries 3, takes 3 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
              ticks = { 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,">',
              'block_delta index=0 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,">',
              'block_delta index=2 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + unknown tool ghost, text; tools: t1 returns x2 (sequential, max_retries 3, checks args to retry); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 99, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                },
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="99,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=1 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + unknown tool ghost, text; tools: t1 returns x2 (takes 1 ticks); parallel, retries output=1,tools=0, tool timeout 0.05',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { ['return'] = 10 }, { ['return'] = 10 } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=1 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 retries x2 (sequential, max_retries 3, takes 3 ticks); t2 returns x2 (max_retries 3, takes 2 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); parallel, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 3 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 3, 4, 11 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 3, 4, 11 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=39}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="cal">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ling tools"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a">',
              'block_delta index=2 delta={args_delta="\\":1.5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a">',
              'block_delta index=3 delta={args_delta="\\":1.5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=3',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns metadata content then returns (max_retries 3, takes 1 ticks); t2 returns x2 (max_retries 3); t3 returns x2 (max_retries 3); sequential, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', tool_timeout = 0.05 },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'str' },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'str' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 6 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="callin">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="g tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1">',
              'block_delta index=3 delta={args_delta=",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (max_retries 3, takes 1 ticks); t2 retries x2 (sequential, max_retries 3, takes 1 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); sequential, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content={items=[1,2],sum=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=28}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content={items=[1,2],sum=3}>',
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=3 delta={args_delta=":\\"x\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (sequential, max_retries 3, takes 1 ticks); t2 fails x2 (max_retries 3, takes 2 ticks); t3 retries x2 (max_retries 3, takes 3 ticks); ordered',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = {
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
              ticks = { 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=3 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (takes 1 ticks, checks args to retry); t2 returns x2 (sequential); t3 returns x2; ordered, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', tool_timeout = 0.05 },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'int', b = 'int' },
              sequential = true,
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 99, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":99,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1,\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"">',
              'block_delta index=3 delta={args_delta="a\\":\\"x\\",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (takes 3 ticks); t2 returns x2 (takes 2 ticks); t3 retries then returns (takes 1 ticks); ordered, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3 },
            },
            {
              calls = { { ['return'] = 11 }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="calli">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ng tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="\\"x\\",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":">',
              'block_delta index=3 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (takes 3 ticks); t2 returns x2 (takes 2 ticks); t3 retries then returns (takes 1 ticks); sequential, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 8, 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8, 9 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calling ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5">',
              'block_delta index=1 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5">',
              'block_delta index=2 delta={args_delta=",\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5">',
              'block_delta index=3 delta={args_delta=",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2 + unknown tool ghost, text; tools: t1 returns x2 (max_retries 3, takes 1 ticks); t2 returns x2 (sequential, max_retries 3, takes 2 ticks); parallel',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calling t">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b">',
              'block_delta index=2 delta={args_delta="\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=3 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + call t1 + call t2, text; tools: t1 raises then returns (max_retries 3, takes 1 ticks); t2 returns x2 (max_retries 3, takes 1 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't2' } },
                },
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calling ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=1 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=2 delta={args_delta="b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=2 block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives text + unknown tool ghost + call t2 + call t3, text; tools: t2 returns x2 (max_retries 3, takes 2 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); t1 returns; parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'resumed' } }, name = 't1', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="resumed"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  text content="calling tools"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="resumed">',
              'block_start index=0 block=<text content="calling t">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b">',
              'block_delta index=3 delta={args_delta="\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives unknown tool ghost + call t2, text; tools: t2 returns x2 (max_retries 3, takes 1 ticks); ordered, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 11 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't2' } },
                },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 block=<tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 0.) when model gives 2 t1 calls + unknown tool ghost, call t1, text; tools: t1 returns metadata content then fails then returns (sequential); ordered, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { fail = 'it broke' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 7 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=17}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,">',
              'block_delta index=0 delta={args_delta="\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,">',
              'block_delta index=1 delta={args_delta="\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 0.) when model gives 2 t1 calls + unknown tool ghost, call t1, text; tools: t1 returns x3 (sequential, max_retries 3, takes 3/2 ticks); ordered, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 3, 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 4, 7 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 4, 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 4, 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content={items=[1,2],sum=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content={items=[1,2],sum=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\"">',
              'block_delta index=0 delta={args_delta=":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\"">',
              'block_delta index=1 delta={args_delta=":1.5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 0.) when model gives unknown tool ghost + call t2 + call t3, call t1, text; tools: t2 returns x2 (max_retries 3, takes 1 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); t1 returns; sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 12 } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'more' } }, name = 't1', schema = { a = 'float', b = 'bool' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 7 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="more"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="more">',
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.">',
              'block_delta index=1 delta={args_delta="5,\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.">',
              'block_delta index=2 delta={args_delta="5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 1.) when model gives call t1 + unknown tool ghost + call t1 x2, text; tools: t1 fails then returns x2; parallel',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { fail = 'it broke' }, { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=13}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=13}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1.5}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1.5}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 1.) when model gives call t1 + unknown tool ghost + call t3 x2, text; tools: t1 returns x2 (sequential, max_retries 3); t3 returns x2 (max_retries 3); parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = {
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content={items=[1,2],sum=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content={items=[1,2],sum=3}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1.5}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content={items=[1,2],sum=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content={items=[1,2],sum=3}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1.5}">',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 1.) when model gives text + 2 unknown tool ghosts + call t3, 2 unknown tool ghosts + call t3, text; tools: t3 returns x2; t1 returns; parallel, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', tool_timeout = 0.05 },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'resumed' } }, name = 't1', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 2, 8 } },
              },
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'rc1', name = 'ghost' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 2, 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2, 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="resumed"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=13}',
              '  text content="calling tools"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  tool-call tool_name="ghost" tool_call_id="rc1" args="{}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="resumed">',
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"">',
              'block_delta index=3 delta={args_delta="a\\":\\"x\\",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":\\"x\\",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'ghost\' exceeded max retries count of 1.) when model gives unknown tool ghost + 2 t1 calls x2, text; tools: t1 fails then returns x2 (sequential); sequential; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { fail = 'it broke' }, { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 3, 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'rc1', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 3, 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 3, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=12}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=12}',
              '  tool-call tool_name="ghost" tool_call_id="rc1" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a">',
              'block_delta index=2 delta={args_delta="\\":1}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a">',
              'block_delta index=2 delta={args_delta="\\":1}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives 2 t1 calls, text; tools: t1 returns then fails then returns (takes 2/1 ticks); ordered, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { fail = 'it broke' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't1' } },
                },
                stream = { split = { 5, 10, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5, 10, 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=20}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1.5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=3',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives 3 t1 calls x2, text; tools: t1 returns x4 (takes 3/2/1 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { ['return'] = 10 },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\"">',
              'block_delta index=2 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives call t1 + call t2 + call t3 x2, text; tools: t1 returns x2 (sequential, takes 3 ticks); t2 raises then returns (takes 2 ticks); t3 returns x2 (takes 1 ticks); parallel, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 3 },
            },
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1.5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives call t1 + call t2 + call t3, text; tools: t1 retries x2 (takes 1 ticks); t2 returns x2 (sequential); t3 returns x2; parallel, retries output=1,tools=0, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't2',
              schema = { a = 'int', b = 'str' },
              sequential = true,
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't3',
              schema = { a = 'int', b = 'str' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 5 }, id = 'c1', name = 't2' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 7, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives call t1 + call t2 + unknown tool ghost, text; tools: t1 raises then returns (sequential, takes 1 ticks); t2 returns x2; ordered, retries output=1,tools=0, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'ordered',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives call t1 + unknown tool ghost + call t1 x2, text; tools: t1 returns x3 (takes 1/3 ticks); ordered, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 12 }, { ['return'] = 12 } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 2, 3, 5 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 2, 3, 5 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2, 3, 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=3',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives call t1 + unknown tool ghost + call t1, text; tools: t1 returns metadata content then returns x2 (takes 1/0 ticks); sequential, retries output=1,tools=0, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'sequential',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives text + 3 t1 calls, call t1, text; tools: t1 returns then retries x2 then returns (takes 1/0/0 ticks, checks args to retry); sequential, retries output=1,tools=0, tool timeout 0.05',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'sequential',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = {
                { ['return'] = 'unused' },
                { retry = 'try again' },
                { retry = 'try again' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 99, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 4, 7 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 4, 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 4, 7 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=29}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="call">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ing tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\"">',
              'block_delta index=1 delta={args_delta=":99,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\"">',
              'block_delta index=2 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\"">',
              'block_delta index=3 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives text + 3 t1 calls, call t1, text; tools: t1 returns x2 then retries then returns (takes 1/2/3 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { retry = 'try again' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1, 2, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 6, 11 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 6, 11 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6, 11 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=29}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="callin">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="g tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"">',
              'block_delta index=1 delta={args_delta="x\\",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta=".5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1">',
              'block_delta index=3 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives text + call t1 + unknown tool ghost + call t1, call t1 + unknown tool ghost + call t1, text; tools: t1 returns x3 (sequential, takes 1/1 ticks); parallel, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 12 }, { ['return'] = 12 } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 'x', b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 'x', b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=18}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":\\"x\\",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"">',
              'block_delta index=3 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives text + call t1, text; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); exhaustive end, ordered, retries output=0,tools=0, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'ordered',
            retries = { output = 0, tools = 0 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'let me check' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  text content="let me check"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="let me check">',
              'final_result',
              'block_end index=0 next_block_kind="tool-call" block=<text content="let me check">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives 2 t1 calls x2, text; tools: t1 fails then retries then returns (sequential, takes 1/0 ticks); parallel, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', tool_timeout = 0.05 },
          tools = {
            {
              calls = { { fail = 'it broke' }, { retry = 'try again' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc2', name = 't1' } },
                },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives 3 t1 calls x2, text; tools: t1 returns then fails then returns x2 (takes 1/1/1 ticks); parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { fail = 'it broke' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1, 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 5 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 6, 8, 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 5 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 6, 8, 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6, 8, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=5,loc=["b"],msg="Input should be a valid string",type="string_type"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":5}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=",\\"b\\":5}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=5,loc=["b"],msg="Input should be a valid string",type="string_type"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=",\\"b\\":5}",block_delta_kind="tool_call",tool_call_id="rc1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":5}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc2"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta="}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":5}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives 3 t1 calls, text; tools: t1 returns metadata content then returns x3 (takes 1/0/0 ticks); ordered, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', tool_timeout = 0.05 },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":\\"x\\",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives call t1 + call t2 + call t3 x2, text; tools: t1 returns x2; t2 returns x2 (sequential); t3 returns x2; sequential; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
            },
            {
              calls = { { ['return'] = 11 }, { ['return'] = 11 } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 8 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5">',
              'block_delta index=0 delta={args_delta=",\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5">',
              'block_delta index=1 delta={args_delta=",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\"">',
              'block_delta index=2 delta={args_delta=",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5">',
              'block_delta index=0 delta={args_delta=",\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5">',
              'block_delta index=1 delta={args_delta=",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\"">',
              'block_delta index=2 delta={args_delta=",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives text + 3 t1 calls, 3 t1 calls, text; tools: t1 returns metadata content then returns x3 (takes 1/1/1 ticks); sequential',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1, 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 9, 12, 13 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 9, 12, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 12, 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=26}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  prompt content="extra info" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calling t">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b">',
              'block_delta index=2 delta={args_delta="\\":\\"x\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=3',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_result content="extra info" block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":\\"x\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc2"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives text + call t1, call t1, text; tools: t1 returns x2 (sequential, takes 1 ticks, checks args to retry); sequential',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 99, b = 2 }, id = 'c1', name = 't1' } },
                },
                stream = { split = { 5 } },
              },
              {
                blocks = { { tool_call = { args = { a = 99, b = 2 }, id = 'rc1', name = 't1' } } },
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":2}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calli">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ng tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="99,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="99,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":2}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives unknown tool ghost + 2 t1 calls, call t1, text; tools: t1 returns then retries x2 (takes 1/1 ticks); sequential',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { retry = 'try again' }, { retry = 'try again' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 13 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x">',
              'block_delta index=1 delta={args_delta="\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x">',
              'block_delta index=2 delta={args_delta="\\"}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x">',
              'block_delta index=0 delta={args_delta="\\"}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 2.) when model gives 3 t1 calls x2, text; tools: t1 raises then retries then returns x2 (sequential, takes 1/0/0 ticks); ordered, retries output=1,tools=2, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'ordered',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = {
                { raise = 'boom' },
                { retry = 'try again' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 5 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 5 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=2,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="\\"x\\",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=2,cause="validation_error",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="\\"x\\",\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 2.',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500, text; tools: t1 retries then returns; t2 returns; exhaustive end, ordered; request_limit 1',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              { raise = { body = 'stream failed', kind = 'http', status = 500 } },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500, text; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); exhaustive end, sequential, validator retries then accepts; tool_calls_limit 0',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'sequential',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              { raise = { body = 'stream failed', kind = 'http', status = 500 } },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500, text; tools: t1 returns x2; t2 returns; early end, ordered, validator retries then accepts; total_tokens_limit 70',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { mode = 'text' },
            parallel = 'ordered',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              { raise = { body = 'stream failed', kind = 'http', status = 500 } },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 70 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); graceful end, sequential, validator retries then accepts; output_tokens_limit 20',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { mode = 'text' },
            parallel = 'sequential',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = { turns = { { raise = { body = 'stream failed', kind = 'http', status = 500 } } } },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 20 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); exhaustive end, sequential; total_tokens_limit 200',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = { turns = { { raise = { body = 'stream failed', kind = 'http', status = 500 } } } },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 200 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); graceful end, ordered, validator retries then accepts; tool_calls_limit 0',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { mode = 'text' },
            parallel = 'ordered',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = { turns = { { raise = { body = 'stream failed', kind = 'http', status = 500 } } } },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500; tools: t1 returns x2; t2 returns; exhaustive end, sequential, validator retries then accepts; request_limit 1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'sequential',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = { turns = { { raise = { body = 'stream failed', kind = 'http', status = 500 } } } },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives call t1 + call t2 breaking after chunk 1, text; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); exhaustive end, ordered; total_tokens_limit 200',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                },
                raise_after_chunk = 1,
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 200 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives call t1 + call t2 breaking after chunk 1, text; tools: t1 returns x2 (takes 2 ticks); t2 returns (takes 1 ticks); early end, parallel; output_tokens_limit 5',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                },
                raise_after_chunk = 1,
                stream = 'per_char',
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 5 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{"',
            },
            events = { 'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{">' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives call t1 + call t2 breaking after chunk 1000, text; tools: t1 retries then returns; t2 returns; graceful end, sequential',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                },
                raise_after_chunk = 1000,
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{">',
              'block_delta index=0 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{">',
              'block_delta index=1 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=3',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives call t1 breaking after chunk 1, text; tools: t1 returns x2; t2 returns; early end, parallel',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1,
                stream = 'per_char',
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{"',
            },
            events = { 'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{">' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives call t1 breaking after chunk 1000, text; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); exhaustive end, parallel; total_tokens_limit 200',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1000,
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 200 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{">',
              'block_delta index=0 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives call t1 breaking after chunk 1000, text; tools: t1 returns x2; t2 returns; graceful end, ordered, validator retries then accepts; request_limit 1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { mode = 'text' },
            parallel = 'ordered',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1000,
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives empty reply breaking after chunk 1, text; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); graceful end, sequential; total_tokens_limit 70',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              { blocks = {}, raise_after_chunk = 1, stream = { split = { 2, 5 } } },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 70 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50}',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives empty reply breaking after chunk 1, text; tools: t1 retries then returns; t2 returns; graceful end, ordered; request_limit 1',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              { blocks = {}, raise_after_chunk = 1, stream = { split = { 2, 5 } } },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50}',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives empty reply breaking after chunk 1000, text; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); early end, ordered',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              { blocks = {}, raise_after_chunk = 1000, stream = { split = { 3, 8 } } },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50}',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives native call + native return + text breaking after chunk 1000; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); graceful end, parallel, validator retries then accepts; total_tokens_limit 70',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { native_call = { args = { q = 'z' }, id = 'n1', name = 'search' } },
                  { native_return = { content = 'found', id = 'n1', name = 'search' } },
                  { text = 'after search' },
                },
                raise_after_chunk = 1000,
                stream = 'per_char',
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 70 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=17}',
              '  native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}"',
              '  native-tool-return tool_name="search" tool_call_id="n1" outcome="success" content="found"',
              '  text content="after search"',
            },
            events = {
              'block_start index=0 block=<native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}">',
              'block_end index=0 next_block_kind="native-tool-return" block=<native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}">',
              'block_start index=1 previous_block_kind="native-tool-call" block=<native-tool-return tool_name="search" tool_call_id="n1" outcome="success" content="found">',
              'block_start index=2 previous_block_kind="native-tool-return" block=<text content="a">',
              'final_result',
              'block_delta index=2 delta={block_delta_kind="text",content_delta="fter search"} chunks=11',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives native call + native return + text breaking after chunk 1; tools: t1 retries then returns; t2 returns; exhaustive end, sequential',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { native_call = { args = { q = 'z' }, id = 'n1', name = 'search' } },
                  { native_return = { content = 'found', id = 'n1', name = 'search' } },
                  { text = 'after search' },
                },
                raise_after_chunk = 1,
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}"',
            },
            events = {
              'block_start index=0 block=<native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}">',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives native call + native return + text breaking after chunk 1; tools: t1 returns x2; t2 returns; exhaustive end, sequential, validator retries then accepts; output_tokens_limit 20',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'sequential',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { native_call = { args = { q = 'z' }, id = 'n1', name = 'search' } },
                  { native_return = { content = 'found', id = 'n1', name = 'search' } },
                  { text = 'after search' },
                },
                raise_after_chunk = 1,
                stream = { split = { 3, 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 20 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}"',
            },
            events = {
              'block_start index=0 block=<native-tool-call tool_name="search" tool_call_id="n1" args="{\\"q\\":\\"z\\"}">',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives signed thinking + text breaking after chunk 1000; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); graceful end, ordered; tool_calls_limit 0',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = { { signature = 'sg', thinking = 'pondering deeply' }, { text = 'then answer' } },
                raise_after_chunk = 1000,
                stream = 'per_char',
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  thinking content="pondering deeply" provider_name="function" signature="sg"',
              '  text content="then answer"',
            },
            events = {
              'block_start index=0 block=<thinking content="p">',
              'block_delta index=0 delta={block_delta_kind="thinking",content_delta="ondering deepl"} chunks=14',
              'block_delta index=0 delta={block_delta_kind="thinking",content_delta="y",provider_name="function",signature_delta="sg"}',
              'block_end index=0 next_block_kind="text" block=<thinking content="pondering deeply" provider_name="function" signature="sg">',
              'block_start index=1 previous_block_kind="thinking" block=<text content="t">',
              'final_result',
              'block_delta index=1 delta={block_delta_kind="text",content_delta="hen answer"} chunks=10',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives signed thinking + text breaking after chunk 1; tools: t1 retries then returns; t2 returns; early end, parallel, validator retries then accepts; output_tokens_limit 20',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { signature = 'sg', thinking = 'pondering deeply' }, { text = 'then answer' } },
                raise_after_chunk = 1,
                stream = { split = { 3, 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 20 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  thinking content="pon"',
            },
            events = { 'block_start index=0 block=<thinking content="pon">' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text + call t1 breaking after chunk 1, text; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); early end, sequential; tool_calls_limit 0',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'let me check' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
                raise_after_chunk = 1,
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="l"',
            },
            events = { 'block_start index=0 block=<text content="l">', 'final_result' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text + call t1 breaking after chunk 1000, text; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); exhaustive end, sequential',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'let me check' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
                raise_after_chunk = 1000,
                stream = 'per_char',
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=32}',
              '  text content="let me check"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<text content="l">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="et me check"} chunks=11',
              'block_end index=0 next_block_kind="tool-call" block=<text content="let me check">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{">',
              'block_delta index=1 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=12',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text + call t1 breaking after chunk 1000, text; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); early end, sequential; total_tokens_limit 200',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'let me check' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
                raise_after_chunk = 1000,
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 200 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  text content="let me check"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
            },
            events = {
              'block_start index=0 block=<text content="l">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="et me check"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="let me check">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{">',
              'block_delta index=1 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text breaking after chunk 1000; tools: t1 retries then returns; t2 returns; graceful end, sequential; total_tokens_limit 100',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { text = 'streamed text, with words' } },
                raise_after_chunk = 1000,
                stream = { split = { 1, 4, 9 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 100 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  text content="streamed text, with words"',
            },
            events = {
              'block_start index=0 block=<text content="s">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="treamed text, with words"} chunks=3',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text breaking after chunk 1000; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); early end, parallel; request_limit 1',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              { blocks = { { text = 'streamed text, with words' } }, raise_after_chunk = 1000, stream = 'per_char' },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=26}',
              '  text content="streamed text, with words"',
            },
            events = {
              'block_start index=0 block=<text content="s">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="treamed text, with words"} chunks=24',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text breaking after chunk 1; tools: t1 retries then returns; t2 returns; graceful end, ordered; request_limit 1',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { text = 'streamed text, with words' } },
                raise_after_chunk = 1,
                stream = { split = { 2, 5 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="st"',
            },
            events = { 'block_start index=0 block=<text content="st">', 'final_result' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives text breaking after chunk 1; tools: t1 returns x2; t2 returns; graceful end, sequential; tool_calls_limit 0',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { text = 'streamed text, with words' } },
                raise_after_chunk = 1,
                stream = { split = { 1, 4, 9 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  text content="s"',
            },
            events = { 'block_start index=0 block=<text content="s">', 'final_result' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives thinking + call t1 breaking after chunk 1, text; tools: t1 retries then returns; t2 returns; exhaustive end, ordered, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'ordered',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { thinking = 'hmm' }, { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1,
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  thinking content="hmm"',
            },
            events = { 'block_start index=0 block=<thinking content="hmm">' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives thinking + call t1 breaking after chunk 1, text; tools: t1 retries then returns; t2 returns; graceful end, parallel; output_tokens_limit 2',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { thinking = 'hmm' }, { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1,
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 2 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  thinking content="h"',
            },
            events = { 'block_start index=0 block=<thinking content="h">' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives thinking + call t1 breaking after chunk 1, text; tools: t1 returns x2 (takes 1 ticks); t2 returns (takes 2 ticks); early end, parallel, validator retries then accepts; tool_calls_limit 0',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { mode = 'text' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              {
                blocks = { { thinking = 'hmm' }, { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } } },
                raise_after_chunk = 1,
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { text = 'wrapped up' } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  thinking content="h"',
            },
            events = { 'block_start index=0 block=<thinking content="h">' },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 503, model_name: model-0) when model gives HTTP 503, text; retries output=0,tools=1, system prompt; with 2 history messages',
      function()
        local runs = play({
          agent = {
            output = { allows_none = false, mode = 'text' },
            retries = { output = 0, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            turns = {
              { raise = { body = 'upstream failure', kind = 'http', status = 503 } },
              { blocks = { { text = 'unused' } }, stream = { split = { 2, 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
              prompt = 'Say, "hello": please.',
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 503, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives 2 t1 calls x2, text; tools: t1 fails then raises then returns (max_retries 3); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { fail = 'it broke' }, { raise = 'boom' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't1' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't1' } },
                },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="recovered"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives call t1 + call t2 + call t3, text; tools: t1 retries then returns (max_retries 3, takes 3 ticks); t2 raises then returns (max_retries 3, takes 2 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 3 },
            },
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=0 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"">',
              'block_delta index=1 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\"">',
              'block_delta index=2 delta={args_delta=",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives call t1 + call t2 + unknown tool ghost, text; tools: t1 returns x2 (sequential, max_retries 3, takes 1 ticks); t2 raises x2 (max_retries 3); sequential, retries output=1,tools=2, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'sequential',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = {
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { raise = 'boom' }, { raise = 'boom' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}>',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + 3 t1 calls, call t1, text; tools: t1 returns metadata content then raises then retries then returns (sequential, max_retries 3, takes 1/2/3 ticks); ordered, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { raise = 'boom' },
                { retry = 'try again' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 1, 2, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 1, 10 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 1, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 1, 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=28}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}',
              '  prompt content="extra info" source={source_kind="user"}',
            },
            events = {
              'block_start index=0 block=<text content="c">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="alling tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{">',
              'block_delta index=1 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{">',
              'block_delta index=2 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{">',
              'block_delta index=3 delta={args_delta="\\"a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result content="extra info" block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}>',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + 3 t1 calls, call t1, text; tools: t1 returns then raises then returns x2 (sequential, max_retries 3, takes 1/2/3 ticks); ordered, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { raise = 'boom' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 2, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 10, 12 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 10, 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10, 12 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + call t1 + call t2 + call t3, call t1 + call t2 + call t3, text; tools: t1 returns x2 (max_retries 3, takes 3 ticks, checks args to retry); t2 raises then returns (max_retries 3, takes 2 ticks); t3 returns x2 (max_retries 3, takes 1 ticks); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 3 },
            },
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 99, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 5, 13 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 99, b = 2 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 5, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="calli">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ng tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="99,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":">',
              'block_delta index=3 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=3}>',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (max_retries 3, takes 1 ticks); t2 raises then returns (max_retries 3, takes 2 ticks); t3 returns x2 (max_retries 3, takes 3 ticks); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'str' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'str' },
              ticks = { 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 'x', b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = 'x' }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":\\"x\\",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"">',
              'block_delta index=3 delta={args_delta="a\\":\\"x\\",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + call t1 + call t2 + unknown tool ghost, call t1 + call t2 + unknown tool ghost, text; tools: t1 raises x2 (max_retries 3, takes 1 ticks); t2 raises x2 (max_retries 3); sequential, tool timeout 0.05',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', tool_timeout = 0.05 },
          tools = {
            {
              calls = { { raise = 'boom' }, { raise = 'boom' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            {
              calls = { { raise = 'boom' }, { raise = 'boom' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 5, 8 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc3', name = 'ghost' } },
                },
                stream = { split = { 5, 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5, 8 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
            },
            events = {
              'block_start index=0 block=<text content="calli">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ng tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=3 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + call t1, text; tools: t1 raises then returns (takes 1 ticks); parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { raise = 'boom' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                },
                stream = { split = { 4, 6 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 4, 6 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (boom) when model gives text + unknown tool ghost + 2 t1 calls, call t1, text; tools: t1 raises then returns x2 (max_retries 3); sequential, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', tool_timeout = 0.05 },
          tools = {
            {
              calls = { { raise = 'boom' }, { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
            },
            error = 'ToolRaised: boom',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives text + call f1, text x2; tools: f1 returns x2; early end, retries output=2,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'text' },
            retries = { output = 2, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 3, 4, 11 } },
              },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 3, 4, 11 } } },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 3, 4, 11 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  text content="plain answer"',
            },
            events = {
              'block_start index=0 block=<text content="pla">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="in answer"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="plain answer">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=3',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'block_start index=0 block=<text content="pla">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="in answer"} chunks=3',
              'block_end index=0 block=<text content="plain answer">',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 2 t1 calls + unknown tool ghost x2, text; tools: t1 returns x3 (sequential, takes 1/1 ticks, checks args to retry); parallel, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 99, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 99, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc3', name = 'ghost' } },
                },
                stream = { split = { 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=11}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=11}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="rc3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="a must not be 99" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="ghost" tool_call_id="rc3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"">',
              'block_delta index=0 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"">',
              'block_delta index=0 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="rc3" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="a must not be 99" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="rc3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=2,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 24, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 2 t1 calls + unknown tool ghost, call t1, text; tools: t1 returns x3 (max_retries 3, takes 1/2 ticks); parallel; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1, 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 'x', b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",">',
              'block_delta index=0 delta={args_delta="\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,">',
              'block_delta index=1 delta={args_delta="\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 30, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 2 t1 calls x2, text; tools: t1 returns x3 (max_retries 3, takes 2/1 ticks); ordered, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c2', name = 't1' } },
                },
                stream = { split = { 13 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc2', name = 't1' } },
                },
                stream = { split = { 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}">',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 14, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls x2, text; tools: t1 returns metadata content then returns x3 (takes 3/2/1 ticks); parallel, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { ['return'] = 11 },
                { ['return'] = 12 },
                { ['return'] = 12 },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content=12',
              '  prompt content="extra info" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content=12',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="success" content=12',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="success" content=12>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11>',
              'function_tool_result content="extra info" block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content=12>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="success" content=12>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc3" outcome="success" content=12>',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 45, requests = 3, tool_calls = 6 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls, call t1, text; tools: t1 returns then fails then returns x2 (sequential, takes 1/0/0 ticks); parallel, tool timeout 0.05',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', tool_timeout = 0.05 },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { fail = 'it broke' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=26}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",">',
              'block_delta index=0 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b">',
              'block_delta index=2 delta={args_delta="\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="failed" content="it broke">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 36, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls, call t1, text; tools: t1 returns x4 (max_retries 3, takes 1/2/3 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 12 },
                { ['return'] = 12 },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 2, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=26}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b">',
              'block_delta index=2 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content=12>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 36, requests = 3, tool_calls = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls, call t1, text; tools: t1 returns x4 (takes 3/2/1 ticks); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 'x', b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\"">',
              'block_delta index=0 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 25, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls, text; tools: t1 raises then fails then retries x2 (max_retries 3, takes 1/0/0 ticks); ordered, retries output=1,tools=0, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'ordered',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { raise = 'boom' }, { fail = 'it broke' }, { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b">',
              'block_delta index=0 delta={args_delta="\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b">',
              'block_delta index=2 delta={args_delta="\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 29, requests = 2 },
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
              stream = { split = { 5, 6 } },
            },
            { blocks = { { text = 'finished' } }, stream = { split = { 5, 6 } } },
          },
        },
        runs = { { entry = 'stream', prompt = 'go' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
            '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
            '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
            '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
            'request complete',
            '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
            '  tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok"',
            '  tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok"',
            'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
            '  text content="finished"',
          },
          events = {
            'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":">',
            'block_delta index=0 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"} chunks=2',
            'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
            'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":">',
            'block_delta index=1 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n2"} chunks=2',
            'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
            'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":">',
            'block_delta index=2 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n3"} chunks=2',
            'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
            'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
            'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
            'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
            'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok">',
            'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok">',
            'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok">',
            'block_start index=0 block=<text content="finis">',
            'final_result',
            'block_delta index=0 delta={block_delta_kind="text",content_delta="hed"} chunks=2',
            'block_end index=0 block=<text content="finished">',
          },
          output = '{kind="text",value="finished"}',
          usage = { input_tokens = 100, output_tokens = 24, requests = 2, tool_calls = 3 },
        },
      }, runs)
    end)

    it(
      'returns text when model gives 3 t1 calls, text; tools: t1 returns x2 then retries then returns (takes 1/1/1 ticks); parallel, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { retry = 'try again' },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=0 delta={args_delta="b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"">',
              'block_delta index=2 delta={args_delta="b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 18, requests = 2, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls, text; tools: t1 returns; per_request_input_tokens_limit 52; starting usage',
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
                stream = { split = { 5, 13 } },
              },
              { blocks = { { text = 'finished' } }, stream = { split = { 5, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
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
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok"',
              '  tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="finished"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="n3"}',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="n3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n1" outcome="success" content="normal ok">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n2" outcome="success" content="normal ok">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="n3" outcome="success" content="normal ok">',
              'block_start index=0 block=<text content="finis">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="hed"}',
              'block_end index=0 block=<text content="finished">',
            },
            output = '{kind="text",value="finished"}',
            usage = { input_tokens = 600, output_tokens = 420, requests = 5, tool_calls = 5 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call t2 + call t3 x2, text; tools: t1 returns x2 (max_retries 3, takes 1 ticks); t2 returns x2 (sequential, max_retries 3); t3 returns x2 (max_retries 3); sequential, retries output=1,tools=0, tool timeout 0.05',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'sequential',
            retries = { output = 1, tools = 0 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              sequential = true,
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="rc2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="rc3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2">',
              'block_delta index=1 delta={args_delta=",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2">',
              'block_delta index=2 delta={args_delta=",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2">',
              'block_delta index=1 delta={args_delta=",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2">',
              'block_delta index=2 delta={args_delta=",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="rc2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="rc3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 40, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call t2 + call t3, call t1, text; tools: t1 retries x2 (sequential, takes 1 ticks); t2 fails x2 (takes 2 ticks); t3 returns x2 (takes 3 ticks); ordered, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 12 } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 13 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=0 delta={args_delta="true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=1 delta={args_delta="true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=2 delta={args_delta="true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=0 delta={args_delta="true}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 30, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call t2 + unknown tool ghost, text; tools: t1 fails x2 (sequential, takes 1 ticks); t2 fails x2 (takes 1 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              name = 't2',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 2, 7, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2, 7, 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"} chunks=2',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 25, requests = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call t2, call t1, text; tools: t1 returns x2 (sequential, max_retries 3, takes 2 ticks); t2 retries x2 (max_retries 3, takes 1 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 2 },
            },
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't2' } },
                },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 6 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=12}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"">',
              'block_delta index=0 delta={args_delta="x\\",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all do">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ne"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 21, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 x2, text; tools: t1 fails then returns (takes 1 ticks); parallel, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { fail = 'it broke' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } } },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 6 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="recovered">',
              'block_start index=0 block=<text content="all do">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ne"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 17, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 x2, text; tools: t1 returns x2 (sequential, takes 1 ticks); parallel, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1, b = 5 }, id = 'c1', name = 't1' } } },
                stream = { split = { 2 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=5,loc=["b"],msg="Input should be a valid string",type="string_type"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":5}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=5,loc=["b"],msg="Input should be a valid string",type="string_type"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 16, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 x2, text; tools: t1 returns x2 (takes 1 ticks); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c1', name = 't1' } } },
                stream = { split = { 9 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 20, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1, text; tools: t1 returns x2 (max_retries 3); ordered, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 10 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } } },
                stream = { split = { 9, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9, 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="recovered">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 11, requests = 2, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1, text; tools: t1 returns x2 (sequential, max_retries 3, takes 1 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { a = 'x', b = 'x' }, id = 'c1', name = 't1' } } },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x">',
              'block_delta index=0 delta={args_delta="\\",\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all don">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="e"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 10, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives signed thinking + text; tools: t1 returns x2 (takes 2 ticks); t2 returns (takes 1 ticks); early end, ordered',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = { { signature = 'sg', thinking = 'pondering deeply' }, { text = 'then answer' } },
                stream = { split = { 2, 5 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  thinking content="pondering deeply" provider_name="function" signature="sg"',
              '  text content="then answer"',
            },
            events = {
              'block_start index=0 block=<thinking content="po">',
              'block_delta index=0 delta={block_delta_kind="thinking",content_delta="nde"}',
              'block_delta index=0 delta={block_delta_kind="thinking",content_delta="ring deeply",provider_name="function",signature_delta="sg"}',
              'block_end index=0 next_block_kind="text" block=<thinking content="pondering deeply" provider_name="function" signature="sg">',
              'block_start index=1 previous_block_kind="thinking" block=<text content="th">',
              'final_result',
              'block_delta index=1 delta={block_delta_kind="text",content_delta="en answer"} chunks=2',
              'block_end index=1 block=<text content="then answer">',
            },
            output = '{kind="text",value="then answer"}',
            usage = { input_tokens = 50, output_tokens = 7, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 2 t1 calls + unknown tool ghost, text; tools: t1 returns x3 (sequential, max_retries 3, takes 1/2 ticks); parallel, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 11 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 2, 6, 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2, 6, 9 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=3',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=3 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"} chunks=2',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 24, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 2 t1 calls, 2 t1 calls, text; tools: t1 returns then fails x2 (sequential, max_retries 3, takes 1/2 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = { { ['return'] = 10 }, { fail = 'it broke' }, { fail = 'it broke' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                },
                stream = { split = { 3, 7 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc2', name = 't1' } },
                },
                stream = { split = { 3, 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 3, 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10>',
              'block_start index=0 block=<text content="cal">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ling tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a">',
              'block_delta index=2 delta={args_delta="\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a">',
              'block_delta index=0 delta={args_delta="\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1,\\"b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc2"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="failed" content="it broke">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="failed" content="it broke">',
              'block_start index=0 block=<text content="all">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta=" done"} chunks=2',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 42, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 2 t1 calls, 2 t1 calls, text; tools: t1 returns x3 (sequential, max_retries 3); ordered, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c2', name = 't1' } },
                },
                stream = { split = { 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc2', name = 't1' } },
                },
                stream = { split = { 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=17}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="calling t">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,">',
              'block_delta index=1 delta={args_delta="\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,">',
              'block_delta index=0 delta={args_delta="\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}">',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 33, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, 3 t1 calls, text; tools: t1 retries x2 then returns x2 (max_retries 3, takes 1/1/1 ticks); sequential',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential' },
          tools = {
            {
              calls = {
                { retry = 'try again' },
                { retry = 'try again' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 7 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=17}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="success" content="recovered"',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="calling">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta=" tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,">',
              'block_delta index=1 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,">',
              'block_delta index=2 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,">',
              'block_delta index=0 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,">',
              'block_delta index=1 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="success" content="recovered">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all don">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="e"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 39, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, 3 t1 calls, text; tools: t1 returns x2 then retries x2 (takes 1/0/0 ticks); parallel, retries output=1,tools=2, tool timeout 0.05',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { ['return'] = 10 }, { ['return'] = 11 }, { retry = 'try again' }, { retry = 'try again' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 10, 12 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 10, 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10, 12 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=28}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=3 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="rc1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="rc2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="rc3"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 54, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, 3 t1 calls, text; tools: t1 returns x4 (max_retries 3, takes 1/2/3 ticks); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = {
                { ['return'] = 10 },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1, 2, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 6, 8, 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc3', name = 't1' } },
                },
                stream = { split = { 6, 8, 9 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6, 8, 9 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=32}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10>',
              'block_start index=0 block=<text content="callin">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="g tools"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta=".5}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1">',
              'block_delta index=3 delta={args_delta=".5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=3',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=".5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc1"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=".5}",block_delta_kind="tool_call",tool_call_id="rc2"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta=".5,\\"b\\":true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc3"} chunks=3',
              'block_end index=2 block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all do">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ne"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 63, requests = 3, tool_calls = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, call t1, text; tools: t1 fails then returns x3 (sequential, max_retries 3, takes 3/2/1 ticks); ordered; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = {
                { fail = 'it broke' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 13 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke">',
              'block_start index=0 block=<text content="calling tools">',
              'final_result',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=1 delta={args_delta="true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=2 delta={args_delta="\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=3 delta={args_delta="true,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":">',
              'block_delta index=0 delta={args_delta="true}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 36, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, call t1, text; tools: t1 returns then retries then returns x2 (sequential, max_retries 3, takes 3/2/1 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { retry = 'try again' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 5, 13 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 5, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5, 13 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="calli">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ng tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1,\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":">',
              'block_delta index=3 delta={args_delta="1,\\"b\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":">',
              'block_delta index=0 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="all d">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="one"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 36, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, call t1, text; tools: t1 returns then retries then returns x2 (sequential, takes 1/1/1 ticks); parallel, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { ['return'] = 10 },
                { retry = 'try again' },
                { ['return'] = 12 },
                { ['return'] = 'recovered' },
              },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 1, 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 4, 7 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } },
                stream = { split = { 4, 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 4, 7 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=30}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=12',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10>',
              'block_start index=0 block=<text content="call">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ing tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\"">',
              'block_delta index=1 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\"">',
              'block_delta index=2 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\"">',
              'block_delta index=3 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=12>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="recovered">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\"">',
              'block_delta index=0 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="recovered">',
              'block_start index=0 block=<text content="all ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="done"} chunks=2',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 42, requests = 3, tool_calls = 4 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, call t1, text; tools: t1 returns x4 (sequential, max_retries 3, takes 1/0/0 ticks); sequential, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', tool_timeout = 0.05 },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { ['return'] = 11 },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1, 0, 0 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = 'x' }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 10, 12 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 10, 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10, 12 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=32}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":\\"x\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"">',
              'block_delta index=3 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 43, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + 3 t1 calls, text; tools: t1 returns then retries then returns x2 (max_retries 3, takes 1/2/3 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { retry = 'try again' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1, 2, 3 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"">',
              'block_delta index=2 delta={args_delta="b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"">',
              'block_delta index=3 delta={args_delta="b\\":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 22, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call f1, text x2; tools: f1 retries then returns; early end, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'text' },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 5, 8 } },
              },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 5, 8 } } },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 5, 8 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="plain answer"',
            },
            events = {
              'block_start index=0 block=<text content="plain">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta=" answer"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="plain answer">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<text content="plain">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta=" answer"} chunks=2',
              'block_end index=0 block=<text content="plain answer">',
            },
            output = '{kind="text",value="plain answer"}',
            usage = { input_tokens = 100, output_tokens = 13, requests = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2 + call t3, call t1 + call t2 + call t3, text; tools: t1 fails x2 (max_retries 3, takes 1 ticks); t2 returns x2 (max_retries 3); t3 retries x2 (max_retries 3); parallel, retries output=1,tools=2, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'str' },
            },
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'str' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 8 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=3,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="rc2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="rc3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="calling ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"">',
              'block_delta index=1 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"">',
              'block_delta index=2 delta={args_delta="b\\":\\"x\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"">',
              'block_delta index=3 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"">',
              'block_delta index=0 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"">',
              'block_delta index=1 delta={args_delta="b\\":\\"x\\",\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"">',
              'block_delta index=2 delta={args_delta="b\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="rc2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="rc3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=3,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 48, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2 + call t3, text; tools: t1 returns x2 (sequential, takes 1 ticks); t2 returns x2; t3 returns x2; ordered, retries output=1,tools=2, tool timeout 0.05; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'ordered',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { ['return'] = { items = { 1, 2 }, sum = 3 } }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 11 }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
            },
            {
              calls = { { ['return'] = 12 }, { ['return'] = 'recovered' } },
              name = 't3',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<text content="calling tool">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="s"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=3 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 29, requests = 2, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2 + unknown tool ghost, text; tools: t1 retries x2 (takes 1 ticks); t2 returns x2; ordered, tool timeout 0.05',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', tool_timeout = 0.05 },
          tools = {
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't2',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=14}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"">',
              'block_delta index=2 delta={args_delta="a\\":1}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=3 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=1}>',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 17, requests = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2, call t1, text; tools: t1 returns metadata content x2 (sequential, max_retries 3, takes 1 ticks); t2 retries x2 (max_retries 3); sequential, tool timeout 0.05',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', tool_timeout = 0.05 },
          tools = {
            {
              calls = {
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { retry = 'try again' }, { retry = 'try again' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                },
                stream = { split = { 12 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 12 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=19}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="calling tool">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="s"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=2 block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":true}",block_delta_kind="tool_call",tool_call_id="m1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 29, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2, call t1, text; tools: t1 returns x2 (max_retries 3, takes 2 ticks, checks args to retry); t2 fails x2 (max_retries 3, takes 1 ticks); sequential, retries output=1,tools=0; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 2 },
            },
            {
              calls = { { fail = 'it broke' }, { fail = 'it broke' } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 99, b = 'x' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't2' } },
                },
                stream = { split = { 10, 12 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } },
                stream = { split = { 10, 12 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10, 12 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=22}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b">',
              'block_delta index=1 delta={args_delta="\\":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=2 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":\\"x\\"}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 33, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2, text; tools: t1 returns x2 (sequential, takes 2 ticks); t2 returns x2 (takes 1 ticks); ordered',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = {
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
                { ['return'] = { items = { 1, 2 }, sum = 3 } },
              },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              sequential = true,
              ticks = { 2 },
            },
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c2', name = 't2' } },
                },
                stream = { split = { 5, 11 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 5, 11 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=21}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content={items=[1,2],sum=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="calli">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ng tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":">',
              'block_delta index=1 delta={args_delta="1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":">',
              'block_delta index=2 delta={args_delta="1.5,\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c2"} chunks=2',
              'block_end index=2 block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content={items=[1,2],sum=3}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<text content="all d">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="one"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 24, requests = 2, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + unknown tool ghost + call t1, text; tools: t1 returns x3 (sequential, max_retries 3, takes 3/1 ticks); sequential, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 12 }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              sequential = true,
              ticks = { 3, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 'zzz' }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't1' } },
                },
                stream = { split = { 4, 11, 13 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 4, 11, 13 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=24}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="call">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ing tools"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\"">',
              'block_delta index=1 delta={args_delta=":1,\\"b\\":\\"zzz\\"}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=3',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\"">',
              'block_delta index=3 delta={args_delta=":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"} chunks=2',
              'block_end index=3 block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c3" outcome="success" content=12>',
              'block_start index=0 block=<text content="all ">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="done"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 26, requests = 2, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + unknown tool ghost + call t3, call t1 + unknown tool ghost + call t3, text; tools: t1 returns x2 (max_retries 3, takes 3 ticks); t3 retries then returns (max_retries 3, takes 1 ticks); parallel, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 3 },
            },
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't3',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c3', name = 't3' } },
                },
                stream = { split = { 6 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc3', name = 't3' } },
                },
                stream = { split = { 6 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 6 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=18}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="rc2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t3" tool_call_id="rc3" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused">',
              'block_start index=0 block=<text content="callin">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="g tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1">',
              'block_delta index=1 delta={args_delta=",\\"b\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_end index=2 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'block_start index=3 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1">',
              'block_delta index=3 delta={args_delta=",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c3"}',
              'block_end index=3 block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c2" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1">',
              'block_delta index=0 delta={args_delta=",\\"b\\":2,\\"zz\\":1}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1">',
              'block_delta index=2 delta={args_delta=",\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc3"}',
              'block_end index=2 block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc2" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="rc2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=2,cause="unknown_tool",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t3" tool_call_id="rc3" outcome="success" content="recovered">',
              'block_start index=0 block=<text content="all do">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ne"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 36, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1, call t1, text; tools: t1 retries then returns (max_retries 3, takes 1 ticks); ordered, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } } },
                stream = { split = { 2 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}>',
              'block_start index=0 block=<text content="ca">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="lling tools"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"">',
              'block_delta index=1 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="recovered">',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="recovered">',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 18, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1, call t1, text; tools: t1 returns x2 (takes 1 ticks); parallel, retries output=1,tools=2, tool timeout 0.05',
      function()
        local runs = play({
          agent = {
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 2 },
            tool_timeout = 0.05,
          },
          tools = {
            {
              calls = { { ['return'] = { items = { 1, 2 }, sum = 3 } }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c1', name = 't1' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } } },
                stream = { split = { 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="calling to">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ols"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="c1"}',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=0 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="rc1"}',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<text content="all done">',
              'final_result',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 19, requests = 3 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1, text; tools: t1 returns x2 (takes 1 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'calling tools' },
                  { tool_call = { args = { a = 1.5 }, id = 'c1', name = 't1' } },
                },
                stream = { split = { 3, 7, 10 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 3, 7, 10 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<text content="cal">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ling tools"} chunks=3',
              'block_end index=0 next_block_kind="tool-call" block=<text content="calling tools">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a">',
              'block_delta index=1 delta={args_delta="\\":1.5}",block_delta_kind="tool_call",tool_call_id="c1"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'block_start index=0 block=<text content="all">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta=" done"} chunks=2',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 100, output_tokens = 13, requests = 2 },
          },
        }, runs)
      end
    )

    it('returns text when model gives text x2; tools: t1 returns', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = {
          turns = {
            { blocks = { { text = 'no tools needed' } }, stream = { split = { 12 } } },
            { blocks = { { text = 'finished' } }, stream = { split = { 12 } } },
          },
        },
        runs = { { entry = 'stream', prompt = 'go' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
            '  text content="no tools needed"',
          },
          events = {
            'block_start index=0 block=<text content="no tools nee">',
            'final_result',
            'block_delta index=0 delta={block_delta_kind="text",content_delta="ded"}',
            'block_end index=0 block=<text content="no tools needed">',
          },
          output = '{kind="text",value="no tools needed"}',
          usage = { input_tokens = 50, output_tokens = 4, requests = 1 },
        },
      }, runs)
    end)

    it('returns text when model gives text x2; tools: t1 returns; per_request_input_tokens_limit 52', function()
      local runs = play({
        agent = { output = { deferred = false, mode = 'text' } },
        tools = { { calls = { { ['return'] = 'normal ok' } }, name = 't1', schema = { a = 'int', b = 'int' } } },
        model = {
          turns = {
            { blocks = { { text = 'no tools needed' } }, stream = { split = { 9 } } },
            { blocks = { { text = 'finished' } }, stream = { split = { 9 } } },
          },
        },
        runs = { { entry = 'stream', prompt = 'go', usage_limits = { per_request_input_tokens_limit = 52 } } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="go" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
            '  text content="no tools needed"',
          },
          events = {
            'block_start index=0 block=<text content="no tools ">',
            'final_result',
            'block_delta index=0 delta={block_delta_kind="text",content_delta="needed"}',
            'block_end index=0 block=<text content="no tools needed">',
          },
          output = '{kind="text",value="no tools needed"}',
          usage = { input_tokens = 50, output_tokens = 3, requests = 1 },
        },
      }, runs)
    end)

    it(
      'returns text when model gives text x3; tools: f1 returns x2; graceful end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'text' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'plain answer' } }, stream = { split = { 2 } } },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 2 } } },
              { blocks = { { text = 'plain answer' } }, stream = { split = { 2 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="plain answer"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="plain answer"',
            },
            events = {
              'block_start index=0 block=<text content="pl">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ain answer"}',
              'block_end index=0 block=<text content="plain answer">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="bad output",retry={attempt=1,cause="model_retry",max_retries=2},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="plain answer">',
              'block_start index=0 block=<text content="pl">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ain answer"}',
              'block_end index=0 block=<text content="plain answer">',
            },
            output = '{kind="text",value="plain answer"}',
            usage = { input_tokens = 100, output_tokens = 6, requests = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text; tools: t1 returns x2 (takes 2 ticks); t2 returns (takes 1 ticks); exhaustive end, ordered',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = { { blocks = { { text = 'streamed text, with words' } }, stream = { split = { 3, 8 } } } },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  text content="streamed text, with words"',
            },
            events = {
              'block_start index=0 block=<text content="str">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="eamed text, with words"} chunks=2',
              'block_end index=0 block=<text content="streamed text, with words">',
            },
            output = '{kind="text",value="streamed text, with words"}',
            usage = { input_tokens = 50, output_tokens = 5, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives unknown tool ghost + call t2 + unknown tool ghost x2, text; tools: t2 retries then returns (takes 2 ticks); sequential, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { retry = 'try again' }, { ['return'] = 'recovered' } },
              name = 't2',
              schema = { a = 'float', b = 'bool' },
              ticks = { 2 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                stream = { split = { 7 } },
              },
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'rc1', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc3', name = 'ghost' } },
                },
                stream = { split = { 7 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 7 } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=9}',
              '  tool-call tool_name="ghost" tool_call_id="rc1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="rc3" args="{}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="rc1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="rc2" outcome="success" content="recovered"',
              '  tool-return tool_name="ghost" tool_call_id="rc3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.">',
              'block_delta index=1 delta={args_delta="5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="c2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c3" args="{}">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.">',
              'block_delta index=1 delta={args_delta="5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="rc2"}',
              'block_end index=1 next_block_kind="tool-call" block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'block_start index=2 previous_block_kind="tool-call" block=<tool-call tool_name="ghost" tool_call_id="rc3" args="{}">',
              'block_end index=2 block=<tool-call tool_name="ghost" tool_call_id="rc3" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc1" args="{}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="rc3" args="{}">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="rc1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=2,cause="unknown_tool",max_retries=2}>',
              'function_tool_result block=<tool-return tool_name="t2" tool_call_id="rc2" outcome="success" content="recovered">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="rc3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=2,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<text content="all don">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="e"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 21, requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives unknown tool ghost, call t1, text; tools: t1 returns; parallel, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = { { calls = { { ['return'] = 'more' } }, name = 't1', schema = { a = 'float', b = 'bool' } } },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } } },
                stream = { split = { 2, 8 } },
              },
              {
                blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } },
                stream = { split = { 2, 8 } },
              },
              { blocks = { { text = 'all done' } }, stream = { split = { 2, 8 } } },
            },
          },
          runs = {
            {
              entry = 'stream',
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="more"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="more"',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="all done"',
            },
            events = {
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="more">',
              'block_start index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'block_end index=0 block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'function_tool_call args_valid=false block=<tool-call tool_name="ghost" tool_call_id="c1" args="{}">',
              'function_tool_result block=<tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1.5,\\"b\\":true}",block_delta_kind="tool_call",tool_call_id="m1"} chunks=2',
              'block_end index=0 block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}">',
              'function_tool_result block=<tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="more">',
              'block_start index=0 block=<text content="al">',
              'final_result',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="l done"}',
              'block_end index=0 block=<text content="all done">',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 150, output_tokens = 12, requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )
  end)

  describe('tool or text output', function()
    it(
      'fails with ToolRaised (validator exploded) when model gives output final_result x3; tools: f1 returns x2; exhaustive end, retries output=0,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tool_or_text' },
            retries = { output = 0, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 2, 8 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 2, 8 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } },
                stream = { split = { 2, 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives call f1 + output final_result x3; tools: f1 returns x2; graceful end, retries output=2,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'tool_or_text' },
            retries = { output = 2, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 2 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 2 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"">',
              'block_delta index=0 delta={args_delta="a\\":1,\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"}',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=1 delta={args_delta="x\\":1}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 10, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives output final_result + call f1, output final_result x2; tools: f1 returns x2; exhaustive end, retries output=2,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tool_or_text' },
            retries = { output = 2, tools = 1 },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\"">',
              'block_delta index=1 delta={args_delta=":2}",block_delta_kind="tool_call",tool_call_id="f1"}',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_call args_valid=true block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 10, requests = 1, tool_calls = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('tool output', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives output final_result x3; tools: f1 retries then returns; exhaustive end, retries output=2,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'final_result' } } },
                stream = { split = { 3, 6, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 3, 6, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 3, 6, 13 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content=[{loc=["x"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{}">',
              'output_tool_call args_valid=false block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content=[{loc=["x"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\":1}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\":1}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives HTTP 500, output final_result; tools: t1 retries then returns (takes 1 ticks); t2 returns (takes 2 ticks); early end, parallel, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { mode = 'tool' },
            parallel = 'parallel',
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 2 } },
          },
          model = {
            turns = {
              { raise = { body = 'stream failed', kind = 'http', status = 500 } },
              { blocks = { { tool_call = { args = { x = 6 }, id = 'o2', name = 'final_result' } } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name=""',
            },
            events = {},
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives output final_result breaking after chunk 1, output final_result; tools: t1 returns x2 (takes 2 ticks); t2 returns (takes 1 ticks); graceful end, ordered; output_tokens_limit 20',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'tool' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 5 }, id = 'o1', name = 'final_result' } } },
                raise_after_chunk = 1,
                stream = { split = { 3, 8 } },
              },
              { blocks = { { tool_call = { args = { x = 6 }, id = 'o2', name = 'final_result' } } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { output_tokens_limit = 20 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=2}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x">',
              'final_result tool_name="final_result" tool_call_id="o1"',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ProviderHttpError (status_code: 500, model_name: model-0) when model gives output final_result breaking after chunk 1000, output final_result; tools: t1 retries then returns (takes 2 ticks); t2 returns (takes 1 ticks); graceful end, ordered; request_limit 1',
      function()
        local runs = play({
          agent = { end_strategy = 'graceful', output = { mode = 'tool' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { retry = 'again' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 2 },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' }, ticks = { 1 } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 5 }, id = 'o1', name = 'final_result' } } },
                raise_after_chunk = 1000,
                stream = { split = { 2, 5 } },
              },
              { blocks = { { tool_call = { args = { x = 6 }, id = 'o2', name = 'final_result' } } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { request_limit = 1 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response interrupted model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}"',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="x\\":5}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
            },
            error = 'ProviderHttpError: status_code: 500, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives call f1 + output final_result x3; tools: f1 returns x2; early end, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tool' },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 7, 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 7, 9 } },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 7, 9 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=11}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,">',
              'block_delta index=0 delta={args_delta="\\"b\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives output final_result x3; tools: f1 returns x2; graceful end, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'tool' },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 'one' }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 9 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 9 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 9 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\"}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}">',
              'output_tool_call args_valid=false block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives 2 output final_results x3; tools: f1 retries then returns; exhaustive end, retries output=2,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 2, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2', name = 'final_result' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
                stream = { split = { 10 } },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
                stream = { split = { 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o2" outcome="success" content="Output tool processed, but its value will not be the final result of the agent run."',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o2" outcome="success" content="Output tool processed, but its value will not be the final result of the agent run.">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 6, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives output final_result x2; tools: t1 returns x2; t2 returns; early end, parallel; tool_calls_limit 0',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { mode = 'tool' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 5 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 1, 4, 9 } },
              },
              { blocks = { { tool_call = { args = { x = 6 }, id = 'o2', name = 'final_result' } } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { tool_calls_limit = 0 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\"x\\":5}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
            },
            output = '{kind="object",name="Answer",value={x=5}}',
            usage = { input_tokens = 50, output_tokens = 6, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives output final_result x2; tools: t1 returns x2; t2 returns; exhaustive end, sequential; total_tokens_limit 70',
      function()
        local runs = play({
          agent = { end_strategy = 'exhaustive', output = { mode = 'tool' }, parallel = 'sequential' },
          tools = {
            {
              calls = { { ['return'] = 'one' }, { ['return'] = 'one' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
            },
            { calls = { { ['return'] = 'two' } }, name = 't2', schema = { a = 'int', b = 'int' } },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 5 }, id = 'o1', name = 'final_result' } } },
                stream = 'per_char',
              },
              { blocks = { { tool_call = { args = { x = 6 }, id = 'o2', name = 'final_result' } } } },
            },
          },
          runs = { { entry = 'stream', prompt = 'stream it', usage_limits = { total_tokens_limit = 70 } } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="stream it" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\"x\\":5}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=6',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":5}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
            },
            output = '{kind="object",name="Answer",value={x=5}}',
            usage = { input_tokens = 50, output_tokens = 10, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives output final_result x3; tools: f1 retries then returns; early end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
              {
                blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } },
                stream = { split = { 8, 13 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 100, output_tokens = 6, requests = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives text + output final_result x3; tools: f1 returns x2; early end, retries output=2,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 2, tools = 1 },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
                stream = { split = { 7 } },
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 7 } },
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
                stream = { split = { 7 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            events = {
              'block_start index=0 block=<text content="here it">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta=" is"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="here it is">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'final_result tool_name="final_result" tool_call_id="o1"',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed.">',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 50, output_tokens = 6, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('two output tools', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives text, output choice x2; tools: f1 retries then returns; graceful end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'tools2' },
            retries = { output = 0, tools = 1 },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              { blocks = { { text = 'just words' } }, stream = { split = { 8 } } },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 8 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 8 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=3}',
              '  text content="just words"',
            },
            events = {
              'block_start index=0 block=<text content="just wor">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ds"}',
              'block_end index=0 block=<text content="just words">',
              'model_response_rejected attempt=1 reason={block_kind="retry-feedback",content="Please include your response in a tool call.",retry={cause="no_output"},timestamp="2000-01-01T00:00:00Z"} run_step=1 response=<response complete model_name="model-0" usage={input_tokens=50,output_tokens=3} |  text content="just words">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives output answer, output choice x2; tools: f1 returns x2; graceful end, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'tools2' },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = { x = 'seven' }, id = 'o1', name = 'answer' } } },
                stream = { split = { 4 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 4 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 4 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="answer" tool_call_id="o1" args="{\\"x\\":\\"seven\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="answer" tool_call_id="o1" outcome="retried" content=[{input="seven",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="answer" tool_call_id="o1" args="{\\"x\\"">',
              'final_result tool_name="answer" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta=":\\"seven\\"}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="answer" tool_call_id="o1" args="{\\"x\\":\\"seven\\"}">',
              'output_tool_call args_valid=false block=<tool-call tool_kind="output" tool_name="answer" tool_call_id="o1" args="{\\"x\\":\\"seven\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="answer" tool_call_id="o1" outcome="retried" content=[{input="seven",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"la">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="bel\\":\\"a\\"}",block_delta_kind="tool_call",tool_call_id="o1"}',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives text + output choice, output choice x2; tools: f1 returns x2; early end, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tools2' },
            validator = { { retry = 'bad output' } },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } },
                },
                stream = { split = { 1, 12 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 1, 12 } },
              },
              {
                blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } },
                stream = { split = { 1, 12 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=10}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<text content="h">',
              'block_delta index=0 delta={block_delta_kind="text",content_delta="ere it is"}',
              'block_end index=0 next_block_kind="tool-call" block=<text content="here it is">',
              'block_start index=1 previous_block_kind="text" block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=1 delta={args_delta="\\"label\\":\\"a\\"}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
              'block_end index=1 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\"label\\":\\"a\\"}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives output choice x3; tools: f1 retries then returns; exhaustive end, retries output=2,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tools2' },
            retries = { output = 2, tools = 1 },
            validator = { { retry = 'bad output' }, 'accept' },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'choice' } } },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1b', name = 'choice' } } },
                stream = { split = { 6 } },
              },
              {
                blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1b', name = 'choice' } } },
                stream = { split = { 6 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content=[{loc=["label"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="retried" content=[{loc=["label"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=1}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}"',
              'request interrupted',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{}">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{}">',
              'output_tool_call args_valid=false block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content=[{loc=["label"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}">',
              'final_result tool_name="choice" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}">',
              'output_tool_call args_valid=false block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="retried" content=[{loc=["label"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=2}>',
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}">',
              'final_result tool_name="choice" tool_call_id="o1b"',
              'block_end index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}">',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'returns Choice when model gives output choice + call f1 x3; tools: f1 returns x2; early end, retries output=2,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tools2' },
            retries = { output = 2, tools = 1 },
            validator = { 'accept' },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' } },
              name = 'f1',
              schema = { a = 'int', b = 'int' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 9, 10 } },
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
                stream = { split = { 9, 10 } },
              },
            },
          },
          runs = { { entry = 'stream', prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=50,output_tokens=15}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="Tool not executed - a final result was already processed."',
            },
            events = {
              'block_start index=0 block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":">',
              'final_result tool_name="choice" tool_call_id="o1"',
              'block_delta index=0 delta={args_delta="\\"a\\"}",block_delta_kind="tool_call",tool_call_id="o1"} chunks=2',
              'block_end index=0 next_block_kind="tool-call" block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'block_start index=1 previous_block_kind="tool-call" block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b">',
              'block_delta index=1 delta={args_delta="\\":2}",block_delta_kind="tool_call",tool_call_id="f1"} chunks=2',
              'block_end index=1 block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'output_tool_call args_valid=true block=<tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}">',
              'output_tool_result block=<tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Final result processed.">',
              'function_tool_call block=<tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}">',
              'function_tool_result block=<tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="Tool not executed - a final result was already processed.">',
            },
            output = '{kind="object",name="Choice",value={label="a"}}',
            usage = { input_tokens = 50, output_tokens = 15, requests = 1 },
          },
        }, runs)
      end
    )
  end)
end)
