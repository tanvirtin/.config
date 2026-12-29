# Vex rendering baseline

From `engine/`, run `zig build` and
`nvim -u NONE -i NONE --headless -l tests/vex/vex_bench.lua zig-out/bin/vex`.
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

## Host manifests and viewport painting

The same command on ea34f9f (manifest) and the viewport implementation gave
the following median / p95 times in microseconds. The bytecode bundle grew
from 37,216 to 39,185 bytes. Both runs reported zero nested runtime loads.

| Scenario | Before | After |
| --- | ---: | ---: |
| Bytecode load and initialize | 24.04 / 42.21 | 24.13 / 69.46 |
| Bytecode statusline | 9.72 / 10.53 | 9.29 / 10.46 |
| Bytecode popup | 127.25 / 130.81 | 132.81 / 134.73 |
| Bytecode append | 4453.78 / 4481.47 | 1580.27 / 1601.71 |
| Lua append | 4554.50 / 4624.05 | 1726.71 / 1743.46 |
| Bytecode simple action | 0.426 / 0.468 | 0.395 / 0.403 |
| Bytecode fallible action | 0.434 / 0.446 | 0.414 / 0.432 |

The 5,000-row workload now requires exactly 5,000 initial buffer lines.
Median heap growth per bytecode append fell from 4,324 to 3,766 KiB.
The timing measures synchronous updates. The viewport provider defers
painting until redraw, which this benchmark excludes. The separate host
test forces a redraw at row 4,500 and checks the number of decorated rows,
preserved extmark IDs, byte ranges, threshold transitions and provider teardown.
Projection, prefix scanning and rollback snapshots still scale with input
length. NYI aborts remain on the hot paths (119 during bytecode append).

## Reactive dependency and write masks

With a 40,036-byte bundle, the same five-run command measured the following
bytecode medians / p95 in microseconds. Compare with the viewport column above.

| Workload | µs | KiB per operation | NYI |
| --- | ---: | ---: | ---: |
| Statusline | 9.74 / 10.20 | 9.87 | 221 |
| Popup | 123.54 / 127.61 | 217.63 | 246 |
| Append | 1585.42 / 1604.59 | 3701.94 | 118 |
| Simple update | 0.178 / 0.189 | 0.000 | 86 |
| Fallible update | 0.332 / 0.385 | 0.219 | 79 |

The simple setter skips protected calls and snapshots. Unknown calls and
possibly aliased mutations keep conservative rollback. Fields past bit 31
use a full mask. The append workload saves roughly 64 KiB per action, while
the cost of building and projecting the SVG tree still dominates.

## Direct-to-plan projection & compile-time highlight baking

Lowering static-shape `<svg>` views directly to flat plan emission (`emit_line`,
`emit_span`, `emit_gap`, `emit_input`), inlining `<defs>` symbols, pre-registering
constant highlights at module load, lowering statuslines to multi-operand `CAT`,
and initializing pre-reserved local slots with `KNIL` at function entry produced
the following five-run median / p95 numbers (`44,600`-byte bundle, `0` nested
loads):

| Scenario | Bytecode µs | Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| --- | ---: | ---: | ---: | ---: |
| Load and initialize | 84.83 / 122.13 | 764.42 / 837.33 | 107.72 | 0 / 2 |
| 500 statusline projections | 2.78 / 2.88 | 2.84 / 3.02 | 3.72 | 69 / 56 |
| 500 projections of 50 diagnostics | 67.80 / 68.12 | 69.99 / 70.44 | 104.37 | 266 / 265 |
| 100 appends after 5,000 rows | 415.11 / 417.77 | 421.07 / 423.31 | 926.95 | 68 / 40 |
| 10,000 simple actions | 0.173 / 0.185 | 0.106 / 0.106 | 0.000 | 98 / 21 |
| 10,000 fallible actions, success path | 0.367 / 0.376 | 0.375 / 0.386 | 0.219 | 82 / 75 |

Compared to the `b64c77e` baseline:
- **5,000-row streaming append:** `4,172.7 → 415.1 µs` (**10.1× faster**), heap `4,324 → 927 KiB` (**-79%**).
- **Statusline projection:** `8.67 → 2.78 µs` (**3.1× faster**), heap `9.87 → 3.72 KiB` (**-62%**).
- **50-row diagnostics popup:** `117.9 → 67.8 µs` (**1.74× faster**), heap `212.1 → 104.4 KiB` (**-51%**).
- **Load + init** trades ~60 µs once at startup to register constant highlight groups via `nvim_set_hl` once instead of per render (still **9× faster** than Lua's `764 µs`).

## Phase 5a: Dead `UCLO` elimination, flat span arrays, `editor_read` CSE & option C-API

Eliminating dead `UCLO` instructions (only emitting `UCLO` when `LocalInfo.is_captured`
is true), coalescing adjacent same-highlight spans into `CAT` + single-call
`emit_text_line`, switching plan spans to flat parallel arrays (`_sl`/`_ss`/`_se`/`_sh`
with lazy `plan.spans`), CSE'ing repeated `editor.buffer`/`editor.cursor` reads +
trivial `format("%s")` → `CAT`, and replacing `vim.bo[buf]`/`vim.fn.fnamemodify`
with direct `nvim_get/set_option_value` + pure-Lua basename produced (`45,596`-byte
bundle, `0` nested loads):

| Scenario | Bytecode µs | Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| --- | ---: | ---: | ---: | ---: |
| Load and initialize | 85.33 / 127.96 | 804.33 / 883.21 | 114.06 | 0 / 0 |
| 500 statusline projections | **0.523 / 1.873** | 0.809 / 1.693 | **0.366** | **0 / 0** |
| 500 projections of 50 diagnostics | **42.93 / 44.42** | 43.13 / 46.64 | **49.56** | 247 / 265 |
| 100 appends after 5,000 rows | **111.98 / 113.77** | 115.61 / 118.31 | **321.42** | **9 / 5** |
| 10,000 simple actions | **0.107 / 0.112** | 0.108 / 0.110 | 0.036 | 23 / 30 |
| 10,000 fallible actions, success path | **0.321 / 0.373** | 0.374 / 0.395 | 0.219 | 74 / 88 |

Cumulative wins vs. `b64c77e` baseline (bytecode beats Lua on **6 / 6** workloads):
- **Statusline projection:** `8.67 → 0.523 µs` (**16.6× faster**), heap `9.87 → 0.366 KiB` (**-96%**), **0 aborts / 0 NYI** (**55% faster than Lua**).
- **5,000-row streaming append:** `4,172.7 → 111.98 µs` (**37.3× faster**), heap `4,324 → 321.4 KiB` (**-92.6%**), NYI `116 → 9`.
- **50-row diagnostics popup:** `117.9 → 42.93 µs` (**2.75× faster**), heap `212.1 → 49.56 KiB` (**-76.6%**).
- **Simple store update (8 derives):** `0.386 → 0.107 µs` (**3.6× faster**).

## Phase 5b: Closure-free loop actions & `table.new` pre-sized plans

Hoisting single-capture loop `on:activate` closures into module-level 1-param
dispatchers (`$dh_<view>_<i>`) + refreshing `captures_loop_var` to eliminate
per-row `FNEW`/`UCLO`, pre-sizing `new_plan()` arrays via `table.new` +
`_plan_hint`, and avoiding `pairs`/`FNEW` in read-only `make_state(nil)`
produced (`46,086`-byte bundle, `0` nested loads):

| Scenario | Bytecode µs | Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| --- | ---: | ---: | ---: | ---: |
| Load and initialize | 98.00 / 152.79 | 814.04 / 870.54 | 117.69 | 0 / 1 |
| 500 statusline projections | **0.596 / 1.615** | 0.528 / 1.683 | **0.365** | **0 / 0** |
| 500 projections of 50 diagnostics | **32.46 / 33.23** | 41.36 / 41.94 | **44.92** | 225 / 214 |
| 100 appends after 5,000 rows | **98.36 / 102.06** | 102.97 / 106.99 | **200.68** | **10 / 11** |
| 10,000 simple actions | **0.107 / 0.110** | 0.106 / 0.109 | 0.038 | 29 / 29 |
| 10,000 fallible actions, success path | **0.369 / 0.393** | 0.368 / 0.378 | 0.219 | 83 / 97 |

Cumulative wins vs. `b64c77e` baseline:
- **5,000-row streaming append:** `4,172.7 → 98.36 µs` (**42.4× faster**), heap `4,324 → 200.7 KiB` (**-95.4% / 21.5× less memory**).
- **50-row diagnostics popup:** `117.9 → 32.46 µs` (**3.6× faster**, **27% faster than Lua**), heap `212.1 → 44.9 KiB` (**-78.8%**).
- **Statusline projection:** `8.67 → 0.596 µs` (**14.5× faster**), **0 aborts / 0 NYI**.



