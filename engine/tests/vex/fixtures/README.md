# Vex conformance

Run `zig build test-vex` from `engine/` with a LuaJIT FR2 Neovim on PATH.
Use `zig build test-vex -Dvex-seed=42` to change the long store traces.
The runner uses temporary artifacts and separate headless processes for JIT
on and off. Both modes execute both emitters. JIT on permits tracing, but
only the hot-loop test explicitly verifies that a trace was compiled.

## Add a case

Create a standalone `.vex` file anywhere under this directory. End with
one expectation. The filename and subdirectory are only for organization.

- `// expect: false` calls exported `main()` and checks exactly one result.
  Use JSON scalars or arrays. Use `null` for a single nil and quote strings.
- `// error: 1:37: error: return value type mismatch` matches the complete
  single diagnostic after the fixture path on both compilation targets.
- `// bytecode: KSHORT !CALL` before an expectation requires KSHORT and
  forbids CALL in the directly emitted main function. Tokens match whole
  opcode names, without constraining instruction order or register numbers.
- `// model: cart` runs the specific store contract in
  [transactions.vex](reactivity/transactions.vex). Add a line such as
  `// replay: add fail clear select` immediately above it to pin a sequence.

The Zig runner generates all 84 nonempty cart traces through depth three
and 16 seeded traces of length 24 per target. It checks the state and
notification count after each action. A mismatch in state, size, contents
or notifications triggers deletion of individual actions while preserving
the failure category. Copy the printed replay line into the fixture after
review. The reducer seeks a one-deletion minimum, not a global minimum.

The indexing matrix covers three types, three lengths, eleven index values
and three operations. The Zig model calculates expected results independently
of Vex. The Lua driver observes VM results and instruction names.

The production bundle and installed Tree-sitter parser have a separate
integration check. See `../vex_bundle_verify.lua`. The research notes in
`docs/vex/` describe the initial baseline and longer-term proposals.

## Generated programs

`zig build test-vex -Dvex-programs=1024 -Dvex-seed=0` runs a larger sweep.
The default is 48 programs. Each seed selects a bounded expression with
integer arithmetic, conditionals, comparisons, calls and list indexing.
The enclosing program also exercises a loop. Zig computes the expected
result while generating the program. This is grammar-based testing of a
subset of valid Vex, without coverage feedback.

Replay `generated_123.vex` with `zig build test-vex -Dvex-seed=123 -Dvex-programs=1`.
This still runs the fixed suites. To preserve a failure, save the printed
source and its expectation as a regular fixture. Automatic action reduction
applies only to cart traces.

## Bundle and host tests

`../vex_hosts.lua` compiles fixtures in `../vex_hosts/` in both module orders.
It checks standalone VM load counts for pure and runtime-using bundles,
extern and store isolation, duplicate names, stale handles, popup replacement
and resource cleanup. The tests use temporary artifacts and headless Neovim.
