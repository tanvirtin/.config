local env = require('agent.testing.env')
local testing = require('agent.testing')
local summary = require('agent.testing.summary')

local eq = assert.are.same

local function play(scenario, options)
  return summary.build_runs(testing.play(scenario, env.freeze()), options)
end

describe('Run tool scenarios:', function()
  describe('text output', function()
    it(
      'fails with ModelMisbehavior (Function tool calls must have unique `tool_call_id` values; duplica...) when model gives call t1 + 2 unknown tool ghosts (length), text; tools: t1 returns x2 (max_retries 3, takes 1 ticks); ordered, retries output=1,tools=0, tool timeout 0.05; with 2 history messages; no prompt',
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
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                finish_reason = 'length',
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=60,output_tokens=20}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Function tool calls must have unique `tool_call_id` values; duplicate `tool_call_id`s: ["c1"]',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=34}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=29}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=19}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=15}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=22}',
              '  text content="calling tools"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=9}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=85,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content={items=[1,2],sum=3}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=91,output_tokens=35}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1.5}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'rc1', name = 'ghost' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 'x', b = 2 }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=18}',
              '  text content="calling tools"',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=100,output_tokens=28}',
              '  tool-call tool_name="ghost" tool_call_id="rc1" args="{}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'rc1', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=18}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=83,output_tokens=30}',
              '  tool-call tool_name="ghost" tool_call_id="rc1" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'ghost\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives 3 t1 calls (length), call t1, text; tools: t1 returns then retries x3 (sequential, takes 1/2/3 ticks); sequential, retries output=1,tools=0',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'sequential', retries = { output = 1, tools = 0 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { retry = 'try again' },
                { retry = 'try again' },
                { retry = 'try again' },
              },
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
                  { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'c3', name = 't1' } },
                },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=53,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 0.) when model gives call t1 x2, text; tools: t1 returns metadata content x2 (takes 1 ticks); sequential, retries output=1,tools=0, tool timeout 0.05; with 2 history messages; no prompt',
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
                { content = 'extra info', metadata = { k = 1 }, ['return'] = 'with content' },
              },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'c1', name = 't1' } } } },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=31}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 0.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'t1\' exceeded max retries count of 1.) when model gives 2 t1 calls (length), 2 t1 calls, text; tools: t1 returns then raises x2 (takes 1/1 ticks); parallel',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { raise = 'boom' }, { raise = 'boom' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'c2', name = 't1' } },
                },
                finish_reason = 'length',
              },
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=53,output_tokens=15}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="{\\"a\\": 1, \\"b",msg="Invalid JSON: EOF while parsing a string at line 1 column 11",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=81,output_tokens=30}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 1.',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc2', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 5 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=5,loc=["b"],msg="Input should be a valid string",type="string_type"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=91,output_tokens=41}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":5}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=102,output_tokens=49}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=21}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  prompt content="extra info" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=90,output_tokens=40}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { a = 99, b = 2 }, id = 'rc1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=8}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=61,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":2}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=17}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=81,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = true }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=27}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=2,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=92,output_tokens=47}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'t1\' exceeded max retries count of 2.',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolCallTruncated (Model token limit (provider default) exceeded while generating a to...) when model gives call t1 (length), text; tools: t1 returns x2 (takes 1 ticks); ordered',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered' },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              name = 't1',
              schema = { a = 'int', b = 'int' },
              ticks = { 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = { { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } } },
                finish_reason = 'length',
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=53,output_tokens=9}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              'request interrupted',
            },
            error = 'ToolCallTruncated: Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="recovered"',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}',
              '  prompt content="extra info" source={source_kind="user"}',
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=17}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=86,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 99, b = 2 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=26}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=30}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc3', name = 'ghost' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=18}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request interrupted',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
            error = 'ToolRaised: boom',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 99, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc3', name = 'ghost' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=13}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=87,output_tokens=26}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="rc3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="a must not be 99" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="ghost" tool_call_id="rc3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=121,output_tokens=28}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=111,output_tokens=30}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=112,output_tokens=32}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc2', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=8}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=85,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=117,output_tokens=18}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls (length), 3 t1 calls, text; tools: t1 returns x4 (max_retries 3, takes 3/2/1 ticks); ordered, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'ordered', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' }, { ['return'] = 12 }, { ['return'] = 12 } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c3', name = 't1' } },
                },
                finish_reason = 'length',
              },
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = 'zzz' }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=53,output_tokens=24}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="{\\"a\\": 1, \\"b",msg="Invalid JSON: EOF while parsing a string at line 1 column 11",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=104,output_tokens=48}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input="{\\"a\\": 1, \\"b",msg="Invalid JSON: EOF while parsing a string at line 1 column 11",type="json_invalid"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=155,output_tokens=50}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives 3 t1 calls (length), call t1, text; tools: t1 returns x4 (sequential, max_retries 3, takes 3/2/1 ticks); parallel, retries output=1,tools=2',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', retries = { output = 1, tools = 2 } },
          tools = {
            {
              calls = {
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'unused' },
                { ['return'] = 'recovered' },
              },
              max_retries = 3,
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 3, 2, 1 },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'c2', name = 't1' } },
                  { tool_call = { args = { a = 'x', b = 'x' }, id = 'c3', name = 't1' } },
                },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="{\\"a\\": 1, \\"b",msg="Invalid JSON: EOF while parsing a string at line 1 column 11",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=122,output_tokens=27}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=123,output_tokens=29}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="with content" metadata={k=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content=12',
              '  prompt content="extra info" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=59,output_tokens=42}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content=12',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="success" content=12',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=44}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 174, output_tokens = 107, requests = 3, tool_calls = 6 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=105,output_tokens=26}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=110,output_tokens=28}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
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
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' }, { ['return'] = 12 }, { ['return'] = 12 } },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = { { user = 'start' }, { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } } },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=26}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=105,output_tokens=32}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=106,output_tokens=34}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 3 },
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=112,output_tokens=30}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=113,output_tokens=32}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=75,output_tokens=30}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 0 },
          },
        }, runs)
      end
    )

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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = { { user = 'start' }, { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } } },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=95,output_tokens=25}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 2 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=103,output_tokens=40}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="rc2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="rc3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=153,output_tokens=42}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=21}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=28}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=69,output_tokens=30}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives call t1 + call t2 + unknown tool ghost (length), call t1, text; tools: t1 returns x2 (max_retries 3, takes 1 ticks); t2 returns x2 (max_retries 3); parallel, tool timeout 0.05',
      function()
        local runs = play({
          agent = { output = { mode = 'text' }, parallel = 'parallel', tool_timeout = 0.05 },
          tools = {
            {
              calls = { { ['return'] = 'unused' }, { ['return'] = 'unused' } },
              max_retries = 3,
              name = 't1',
              schema = { a = 'float', b = 'bool' },
              ticks = { 1 },
            },
            {
              calls = { { ['return'] = 11 }, { ['return'] = 11 } },
              max_retries = 3,
              name = 't2',
              schema = { a = 'float', b = 'bool' },
            },
          },
          model = {
            turns = {
              {
                blocks = {
                  { tool_call = { args = '{"a": 1, "b', id = 'c1', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'c2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=53,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\": 1, \\"b"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="{\\"a\\": 1, \\"b",msg="Invalid JSON: EOF while parsing a string at line 1 column 11",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=92,output_tokens=25}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=101,output_tokens=27}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=74,output_tokens=18}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 0 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=12}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=84,output_tokens=18}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=85,output_tokens=20}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } } } },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=7}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=58,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=59,output_tokens=16}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              { blocks = { { tool_call = { args = { a = 1, b = 5 }, id = 'c1', name = 't1' } } } },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=6}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=5,loc=["b"],msg="Input should be a valid string",type="string_type"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=71,output_tokens=13}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=72,output_tokens=15}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              { blocks = { { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'c1', name = 't1' } } } },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=69,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=25}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'c1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=16}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { input_tokens = 105, output_tokens = 30, requests = 2, tool_calls = 2 },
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
              { blocks = { { tool_call = { args = { a = 'x', b = 'x' }, id = 'c1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=78,output_tokens=16}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 1 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=15}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=80,output_tokens=17}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc2', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=37}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="failed" content="it broke"',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=72,output_tokens=39}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc2', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=86,output_tokens=37}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=120,output_tokens=39}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=18}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=79,output_tokens=34}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="success" content="recovered"',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=97,output_tokens=36}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=20}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=68,output_tokens=38}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=83,output_tokens=40}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1.5 }, id = 'rc2', name = 't1' } },
                  { tool_call = { args = { a = 1.5, b = true, zz = 1 }, id = 'rc3', name = 't1' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=30}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=87,output_tokens=51}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="rc2" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="rc3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="rc2" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="rc3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=122,output_tokens=53}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 3 },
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=33}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=97,output_tokens=40}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=98,output_tokens=42}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=23}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content="unused"',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=97,output_tokens=29}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=102,output_tokens=31}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = { { user = 'start' }, { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } } },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content=10',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=26}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=12',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=59,output_tokens=32}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=34}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 4 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=31}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=104,output_tokens=38}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=105,output_tokens=40}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=27}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              '  tool-call tool_name="t1" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":\\"x\\",\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="retried" content=[{input="x",loc=["a"],msg="Input should be a valid number, unable to parse string as a number",type="float_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=100,output_tokens=29}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = { a = 1, b = 'x', zz = 1 }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = { a = 1, b = 'x' }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=31}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=91,output_tokens=53}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1,\\"b\\":\\"x\\",\\"zz\\":1}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=3,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="rc2" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="t3" tool_call_id="rc3" outcome="retried" content="try again" retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=122,output_tokens=55}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=30}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="success" content=11',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=71,output_tokens=32}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 2 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=14}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=1}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input={a=1},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=89,output_tokens=16}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call t1 + call t2 + unknown tool ghost, text; tools: t1 returns x2 (sequential, takes 1 ticks, checks args to retry); t2 fails then returns (takes 1 ticks); exhaustive end, parallel, retries output=1,tools=2; with 2 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { mode = 'text' },
            parallel = 'parallel',
            retries = { output = 1, tools = 2 },
          },
          tools = {
            {
              args_check = { retry = 'a must not be 99' },
              calls = { { ['return'] = 'unused' }, { ['return'] = 'recovered' } },
              name = 't1',
              schema = { a = 'int', b = 'str' },
              sequential = true,
              ticks = { 1 },
            },
            {
              calls = { { fail = 'it broke' }, { ['return'] = 'recovered' } },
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
                  { tool_call = { args = vim.empty_dict(), id = 'c3', name = 'ghost' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=25}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=76,output_tokens=27}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 1 },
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
              },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=16}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=67,output_tokens=23}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=76,output_tokens=25}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 'x' }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1, b = 'x' }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":99,\\"b\\":\\"x\\"}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="a must not be 99" retry={attempt=1,cause="model_retry",max_retries=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="failed" content="it broke"',
              'response complete model_name="model-0" usage={input_tokens=65,output_tokens=30}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1,\\"b\\":\\"x\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=66,output_tokens=32}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              calls = { { ['return'] = { items = { 1, 2 }, sum = 3 } }, { ['return'] = { items = { 1, 2 }, sum = 3 } } },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=17}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":\\"zzz\\"}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content={items=[1,2],sum=3}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid boolean, unable to interpret input",type="bool_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=82,output_tokens=19}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 1 },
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
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = { { user = 'start' }, { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } } },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=23}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":\\"zzz\\"}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t1" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input="zzz",loc=["b"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t1" tool_call_id="c3" outcome="success" content=12',
              'response complete model_name="model-0" usage={input_tokens=89,output_tokens=25}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 2 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2, zz = 1 }, id = 'rc1', name = 't1' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc2', name = 'ghost' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'rc3', name = 't3' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = { { user = 'start' }, { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } } },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="unused"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=24}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="c2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="c3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=1,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="c2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t3" tool_call_id="c3" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=85,output_tokens=40}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2,\\"zz\\":1}"',
              '  tool-call tool_name="ghost" tool_call_id="rc2" args="{}"',
              '  tool-call tool_name="t3" tool_call_id="rc3" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content=[{input=1,loc=["zz"],msg="Extra inputs are not permitted",type="extra_forbidden"}] retry={attempt=2,cause="validation_error",max_retries=3}',
              '  tool-return tool_name="ghost" tool_call_id="rc2" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\', \'t3\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t3" tool_call_id="rc3" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=114,output_tokens=42}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = { { user = 'start' }, { assistant_call = { args = { a = 1, b = 2 }, id = 'h1', name = 't1' } } },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=3}',
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=14}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=20}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="success" content="recovered"',
              'response complete model_name="model-0" usage={input_tokens=58,output_tokens=22}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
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
              },
              { blocks = { { tool_call = { args = { a = 1, b = 2 }, id = 'rc1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=8}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=14}',
              '  tool-call tool_name="t1" tool_call_id="rc1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="rc1" outcome="retried" content="Timed out after 0.05 seconds." retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=71,output_tokens=16}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 0 },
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
                blocks = { { text = 'calling tools' }, { tool_call = { args = { a = 1.5 }, id = 'c1', name = 't1' } } },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=7}',
              '  text content="calling tools"',
              '  tool-call tool_name="t1" tool_call_id="c1" args="{\\"a\\":1.5}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="c1" outcome="retried" content=[{input={a=1.5},loc=["b"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=9}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 2, tool_calls = 0 },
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
              },
              {
                blocks = {
                  { tool_call = { args = vim.empty_dict(), id = 'rc1', name = 'ghost' } },
                  { tool_call = { args = { a = 1.5, b = true }, id = 'rc2', name = 't2' } },
                  { tool_call = { args = vim.empty_dict(), id = 'rc3', name = 'ghost' } },
                },
              },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = { { prompt = 'use the tools' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="use the tools" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=53,output_tokens=11}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="c2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="c3" args="{}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="c2" outcome="retried" content="try again" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="ghost" tool_call_id="c3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=78,output_tokens=22}',
              '  tool-call tool_name="ghost" tool_call_id="rc1" args="{}"',
              '  tool-call tool_name="t2" tool_call_id="rc2" args="{\\"a\\":1.5,\\"b\\":true}"',
              '  tool-call tool_name="ghost" tool_call_id="rc3" args="{}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="rc1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              '  tool-return tool_name="t2" tool_call_id="rc2" outcome="success" content="recovered"',
              '  tool-return tool_name="ghost" tool_call_id="rc3" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t2\'" retry={attempt=2,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=99,output_tokens=24}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 1 },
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
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'c1', name = 'ghost' } } } },
              { blocks = { { tool_call = { args = { a = 1.5, b = true }, id = 'm1', name = 't1' } } } },
              { blocks = { { text = 'all done' } } },
            },
          },
          runs = {
            {
              history = {
                { user = 'start' },
                { assistant_call = { args = { a = 1.5, b = true }, id = 'h1', name = 't1' } },
              },
              prompt = vim.NIL,
            },
          },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="start" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  tool-call tool_name="t1" tool_call_id="h1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="h1" outcome="success" content="more"',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=9}',
              '  tool-call tool_name="ghost" tool_call_id="c1" args="{}"',
              'request complete',
              '  tool-return tool_name="ghost" tool_call_id="c1" outcome="retried" content="Unknown tool name: \'ghost\'. Available tools: \'t1\'" retry={attempt=1,cause="unknown_tool",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=16}',
              '  tool-call tool_name="t1" tool_call_id="m1" args="{\\"a\\":1.5,\\"b\\":true}"',
              'request complete',
              '  tool-return tool_name="t1" tool_call_id="m1" outcome="success" content="more"',
              'response complete model_name="model-0" usage={input_tokens=63,output_tokens=18}',
              '  text content="all done"',
            },
            output = '{kind="text",value="all done"}',
            usage = { requests = 3, tool_calls = 2 },
          },
        }, runs)
      end
    )
  end)
end)
