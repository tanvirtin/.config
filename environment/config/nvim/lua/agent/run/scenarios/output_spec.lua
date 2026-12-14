local env = require('agent.testing.env')
local testing = require('agent.testing')
local summary = require('agent.testing.summary')

local eq = assert.are.same

local function play(scenario, options)
  return summary.build_runs(testing.play(scenario, env.freeze()), options)
end

describe('Run output scenarios:', function()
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
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="unlucky number" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request interrupted',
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
              { blocks = { { text = 'just words' } } },
              { blocks = { { text = 'just words' } } },
              { blocks = { { text = 'just words' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="just words"',
              'request complete',
              '  retry-feedback content="Please include your response in a tool call." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=61,output_tokens=4}',
              '  text content="just words"',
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
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=12}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="unlucky number" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="retried" content="unlucky number" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=12}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":13}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolCallTruncated (Model token limit (provider default) exceeded while generating a to...) when model gives output final_result (length), output final_result x2; tools: f1 returns x2; graceful end, retries output=2,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'function' },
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
                blocks = { { tool_call = { args = '{"x": ', id = 'o1', name = 'final_result' } } },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = '{"x": ', id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = '{"x": ', id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=52,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\": "',
              'request interrupted',
            },
            error = 'ToolCallTruncated: Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=59,output_tokens=20}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="success" content="Final result processed."',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
            },
            output = '{kind="text",value="got 1"}',
            usage = { requests = 2, tool_calls = 2 },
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
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=7}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=14}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1b" outcome="success" content="Final result processed."',
            },
            output = '{kind="text",value="got 1"}',
            usage = { requests = 2, tool_calls = 0 },
          },
        }, runs)
      end
    )
  end)

  describe('image output', function()
    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives text, image x2; tools: f1 returns x2; exhaustive end, retries output=0,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'image' },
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
              { blocks = { { text = 'no image' } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="no image"',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'returns value when model gives text, image x2; tools: f1 returns x2; early end, retries output=2,tools=1, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'image' },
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
              { blocks = { { text = 'no image' } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="no image"',
              'request complete',
              '  retry-feedback content="Please call a tool or return an image." retry={attempt=1,cause="no_output",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=61,output_tokens=9}',
              '  file content={data="UE5HREFUQQ==",identifier="11ab96",kind="binary",media_type="image/png"}',
            },
            output = '{data="UE5HREFUQQ==",kind="image",media_type="image/png"}',
            usage = { requests = 2, tool_calls = 0 },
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
              },
              {
                blocks = {
                  { text = '{"x":1}' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
              {
                blocks = {
                  { text = '{"x":1}' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=9}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=54,output_tokens=18}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=27}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=58,output_tokens=36}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=45}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=54}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=63}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=66,output_tokens=72}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=68,output_tokens=81}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=90}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=72,output_tokens=99}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=74,output_tokens=108}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=76,output_tokens=117}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=78,output_tokens=126}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=80,output_tokens=135}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=82,output_tokens=144}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=84,output_tokens=153}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=86,output_tokens=162}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=88,output_tokens=171}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=90,output_tokens=180}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=92,output_tokens=189}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=94,output_tokens=198}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=96,output_tokens=207}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=98,output_tokens=216}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=100,output_tokens=225}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=102,output_tokens=234}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=104,output_tokens=243}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=106,output_tokens=252}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=108,output_tokens=261}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=110,output_tokens=270}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=112,output_tokens=279}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=114,output_tokens=288}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=116,output_tokens=297}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=118,output_tokens=306}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=120,output_tokens=315}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=122,output_tokens=324}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=124,output_tokens=333}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=126,output_tokens=342}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=128,output_tokens=351}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=130,output_tokens=360}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=132,output_tokens=369}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=134,output_tokens=378}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=136,output_tokens=387}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=138,output_tokens=396}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=140,output_tokens=405}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=142,output_tokens=414}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=144,output_tokens=423}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=146,output_tokens=432}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=148,output_tokens=441}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=150,output_tokens=450}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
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
              { blocks = { { text = '{}' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=1}',
              '  text content="{}"',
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
              { blocks = { { text = 'no json here' } } },
              { blocks = { { text = 'no json here' } } },
              { blocks = { { text = 'no json here' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=3}',
              '  text content="no json here"',
              'request complete',
              '  retry-feedback content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=93,output_tokens=6}',
              '  text content="no json here"',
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
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 3, requests = 1 },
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
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=76,output_tokens=12}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=66,output_tokens=14}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives output final_result x3; tools: f1 retries then returns; early end, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'function' },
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
              { blocks = { { tool_call = { args = { x = 13 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":13}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=8}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=7}',
              '  text content="here it is"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_None\', \'final_result_describe_x\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=11}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolCallTruncated (Model token limit (provider default) exceeded while generating a to...) when model gives output final_result (length), output final_result x2; tools: f1 returns x2; early end, retries output=2,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'function' },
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
                blocks = { { tool_call = { args = '{"x": ', id = 'o1', name = 'final_result' } } },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = '{"x": ', id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = '{"x": ', id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=52,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\": "',
              'request interrupted',
            },
            error = 'ToolCallTruncated: Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              { blocks = { { text = 'no image' } } },
              { blocks = { { text = 'no image' } } },
              { blocks = { { text = 'no image' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="no image"',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives image x3; tools: f1 returns x2; exhaustive end, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'image' },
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
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=7}',
              '  file content={data="UE5HREFUQQ==",identifier="11ab96",kind="binary",media_type="image/png"}',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=75,output_tokens=14}',
              '  file content={data="UE5HREFUQQ==",identifier="11ab96",kind="binary",media_type="image/png"}',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives image x3; tools: f1 returns x2; early end, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = true, mode = 'image' },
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
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
              { blocks = { { image = { data = 'UE5HREFUQQ==', media_type = 'image/png' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=7}',
              '  file content={data="UE5HREFUQQ==",identifier="11ab96",kind="binary",media_type="image/png"}',
            },
            error = 'ToolRaised: validator exploded',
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
              { blocks = { { text = '{"x":"one"}' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  text content="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  retry-feedback content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=97,output_tokens=7}',
              '  text content="{\\"x\\":1}"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=120,output_tokens=10}',
              '  text content="{\\"x\\":1}"',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { requests = 3, tool_calls = 0 },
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
              { blocks = { { text = '{}' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=1}',
              '  text content="{}"',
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
              { blocks = { { text = '{"x":"one"}' } } },
              { blocks = { { text = '{"x":"one"}' } } },
              { blocks = { { text = '{"x":"one"}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  text content="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  retry-feedback content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=97,output_tokens=8}',
              '  text content="{\\"x\\":\\"one\\"}"',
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
              { blocks = { { text = 'no json here' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=3}',
              '  text content="no json here"',
              'request complete',
              '  retry-feedback content=[{input="no json here",msg="Invalid JSON: expected ident at line 1 column 2",type="json_invalid"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=93,output_tokens=6}',
              '  text content="{\\"x\\":1}"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=116,output_tokens=9}',
              '  text content="{\\"x\\":1}"',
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
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 3, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('optional text output', function()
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
              },
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
              {
                blocks = {
                  { text = 'plain answer' },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=54,output_tokens=16}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=56,output_tokens=24}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=58,output_tokens=32}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=40}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=48}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=56}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=66,output_tokens=64}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=68,output_tokens=72}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=70,output_tokens=80}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=72,output_tokens=88}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=74,output_tokens=96}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=76,output_tokens=104}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=78,output_tokens=112}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=80,output_tokens=120}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=82,output_tokens=128}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=84,output_tokens=136}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=86,output_tokens=144}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=88,output_tokens=152}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=90,output_tokens=160}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=92,output_tokens=168}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=94,output_tokens=176}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=96,output_tokens=184}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=98,output_tokens=192}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=100,output_tokens=200}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=102,output_tokens=208}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=104,output_tokens=216}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=106,output_tokens=224}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=108,output_tokens=232}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=110,output_tokens=240}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=112,output_tokens=248}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=114,output_tokens=256}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=116,output_tokens=264}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=118,output_tokens=272}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=120,output_tokens=280}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=122,output_tokens=288}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=124,output_tokens=296}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=126,output_tokens=304}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=128,output_tokens=312}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=130,output_tokens=320}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=132,output_tokens=328}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=134,output_tokens=336}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=136,output_tokens=344}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=138,output_tokens=352}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=140,output_tokens=360}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=142,output_tokens=368}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=144,output_tokens=376}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=146,output_tokens=384}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=148,output_tokens=392}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=150,output_tokens=400}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
            },
            error = 'LimitExceeded: The next request would exceed the request_limit of 50.',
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
              { blocks = { { text = 'plain answer' } } },
              { blocks = { { text = 'plain answer' } } },
              { blocks = { { text = 'plain answer' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="plain answer"',
            },
            output = '{kind="text",value="plain answer"}',
            usage = { input_tokens = 52, output_tokens = 2, requests = 1 },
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
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="final_result" tool_call_id="o2" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=76,output_tokens=16}',
              '  tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":1}"',
              '  tool-call tool_name="final_result" tool_call_id="o2b" args="{\\"x\\":2}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Tool \'final_result\' exceeded max retries count of 1.',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Tool \'final_result\' exceeded max retries count of 1.) when model gives call f1 + output final_result, output final_result x2; tools: f1 retries then returns; early end, retries output=0,tools=1, validator retries',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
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
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=69,output_tokens=14}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=5}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=10}',
              '  tool-call tool_name="final_result" tool_call_id="o1b" args="{\\"x\\":\\"one\\"}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=7}',
              '  text content="here it is"',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=64,output_tokens=11}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              { blocks = { { text = 'just words' } } },
              { blocks = { { text = 'just words' } } },
              { blocks = { { text = 'just words' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="just words"',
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
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=69,output_tokens=14}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              { blocks = { { text = 'just words' } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="just words"',
              'request complete',
              '  retry-feedback content="Please include your response in a tool call." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=61,output_tokens=6}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="final_result" tool_call_id="o1" outcome="retried" content="Unknown tool name: \'final_result\'. Available tools: \'f1\', \'final_result_Answer\', \'final_result_None\'" retry={attempt=1,cause="unknown_tool",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=73,output_tokens=10}',
              '  tool-call tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=9}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_kind="output" tool_name="answer" tool_call_id="o2" args="{\\"x\\":7}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              '  tool-return tool_kind="output" tool_name="answer" tool_call_id="o2" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=14}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=62,output_tokens=15}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=11}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives output choice + call f1, output choice x2; tools: f1 retries then returns then fails; exhaustive end, retries output=2,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = true, mode = 'tools2' },
            retries = { output = 2, tools = 1 },
            validator = { { raise = 'validator exploded' } },
          },
          tools = {
            {
              calls = { { retry = 'fn retry' }, { ['return'] = 'fn ok' }, { fail = 'f' } },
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
              },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=11}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request interrupted',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'returns Choice when model gives call f1 + output choice x3; tools: f1 retries then returns; graceful end, parallel, retries output=2,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = true, mode = 'tools2' },
            parallel = 'parallel',
            retries = { output = 2, tools = 1 },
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
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                  { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=11}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Output not used as the final result - addressing tool retries from this round first."',
              'response complete model_name="model-0" usage={input_tokens=73,output_tokens=22}',
              '  tool-call tool_name="f1" tool_call_id="f1b" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1b" outcome="success" content="fn ok"',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="success" content="Final result processed."',
            },
            output = '{kind="object",name="Choice",value={label="a"}}',
            usage = { requests = 2, tool_calls = 1 },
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
            },
            {
              blocks = {
                { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
              },
            },
            {
              blocks = {
                { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
              },
            },
          },
        },
        runs = { { prompt = 'produce output' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="produce output" source={source_kind="user"}',
            'response complete model_name="model-0" usage={input_tokens=52,output_tokens=11}',
            '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
            '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
            'request complete',
            '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
            '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Final result processed."',
          },
          output = '{kind="object",name="Choice",value={label="a"}}',
          usage = { input_tokens = 52, output_tokens = 11, requests = 1, tool_calls = 1 },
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
              },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=9}',
              '  text content="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=54,output_tokens=12}',
              '  text content="{\\"x\\":1}"',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 106, output_tokens = 21, requests = 2, tool_calls = 1 },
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
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
              { blocks = { { text = '{"x":1}' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=3}',
              '  text content="{\\"x\\":1}"',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 3, requests = 1 },
          },
        }, runs)
      end
    )
  end)

  describe('text output', function()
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
              },
              { blocks = { { text = 'plain answer' } } },
              { blocks = { { text = 'plain answer' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              'response complete model_name="model-0" usage={input_tokens=54,output_tokens=10}',
              '  text content="plain answer"',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text + call f1, text x2; tools: f1 retries then returns; early end, validator accepts',
      function()
        local runs = play({
          agent = { end_strategy = 'early', output = { allows_none = false, mode = 'text' }, validator = { 'accept' } },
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
              },
              { blocks = { { text = 'plain answer' } } },
              { blocks = { { text = 'plain answer' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  text content="plain answer"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=10}',
              '  text content="plain answer"',
            },
            output = '{kind="text",value="plain answer"}',
            usage = { requests = 2, tool_calls = 0 },
          },
        }, runs)
      end
    )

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
              { blocks = { { text = 'plain answer' } } },
              { blocks = { { text = 'plain answer' } } },
              { blocks = { { text = 'plain answer' } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="plain answer"',
              'request complete',
              '  retry-feedback content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=75,output_tokens=4}',
              '  text content="plain answer"',
            },
            output = '{kind="text",value="plain answer"}',
            usage = { requests = 2, tool_calls = 0 },
          },
        }, runs)
      end
    )
  end)

  describe('tool or text output', function()
    it(
      'fails with ToolCallTruncated (Model token limit (provider default) exceeded while generating a to...) when model gives output final_result (length), output final_result x2; tools: f1 returns x2; early end, retries output=0,tools=1, validator retries then accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tool_or_text' },
            retries = { output = 0, tools = 1 },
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
                blocks = { { tool_call = { args = '{"x": ', id = 'o1', name = 'final_result' } } },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=52,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\": "',
              'request interrupted',
            },
            error = 'ToolCallTruncated: Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
          },
        }, runs)
      end
    )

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
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 10, requests = 1, tool_calls = 1 },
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
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="fn ok"',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 10, requests = 1, tool_calls = 1 },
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
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content=[{loc=["x"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=66,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=2,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=71,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolCallTruncated (Model token limit (provider default) exceeded while generating a to...) when model gives output final_result (length), output final_result x2; tools: f1 retries then returns; exhaustive end, retries output=0,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 0, tools = 1 },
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
              {
                blocks = { { tool_call = { args = '{"x": ', id = 'o1', name = 'final_result' } } },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=52,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\": "',
              'request interrupted',
            },
            error = 'ToolCallTruncated: Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
            },
            error = 'ToolRaised: validator exploded',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolRaised (validator exploded) when model gives call f1 + output final_result, output final_result x2; tools: f1 retries then returns; exhaustive end, retries output=2,tools=1, validator raises',
      function()
        local runs = play({
          agent = {
            end_strategy = 'exhaustive',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 2, tools = 1 },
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
              {
                blocks = {
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1', name = 'f1' } },
                  { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } },
                },
              },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=10}',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="retried" content="fn retry" retry={attempt=1,cause="model_retry",max_retries=1}',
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
              { blocks = { { tool_call = { args = { x = 'one' }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":\\"one\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content=[{input="one",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=78,output_tokens=9}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request interrupted',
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
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o2" outcome="success" content="Output tool processed, but its value will not be the final result of the agent run."',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 8, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns Answer when model gives 2 output final_results x3; tools: f1 returns x3; early end, retries output=2,tools=1',
      function()
        local runs = play({
          agent = {
            end_strategy = 'early',
            output = { allows_none = false, mode = 'tool' },
            retries = { output = 2, tools = 1 },
          },
          tools = {
            {
              calls = { { ['return'] = 'fn ok' }, { ['return'] = 'fn ok' }, { ['return'] = 1 } },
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
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                  { tool_call = { args = { x = 2 }, id = 'o2b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o2" args="{\\"x\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o2" outcome="success" content="Output tool not used - a final result was already processed."',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 8, requests = 1 },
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
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
              { blocks = { { tool_call = { args = { x = 1 }, id = 'o1', name = 'final_result' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=8}',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { requests = 2, tool_calls = 0 },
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
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
              {
                blocks = {
                  { text = 'here it is' },
                  { tool_call = { args = { x = 1 }, id = 'o1b', name = 'final_result' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=7}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="final_result" tool_call_id="o1" args="{\\"x\\":1}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="final_result" tool_call_id="o1" outcome="success" content="Final result processed."',
            },
            output = '{kind="object",name="Answer",value={x=1}}',
            usage = { input_tokens = 52, output_tokens = 7, requests = 1 },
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
              { blocks = { { text = 'just words' } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  text content="just words"',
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
              { blocks = { { tool_call = { args = { x = 'seven' }, id = 'o1', name = 'answer' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=5}',
              '  tool-call tool_kind="output" tool_name="answer" tool_call_id="o1" args="{\\"x\\":\\"seven\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="answer" tool_call_id="o1" outcome="retried" content=[{input="seven",loc=["x"],msg="Input should be a valid integer, unable to parse string as an integer",type="int_parsing"}] retry={attempt=1,cause="validation_error",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=78,output_tokens=10}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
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
              },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = { label = 'a' }, id = 'o1', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=8}',
              '  text content="here it is"',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content="bad output" retry={attempt=1,cause="model_retry",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=13}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              'request interrupted',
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
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1', name = 'choice' } } } },
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1b', name = 'choice' } } } },
              { blocks = { { tool_call = { args = vim.empty_dict(), id = 'o1b', name = 'choice' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="retried" content=[{loc=["label"],msg="Field required",type="missing"}] retry={attempt=1,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=66,output_tokens=4}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1b" outcome="retried" content=[{loc=["label"],msg="Field required",type="missing"}] retry={attempt=2,cause="validation_error",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=80,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1b" args="{}"',
              'request interrupted',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ToolCallTruncated (Model token limit (provider default) exceeded while generating a to...) when model gives output answer (length), output answer x2; tools: f1 returns x2; graceful end, validator accepts',
      function()
        local runs = play({
          agent = {
            end_strategy = 'graceful',
            output = { allows_none = false, mode = 'tools2' },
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
                blocks = { { tool_call = { args = '{"x": ', id = 'o1', name = 'answer' } } },
                finish_reason = 'length',
              },
              { blocks = { { tool_call = { args = '{"x": ', id = 'o1b', name = 'answer' } } } },
              { blocks = { { tool_call = { args = '{"x": ', id = 'o1b', name = 'answer' } } } },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=52,output_tokens=6}',
              '  tool-call tool_kind="output" tool_name="answer" tool_call_id="o1" args="{\\"x\\": "',
              'request interrupted',
            },
            error = 'ToolCallTruncated: Model token limit (provider default) exceeded while generating a tool call, resulting in incomplete arguments. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
              {
                blocks = {
                  { tool_call = { args = { label = 'a' }, id = 'o1b', name = 'choice' } },
                  { tool_call = { args = { a = 1, b = 2 }, id = 'f1b', name = 'f1' } },
                },
              },
            },
          },
          runs = { { prompt = 'produce output' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="produce output" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=11}',
              '  tool-call tool_kind="output" tool_name="choice" tool_call_id="o1" args="{\\"label\\":\\"a\\"}"',
              '  tool-call tool_name="f1" tool_call_id="f1" args="{\\"a\\":1,\\"b\\":2}"',
              'request complete',
              '  tool-return tool_kind="output" tool_name="choice" tool_call_id="o1" outcome="success" content="Final result processed."',
              '  tool-return tool_name="f1" tool_call_id="f1" outcome="success" content="Tool not executed - a final result was already processed."',
            },
            output = '{kind="object",name="Choice",value={label="a"}}',
            usage = { input_tokens = 52, output_tokens = 11, requests = 1 },
          },
        }, runs)
      end
    )
  end)
end)
