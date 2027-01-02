# Vex testing

The [Stage 4 verification plan](observability.md) describes proposed instrumentation, fault injection and evidence gates. The commands below describe existing tooling.

## Entry points

Run commands from the repository root unless noted.

```sh
make -C environment/config/nvim vex-test          # colocated tests under editor/
make -C environment/config/nvim check              # vex check, lint, format
engine/zig-out/bin/vex test --pure                 # pure-LuaJIT tests
engine/zig-out/bin/vex inventory --root editor     # parser-marked legacy brace blocks
engine/tools/migrate_legacy_braces.py --check <files...>  # preview brace-to-end migration
engine/zig-out/bin/vex test --differential editor/hosts/nvim
engine/zig-out/bin/vex test --rattle 500 --differential engine/tests/lang/vex/rattle.vex
cd engine && zig build test-vex                    # compiler + conformance + boot + hosts
```

`zig build test-vex` requires a headless Neovim with LuaJIT FR2 on `PATH`. It
runs compiler unit/hardening tests, conformance fixtures, generated programs,
boot checks, differential tests, async protocol tests, rattle replays, and host
bundle checks with JIT on and off. Use `-Dvex-seed=<n>` to change generated
store traces and `-Dvex-programs=<n>` to control generated program coverage.

## Inline tests

`test "description" { ... }` and `async test "..." { ... }` live directly in the
module they test and can access private declarations. Production bundles omit
test declarations and test-only imports. `editor/std/test.vex` provides
assertions with `.vex:line` diagnostics.

## Conformance fixtures

Standalone fixtures live under `engine/tests/lang/vex/fixtures/`. Add a `.vex`
file with a final expectation comment:

- `// expect: false` calls exported `main()` and checks one result. Use JSON
  scalars or arrays, `null` for a single nil, and quoted strings.
- `// error: 1:37: error: ...` matches the complete single diagnostic after the
  fixture path on both targets.
- `// bytecode: KSHORT !CALL` requires/forbids opcode tokens in the generated
  function without pinning register numbers or instruction order.
- `// model: cart` runs the store contract in
  `engine/tests/lang/vex/fixtures/reactivity/transactions.vex`; add
  `// replay: add fail clear select` to pin a sequence.

The runner generates all 84 nonempty cart traces through depth three and 16
seeded traces of length 24 per target. It checks state and notification counts
after each action and minimizes failing traces. The indexing matrix covers three
types, three lengths, eleven index values, and three operations against an
independent model.

Generated programs are enabled with `-Dvex-programs=1024 -Dvex-seed=0`; the
default is 48 per target. Replay a case with `-Dvex-seed=123 -Dvex-programs=1`.
Save a failing generated case as a regular fixture.

## Differential and rattle testing

`--differential` compiles and runs through both `--emit ljbc` and `--emit nvim`.
Test expectations must explicitly distinguish `nil`, `false`, empty strings, and
arity. JIT tests separately verify trace creation; interpreter mode checks VM
availability rather than pretending traced execution passed.

`--rattle N` runs each async test with seeds `1..N` and a virtual scheduler that
reorders callbacks, repeats submissions, and unmounts/remounts stores. It also
injects one fault per reached await and checks store invariants after every
step. Reproduce a failure with `--rattle-seed N` and the same filter. The
diagnostic reports the scheduler step, fault position, minimized trace, and
replay command.

## Bundle and host checks

`engine/tests/lang/vex/bundle_verify.lua` validates the production bundle and
installed Tree-sitter parser. Host tests in `engine/tests/lang/vex/hosts.lua`
and fixtures in `engine/tests/lang/vex/fixtures/hosts/` compile modules in both
orders and verify standalone load counts, extern/store isolation, duplicate
names, stale handles, popup replacement, and cleanup.

Run the current editor bundle verification with:

```sh
make -C environment/config/nvim vex
nvim --headless -u NONE -l engine/tests/lang/vex/bundle_verify.lua \
  editor/dist/vex.ljbc editor environment/config/nvim
```

## Testing rules

- A fix starts with a failing regression and lands with the test green.
- Keep language expectations in standalone `.vex` fixtures rather than growing
  inline strings in Lua drivers.
- Test both emitters and both VM modes for compiler/runtime changes.
- Use independent models for stateful protocols and shrink only to minimize the
  failure, then review the expectation manually.
- Verify activation, reload, failure, teardown, and resource counts; do not
  trust a test that only checks the happy path.
