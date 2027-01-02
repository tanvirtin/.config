# Vex Stage 4 implementation packages

Stage 4 is partly under way through work item 4.1 in the
[ledger](ledger.md#active-work). This file is the coordinator's own record of
baseline, scope and gate status; the ledger stays with its owner. Paths are the
proposed writable surfaces, derived from
[the observability contract](observability.md) and its
[delivery order](observability.md#delivery-order). Existing modules, the fixture
generator, differential runner, IR verifier and rattle harness are extended
rather than replaced, and the shipping editor and its bundles stay outside
experimental runs.

## Baseline

- Commit `1729a27` plus the preexisting local alias audit diff, sha256
  `466f07f038d8ca4117716172fa04741946ed2334bc656e6b7d7cf59c39b4db6c`.
- Zig 0.17.1. `zig build test-vex test-unit architecture` passed 37/37 on warm
  caches in 10.76 s at 109215744 B max RSS, covering 820 fixtures, 96 generated
  programs, 28 differential cases per JIT mode and 28 diagnostics.
- Editor bundle from the existing `engine/zig-out/bin/vex --bundle --root editor
--emit ljbc`, excluding `std/test.vex`: 828438 bytes in 1.09 s.

## Actual 4.1 scope

Work item 4.1 is in-process evidence only: per-compilation sinks for the lexer
and parser stages with a no-op shipping path. It is a partial delivery of O1
and O2. Out of scope for 4.1: command-line flags, CI jobs, cross-producer
streams, file-backed manifests, other stage boundaries and every later package
in the table below. Nothing here authorizes a build outside an assigned row.

| #   | Paths                                                                                                | Role                                                                                         | Depends on | Required gates                                                                                                      |
| --- | ---------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | ---------- | ------------------------------------------------------------------------------------------------------------------- |
| 1   | `engine/src/lang/vex/parser_evidence.zig`, `compiler.zig`, `parser.zig`, `parser_driver.zig`         | Per-compilation evidence sink with no-op shipping path; phase outcomes and in-process replay | —          | O1–O2 (partial, in-process only as of 4.1); trace-off parity and corrupted-trace detection before D3                |
| 2   | `engine/tests/lang/vex/fixtures/`, `generate.zig`, `differential.lua`                                | Hand-labelled D3 opener and recovery spans independent of parser output                      | 1          | O3 lexer/parser boundary; D3 missing-end case keeps the next declaration intact                                     |
| 3   | `engine/src/lang/vex/checker.zig`, `types.zig`, `diagnostic.zig`                                     | Type and pattern-coverage observation with independent typing expectations                   | 1, 2       | O3 types boundary; D1–D2 positive and negative twins; earlier gates stay running                                    |
| 4   | `engine/src/lang/vex/lower*.zig`, `ir_verify.zig`, `compiler.zig`                                    | Ownership, control-flow and lowering observations per exit and per exit path                 | 1, 3       | O3 ownership boundary; D4–D5 owner graphs, allocation failures, cleanup assertions                                  |
| 5   | `engine/src/lang/vex/optimizer.zig`, `backend/`, `ir_verify.zig`                                     | IR and backend lineage, source maps and pass isolation                                       | 4          | O3 lowering/optimizer and bytecode boundaries; differential execution, pass-disabled comparison                     |
| 6   | `engine/src/lang/vex/rattle.lua`, `engine/tests/lang/vex/rattle.vex`, `hosts.lua`, `fixtures/hosts/` | Scheduler and host instrumentation; fault matrix evidence                                    | 5          | O5 matrix; G1–G4, repeated teardown, mounted parity, production isolation                                           |
| 7   | `docs/vex/ledger.md`, `docs/vex/implementation.md`                                                   | Integration owner: shared interfaces, evidence-required gate wiring and handoff record       | 1–6        | O7 checks: schema validation, fixed seeds, both backends and JIT modes where supported, replay and trace-off parity |

## Notes

- The coordinator (integration owner) holds the ledger and this file; workers
  return proposed edits to shared interfaces and registries.
- Every step lands with its own assertions and failure reporting; a missing
  required observation cannot pass. No new command-line interface or CI job is
  implemented by the plan, and evidence-required CI fails the evidence gate
  separately from the primary compiler diagnostic.
- Gate names refer to `observability.md` sections O1–O7 and the D1–D5 / G1–G4
  behavior cases in `specification.md`. Row 1 carries partial 4.1 evidence;
  every other cell remains an unverified proposal.
