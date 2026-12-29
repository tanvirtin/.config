# Testing Vex against its language contracts

The baseline in [the correctness plan](correctness-plan.md) predates
`45b7fb2`. That commit adds regressions and fixes for the five original
findings. It rejects reserved store names rather than allowing a user field
called `subscribe`. Its rollback implementation snapshots state at outer
action entry. Keep those implementation choices visible when writing tests.

## A reproducible experiment

From `engine/`, after `zig build`, run the same fixtures in separate processes.

```sh
nvim --headless -u NONE -i NONE -l tests/vex/vex_differential.lua "$PWD/zig-out/bin/vex"
nvim --headless -u NONE -i NONE --cmd 'lua jit.off()' -l tests/vex/vex_differential.lua "$PWD/zig-out/bin/vex"
```

At `45b7fb2` the default run passed 15 scenarios. Interpreter mode passed
14 and failed only the assertion requiring a compiled trace in
`jit_hot_loop_trace`. Keep the hot loop's expected result in both runs.
Move trace creation and abort counts to a JIT-specific test. Check the VM
mode explicitly so missing JIT support never produces a false pass.

## What to borrow

| Reference | Practice to adapt |
| --- | --- |
| [Zig test cases](https://github.com/ziglang/zig/blob/master/test/cases/README.md) | Put expected behavior beside small source files. Use numbered file revisions for edit sequences. Test valid → broken → repaired imports and compare the final reload with a clean start. |
| [Rust UI tests](https://rustc-dev-guide.rust-lang.org/tests/ui.html) | Keep reviewed diagnostic snapshots for important author-facing errors. Normalize temporary paths. Preserve the offending token, source span and suggested correction. Never refresh expectations automatically in CI. |
| [Luau conformance runner](https://github.com/luau-lang/luau/blob/master/tests/Conformance.test.cpp) and [LuaJIT modes](https://luajit.org/running.html) | Reuse each program across execution paths. Cross both Vex emitters with JIT off and on. Distinguish target availability, language results and trace performance. |
| [LLVM FileCheck](https://llvm.org/docs/CommandGuide/FileCheck.html) | Check selected required and forbidden patterns within one function. For a pure arithmetic module, forbid runtime bootstrap. Avoid pinning incidental register numbers. |
| [Go fuzzing](https://go.dev/doc/security/fuzz/) | Minimize failing inputs, retain concrete reproducers and replay the corpus on normal runs. Store the seed and generator version too. |
| [Hypothesis state machines](https://hypothesis.readthedocs.io/en/latest/stateful.html) | Generate legal sequences of operations and compare with a small independent model after each transition. Shrink away irrelevant steps while preserving the failure category. |

## Local source examples

The three checkouts in h1's `scratch/lj-ref` are references, not build dependencies.

- [luajit-lang-toolkit scripts at 73c5155](https://github.com/franko/luajit-lang-toolkit/tree/73c51557d9a8bb1e2f0a93fcf21d3ca49e69af74/scripts)
  compare execution output, bytecode listings and hexadecimal output in separate
  scripts. The listing comparator accepts multiple expected files and writes
  diffs. Use exact bytes only for small serialization fixtures such as headers
  and integer encoding boundaries. Check control flow structurally.
- [LjTools examples at 3b0d0b9](https://github.com/rochus-keller/LjTools/tree/3b0d0b9ce1856073727bcf79f864c60fa694b958/examples)
  include hand-written assembly demos. Use tiny independently specified
  instruction examples for emitter tests. Verify dialect and FR2 compatibility
  before using any external assembler as an oracle.
- LuaJIT at `b82d612` documents interpreter mode and tracing in
  `doc/running.html`. Record the actual Neovim VM version and flags alongside
  results. A local source checkout need not match the embedded VM.

## First implementation slice

1. Split the JIT-only assertion and report each backend and VM mode separately.
   Require explicit expected values including nil, false, empty strings and
   arity. Both emitters share lowering and runtime logic.
2. Extract the combined review scenario into independent fixtures so a store
   failure cannot mask an index or lifecycle regression. Add a compile-fail
   case for reserved names and check location as well as message.
3. Build one exhaustive bounded matrix in Zig for indexing. Cross operations
   with lengths 0, 1 and 3, both backends, VM modes and valid element types.
   Deduplicate coincident boundary values per length. Include fractions, NaN
   and infinities. Check list contents after a failed write.
4. Add a reference model with state, derived count, notifications, active
   owner and live resources. Compare after every step. Start with push → fail
   → recover, and activate A → load B → stop A → fire stale callback → stop B.
   Extend to nested mutation, aliasing, failed derives and partial activation.
5. Run bounded cases and saved regressions on every change. Schedule deeper
   generated traces separately. On failure emit a minimized fixture, exact
   replay command, target, VM mode and first divergent observation. Review a
   new expected result before promoting it into the suite.

Keep generators, models and serializers in Zig, programs in Vex, and editor
observations in one small headless driver. No external test framework is
required to adopt these patterns.
