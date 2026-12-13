# Agent loop conformance

Run `make conformance` from the Neovim project root. For a separate case directory, use
`nvim -l scripts/conformance.lua --cases /absolute/path/to/cases`. Check that
`cases`, `verdict` and `detail` agree for each expected level. An external suite can
exit successfully with mismatches: only regressions against the repository's
recorded passing IDs cause a nonzero exit.

The generator runs a reference implementation against scripted models and tools. Lua replays
those scripts with a fixed clock and a virtual scheduler. The comparison checks
history, events, output, errors and usage. If `usage_tokens` is false, aggregate
usage checks only request and tool counts. Error messages use the first line.

## Compatibility baseline

The reference revision below defines the compatibility target. Once that baseline
is complete, the Lua harness can evolve independently. Record intentional
behavior changes with their own tests and update the expected results for the
affected cases. Keep enough detail to reconstruct the old contract.

Use differential cases for shared semantics. Use focused Lua tests for the
contract callers depend on, including event order, history, usage, cleanup and
whether work can continue after an interruption. Drive timing boundaries with
the virtual scheduler. Use subprocess or recorded-traffic tests when the
boundary under test is the transport itself.

## Provider tests

Provider IDs select endpoints and credentials. The `chat-completions` protocol
selects the wire codec. Tests inject a transport and check the request bodies,
headers, streamed blocks and final history without contacting the provider.

Use an explicit route such as `ollama/qwen3`, `lm-studio/<model>`,
`llama-cpp/<model>`, `vllm/<model>` or
`opencode-go/deepseek-v4.1-flash`. The provider prefix is removed and the rest of
the model ID is sent verbatim. In an async task, call
`providers.fetch_models({ provider = 'lm-studio' })` to enumerate IDs from the server.
For DashScope, supply the workspace base URL through `base_url` or `agent_url`.

Same-model retries are opt-in through `providers.build_model({ ..., retry = {} })` or
`vim.g.agent_retry = true` for the editor and ACP entry points.
The defaults are three total attempts, a one-second initial backoff and a
30-second maximum delay. A retry must fit within the active run deadline.
Retry and fallback attempts appear in the answering response in execution order.

## Runtime coverage

The test modules below are in the reference implementation’s `tests/` directory.
These are selected behaviors from a source audit, not a port of the Python suite.

| Area               | What the Lua cases establish                                                                                                | Further upstream cases to exercise                                                                                                                     |
| ------------------ | --------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------ |
| History and output | Prompt placement, history continuation, text, structured output, validation and retries                                     | Dynamic output schema changes (`test_agent_output_schemas.py`)                                                                                         |
| Tools              | Validation, ordered and parallel results, retries, deferred approvals and resumption, early/graceful/exhaustive termination | Cancellation after a sibling completes (`test_run_cancellation.py`); deferred calls mixed with final output (`test_deferred_calls_on_final_result.py`) |
| Streaming          | Scripted text, thinking and argument chunks, interruption, tool events and partial history                                  | Real provider disconnects and stream teardown (`test_streaming_errors.py`, `test_capability_stream_teardown.py`)                                       |
| Budgets            | Request, tool call, input, output, total and per-request input limits                                                       | Whole-run deadlines during fallback and continuation (`test_run_timeout.py`)                                                                           |
| Model failures     | Scripted provider errors and fallback attempts                                                                              | Same-model transient retries and policy composition (`test_capability_retry_on_model_errors.py`)                                                       |

## Known boundaries

- The OpenAI-compatible adapter emits text, thinking and tool argument block events as chunks arrive. The adapter tests use scripted payloads.
- A run can set `timeout` in seconds in its run options. The deadline covers model requests, streaming and tools across turns. On timeout the result has `error.type = 'RunTimedOut'`, recorded history and usage. Scheduler tests exercise delayed cleanup, partial responses and completed sibling results. Nested runs inherit the outer deadline and can shorten it. Tool callbacks receive a third argument with the deadline and `remaining_time()` in monotonic seconds. A nested run's own timeout produces a failed tool return. Recovery after process restart remains open.
- The loop has no automatic context compaction or general capability hook pipeline. See `test_compact_history.py`, `test_run_context_context_window.py` and `test_capability_hooks.py`.

## Reproduce a fresh run

In the separate agent-oracle checkout, with its environment active, run:

    python -m levels.run --seed 73 --seconds 30 --out /absolute/path/to/new-cases --report /absolute/path/to/coverage.txt

Always supply a fresh output directory. This generates the five run levels;
the message round-trip level is separate. This audit used reference revision
`ba7d24e967df` and agent-oracle `fe22ee9dc200`. Seed 73 exercised
3,087 of 5,604 monitored Python lines. That measures which reference code the
generator reached, not Lua coverage or a percentage of supported features.
