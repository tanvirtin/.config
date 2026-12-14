local env = require('agent.testing.env')
local messages = require('agent.messages')

local eq = assert.are.same

local function load_dump(text)
  local history, errors = messages.load_json(text, env.freeze())

  if errors then
    table.sort(errors, function(a, b)
      return vim.json.encode(a) < vim.json.encode(b)
    end)

    return nil, errors
  end

  return vim.json.decode(messages.dump_json(history), { luanil = { object = false, array = false } })
end

describe('agent.messages histories:', function()
  it('loads these histories whose fields interact and dumps them canonically', function()
    for _, example in ipairs({
      {
        [=[[{"blocks":[{"content":null,"provider_name":"{\"a\": 1}","provider_details":{},"block_kind":"compaction"},{"tool_name":"\n","args":{"nested":-9007199254740992},"ui_visibility":"public","id":null,"block_kind":"tool-call"},{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","args":null,"tool_kind":" ","ui_visibility":null,"id":"日本語","provider_details":{"x y":"","kind":"tab\there"},"block_kind":"tool-call"}],"model_id":null,"duration":"P1DT2H","kind":"response","provider_name":null,"provider_response_id":null,"run_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","failed_attempts":[{"model_name":" ","provider_name":null,"outcome":"rejected","timestamp":"2026-12-06T10:00:00.123456Z","duration":"PT1S","kind":"retry"},{"model_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_name":null,"outcome":"rejected","timestamp":"2026-12-06T23:30:00-08:00","duration":"P1DT2H","kind":"fallback"}]}]]=],
        {
          {
            blocks = {
              { block_kind = 'compaction', provider_details = vim.empty_dict(), provider_name = '{"a": 1}' },
              {
                args = { nested = -9007199254740992 },
                block_kind = 'tool-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = '\n',
                ui_visibility = 'public',
              },
              {
                block_kind = 'tool-call',
                id = '日本語',
                provider_details = { kind = 'tab\there', ['x y'] = '' },
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = ' ',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
            },
            duration = 'P1DT2H',
            failed_attempts = {
              {
                duration = 'PT1S',
                kind = 'retry',
                model_name = ' ',
                outcome = 'rejected',
                timestamp = '2026-12-06T10:00:00.123456Z',
              },
              {
                duration = 'P1DT2H',
                kind = 'fallback',
                model_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                outcome = 'rejected',
                timestamp = '2026-12-07T07:30:00Z',
              },
            },
            kind = 'response',
            run_id = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_call_id":"ünïcødé","tool_name":"load_capability","args":"🙂","tool_kind":"capability-load","id":" ","provider_details":{"kind":"\u0000\u001f","x y":7},"block_kind":"capability-load-call"},{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","args":null,"ui_visibility":null,"block_kind":"native-tool-call"},{"tool_name":"tool_search","tool_kind":"tool-search","content":{"discovered_tools":[{"name":"quote\"back\\slash"},{"name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"},{"name":"hello world"}]},"ui_visibility":null,"timestamp":"2026-12-06T10:00:00.5+00:00","outcome":"interrupted","block_kind":"native-tool-return"}],"model_name":null,"model_id":"a","kind":"response","provider_name":null,"provider_url":null,"finish_reason":null,"conversation_id":"ünïcødé","history_digest":"\n","state":"incomplete"}]]=],
        {
          {
            blocks = {
              {
                args = '🙂',
                block_kind = 'capability-load-call',
                id = ' ',
                provider_details = { kind = '\0\31', ['x y'] = 7 },
                tool_call_id = 'ünïcødé',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
              {
                block_kind = 'native-tool-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
              {
                block_kind = 'native-tool-return',
                content = {
                  discovered_tools = {
                    { name = 'quote"back\\slash' },
                    {
                      name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                    },
                    { name = 'hello world' },
                  },
                },
                outcome = 'interrupted',
                timestamp = '2026-12-06T10:00:00.500000Z',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'tool-search',
                tool_name = 'tool_search',
              },
            },
            conversation_id = 'ünïcødé',
            history_digest = '\n',
            kind = 'response',
            model_id = 'a',
            state = 'incomplete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"","args":null,"tool_kind":null,"ui_visibility":null,"id":"null","provider_name":"🙂","block_kind":"tool-call"},{"tool_name":"tool_search","tool_call_id":"{\"a\": 1}","tool_kind":"tool-search","content":{"discovered_tools":[{"name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}]},"ui_visibility":null,"metadata":false,"provider_name":"0","provider_details":null,"block_kind":"native-tool-search-return"},{"content":{"data":"","media_type":"application/vnd.ms-excel","identifier":"日本語","kind":"binary"},"id":null,"provider_name":null,"provider_details":null,"block_kind":"file"}],"model_name":" ","model_id":"日本語","kind":"response","provider_name":null,"pricing_provider":"null","canonical_system":"🙂","provider_response_id":null,"finish_reason":"error","run_id":null,"conversation_id":null,"metadata":null,"history_digest":"ünïcødé","failed_attempts":[{"model_name":" ","provider_name":null,"outcome":"rejected","timestamp":"2026-12-06T10:00:00+05:30","duration":"PT1.5S","usage":{"input_tokens":255,"cache_write_tokens":2,"cache_write_1h_tokens":1,"unmeasured_requests":2,"output_reasoning_tokens":-9007199254740992,"cache_audio_read_tokens":9007199254740992,"details":{},"cost":null},"kind":"retry"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-call',
                id = 'null',
                provider_name = '🙂',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = '',
              },
              {
                block_kind = 'native-tool-search-return',
                content = {
                  discovered_tools = {
                    {
                      name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                    },
                  },
                },
                metadata = false,
                outcome = 'success',
                provider_name = '0',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = '{"a": 1}',
                tool_kind = 'tool-search',
                tool_name = 'tool_search',
              },
              {
                block_kind = 'file',
                content = {
                  data = '',
                  identifier = '日本語',
                  kind = 'binary',
                  media_type = 'application/vnd.ms-excel',
                },
              },
            },
            canonical_system = '🙂',
            failed_attempts = {
              {
                duration = 'PT1.5S',
                kind = 'retry',
                model_name = ' ',
                outcome = 'rejected',
                timestamp = '2026-12-06T04:30:00Z',
                usage = {
                  audio_seconds = 0,
                  cache_audio_read_tokens = 9007199254740992,
                  cache_read_tokens = 0,
                  cache_write_1h_tokens = 1,
                  cache_write_tokens = 2,
                  details = vim.empty_dict(),
                  input_audio_tokens = 0,
                  input_tokens = 255,
                  output_audio_tokens = 0,
                  output_reasoning_tokens = -9007199254740992,
                  output_tokens = 0,
                  unmeasured_requests = 2,
                },
              },
            },
            finish_reason = 'error',
            history_digest = 'ünïcødé',
            kind = 'response',
            model_id = '日本語',
            model_name = ' ',
            pricing_provider = 'null',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"0","tool_call_id":" ","tool_kind":"🙂","id":null,"provider_details":{"a":"{\"a\": 1}"},"block_kind":"native-tool-call"},{"content":"{\"a\": 1}","provider_name":null,"block_kind":"thinking"},{"tool_name":"hello world","content":null,"tool_kind":" ","metadata":true,"timestamp":"2026-12-06T10:00:00.5+00:00","outcome":"success","provider_name":null,"block_kind":"native-tool-return"}],"model_name":null,"timestamp":"1970-01-01T00:00:00Z","duration":null,"kind":"response","provider_url":null,"pricing_provider":null,"canonical_system":"a","provider_response_id":"tab\there","run_id":null,"metadata":{"value":-9007199254740992},"state":"incomplete"}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-call',
                provider_details = { a = '{"a": 1}' },
                tool_call_id = ' ',
                tool_kind = '🙂',
                tool_name = '0',
              },
              { block_kind = 'thinking', content = '{"a": 1}' },
              {
                block_kind = 'native-tool-return',
                content = vim.NIL,
                metadata = true,
                outcome = 'success',
                timestamp = '2026-12-06T10:00:00.500000Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = ' ',
                tool_name = 'hello world',
              },
            },
            canonical_system = 'a',
            kind = 'response',
            metadata = { value = -9007199254740992 },
            provider_response_id = 'tab\there',
            state = 'incomplete',
            timestamp = '1970-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"load_capability","args":"\n","tool_kind":"capability-load","provider_name":"","block_kind":"capability-load-call"},{"tool_name":"日本語","args":{"x y":2147483647,"kind":"a","unexpected_field":1},"tool_call_id":"tab\there","tool_kind":null,"ui_visibility":null,"id":" ","provider_details":{"nested":-9007199254740992,"x y":"null"},"block_kind":"native-tool-call"},{"tool_name":"search_tools","args":"0","tool_kind":"tool-search","id":null,"block_kind":"tool-search-call"}],"duration":null,"kind":"response","provider_name":"{\"a\": 1}","provider_url":null,"conversation_id":null,"failed_attempts":null,"state":"interrupted"}]]=],
        {
          {
            blocks = {
              {
                args = '\n',
                block_kind = 'capability-load-call',
                provider_name = '',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
              {
                args = { kind = 'a', unexpected_field = 1, ['x y'] = 2147483647 },
                block_kind = 'native-tool-call',
                id = ' ',
                provider_details = { nested = -9007199254740992, ['x y'] = 'null' },
                tool_call_id = 'tab\there',
                tool_name = '日本語',
              },
              {
                args = '0',
                block_kind = 'tool-search-call',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'tool-search',
                tool_name = 'search_tools',
              },
            },
            kind = 'response',
            provider_name = '{"a": 1}',
            state = 'interrupted',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"load_capability","args":"\n","tool_kind":"capability-load","provider_name":"","block_kind":"capability-load-call"},{"tool_name":"日本語","args":{"x y":2147483647,"kind":"a"},"tool_call_id":"tab\there","tool_kind":null,"ui_visibility":null,"id":" ","provider_details":{"nested":-9007199254740992,"x y":"null"},"block_kind":"native-tool-call"},{"tool_name":"search_tools","args":"0","tool_kind":"tool-search","id":null,"block_kind":"tool-search-call"}],"duration":null,"kind":"response","provider_name":"{\"a\": 1}","provider_url":null,"conversation_id":null,"failed_attempts":null,"state":"interrupted"}]]=],
        {
          {
            blocks = {
              {
                args = '\n',
                block_kind = 'capability-load-call',
                provider_name = '',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
              {
                args = { kind = 'a', ['x y'] = 2147483647 },
                block_kind = 'native-tool-call',
                id = ' ',
                provider_details = { nested = -9007199254740992, ['x y'] = 'null' },
                tool_call_id = 'tab\there',
                tool_name = '日本語',
              },
              {
                args = '0',
                block_kind = 'tool-search-call',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'tool-search',
                tool_name = 'search_tools',
              },
            },
            kind = 'response',
            provider_name = '{"a": 1}',
            state = 'interrupted',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","block_kind":"capability-load-call"},{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","content":["quote\"back\\slash","🙂"],"tool_call_id":"{\"a\": 1}","metadata":{"kind":-2147483648},"timestamp":"2026-12-06T23:30:00-08:00","outcome":"success","provider_details":{"x y":255},"block_kind":"native-tool-return"},{"tool_call_id":"tab\there","tool_name":"load_capability","tool_kind":"capability-load","block_kind":"capability-load-call"}],"request_timestamp":null,"duration":null,"kind":"response","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_url":null,"pricing_provider":null,"canonical_system":" ","provider_response_id":"\n","finish_reason":null,"run_id":"quote\"back\\slash","metadata":{"nested":[[{},null,7]],"kind":"0"},"history_digest":null,"failed_attempts":[{"model_name":"0","outcome":"error","timestamp":"2026-12-06T10:00:00Z","duration":"P1D","usage":null},{"model_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","outcome":"rejected","error":"","timestamp":"2026-12-06T10:00:00+05:30","duration":"PT1.5S","kind":"fallback","retry_after":-1}],"state":"complete"}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
              {
                block_kind = 'native-tool-return',
                content = { 'quote"back\\slash', '🙂' },
                metadata = { kind = -2147483648 },
                outcome = 'success',
                provider_details = { ['x y'] = 255 },
                timestamp = '2026-12-07T07:30:00Z',
                tool_call_id = '{"a": 1}',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
              {
                block_kind = 'capability-load-call',
                tool_call_id = 'tab\there',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            canonical_system = ' ',
            failed_attempts = {
              {
                duration = 'P1D',
                kind = 'fallback',
                model_name = '0',
                outcome = 'error',
                timestamp = '2026-12-06T10:00:00Z',
              },
              {
                duration = 'PT1.5S',
                error = '',
                kind = 'fallback',
                model_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                outcome = 'rejected',
                retry_after = -1,
                timestamp = '2026-12-06T04:30:00Z',
              },
            },
            kind = 'response',
            metadata = { kind = '0', nested = { { vim.empty_dict(), vim.NIL, 7 } } },
            provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            provider_response_id = '\n',
            run_id = 'quote"back\\slash',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"null","content":" ","timestamp":"2026-12-06T10:00:00.123456Z","provider_name":null,"block_kind":"native-tool-return"},{"tool_name":"load_capability","tool_kind":"capability-load","id":"tab\there","provider_name":null,"provider_details":{"kind":"","type":-2147483648},"block_kind":"capability-load-call"},{"content":"{\"a\": 1}","provider_name":" ","block_kind":"thinking"}],"model_name":null,"duration":null,"kind":"response","provider_name":null,"pricing_provider":" ","canonical_system":"\u0000\u001f","provider_response_id":"ünïcødé","failed_attempts":[{"model_name":"null","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","outcome":"error","error":null,"timestamp":"2026-12-06T10:00:00.123456Z","duration":"PT1.5S","usage":{"input_tokens":2,"cache_write_1h_tokens":-9007199254740992,"cache_read_tokens":-2147483648,"output_tokens":7,"cache_audio_read_tokens":2,"output_audio_tokens":-9007199254740992},"kind":"fallback"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = ' ',
                outcome = 'success',
                timestamp = '2026-12-06T10:00:00.123456Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'null',
              },
              {
                block_kind = 'capability-load-call',
                id = 'tab\there',
                provider_details = { kind = '', type = -2147483648 },
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
              { block_kind = 'thinking', content = '{"a": 1}', provider_name = ' ' },
            },
            canonical_system = '\0\31',
            failed_attempts = {
              {
                duration = 'PT1.5S',
                kind = 'fallback',
                model_name = 'null',
                outcome = 'error',
                provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                timestamp = '2026-12-06T10:00:00.123456Z',
                usage = {
                  audio_seconds = 0,
                  cache_audio_read_tokens = 2,
                  cache_read_tokens = -2147483648,
                  cache_write_1h_tokens = -9007199254740992,
                  cache_write_tokens = 0,
                  details = vim.empty_dict(),
                  input_audio_tokens = 0,
                  input_tokens = 2,
                  output_audio_tokens = -9007199254740992,
                  output_reasoning_tokens = 0,
                  output_tokens = 7,
                },
              },
            },
            kind = 'response',
            pricing_provider = ' ',
            provider_response_id = 'ünïcødé',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"null","content":[],"ui_visibility":"public","timestamp":"2026-12-06T23:30:00-08:00","outcome":"failed","block_kind":"native-tool-return"},{"tool_name":"","args":{"kind":"","nested":"🙂"},"tool_call_id":"tab\there","ui_visibility":null,"provider_name":null,"block_kind":"native-tool-call"},{"tool_name":"tool_search","tool_kind":"tool-search","content":{"discovered_tools":[{"name":"🙂"},{"name":""}],"message":"hello world"},"ui_visibility":null,"block_kind":"native-tool-search-return"}],"usage":{"input_tokens":2147483647,"cache_write_tokens":255,"cache_write_1h_tokens":-1,"cache_read_tokens":1,"output_tokens":2,"output_reasoning_tokens":-2147483648,"input_audio_tokens":2,"cache_audio_read_tokens":2,"output_audio_tokens":0,"audio_seconds":1.0,"details":{}},"model_name":"hello world","model_id":"","timestamp":"2026-12-06T10:00:00+05:30","request_timestamp":null,"kind":"response","provider_name":null,"provider_url":null,"pricing_provider":null,"provider_details":{"x y":"\n"},"finish_reason":"tool_call","conversation_id":null,"failed_attempts":null,"state":"interrupted"}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = {},
                outcome = 'failed',
                timestamp = '2026-12-07T07:30:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'null',
                ui_visibility = 'public',
              },
              {
                args = { kind = '', nested = '🙂' },
                block_kind = 'native-tool-call',
                tool_call_id = 'tab\there',
                tool_name = '',
              },
              {
                block_kind = 'native-tool-search-return',
                content = { discovered_tools = { { name = '🙂' }, { name = '' } }, message = 'hello world' },
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'tool-search',
                tool_name = 'tool_search',
              },
            },
            finish_reason = 'tool_call',
            kind = 'response',
            model_id = '',
            model_name = 'hello world',
            provider_details = { ['x y'] = '\n' },
            state = 'interrupted',
            timestamp = '2026-12-06T04:30:00Z',
            usage = {
              audio_seconds = 1,
              cache_audio_read_tokens = 2,
              cache_read_tokens = 1,
              cache_write_1h_tokens = -1,
              cache_write_tokens = 255,
              details = vim.empty_dict(),
              input_audio_tokens = 2,
              input_tokens = 2147483647,
              output_audio_tokens = 0,
              output_reasoning_tokens = -2147483648,
              output_tokens = 2,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"quote\"back\\slash","args":"🙂","tool_kind":"tab\there","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_details":null,"block_kind":"tool-call"},{"tool_name":"load_capability","args":" ","tool_kind":"capability-load","ui_visibility":null,"id":null,"provider_details":null,"block_kind":"capability-load-call"}],"usage":{"cache_write_tokens":2147483647,"output_tokens":2,"output_reasoning_tokens":2,"audio_seconds":3.141592653589793},"timestamp":"2026-12-06T10:00:00.5+00:00","request_timestamp":null,"duration":"PT1.5S","kind":"response","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_url":null,"pricing_provider":null,"canonical_system":"null","metadata":null,"workspace_ref":null,"state":"incomplete"}]]=],
        {
          {
            blocks = {
              {
                args = '🙂',
                block_kind = 'tool-call',
                provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'tab\there',
                tool_name = 'quote"back\\slash',
              },
              {
                args = ' ',
                block_kind = 'capability-load-call',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            canonical_system = 'null',
            duration = 'PT1.5S',
            kind = 'response',
            provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            state = 'incomplete',
            timestamp = '2026-12-06T10:00:00.500000Z',
            usage = {
              audio_seconds = 3.141592653589793,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 2147483647,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 2,
              output_tokens = 2,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"search_tools","tool_kind":"tool-search","provider_details":{"kind":"true","":-9007199254740992},"block_kind":"tool-search-call"},{"tool_name":"search_tools","tool_kind":"tool-search","ui_visibility":"private","provider_name":"\u0000\u001f","provider_details":{},"block_kind":"tool-search-call"}],"timestamp":"2026-12-06T10:00:00.5+00:00","request_timestamp":"2026-12-06T10:00:00+05:30","kind":"response","provider_name":"","provider_url":null,"pricing_provider":"tab\there","finish_reason":null,"run_id":null,"workspace_ref":{"provider":"日本語","id":"🙂"}}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-search-call',
                provider_details = { [''] = -9007199254740992, kind = 'true' },
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'tool-search',
                tool_name = 'search_tools',
              },
              {
                block_kind = 'tool-search-call',
                provider_details = vim.empty_dict(),
                provider_name = '\0\31',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = 'tool-search',
                tool_name = 'search_tools',
                ui_visibility = 'private',
              },
            },
            kind = 'response',
            pricing_provider = 'tab\there',
            provider_name = '',
            request_timestamp = '2026-12-06T04:30:00Z',
            state = 'complete',
            timestamp = '2026-12-06T10:00:00.500000Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
            workspace_ref = { id = '🙂', provider = '日本語' },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"tool_search","args":null,"tool_kind":"tool-search","ui_visibility":null,"id":null,"provider_name":null,"block_kind":"native-tool-search-call"},{"content":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_details":null,"block_kind":"thinking"},{"tool_call_id":"日本語","tool_kind":"capability-load","ui_visibility":"redacted","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_details":null,"block_kind":"capability-load-call"}],"usage":{"input_tokens":0,"cache_write_tokens":0,"cache_write_1h_tokens":2147483647,"output_tokens":-1,"unmeasured_requests":-9007199254740992,"output_reasoning_tokens":7,"cache_audio_read_tokens":-2147483648,"details":{"kind":0}},"model_name":"日本語","model_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","timestamp":"2026-12-06T23:30:00-08:00","duration":"PT1.5S","kind":"response","provider_url":null,"provider_details":{"x y":{},"a":[true]},"provider_response_id":null,"finish_reason":"content_filter","metadata":null,"workspace_ref":null,"failed_attempts":null}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-search-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'tool-search',
                tool_name = 'tool_search',
              },
              {
                block_kind = 'thinking',
                content = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
              {
                block_kind = 'capability-load-call',
                provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                tool_call_id = '日本語',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
                ui_visibility = 'redacted',
              },
            },
            duration = 'PT1.5S',
            finish_reason = 'content_filter',
            kind = 'response',
            model_id = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
            model_name = '日本語',
            provider_details = { a = { true }, ['x y'] = vim.empty_dict() },
            state = 'complete',
            timestamp = '2026-12-07T07:30:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = -2147483648,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 2147483647,
              cache_write_tokens = 0,
              details = { kind = 0 },
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 7,
              output_tokens = -1,
              unmeasured_requests = -9007199254740992,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"tool_search","tool_kind":"tool-search","ui_visibility":"redacted","id":"{\"a\": 1}","provider_name":null,"provider_details":{"a":0,"kind":"🙂"},"block_kind":"native-tool-search-call"},{"tool_name":"{\"a\": 1}","args":{"x y":-2147483648},"id":"ünïcødé","provider_name":"\u0000\u001f","provider_details":null,"block_kind":"tool-call"},{"content":{"data":"+/++","media_type":"audio/wav","identifier":" ","kind":"binary"},"provider_name":null,"block_kind":"file"}],"usage":{"input_tokens":-2147483648,"cache_write_tokens":1,"cache_read_tokens":1,"unmeasured_requests":1,"cache_audio_read_tokens":2147483647,"output_audio_tokens":-1,"cost":null},"model_name":null,"timestamp":"2026-12-06T10:00:00.123456Z","request_timestamp":null,"kind":"response","provider_name":null,"provider_response_id":null,"metadata":null,"history_digest":"quote\"back\\slash","failed_attempts":[]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-search-call',
                id = '{"a": 1}',
                provider_details = { a = 0, kind = '🙂' },
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'tool-search',
                tool_name = 'tool_search',
                ui_visibility = 'redacted',
              },
              {
                args = { ['x y'] = -2147483648 },
                block_kind = 'tool-call',
                id = 'ünïcødé',
                provider_name = '\0\31',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_name = '{"a": 1}',
              },
              {
                block_kind = 'file',
                content = { data = '+/++', identifier = ' ', kind = 'binary', media_type = 'audio/wav' },
              },
            },
            failed_attempts = {},
            history_digest = 'quote"back\\slash',
            kind = 'response',
            state = 'complete',
            timestamp = '2026-12-06T10:00:00.123456Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 2147483647,
              cache_read_tokens = 1,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 1,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = -2147483648,
              output_audio_tokens = -1,
              output_reasoning_tokens = 0,
              output_tokens = 0,
              unmeasured_requests = 1,
            },
          },
        },
      },
      {
        [=[[{"blocks":[{"tool_name":"🙂","ui_visibility":"private","block_kind":"tool-call"},{"tool_name":"日本語","args":{"x y":-2147483648,"kind":"tab\there"},"tool_kind":"0","provider_name":"🙂","provider_details":null,"block_kind":"native-tool-call"},{"speaker":"assistant","audio":null,"interrupted_at_ms":null,"id":null,"provider_details":{"b":-2147483648},"block_kind":"speech"}],"model_id":"\u0000\u001f","duration":null,"kind":"response","provider_url":null,"provider_details":{},"run_id":null,"metadata":null,"workspace_ref":null,"history_digest":null,"state":"interrupted"}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = '🙂',
                ui_visibility = 'private',
              },
              {
                args = { kind = 'tab\there', ['x y'] = -2147483648 },
                block_kind = 'native-tool-call',
                provider_name = '🙂',
                tool_call_id = 'call_00000000000000000000000000000002',
                tool_kind = '0',
                tool_name = '日本語',
              },
              { block_kind = 'speech', provider_details = { b = -2147483648 }, speaker = 'assistant' },
            },
            kind = 'response',
            model_id = '\0\31',
            provider_details = vim.empty_dict(),
            state = 'interrupted',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"capability_id":"hello world","authority":"operator","source_kind":"capability"},"record_id":"{\"a\": 1}","rendering":{"tag":"a"},"block_kind":"capability","content":{"value":{"":1,"x y":[[]]},"metadata":[],"kind":"structured-content","format":"xml","tag":"ui_state","description":null,"unexpected_field":1},"data":{"a":"quote\"back\\slash"}}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability',
                content = {
                  content = '<ui_state>\n  <item key="">1</item>\n  <item key="x y">\n    <item />\n  </item>\n</ui_state>',
                  kind = 'structured-content',
                  metadata = {},
                  tag = 'ui_state',
                  value = { [''] = 1, ['x y'] = { {} } },
                },
                data = { a = 'quote"back\\slash' },
                kind = '',
                record_id = '{"a": 1}',
                rendering = { attributes = {}, tag = 'a', voice = 'data' },
                scope = 'conversation',
                source = { authority = 'operator', capability_id = 'hello world', source_kind = 'capability' },
                timestamp = '2000-01-01T00:00:00Z',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"capability_id":"hello world","authority":"operator","source_kind":"capability"},"record_id":"{\"a\": 1}","rendering":{"tag":"a"},"block_kind":"capability","content":{"value":{"":1,"x y":[[]]},"metadata":[],"kind":"structured-content","format":"xml","tag":"ui_state","description":null},"data":{"a":"quote\"back\\slash"}}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability',
                content = {
                  content = '<ui_state>\n  <item key="">1</item>\n  <item key="x y">\n    <item />\n  </item>\n</ui_state>',
                  kind = 'structured-content',
                  metadata = {},
                  tag = 'ui_state',
                  value = { [''] = 1, ['x y'] = { {} } },
                },
                data = { a = 'quote"back\\slash' },
                kind = '',
                record_id = '{"a": 1}',
                rendering = { attributes = {}, tag = 'a', voice = 'data' },
                scope = 'conversation',
                source = { authority = 'operator', capability_id = 'hello world', source_kind = 'capability' },
                timestamp = '2000-01-01T00:00:00Z',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"path":" ","authority":"operator","source_kind":"workspace","unexpected_field":1},"record_id":"🙂","rendering":{"tag":"null"},"block_kind":"capability","content":""}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability',
                content = '',
                kind = '',
                record_id = '🙂',
                rendering = { attributes = {}, tag = 'null', voice = 'data' },
                scope = 'conversation',
                source = { authority = 'operator', path = ' ', source_kind = 'workspace' },
                timestamp = '2000-01-01T00:00:00Z',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"operator","unexpected_field":1},"scope":"request","metadata":{"type":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"},"record_id":"🙂","rendering":{"voice":"instruction"},"kind":"null","block_kind":"capability","content":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability',
                content = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                kind = 'null',
                metadata = {
                  type = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                },
                record_id = '🙂',
                rendering = { attributes = {}, voice = 'instruction' },
                scope = 'request',
                source = { source_kind = 'operator' },
                timestamp = '2000-01-01T00:00:00Z',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"user","unexpected_field":1},"record_id":"\n","rendering":{"voice":"data","tag":"a"},"block_kind":"capability","content":[]}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability',
                content = {},
                kind = '',
                record_id = '\n',
                rendering = { attributes = {}, tag = 'a', voice = 'data' },
                scope = 'conversation',
                source = { source_kind = 'user' },
                timestamp = '2000-01-01T00:00:00Z',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"tool_name":"quote\"back\\slash","tool_call_id":"quote\"back\\slash","source_kind":"tool-result","unexpected_field":1},"capability_id":"\n","timestamp":"2026-12-06T10:00:00.123456Z","rendering":{"tag":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"},"block_kind":"capability","content":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability',
                capability_id = '\n',
                content = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                kind = '',
                record_id = 'rec_00000000000000000000000000000001',
                rendering = {
                  attributes = {},
                  tag = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                  voice = 'data',
                },
                scope = 'conversation',
                source = {
                  source_kind = 'tool-result',
                  tool_call_id = 'quote"back\\slash',
                  tool_name = 'quote"back\\slash',
                },
                timestamp = '2026-12-06T10:00:00.123456Z',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"\n","content":false,"tool_kind":"\n","ui_visibility":"redacted","retry":{"cause":"unavailable_tool","attempt":null,"max_retries":2147483647},"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = false,
                outcome = 'success',
                retry = { cause = 'unavailable_tool', max_retries = 2147483647 },
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = '\n',
                tool_name = '\n',
                ui_visibility = 'redacted',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"a","content":{"url":"tab\there","vendor_metadata":null,"media_type":null,"identifier":"{\"a\": 1}","kind":"video-url"},"tool_kind":"\n","metadata":false,"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = {
                  identifier = '{"a": 1}',
                  kind = 'video-url',
                  media_type = vim.NIL,
                  url = 'tab\there',
                  vendor_metadata = vim.NIL,
                },
                metadata = false,
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = '\n',
                tool_name = 'a',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"a","content":{"url":"tab\there","vendor_metadata":{},"media_type":null,"identifier":"{\"a\": 1}","kind":"video-url"},"tool_kind":"\n","metadata":false,"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = {
                  identifier = '{"a": 1}',
                  kind = 'video-url',
                  media_type = vim.NIL,
                  url = 'tab\there',
                  vendor_metadata = {},
                },
                metadata = false,
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = '\n',
                tool_name = 'a',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"hello world","content":2147483647,"tool_kind":null,"ui_visibility":"redacted","metadata":false,"timestamp":"1970-01-01T00:00:00Z","outcome":"retried","block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = 2147483647,
                metadata = false,
                outcome = 'retried',
                timestamp = '1970-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'hello world',
                ui_visibility = 'redacted',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"hello world","content":[{"kind":"\n","b":{}}],"metadata":false,"timestamp":"2026-12-06T10:00:00.5+00:00","outcome":"success","retry":{"cause":"unknown_tool"},"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = { { b = {}, kind = '\n' } },
                metadata = false,
                outcome = 'success',
                retry = { cause = 'unknown_tool' },
                timestamp = '2026-12-06T10:00:00.500000Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'hello world',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"null","content":{"url":"\n","media_type":"{\"a\": 1}","identifier":"ünïcødé","kind":"image-url"},"tool_call_id":"","ui_visibility":null,"metadata":false,"timestamp":"2026-12-06T10:00:00.123456Z","outcome":"success","block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = { identifier = 'ünïcødé', kind = 'image-url', media_type = '{"a": 1}', url = '\n' },
                metadata = false,
                outcome = 'success',
                timestamp = '2026-12-06T10:00:00.123456Z',
                tool_call_id = '',
                tool_name = 'null',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"null","content":{"url":"\n","media_type":"{\"a\": 1}","identifier":"ünïcødé","kind":"no-such-kind"},"tool_call_id":"","ui_visibility":null,"metadata":false,"timestamp":"2026-12-06T10:00:00.123456Z","outcome":"success","block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = { identifier = 'ünïcødé', kind = 'no-such-kind', media_type = '{"a": 1}', url = '\n' },
                metadata = false,
                outcome = 'success',
                timestamp = '2026-12-06T10:00:00.123456Z',
                tool_call_id = '',
                tool_name = 'null',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","content":{"url":"ünïcødé","vendor_metadata":"x","identifier":null,"kind":"audio-url"},"tool_kind":null,"metadata":false,"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = { identifier = vim.NIL, kind = 'audio-url', url = 'ünïcødé', vendor_metadata = 'x' },
                metadata = false,
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"ünïcødé","content":{"url":"\n","force_download":"allow-local","vendor_metadata":{"nested":2,"x y":"quote\"back\\slash"},"media_type":"0","identifier":"ünïcødé","kind":"image-url"},"tool_call_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","tool_kind":"0","metadata":false,"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = {
                  force_download = 'allow-local',
                  identifier = 'ünïcødé',
                  kind = 'image-url',
                  media_type = '0',
                  url = '\n',
                  vendor_metadata = { nested = 2, ['x y'] = 'quote"back\\slash' },
                },
                metadata = false,
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                tool_kind = '0',
                tool_name = 'ünïcødé',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"request","blocks":[{"tool_name":"日本語","content":[{"url":"quote\"back\\slash","media_type":"\u0000\u001f","kind":"video-url"},{"url":"quote\"back\\slash","vendor_metadata":null,"kind":"audio-url"}],"tool_kind":null,"metadata":false,"block_kind":"tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'tool-return',
                content = {
                  { kind = 'video-url', media_type = '\0\31', url = 'quote"back\\slash' },
                  { kind = 'audio-url', url = 'quote"back\\slash', vendor_metadata = vim.NIL },
                },
                metadata = false,
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = '日本語',
              },
            },
            kind = 'request',
            state = 'complete',
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_call_id":"a","tool_name":"load_capability","tool_kind":"capability-load","id":"a","provider_name":null,"provider_details":{"x y":[true,[[-9007199254740992],-2147483648],[{"value":" ","b":"{\"a\": 1}"}]],"kind":"0"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                id = 'a',
                provider_details = {
                  kind = '0',
                  ['x y'] = { true, { { -9007199254740992 }, -2147483648 }, { { b = '{"a": 1}', value = ' ' } } },
                },
                tool_call_id = 'a',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_call_id":"a","tool_name":"load_capability","tool_kind":"capability-load","ui_visibility":"redacted","id":"a","block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                id = 'a',
                tool_call_id = 'a',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
                ui_visibility = 'redacted',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_call_id":"hello world","tool_name":"load_capability","tool_kind":"capability-load","id":"日本語","provider_details":{"nested":{"a":[null,2]},"kind":"hello world"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                id = '日本語',
                provider_details = { kind = 'hello world', nested = { a = { vim.NIL, 2 } } },
                tool_call_id = 'hello world',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_call_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","tool_name":"load_capability","tool_kind":"capability-load","ui_visibility":"private","id":null,"provider_details":null,"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                tool_call_id = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
                ui_visibility = 'private',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_call_id":"{\"a\": 1}","tool_name":"load_capability","tool_kind":"capability-load","ui_visibility":null,"provider_details":{"kind":"1","":2},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = { [''] = 2, kind = '1' },
                tool_call_id = '{"a": 1}',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_call_id":"🙂","tool_name":"load_capability","tool_kind":"capability-load","provider_details":{"nested":{"x y":true},"kind":"0"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = { kind = '0', nested = { ['x y'] = true } },
                tool_call_id = '🙂',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_kind":"capability-load","id":"hello world","provider_details":{"nested":{"kind":true,"x y":"ünïcødé"},"kind":"a"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                id = 'hello world',
                provider_details = { kind = 'a', nested = { kind = true, ['x y'] = 'ünïcødé' } },
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_kind":"capability-load","ui_visibility":"public","block_kind":"capability-load-call"}],"unexpected_field":1}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
                ui_visibility = 'public',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_kind":"capability-load","ui_visibility":"public","block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
                ui_visibility = 'public',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_kind":"capability-load","ui_visibility":null,"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"0","content":false,"tool_kind":"0","ui_visibility":null,"provider_name":"0","provider_details":{"":{}},"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = false,
                outcome = 'success',
                provider_details = { [''] = vim.empty_dict() },
                provider_name = '0',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = '0',
                tool_name = '0',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"0","content":{"url":"hello world","identifier":true,"kind":"video-url"},"metadata":false,"timestamp":"2026-12-06T10:00:00.123456Z","outcome":"interrupted","provider_name":null,"provider_details":null,"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = { identifier = true, kind = 'video-url', url = 'hello world' },
                metadata = false,
                outcome = 'interrupted',
                timestamp = '2026-12-06T10:00:00.123456Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = '0',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","id":"null","provider_details":{"type":null,"kind":"1"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                id = 'null',
                provider_details = { kind = '1', type = vim.NIL },
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","id":null,"provider_name":"a","provider_details":{"x y":7,"kind":"no-such-kind"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = { kind = 'no-such-kind', ['x y'] = 7 },
                provider_name = 'a',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","id":null,"provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_details":{"kind":"quote\"back\\slash","":[{},7,{}]},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = { [''] = { vim.empty_dict(), 7, vim.empty_dict() }, kind = 'quote"back\\slash' },
                provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","provider_name":"🙂","provider_details":{"":2,"kind":""},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = { [''] = 2, kind = '' },
                provider_name = '🙂',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","ui_visibility":"public","provider_name":null,"provider_details":{"kind":"a","nested":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = {
                  kind = 'a',
                  nested = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                },
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
                ui_visibility = 'public',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"load_capability","tool_kind":"capability-load","ui_visibility":null,"provider_details":{"kind":"🙂","b":[]},"block_kind":"capability-load-call"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'capability-load-call',
                provider_details = { b = {}, kind = '🙂' },
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_kind = 'capability-load',
                tool_name = 'load_capability',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"quote\"back\\slash","content":null,"tool_call_id":" ","metadata":{"":{"":"日本語","x y":"quote\"back\\slash"},"x y":{"":[[],"quote\"back\\slash","hello world"],"nested":-2147483648}},"timestamp":"2026-12-06T10:00:00Z","outcome":"retried","provider_details":{"":-1,"kind":"0"},"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = vim.NIL,
                metadata = {
                  [''] = { [''] = '日本語', ['x y'] = 'quote"back\\slash' },
                  ['x y'] = { [''] = { {}, 'quote"back\\slash', 'hello world' }, nested = -2147483648 },
                },
                outcome = 'retried',
                provider_details = { [''] = -1, kind = '0' },
                timestamp = '2026-12-06T10:00:00Z',
                tool_call_id = ' ',
                tool_name = 'quote"back\\slash',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"tab\there","content":{"url":[],"media_type":null,"kind":"image-url"},"metadata":false,"timestamp":"2026-12-06T23:30:00-08:00","outcome":"failed","provider_details":{"a":"quote\"back\\slash"},"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = { kind = 'image-url', media_type = vim.NIL, url = {} },
                metadata = false,
                outcome = 'failed',
                provider_details = { a = 'quote"back\\slash' },
                timestamp = '2026-12-07T07:30:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'tab\there',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"tool_search","tool_call_id":" ","tool_kind":"tool-search","content":{"discovered_tools":[],"message":"\n"},"metadata":false,"timestamp":"2026-12-06T23:30:00-08:00","provider_details":null,"block_kind":"native-tool-search-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-search-return',
                content = { discovered_tools = {}, message = '\n' },
                metadata = false,
                outcome = 'success',
                timestamp = '2026-12-07T07:30:00Z',
                tool_call_id = ' ',
                tool_kind = 'tool-search',
                tool_name = 'tool_search',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","content":[[{"file_id":"null","provider_name":"bedrock","vendor_metadata":null,"media_type":null,"kind":"uploaded-file"},{"file_id":[],"provider_name":"bedrock","vendor_metadata":null,"media_type":"0","identifier":"quote\"back\\slash","kind":"uploaded-file"},"0"]],"tool_call_id":"tab\there","tool_kind":"ünïcødé","metadata":false,"outcome":"interrupted","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = {
                  {
                    {
                      file_id = 'null',
                      kind = 'uploaded-file',
                      media_type = vim.NIL,
                      provider_name = 'bedrock',
                      vendor_metadata = vim.NIL,
                    },
                    {
                      file_id = {},
                      identifier = 'quote"back\\slash',
                      kind = 'uploaded-file',
                      media_type = '0',
                      provider_name = 'bedrock',
                      vendor_metadata = vim.NIL,
                    },
                    '0',
                  },
                },
                metadata = false,
                outcome = 'interrupted',
                provider_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'tab\there',
                tool_kind = 'ünïcødé',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","content":[{"url":"🙂","vendor_metadata":null,"media_type":null,"kind":"image-url"},{"kind":{}},[{}]],"tool_call_id":"quote\"back\\slash","tool_kind":"ünïcødé","ui_visibility":null,"metadata":false,"timestamp":"2026-12-06T23:30:00-08:00","provider_name":"","provider_details":null,"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = {
                  { kind = 'image-url', media_type = vim.NIL, url = '🙂', vendor_metadata = vim.NIL },
                  { kind = {} },
                  { {} },
                },
                metadata = false,
                outcome = 'success',
                provider_name = '',
                timestamp = '2026-12-07T07:30:00Z',
                tool_call_id = 'quote"back\\slash',
                tool_kind = 'ünïcødé',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","content":false,"tool_call_id":"tab\there","tool_kind":"\n","ui_visibility":"private","timestamp":"2026-12-06T10:00:00.123456Z","outcome":"success","provider_details":{"b":true,"kind":"日本語"},"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = false,
                outcome = 'success',
                provider_details = { b = true, kind = '日本語' },
                timestamp = '2026-12-06T10:00:00.123456Z',
                tool_call_id = 'tab\there',
                tool_kind = '\n',
                tool_name = 'xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx',
                ui_visibility = 'private',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
      {
        [=[[{"kind":"response","blocks":[{"tool_name":"ünïcødé","content":null,"metadata":[null,[null,false],null],"provider_details":null,"block_kind":"native-tool-return"}]}]]=],
        {
          {
            blocks = {
              {
                block_kind = 'native-tool-return',
                content = vim.NIL,
                metadata = { vim.NIL, { vim.NIL, false }, vim.NIL },
                outcome = 'success',
                timestamp = '2000-01-01T00:00:00Z',
                tool_call_id = 'call_00000000000000000000000000000001',
                tool_name = 'ünïcødé',
              },
            },
            kind = 'response',
            state = 'complete',
            timestamp = '2000-01-01T00:00:00Z',
            usage = {
              audio_seconds = 0,
              cache_audio_read_tokens = 0,
              cache_read_tokens = 0,
              cache_write_1h_tokens = 0,
              cache_write_tokens = 0,
              details = vim.empty_dict(),
              input_audio_tokens = 0,
              input_tokens = 0,
              output_audio_tokens = 0,
              output_reasoning_tokens = 0,
              output_tokens = 0,
            },
          },
        },
      },
    }) do
      eq(example[2], (load_dump(example[1])))
    end
  end)

  it('rejects these histories at the reported paths', function()
    for _, example in ipairs({
      {
        [=[[{"blocks":[{"source":{"source_kind":"user"},"capability_id":null,"kind":"🙂","content":{"value":{},"kind":"structured-content","format":null,"tag":"ui_state"},"data":{},"payload":"p"},{"loaded":["日本語"],"block_kind":"capability-load-delta"},{"speaker":"assistant","transcript":"\u0000\u001f","timestamps":null,"id":"🙂","provider_details":null,"block_kind":"speech"}],"kind":"request","run_id":"\u0000\u001f","conversation_id":null,"metadata":{"":"{\"a\": 1}"}}]]=],
        { { 0, 'blocks', 0 } },
      },
      {
        [=[[{"blocks":[{"tool_call_id":"","tool_name":"load_capability","args":" ","tool_kind":"capability-load","block_kind":"capability-load-call"},{"speaker":"user","audio":null,"block_kind":"speech"},{"tool_name":"tool_search","tool_kind":"tool-search","content":{"discovered_tools":[{"name":"\u0000\u001f"},{"name":"a"},{"name":"quote\"back\\slash"}]},"provider_name":null,"provider_details":{"kind":" ","type":"\u0000\u001f"},"block_kind":"native-tool-search-return"}],"usage":{"cache_write_tokens":255,"cache_write_1h_tokens":-9007199254740992,"cache_read_tokens":2147483647,"output_tokens":2147483647,"unmeasured_requests":0,"audio_seconds":0,"cost":"quote\"back\\slash"},"timestamp":"2026-12-06T10:00:00.123456Z","request_timestamp":null,"kind":"response","provider_url":null,"finish_reason":"tool_call","metadata":{},"workspace_ref":{"provider":"\n","id":" "},"state":"suspended"}]]=],
        { { 0, 'usage', 'cost' } },
      },
      {
        [=[[{"blocks":[{"tool_call_id":"🙂","tool_name":"load_capability","args":" ","tool_kind":"capability-load","ui_visibility":"private","provider_name":null,"provider_details":{},"block_kind":"capability-load-call"},{"speaker":"user","transcript":null,"id":null,"provider_details":{"a":-1,"kind":"0"},"block_kind":"speech"}],"usage":{"input_tokens":7,"cache_write_1h_tokens":7,"output_tokens":2147483647,"unmeasured_requests":-9007199254740992,"output_reasoning_tokens":-1,"cache_audio_read_tokens":1,"output_audio_tokens":-9007199254740992,"details":{"x y":0},"cost":"0"},"model_name":"日本語","model_id":null,"timestamp":"2026-12-06T10:00:00.123456Z","request_timestamp":"2026-12-06T10:00:00+05:30","kind":"response","canonical_system":"quote\"back\\slash","provider_response_id":null,"conversation_id":"{\"a\": 1}","workspace_ref":null,"history_digest":" "}]]=],
        { { 0, 'usage', 'cost' } },
      },
      {
        [=[[{"blocks":[{"tool_name":"a","content":{"url":"🙂","force_download":"allow-local","vendor_metadata":null,"identifier":null,"kind":"document-url"},"tool_call_id":"a","tool_kind":null,"ui_visibility":null,"provider_name":null,"block_kind":"native-tool-return"},{"tool_name":"tool_search","tool_call_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","tool_kind":"tool-search","ui_visibility":null,"provider_details":{"b":"日本語"},"block_kind":"native-tool-search-call"},{"speaker":"user","transcript":null,"audio":{"data":"YQ==","media_type":"application/vnd.openxmlformats-officedocument.wordprocessingml.document","vendor_metadata":null,"kind":"binary"},"provider_name":null,"provider_details":null,"block_kind":"speech"}],"usage":{"cache_write_tokens":2147483647,"cache_read_tokens":2,"output_tokens":255,"unmeasured_requests":-9007199254740992,"output_audio_tokens":-2147483648,"audio_seconds":1e+16,"details":{}},"model_name":null,"timestamp":"2026-12-06T10:00:00","request_timestamp":"2026-12-06T10:00:00Z","duration":"P1D","kind":"response","provider_name":"\n","provider_details":{"kind":"\u0000\u001f","b":false},"provider_response_id":null,"run_id":null,"conversation_id":"quote\"back\\slash","metadata":null}]]=],
        { { 0, 'timestamp' } },
      },
      { [=[[{"kind":"1","parts":[{"block_kind":"capability-load-delta"}]}]]=], { { 0 } } },
      {
        [=[[{"kind":"no-such-kind","parts":[{"id":null,"content":"ünïcødé","authority":"operator","block_kind":"instruction-delta"}]}]]=],
        { { 0 } },
      },
      { [=[[{"kind":"request","blocks":"true"}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"request","blocks":0}]]=], { { 0, 'blocks' } } },
      {
        [=[[{"kind":"request","blocks":[{"source":{"author":"null","source_kind":"model"},"scope":"conversation","capability_id":"hello world","metadata":{"nested":2147483647},"timestamp":"2026-12-06","record_id":"\u0000\u001f","rendering":{"voice":"data","tag":null},"block_kind":"capability","content":"null","data":{"kind":"0","value":[[],null,false],"count":3,"note":null}}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"author":"🙂","source_kind":"model"},"scope":"conversation","capability_id":"\u0000\u001f","metadata":{"kind":"a","x y":[]},"timestamp":"not a date","block_kind":"capability","content":["ünïcødé"],"data":{"k":[1,2]}}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"capability_id":"null","authority":"operator","source_kind":"capability"},"scope":"conversation","capability_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","metadata":{"x y":{"":"{\"a\": 1}"},"kind":"null"},"timestamp":"2026-12-06T10:00:00","block_kind":"capability","content":"a"}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"capability_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","authority":"none","source_kind":"capability"},"capability_id":"a","metadata":{"":[2,7]},"rendering":{"voice":"instruction"},"kind":"{\"a\": 1}","block_kind":"capability","content":"ünïcødé"}]}]]=],
        { {} },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"harness":"0"},"capability_id":null,"metadata":{"type":{},"kind":"hello world"},"timestamp":"2026-12-06T10:00:00.5+00:00","record_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","block_kind":"capability","content":"a"}]}]]=],
        { { 0, 'blocks', 0, 'source' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"path":"quote\"back\\slash","authority":null,"source_kind":"workspace"},"scope":"request","metadata":null,"record_id":"0","rendering":{"voice":"instruction","note":null},"kind":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","block_kind":"capability","content":""}]}]]=],
        { { 0, 'blocks', 0, 'source', 'authority' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"path":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","authority":"none","source_kind":"workspace"},"capability_id":null,"metadata":{},"timestamp":"2026-12-06T10:00:00+05:30","record_id":"quote\"back\\slash","rendering":{"voice":"instruction","tag":null},"block_kind":"capability","content":{"value":{"z":{"y":1,"x":"é"},"k":"v"},"kind":"structured-content","format":"json","tag":"ui_state"},"data":{}}]}]]=],
        { {} },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"path":"🙂","authority":"user","source_kind":"workspace"},"scope":"request","capability_id":null,"metadata":{"value":true,"kind":"quote\"back\\slash"},"timestamp":"2026-12-06T10:00:00","rendering":{"voice":"instruction","tag":"{\"a\": 1}"},"block_kind":"capability","content":[{"value":{},"metadata":null,"kind":"structured-content","format":"json","tag":null,"description":null},{"content":"quote\"back\\slash","metadata":-9007199254740992,"kind":"text-content"},{"url":"日本語","media_type":null,"kind":"image-url"}]}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"operator"},"capability_id":null,"metadata":{"":{},"kind":""},"timestamp":"2026-12-06T10:00:00.5+00:00","rendering":{"voice":"instruction"},"kind":"\u0000\u001f","block_kind":"capability","content":"🙂"}]}]]=],
        { {} },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"operator"},"scope":"conversation","capability_id":"{\"a\": 1}","metadata":{"value":255,"kind":"\u0000\u001f"},"timestamp":"1700000000","rendering":{"note":null},"kind":"日本語","block_kind":"capability","content":"hello world"}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"operator"},"scope":"request","timestamp":"2026-12-06T10:00:00","block_kind":"capability","content":["tab\there",{"content":"","metadata":{"a":-2147483648,"value":"hello world"},"kind":"text-content"},{"value":{},"kind":"structured-content","format":"xml","tag":null,"description":null}]}]}]]=],
        { { 0, 'blocks', 0, 'content', 2 }, { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"user"},"capability_id":"🙂","rendering":{"voice":"instruction"},"kind":"🙂","block_kind":"capability","content":{"value":{},"kind":"structured-content","format":"xml","tag":"ui_state"},"data":{"kind":" ","type":[false,{}]}}]}]]=],
        { {} },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"user"},"metadata":null,"timestamp":"1700000000","kind":"\n","block_kind":"capability","content":{"value":[1,{"k":"v","a":0.5}],"metadata":false,"kind":"structured-content","format":null,"tag":null},"data":{}}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"user"},"metadata":null,"timestamp":"1700000000","rendering":{"voice":"instruction","tag":null,"attributes":["🙂"]},"kind":"a","block_kind":"capability","content":{"value":"text","metadata":{"a":0,"kind":"tab\there"},"kind":"structured-content","format":"xml","tag":"ui_state"},"data":{"k":1,"other":"o"}}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"user"},"scope":"conversation","timestamp":"2026-12-06","rendering":{"voice":"instruction","tag":"a","attributes":[]},"kind":"quote\"back\\slash","block_kind":"capability","content":[{"kind":"cache-point"}]}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"source_kind":"user"},"scope":"request","capability_id":null,"timestamp":"1700000000","rendering":{"tag":null,"note":null,"attributes":["{\"a\": 1}","quote\"back\\slash","a"]},"kind":"null","block_kind":"capability","content":"\n"}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"tool_name":"null"},"metadata":{"a":true,"x y":[false]},"block_kind":"capability","content":{"value":{},"metadata":{"a":-2147483648},"kind":"structured-content","format":null,"tag":"tag_two"},"data":{"kind":null}}]}]]=],
        { { 0, 'blocks', 0, 'source' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"tool_name":"quote\"back\\slash","tool_call_id":null,"source_kind":"tool-result"},"scope":"conversation","capability_id":null,"metadata":null,"timestamp":"1700000000","kind":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","block_kind":"capability","content":[{"url":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","kind":"audio-url"},{"kind":"cache-point","ttl":"5m"}],"data":{"kind":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","x y":null}}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{"tool_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","tool_call_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","source_kind":"tool-result"},"scope":"request","timestamp":"1700000000","block_kind":"capability","content":"quote\"back\\slash","data":{"x y":null,"kind":"日本語"}}]}]]=],
        { { 0, 'blocks', 0, 'timestamp' } },
      },
      {
        [=[[{"kind":"request","blocks":[{"source":{},"scope":"conversation","metadata":{"":null},"timestamp":"2026-12-06T10:00:00Z","rendering":{"voice":"instruction","tag":"null","note":null},"block_kind":"capability","content":[{"file_id":"a","provider_name":"xai","media_type":" ","identifier":null,"kind":"uploaded-file"},{"kind":"cache-point","ttl":"1h"}]}]}]]=],
        { { 0, 'blocks', 0, 'source' } },
      },
      { [=[[{"kind":"request","blocks":null}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"request","blocks":true}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"request","blocks":{}}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"response","blocks":"x"}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"response","blocks":1}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"response","blocks":null}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"response","blocks":true}]]=], { { 0, 'blocks' } } },
      { [=[[{"kind":"response","blocks":{}}]]=], { { 0, 'blocks' } } },
      {
        [=[[{"kind":"true","parts":[{"tool_name":"0","tool_call_id":"\n","tool_kind":null,"ui_visibility":null,"provider_details":null,"block_kind":"tool-call"}]}]]=],
        { { 0 } },
      },
      {
        [=[[{"kind":"x","parts":[{"tool_name":"日本語","provider_name":null,"block_kind":"tool-call"}]}]]=],
        { { 0 } },
      },
      { [=[[{"parts":[],"instructions":"0","kind":"true"}]]=], { { 0 } } },
      { [=[[{"parts":[],"instructions":"hello world","kind":"true","conversation_id":" "}]]=], { { 0 } } },
      { [=[[{"parts":[],"instructions":null,"kind":"no-such-kind","run_id":null,"metadata":{}}]]=], { { 0 } } },
      {
        [=[[{"parts":[],"instructions":null,"kind":"true","run_id":null,"metadata":null,"state":"interrupted"}]]=],
        { { 0 } },
      },
      { [=[[{"parts":[],"kind":"1","run_id":null,"conversation_id":null,"state":"complete"}]]=], { { 0 } } },
      {
        [=[[{"parts":[],"kind":"true","provider_name":"hello world","pricing_provider":null,"canonical_system":"🙂","provider_response_id":"{\"a\": 1}","finish_reason":null,"run_id":"0","metadata":{"b":null,"":"日本語"},"workspace_ref":null,"failed_attempts":null}]]=],
        { { 0 } },
      },
      { [=[[{"parts":[],"kind":"x","conversation_id":null}]]=], { { 0 } } },
      {
        [=[[{"parts":[],"model_id":null,"timestamp":"2026-12-06T10:00:00Z","request_timestamp":"2026-12-06T10:00:00Z","duration":null,"kind":"1","provider_details":null,"finish_reason":null,"run_id":" ","state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"model_name":" ","kind":"no-such-kind","provider_url":null,"provider_response_id":null,"finish_reason":"length","run_id":"","history_digest":"{\"a\": 1}"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"model_name":"tab\there","model_id":"\u0000\u001f","timestamp":"2026-12-06T10:00:00.5+00:00","request_timestamp":null,"duration":null,"kind":"no-such-kind","provider_name":null,"pricing_provider":"quote\"back\\slash","provider_response_id":"🙂","run_id":" ","history_digest":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","failed_attempts":null,"state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"model_name":null,"model_id":"日本語","duration":null,"kind":"no-such-kind","pricing_provider":null,"provider_response_id":"null","finish_reason":"stop","state":"interrupted"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"model_name":null,"model_id":null,"request_timestamp":"2026-12-06T10:00:00.123456Z","kind":"x","provider_name":null,"provider_url":null,"provider_response_id":null,"finish_reason":null,"run_id":null,"conversation_id":"hello world","workspace_ref":null,"failed_attempts":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"model_name":null,"model_id":null,"request_timestamp":null,"duration":null,"kind":"true","provider_name":null,"provider_url":"","canonical_system":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","finish_reason":null,"history_digest":"0"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"timestamp":"2026-12-06T10:00:00.123456Z","duration":"P1D","kind":"x","provider_url":"ünïcødé","provider_details":null,"finish_reason":"content_filter","run_id":null,"conversation_id":"\n","workspace_ref":{"provider":"a","id":""},"history_digest":"\n","failed_attempts":[{"model_name":"🙂","provider_name":null,"outcome":"error","timestamp":"2026-12-06T10:00:00+05:30","duration":"P1D","usage":{"cache_write_tokens":-2147483648,"cache_write_1h_tokens":2147483647,"cache_read_tokens":2,"output_tokens":0,"output_audio_tokens":2147483647,"audio_seconds":2},"kind":"fallback"}],"state":"suspended"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"timestamp":null,"instructions":"quote\"back\\slash","kind":"x","conversation_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","metadata":{}}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"timestamp":null,"instructions":"日本語","kind":"1","run_id":null,"conversation_id":null,"state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"timestamp":null,"kind":"no-such-kind","run_id":"a","metadata":{},"state":"interrupted"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"timestamp":null,"kind":"true","run_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","state":"complete"}]]=],
        { { 0 } },
      },
      { [=[[{"parts":[],"timestamp":null,"kind":"true"}]]=], { { 0 } } },
      {
        [=[[{"parts":[],"usage":{"cache_audio_read_tokens":2147483647},"model_id":"{\"a\": 1}","duration":null,"kind":"x","provider_url":null,"provider_response_id":null,"finish_reason":null,"run_id":"🙂","metadata":null,"workspace_ref":{"provider":"\u0000\u001f","id":""},"history_digest":"quote\"back\\slash","state":"suspended"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"usage":{"cache_write_1h_tokens":-9007199254740992,"cache_read_tokens":-2147483648,"output_tokens":-9007199254740992,"unmeasured_requests":-1,"output_audio_tokens":-2147483648,"details":{"a":2}},"timestamp":"2026-12-06T10:00:00+05:30","request_timestamp":null,"kind":"x","canonical_system":"quote\"back\\slash","conversation_id":"","workspace_ref":null,"history_digest":" ","state":"incomplete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[],"usage":{"cache_write_tokens":2,"cache_write_1h_tokens":-9007199254740992,"cache_read_tokens":2,"output_reasoning_tokens":-2147483648,"cache_audio_read_tokens":255,"output_audio_tokens":255,"audio_seconds":2,"details":{},"cost":-2.25},"kind":"true","provider_name":"hello world","provider_url":"hello world","pricing_provider":"{\"a\": 1}","canonical_system":"日本語","metadata":{"x y":[[true,true]],"":true}}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"block_kind":"capability-load-delta"}],"kind":"x","conversation_id":null,"metadata":null,"state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"content":"","signature":"0","provider_details":{},"block_kind":"thinking"}],"usage":{"input_tokens":7,"cache_write_tokens":-9007199254740992,"cache_read_tokens":2,"output_tokens":-9007199254740992,"unmeasured_requests":1,"input_audio_tokens":-2147483648,"audio_seconds":1},"model_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","kind":"no-such-kind","provider_name":"0","provider_url":"\n","pricing_provider":null,"canonical_system":null,"finish_reason":"error","run_id":"ünïcødé","workspace_ref":null,"history_digest":"0"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"content":"\n","provider_name":"🙂","block_kind":"text"}],"usage":{"output_reasoning_tokens":7,"output_audio_tokens":9007199254740992,"audio_seconds":1e-07},"duration":"PT1S","kind":"no-such-kind","provider_url":"\n","canonical_system":"{\"a\": 1}","provider_details":{"b":"ünïcødé","kind":null},"run_id":null,"metadata":null,"workspace_ref":null,"failed_attempts":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"content":"hello world","id":" ","provider_name":"null","provider_details":{},"citations":null,"block_kind":"text"}],"request_timestamp":"2026-12-06T10:00:00Z","kind":"no-such-kind","pricing_provider":null,"provider_response_id":null,"run_id":"a","conversation_id":"quote\"back\\slash","history_digest":"","failed_attempts":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"content":"null","dynamic_ref":"\n","metadata":{"":"quote\"back\\slash","value":"{\"a\": 1}"},"block_kind":"system-prompt"}],"kind":"x","conversation_id":"hello world","metadata":null,"state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"content":"quote\"back\\slash","id":null,"provider_details":null,"block_kind":"thinking"}],"usage":{"cache_read_tokens":0,"output_reasoning_tokens":-1,"cache_audio_read_tokens":0,"audio_seconds":1,"cost":1e-07},"model_id":"0","timestamp":"2026-12-06T23:30:00-08:00","kind":"1","provider_name":"🙂","provider_details":null,"provider_response_id":"\n","metadata":null,"history_digest":null,"failed_attempts":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"content":[{"type":"ünïcødé","loc":[],"msg":"\n","input":2,"ctx":{}},{"type":"quote\"back\\slash","loc":[],"msg":"0","input":-1},{"type":" ","loc":[],"msg":"🙂","input":255,"ctx":{}}],"retry":{"cause":"validation_error","attempt":2147483647,"max_retries":1},"timestamp":"2026-12-06T23:30:00-08:00","block_kind":"retry-feedback"},{"tool_name":"load_capability","content":{"message":" "},"tool_kind":"capability-load","metadata":[[2147483647]],"timestamp":"2026-12-06T10:00:00+05:30","outcome":"failed","retry":{"cause":"model_retry"},"block_kind":"tool-return"}],"kind":"1","conversation_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"id":"\u0000\u001f","metadata":null,"block_kind":"compaction"},{"tool_name":"tool_search","tool_kind":"tool-search","content":{"discovered_tools":[{"name":""},{"name":"hello world"}]},"ui_visibility":"redacted","provider_details":{"":255},"block_kind":"native-tool-search-return"},{"tool_name":"\u0000\u001f","content":["{\"a\": 1}"],"tool_call_id":"0","ui_visibility":"public","metadata":[" ",2147483647],"timestamp":"2026-12-06T10:00:00Z","outcome":"denied","provider_name":"\n","block_kind":"native-tool-return"}],"request_timestamp":"2026-12-06T10:00:00Z","kind":"x","provider_url":null,"provider_details":{"x y":[]},"finish_reason":null,"metadata":{"nested":{}},"workspace_ref":{"provider":"","id":"\n"},"history_digest":"ünïcødé","failed_attempts":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"id":null,"content":"quote\"back\\slash","base_hash":null,"authority":"none","block_kind":"instruction-delta"}],"instructions":" ","kind":"no-such-kind","run_id":null,"conversation_id":"null"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"loaded":["tab\there","\n","{\"a\": 1}"],"tool_call_id":"tab\there","block_kind":"capability-load-delta"}],"timestamp":null,"instructions":null,"kind":"1","conversation_id":"quote\"back\\slash","metadata":null,"state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"settings":{"thinking":"high"},"top_level":true,"block_kind":"model-settings-delta"}],"timestamp":null,"kind":"x","state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"settings":{},"block_kind":"model-settings-delta"}],"timestamp":"2026-12-06T10:00:00.123456Z","kind":"x","run_id":"\u0000\u001f","conversation_id":"🙂","state":"interrupted"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"speaker":"assistant","audio":{"data":"","media_type":"text/plain","identifier":"0","kind":"binary"},"interrupted_at_ms":9007199254740992,"provider_details":{"nested":2147483647,"b":1},"block_kind":"speech"},{"tool_name":"null","args":{"x y":1},"tool_kind":null,"block_kind":"tool-call"}],"usage":{"input_tokens":-9007199254740992,"cache_read_tokens":255,"output_tokens":1,"unmeasured_requests":-1,"output_reasoning_tokens":1,"cache_audio_read_tokens":9007199254740992,"output_audio_tokens":2,"details":{},"cost":-2.25},"request_timestamp":null,"duration":"-PT5M","kind":"no-such-kind","provider_url":" ","pricing_provider":"0","canonical_system":null,"provider_details":null,"finish_reason":"content_filter","conversation_id":null,"workspace_ref":{"provider":"🙂","id":"\n"}}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_call_id":"🙂","tool_name":"load_capability","args":{"id":"null"},"tool_kind":"capability-load","provider_name":null,"provider_details":{"a":0},"block_kind":"capability-load-call"},{"content":"0","provider_details":{"x y":255,"":-9007199254740992},"block_kind":"thinking"},{"content":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_details":{},"block_kind":"text"}],"model_name":null,"request_timestamp":"2026-12-06T10:00:00+05:30","kind":"no-such-kind","provider_name":"0","provider_url":null,"provider_details":{},"provider_response_id":null,"finish_reason":null,"run_id":"tab\there","workspace_ref":{"provider":"日本語","id":"\u0000\u001f"},"failed_attempts":[{"model_name":"null","provider_name":null,"outcome":"error","error":"a","timestamp":"2026-12-06T10:00:00Z","duration":"-PT5M","retry_after":0}]}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_call_id":"🙂","tool_name":"load_capability","tool_kind":"capability-load","ui_visibility":"private","id":null,"block_kind":"capability-load-call"},{"tool_name":"ünïcødé","id":"hello world","provider_name":null,"provider_details":{},"block_kind":"native-tool-call"}],"model_name":null,"request_timestamp":"2026-12-06T10:00:00+05:30","duration":"PT1.5S","kind":"no-such-kind","pricing_provider":null,"run_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"","content":{"url":"日本語","media_type":"ünïcødé","identifier":null,"kind":"audio-url"},"tool_call_id":"{\"a\": 1}","timestamp":"2026-12-06T23:30:00-08:00","outcome":"denied","retry":{"cause":"unknown_tool","attempt":null,"max_retries":null},"block_kind":"tool-return"}],"timestamp":null,"kind":"1","state":"interrupted"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"0","tool_call_id":" ","tool_kind":"🙂","id":null,"provider_details":{"a":"{\"a\": 1}"},"block_kind":"native-tool-call"},{"content":"{\"a\": 1}","provider_name":null,"block_kind":"thinking"},{"tool_name":"hello world","content":null,"tool_kind":" ","metadata":true,"timestamp":"2026-12-06T10:00:00.5+00:00","outcome":"success","provider_name":null,"block_kind":"native-tool-return"}],"model_name":null,"timestamp":"1970-01-01T00:00:00Z","duration":null,"kind":"no-such-kind","provider_url":null,"pricing_provider":null,"canonical_system":"a","provider_response_id":"tab\there","run_id":null,"metadata":{"value":-9007199254740992},"state":"incomplete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"a","args":null,"tool_kind":"日本語","id":null,"block_kind":"tool-call"}],"model_id":null,"timestamp":"2026-12-06T10:00:00.123456Z","duration":null,"kind":"x","provider_name":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_url":null,"pricing_provider":null,"run_id":"tab\there","conversation_id":"hello world"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"hello world","content":[0],"tool_call_id":"hello world","ui_visibility":"redacted","metadata":"ünïcødé","provider_details":null,"block_kind":"native-tool-return"},{"tool_name":"tool_search","args":{"queries":[]},"tool_kind":"tool-search","ui_visibility":"private","provider_details":{"a":"🙂"},"block_kind":"native-tool-search-call"}],"timestamp":"2026-12-06T23:30:00-08:00","duration":"P1DT2H","kind":"no-such-kind","provider_name":"日本語","provider_url":"ünïcødé","pricing_provider":null,"canonical_system":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","provider_details":null,"provider_response_id":null,"finish_reason":"tool_call","conversation_id":"ünïcødé","metadata":null,"failed_attempts":[]}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"load_capability","content":{"instructions":"0"},"tool_kind":"capability-load","metadata":"\u0000\u001f","block_kind":"capability-load-return"},{"content":"","dynamic_ref":null,"context_id":null,"scope":"conversation","block_kind":"system-prompt"}],"kind":"1","metadata":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"load_capability","tool_kind":"capability-load","id":"null","provider_details":null,"block_kind":"capability-load-call"}],"usage":{"input_tokens":-2147483648,"cache_read_tokens":-2147483648,"output_tokens":2147483647},"timestamp":"2026-12-06T23:30:00-08:00","kind":"no-such-kind","provider_name":"tab\there","canonical_system":"\u0000\u001f","provider_response_id":"tab\there","metadata":{"":[null,false,[]],"type":null},"workspace_ref":null,"history_digest":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"quote\"back\\slash","content":{"url":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","media_type":null,"identifier":"日本語","kind":"audio-url"},"tool_call_id":"🙂","tool_kind":null,"ui_visibility":"public","metadata":null,"timestamp":"2026-12-06T23:30:00-08:00","outcome":"denied","retry":{"cause":"model_retry","attempt":null},"block_kind":"tool-return"}],"timestamp":null,"instructions":null,"kind":"x","run_id":null,"conversation_id":null,"metadata":null,"state":"complete"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"search_tools","tool_call_id":"quote\"back\\slash","tool_kind":"tool-search","content":{"discovered_tools":[],"message":"hello world"},"ui_visibility":null,"retry":null,"block_kind":"tool-search-return"}],"timestamp":null,"kind":"no-such-kind","run_id":null,"conversation_id":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"tool_search","args":"日本語","tool_call_id":"ünïcødé","tool_kind":"tool-search","ui_visibility":null,"id":"日本語","provider_name":null,"provider_details":null,"block_kind":"native-tool-search-call"},{"content":{"data":"YQ==","media_type":"image/webp","vendor_metadata":{}},"provider_name":"tab\there","block_kind":"file"},{"id":null,"provider_name":null,"metadata":null,"block_kind":"compaction"}],"model_name":null,"request_timestamp":"2026-12-06T10:00:00+05:30","duration":"P1D","kind":"no-such-kind","provider_name":null,"pricing_provider":"0","canonical_system":null,"provider_response_id":"🙂","finish_reason":null,"run_id":null,"conversation_id":null,"workspace_ref":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"tool_search","args":null,"tool_call_id":"a","tool_kind":"tool-search","provider_details":null,"block_kind":"native-tool-search-call"},{"speaker":"assistant","timestamps":null,"id":null,"provider_details":null,"block_kind":"speech"}],"model_name":null,"timestamp":"1970-01-01T00:00:00Z","duration":null,"kind":"1","provider_name":"quote\"back\\slash","provider_url":null,"pricing_provider":"quote\"back\\slash","canonical_system":null,"provider_response_id":"null","finish_reason":null,"run_id":"0","conversation_id":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"tool_search","content":{"discovered_tools":[{"name":"🙂"},{"name":"日本語"}]},"ui_visibility":"public","metadata":null,"provider_name":"hello world","provider_details":{"":"{\"a\": 1}"},"block_kind":"native-tool-return"},{"content":"🙂","id":"日本語","provider_name":"{\"a\": 1}","block_kind":"thinking"},{"tool_name":"load_capability","args":null,"tool_kind":"capability-load","ui_visibility":null,"id":"日本語","provider_name":"\u0000\u001f","provider_details":null,"block_kind":"capability-load-call"}],"model_id":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","timestamp":"2026-12-06T10:00:00Z","kind":"true","provider_name":null,"pricing_provider":null,"canonical_system":"0","provider_details":null,"finish_reason":"tool_call","run_id":" ","workspace_ref":{"provider":"🙂","id":"tab\there"},"history_digest":null,"failed_attempts":null}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"tool_search","tool_call_id":"hello world","tool_kind":"tool-search","content":{"discovered_tools":[{"name":"\n"},{"name":"a"},{"name":"a"}]},"ui_visibility":"public","provider_details":{},"block_kind":"native-tool-search-return"}],"model_id":null,"duration":null,"kind":"1","provider_name":"hello world","canonical_system":null,"provider_details":null,"run_id":"\u0000\u001f","conversation_id":"日本語","metadata":null,"workspace_ref":null,"history_digest":null,"failed_attempts":null,"state":"suspended"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"tool_search","tool_kind":"tool-search","provider_name":"日本語","block_kind":"native-tool-search-call"}],"model_name":null,"model_id":null,"duration":"P1DT2H","kind":"no-such-kind","provider_name":null,"provider_url":"a","provider_details":{"value":null},"run_id":null,"conversation_id":"\n","metadata":{"nested":{"kind":"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx","b":false}},"workspace_ref":null,"state":"suspended"}]]=],
        { { 0 } },
      },
      {
        [=[[{"parts":[{"tool_name":"ünïcødé","args":{"a":255},"tool_call_id":" ","tool_kind":null,"ui_visibility":null,"provider_name":null,"block_kind":"native-tool-call"}],"usage":{"input_tokens":-2147483648,"cache_read_tokens":7,"unmeasured_requests":1,"cache_audio_read_tokens":-1,"details":{"type":1},"cost":0.0},"model_name":null,"timestamp":"2026-12-06T10:00:00+05:30","duration":null,"kind":"true","canonical_system":"a","finish_reason":"stop","run_id":null,"conversation_id":null,"history_digest":"日本語"}]]=],
        { { 0 } },
      },
    }) do
      eq(example[2], select(2, load_dump(example[1])))
    end
  end)
end)
