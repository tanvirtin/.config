local env = require('agent.testing.env')
local testing = require('agent.testing')
local summary = require('agent.testing.summary')

local eq = assert.are.same

local function play(scenario, options)
  return summary.build_runs(testing.play(scenario, env.freeze()), options)
end

describe('Run text scenarios:', function()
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
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = { 'request complete', '  prompt content="pending question" source={source_kind="user"}' },
            error = 'AllModelsFailed: all models failed (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ContentFiltered (Content filter triggered.) when model gives empty reply (content_filter), text; fallback 1 gives HTTP 502; retries output=0,tools=1, instructions, system prompt',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = true, mode = 'text' },
            retries = { output = 0, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = { { blocks = {}, finish_reason = 'content_filter' }, { blocks = { { text = 'unused' } } } },
          },
          runs = { { prompt = 'Say, "hello": please.' } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  system-prompt content="You are a test assistant." scope="conversation"',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete finish_reason="content_filter" model_name="model-0" usage={input_tokens=60}',
            },
            error = 'ContentFiltered: Content filter triggered.',
          },
        }, runs)
      end
    )

    it(
      'fails with ContentFiltered (Content filter triggered.) when model gives empty reply (content_filter), text; retries output=2,tools=1; with 2 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, retries = { output = 2, tools = 1 } },
          tools = {},
          model = {
            turns = { { blocks = {}, finish_reason = 'content_filter' }, { blocks = { { text = 'unused' } } } },
          },
          runs = { { history = { { user = 'earlier question' }, { assistant = 'earlier answer' } }, prompt = 'hi' } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="hi" source={source_kind="user"}',
              'response complete finish_reason="content_filter" model_name="model-0" usage={input_tokens=53,output_tokens=2}',
            },
            error = 'ContentFiltered: Content filter triggered.',
          },
        }, runs)
      end
    )

    it(
      'fails with OutputTruncated (Model token limit (provider default) exceeded before any response w...) when model gives thinking (length), text; fallback 1 gives HTTP 502; system prompt; with 4 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, system_prompt = 'You are a test assistant.' },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { blocks = { { thinking = 'too long' } }, finish_reason = 'length' },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=55,output_tokens=8}',
              '  thinking content="too long"',
            },
            error = 'OutputTruncated: Model token limit (provider default) exceeded before any response was generated. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
          },
        }, runs)
      end
    )

    it(
      'fails with OutputTruncated (Model token limit (provider default) exceeded before any response w...) when model gives thinking (length), text; retries output=0,tools=1; with 2 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, retries = { output = 0, tools = 1 } },
          tools = {},
          model = {
            turns = {
              { blocks = { { thinking = 'too long' } }, finish_reason = 'length' },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=56,output_tokens=4}',
              '  thinking content="too long"',
            },
            error = 'OutputTruncated: Model token limit (provider default) exceeded before any response was generated. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
            },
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
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
            },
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
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = { { blocks = {} }, { blocks = { { text = 'second try' } } } },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=55,output_tokens=6}',
            },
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
          model = { turns = { { blocks = {} }, { blocks = { { thinking = 'again thinking' } } } } },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52}',
            },
            output = '{kind="none"}',
            usage = { input_tokens = 52, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns no output when model gives thinking x2; fallback 1 gives HTTP 502; system prompt; with 4 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' }, system_prompt = 'You are a test assistant.' },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              { blocks = { { thinking = 'only thoughts' } }, usage = { input = 26, output = 7 } },
              { blocks = { { thinking = 'again thinking' } } },
            },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=26,output_tokens=7}',
              '  thinking content="only thoughts"',
            },
            output = '{kind="none"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns no output when model gives thinking, text; fallback 1 gives HTTP 502; instructions; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = { instructions = 'Be brief.', output = { allows_none = true, mode = 'text' } },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = { { blocks = { { thinking = 'only thoughts' } } }, { blocks = { { text = 'second try' } } } },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52,output_tokens=2}',
              '  thinking content="only thoughts"',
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
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'http', status = 500 } },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
              'response complete failed_attempts=[{duration="PT0S",error="ProviderHttpError: status_code: 500, model_name: model-0, body: upstream failure",kind="fallback",model_name="model-0",outcome="error",timestamp="2000-01-01T00:00:00Z"}] model_name="model-1" usage={input_tokens=55,output_tokens=8}',
              '  text content="from fallback"',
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
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              { raise = { body = 'upstream failure', kind = 'rate_limit', status = 503 } },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete failed_attempts=[{duration="PT0S",error="ProviderRateLimit: rate limited",kind="fallback",model_name="model-0",outcome="error",timestamp="2000-01-01T00:00:00Z"}] model_name="model-1" usage={input_tokens=52,output_tokens=2}',
              '  text content="from fallback"',
            },
            output = '{kind="text",value="from fallback"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives signed thinking + text (length), text; fallback 1 gives HTTP 502; retries output=2,tools=1, system prompt; with 4 history messages',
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
              {
                blocks = { { signature = 'sig1', thinking = 'let me think' }, { text = 'answer: 42' } },
                finish_reason = 'length',
              },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
              'request complete',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=58,output_tokens=11}',
              '  thinking content="let me think" signature="sig1"',
              '  text content="answer: 42"',
            },
            output = '{kind="text",value="answer: 42"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives signed thinking + text (stop), text; fallback 1 gives text; retries output=0,tools=1, instructions; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = true, mode = 'text' },
            retries = { output = 0, tools = 1 },
          },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              {
                blocks = { { signature = 'sig1', thinking = 'let me think' }, { text = 'answer: 42' } },
                finish_reason = 'stop',
              },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete finish_reason="stop" model_name="model-0" usage={input_tokens=52,output_tokens=5}',
              '  thinking content="let me think" signature="sig1"',
              '  text content="answer: 42"',
            },
            output = '{kind="text",value="answer: 42"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives signed thinking + text, text; fallback 1 gives text; with 2 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = true, mode = 'text' } },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              {
                blocks = { { signature = 'sig1', thinking = 'let me think' }, { text = 'answer: 42' } },
                usage = { input = 26, output = 8 },
              },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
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
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=26,output_tokens=8}',
              '  thinking content="let me think" signature="sig1"',
              '  text content="answer: 42"',
            },
            output = '{kind="text",value="answer: 42"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text (length), text; fallback 1 gives text; retries output=0,tools=1, instructions; with 2 history messages',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = true, mode = 'text' },
            retries = { output = 0, tools = 1 },
          },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              { blocks = { { text = 'hello world' } }, finish_reason = 'length' },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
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
              '  text content="earlier answer"',
              'request complete instructions="Be brief."',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=56,output_tokens=4}',
              '  text content="hello world"',
            },
            output = '{kind="text",value="hello world"}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text (stop), text; fallback 1 gives text; instructions, system prompt; with 2 history messages',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = true, mode = 'text' },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              {
                blocks = { { text = 'First, a clause. Second: another "quoted" piece, done.' } },
                finish_reason = 'stop',
                usage = { input = 25, output = 1 },
              },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'earlier question' }, { assistant = 'earlier answer' } }, prompt = 'hi' } },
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
              'response complete finish_reason="stop" model_name="model-0" usage={input_tokens=25,output_tokens=1}',
              '  text content="First, a clause. Second: another \\"quoted\\" piece, done."',
            },
            output = '{kind="text",value="First, a clause. Second: another \\"quoted\\" piece, done."}',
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
            turns = { { blocks = { { text = 'hello world' } } }, { blocks = { { text = 'unused' } } } },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=55,output_tokens=8}',
              '  text content="hello world"',
            },
            output = '{kind="text",value="hello world"}',
            usage = { requests = 1, tool_calls = 0 },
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
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
            },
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
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'earlier question' }, { assistant = 'earlier answer' } }, prompt = 'hi' } },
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
            },
            error = 'AllModelsFailed: all models failed (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with ContentFiltered (Content filter triggered.) when model gives empty reply (content_filter), text; fallback 1 gives text; system prompt; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = { output = { allows_none = false, mode = 'text' }, system_prompt = 'You are a test assistant.' },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              { blocks = {}, finish_reason = 'content_filter', usage = { input = 21, output = 13 } },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete finish_reason="content_filter" model_name="model-0" usage={input_tokens=21,output_tokens=13}',
            },
            error = 'ContentFiltered: Content filter triggered.',
          },
        }, runs)
      end
    )

    it(
      'fails with ContentFiltered (Content filter triggered.) when model gives empty reply (content_filter), text; system prompt; with 4 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = false, mode = 'text' }, system_prompt = 'You are a test assistant.' },
          tools = {},
          model = {
            turns = {
              { blocks = {}, finish_reason = 'content_filter', usage = { input = 1, output = 1 } },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
              'response complete finish_reason="content_filter" model_name="model-0" usage={input_tokens=1,output_tokens=1}',
            },
            error = 'ContentFiltered: Content filter triggered.',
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
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = { { blocks = {} }, { blocks = { { thinking = 'again thinking' } } } },
          },
          runs = {
            {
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
              'response complete model_name="model-0" usage={input_tokens=58,output_tokens=6}',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (0)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (0)) when model gives thinking, text; retries output=0,tools=1, instructions, system prompt; with 4 history messages',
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
            turns = {
              { blocks = { { thinking = 'only thoughts' } }, usage = { input = 16, output = 25 } },
              { blocks = { { text = 'second try' } } },
            },
          },
          runs = {
            {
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
              'request complete instructions="Be brief."',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=16,output_tokens=25}',
              '  thinking content="only thoughts"',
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
          model = { turns = { { blocks = {} }, { blocks = {} } } },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=52}',
              'request complete instructions="Be brief."',
              '  retry-feedback content="Please return text." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=56}',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (1)) when model gives empty reply, thinking; fallback 1 gives HTTP 502; instructions, system prompt; with 2 history messages',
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
              { blocks = {}, usage = { input = 15, output = 16 } },
              { blocks = { { thinking = 'again thinking' } } },
            },
          },
          runs = {
            {
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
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
              '  text content="earlier answer"',
              'request complete instructions="Be brief."',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=15,output_tokens=16}',
              'request complete instructions="Be brief."',
              '  retry-feedback content="Please return text." retry={attempt=1,cause="no_output",max_retries=1}',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=4}',
              '  thinking content="again thinking"',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (1)',
          },
        }, runs)
      end
    )

    it(
      'fails with ModelMisbehavior (Exceeded maximum output retries (2)) when model gives thinking, empty reply; fallback 1 gives text; retries output=2,tools=1; with 2 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = false, mode = 'text' }, retries = { output = 2, tools = 1 } },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              { blocks = { { thinking = 'only thoughts' } }, usage = { input = 5, output = 19 } },
              { blocks = {} },
            },
          },
          runs = { { history = { { user = 'earlier question' }, { assistant = 'earlier answer' } }, prompt = 'hi' } },
        })

        eq({
          {
            history = {
              'request complete conversation_id=null run_id=null timestamp=null',
              '  prompt content="earlier question" source={source_kind="user"}',
              'response complete conversation_id=null run_id=null',
              '  text content="earlier answer"',
              'request complete',
              '  prompt content="hi" source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=5,output_tokens=19}',
              '  thinking content="only thoughts"',
              'request complete',
              '  retry-feedback content="Please return text." retry={attempt=1,cause="no_output",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=57,output_tokens=4}',
              'request complete',
              '  retry-feedback content="Please return text." retry={attempt=2,cause="no_output",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=61,output_tokens=4}',
            },
            error = 'ModelMisbehavior: Exceeded maximum output retries (2)',
          },
        }, runs)
      end
    )

    it(
      'fails with OutputTruncated (Model token limit (provider default) exceeded before any response w...) when model gives thinking (length), text; fallback 1 gives text; retries output=2,tools=1, instructions, system prompt; with 1 history messages; no prompt',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = false, mode = 'text' },
            retries = { output = 2, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = {
              { blocks = { { thinking = 'too long' } }, finish_reason = 'length', usage = { input = 20, output = 25 } },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=20,output_tokens=25}',
              '  thinking content="too long"',
            },
            error = 'OutputTruncated: Model token limit (provider default) exceeded before any response was generated. Increase the `max_tokens` model setting, or simplify the prompt to result in a shorter response that will fit within the limit.',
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
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
            },
            error = 'ProviderHttpError: status_code: 503, model_name: model-0',
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives empty reply, text; fallback 1 gives text; retries output=2,tools=1, instructions, system prompt; with 2 history messages',
      function()
        local runs = play({
          agent = {
            instructions = 'Be brief.',
            output = { allows_none = false, mode = 'text' },
            retries = { output = 2, tools = 1 },
            system_prompt = 'You are a test assistant.',
          },
          tools = {},
          model = {
            fallback = { { turns = { { blocks = { { text = 'from fallback' } } } } } },
            turns = { { blocks = {}, usage = { input = 1, output = 21 } }, { blocks = { { text = 'second try' } } } },
          },
          runs = {
            {
              history = { { user = 'earlier question' }, { assistant = 'earlier answer' } },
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
              '  text content="earlier answer"',
              'request complete instructions="Be brief."',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete model_name="model-0" usage={input_tokens=1,output_tokens=21}',
              'request complete instructions="Be brief."',
              '  retry-feedback content="Please return text." retry={attempt=1,cause="no_output",max_retries=2}',
              'response complete model_name="model-0" usage={input_tokens=60,output_tokens=4}',
              '  text content="second try"',
            },
            output = '{kind="text",value="second try"}',
            usage = { requests = 2, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it('returns text when model gives signed thinking + text (length), text; system prompt', function()
      local runs = play({
        agent = { output = { allows_none = false, mode = 'text' }, system_prompt = 'You are a test assistant.' },
        tools = {},
        model = {
          turns = {
            {
              blocks = { { signature = 'sig1', thinking = 'let me think' }, { text = 'answer: 42' } },
              finish_reason = 'length',
              usage = { input = 9, output = 4 },
            },
            { blocks = { { text = 'unused' } } },
          },
        },
        runs = { { prompt = 'hi' } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  system-prompt content="You are a test assistant." scope="conversation"',
            '  prompt content="hi" source={source_kind="user"}',
            'response complete finish_reason="length" model_name="model-0" usage={input_tokens=9,output_tokens=4}',
            '  thinking content="let me think" signature="sig1"',
            '  text content="answer: 42"',
          },
          output = '{kind="text",value="answer: 42"}',
          usage = { input_tokens = 9, output_tokens = 4, requests = 1 },
        },
      }, runs)
    end)

    it(
      'returns text when model gives text (length), text; retries output=0,tools=1, instructions, system prompt; with 1 history messages; no prompt',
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
            turns = {
              {
                blocks = { { text = 'First, a clause. Second: another "quoted" piece, done.' } },
                finish_reason = 'length',
              },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
        }, { tokens = true })

        eq({
          {
            history = {
              'request complete instructions="Be brief."',
              '  prompt content="pending question" source={source_kind="user"}',
              'response complete finish_reason="length" model_name="model-0" usage={input_tokens=52,output_tokens=9}',
              '  text content="First, a clause. Second: another \\"quoted\\" piece, done."',
            },
            output = '{kind="text",value="First, a clause. Second: another \\"quoted\\" piece, done."}',
            usage = { input_tokens = 52, output_tokens = 9, requests = 1 },
          },
        }, runs)
      end
    )

    it(
      'returns text when model gives text (stop), text; fallback 1 gives HTTP 502; retries output=2,tools=1; with 4 history messages',
      function()
        local runs = play({
          agent = { output = { allows_none = false, mode = 'text' }, retries = { output = 2, tools = 1 } },
          tools = {},
          model = {
            fallback = { { turns = { { raise = { body = 'bad gateway', kind = 'http', status = 502 } } } } },
            turns = {
              {
                blocks = { { text = 'First, a clause. Second: another "quoted" piece, done.' } },
                finish_reason = 'stop',
              },
              { blocks = { { text = 'unused' } } },
            },
          },
          runs = {
            {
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
              'request complete',
              '  prompt content="Say, \\"hello\\": please." source={source_kind="user"}',
              'response complete finish_reason="stop" model_name="model-0" usage={input_tokens=58,output_tokens=15}',
              '  text content="First, a clause. Second: another \\"quoted\\" piece, done."',
            },
            output = '{kind="text",value="First, a clause. Second: another \\"quoted\\" piece, done."}',
            usage = { requests = 1, tool_calls = 0 },
          },
        }, runs)
      end
    )

    it('returns text when model gives text (stop), text; system prompt; with 1 history messages; no prompt', function()
      local runs = play({
        agent = { output = { allows_none = false, mode = 'text' }, system_prompt = 'You are a test assistant.' },
        tools = {},
        model = {
          turns = {
            { blocks = { { text = 'hello world' } }, finish_reason = 'stop', usage = { input = 16, output = 1 } },
            { blocks = { { text = 'unused' } } },
          },
        },
        runs = { { history = { { user = 'pending question' } }, prompt = vim.NIL } },
      }, { tokens = true })

      eq({
        {
          history = {
            'request complete',
            '  prompt content="pending question" source={source_kind="user"}',
            'response complete finish_reason="stop" model_name="model-0" usage={input_tokens=16,output_tokens=1}',
            '  text content="hello world"',
          },
          output = '{kind="text",value="hello world"}',
          usage = { input_tokens = 16, output_tokens = 1, requests = 1 },
        },
      }, runs)
    end)
  end)
end)
