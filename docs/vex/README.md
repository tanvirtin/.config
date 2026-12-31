# Vex documentation

Vex (`.vex`, _Vector Expressions_) is a statically typed, reactive,
host-agnostic UI language. The Zig 0.17 engine compiles Vex directly to
LuaJIT 2.1 bytecode (`--emit ljbc`) with a readable Lua backend
(`--emit nvim`) as a differential oracle.

## Redesign handoff

Start Stage 4 planning with the [compiler observability and verification plan](observability.md).

Read the [reference applications](applications.md) and [edge-case review](review.md) for Stage 3 findings.

Read the [proposed specification](specification.md) for the consolidated design and open decisions.

Start with the [live assignment](ledger.md#resume-here) and claim it before editing.
The [six-stage reset](roadmap.md#pre-m6-language-reset) defines the order of work.
Use the [agent guide](agent-guide.md#parallel-work-available-during-design) to divide reviews.
The ledger distinguishes draft proposals, accepted decisions and verified implementation.

See [Draft 07](components.md) for component lifetimes and [Draft 08](hosts.md) for host capabilities and listener revocation.

[Draft 09](runtime.md) defines runtime checks. [Draft 10](idioms.md) applies the proposals to three reference cases.

## Documentation map

| Document                       | Purpose                                                                           |
| ------------------------------ | --------------------------------------------------------------------------------- |
| [language.md](language.md)     | Current language model, runtime contracts, views, stores, externs, and non-goals. |
| [grammar.md](grammar.md)       | Formal EBNF grammar, keywords, precedence, and disambiguation rules.              |
| [roadmap.md](roadmap.md)       | Current milestones, migration waves, locked decisions, and verification gates.    |
| [issues.md](issues.md)         | Observed language and migration friction waiting for review.                      |
| [testing.md](testing.md)       | Test architecture, `vex test`, fixtures, rattle replay, and host/bundle checks.   |
| [backend.md](backend.md)       | Bytecode linking, `core.ljproto`, and runtime regeneration workflow.              |
| [neovim.md](neovim.md)         | Neovim host APIs for interactive plans, popups, and async lenses.                 |
| [benchmarks.md](benchmarks.md) | Performance history and current benchmark measurements.                           |

Paths in code and architecture checks remain the source of truth when a
decision here is stale: `engine/src/lang/vex/`, `engine/tests/lang/vex/`,
and `editor/`.

## Common commands

Run from the repository root unless noted:

```sh
make -C environment/config/nvim vex        # build editor/dist/vex.ljbc
make -C environment/config/nvim check      # vex check, lint, and format
make -C environment/config/nvim vex-test   # colocated Vex tests under editor/
engine/zig-out/bin/vex test --differential editor/hosts/nvim
engine/zig-out/bin/vex test --rattle 500 --differential engine/tests/lang/vex/rattle.vex
cd engine && zig build test-vex            # compiler, conformance, boot, differential, hosts
cd engine && zig build bench               # compiler/runtime benchmarks
```

For Neovim integration and full repository checks, see [AGENTS.md](../../AGENTS.md)
and the roadmap's verification gates.

## Recording findings

Record observed language or migration friction in [issues.md](issues.md) with a
reproducer and close criterion. Record committed direction and pending work in
[roadmap.md](roadmap.md). Keep historical measurements in
[benchmarks.md](benchmarks.md) instead of leaving separate plan files behind.
