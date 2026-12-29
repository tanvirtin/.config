# Vex rendering baseline

From `engine/`, run `zig build` and
`nvim -u NONE -i NONE --headless -l tests/vex_bench.lua zig-out/bin/vex`.
Append `--strict-jit` to fail on any NYI trace abort. That gate is currently
red. The normal run reports all aborts. Counters use the LuaJIT trace event
hook used by jit.v and cover the measured interval, including warmup and
driver code. They are not counts of unique compiler defects.

Results below use Neovim 0.13 and LuaJIT 2.1.1795877850 at b64c77e. Entries
are median / nearest-rank p95 microseconds per operation across five runs.
With five samples p95 is the slowest run. Allocation is median KiB per
operation sampled separately using Lua heap growth with GC stopped, excluding
Neovim native allocations. Load includes chunk decoding and initialization
from memory, excluding disk I/O. The compiled bundle was 37,080 bytes,
the reference source 77,051 bytes. Both performed zero nested loads.

| Scenario | Bytecode µs | Lua µs | Bytecode / Lua KiB | Bytecode / Lua NYI |
| --- | ---: | ---: | ---: | ---: |
| Load and initialize | 37.79 / 50.00 | 565.75 / 626.79 | 86.57 / 243.81 | 1 / 0 |
| 500 statusline projections | 8.67 / 9.08 | 9.77 / 11.49 | 9.87 / 9.76 | 207 / 215 |
| 500 projections of 50 diagnostics | 117.91 / 124.17 | 124.96 / 129.93 | 212.05 / 213.25 | 254 / 226 |
| 100 appends after 5,000 rows | 4172.70 / 4248.05 | 4298.25 / 4308.18 | 4324.08 / 4324.08 | 116 / 100 |
| 10,000 simple actions | 0.386 / 0.427 | 0.384 / 0.392 | 0.328 / 0.328 | 75 / 76 |
| 10,000 fallible actions, success path | 0.400 / 0.430 | 0.399 / 0.401 | 0.328 / 0.328 | 80 / 78 |

Append time covers the action, rollback snapshot, SVG projection, buffer
patch and extmark operations in a mounted panel. It excludes terminal
presentation. The baseline leaves an extra blank line after the last row.
Both action workloads mutate one field with eight dependent derives.
