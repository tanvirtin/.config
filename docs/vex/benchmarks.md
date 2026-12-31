# Vex performance history

Measurements below are historical baselines from the commits named in each
section. Run the current benchmark from `engine/` with:

```sh
zig build bench
zig build bench -Dstrict-jit=true   # fail on any NYI trace abort
```

The strict JIT gate is currently red. The normal run reports all aborts. Counters use the LuaJIT trace event
hook used by jit.v and cover the measured interval, including warmup and
driver code. They are not counts of unique compiler defects.

Results below use Neovim 0.13 and LuaJIT 2.1.1795877850 at b64c77e. Entries
are median / nearest-rank p95 microseconds per operation across five runs.
With five samples p95 is the slowest run. Allocation is median KiB per
operation sampled separately using Lua heap growth with GC stopped, excluding
Neovim native allocations. Load includes chunk decoding and initialization
from memory, excluding disk I/O. The compiled bundle was 37,080 bytes,
the reference source 77,051 bytes. Both performed zero nested loads.

| Scenario                              |       Bytecode µs |            Lua µs | Bytecode / Lua KiB | Bytecode / Lua NYI |
| ------------------------------------- | ----------------: | ----------------: | -----------------: | -----------------: |
| Load and initialize                   |     37.79 / 50.00 |   565.75 / 626.79 |     86.57 / 243.81 |              1 / 0 |
| 500 statusline projections            |       8.67 / 9.08 |      9.77 / 11.49 |        9.87 / 9.76 |          207 / 215 |
| 500 projections of 50 diagnostics     |   117.91 / 124.17 |   124.96 / 129.93 |    212.05 / 213.25 |          254 / 226 |
| 100 appends after 5,000 rows          | 4172.70 / 4248.05 | 4298.25 / 4308.18 |  4324.08 / 4324.08 |          116 / 100 |
| 10,000 simple actions                 |     0.386 / 0.427 |     0.384 / 0.392 |      0.328 / 0.328 |            75 / 76 |
| 10,000 fallible actions, success path |     0.400 / 0.430 |     0.399 / 0.401 |      0.328 / 0.328 |            80 / 78 |

Append time covers the action, rollback snapshot, SVG projection, buffer
patch and extmark operations in a mounted panel. It excludes terminal
presentation. The baseline leaves an extra blank line after the last row.
Both action workloads mutate one field with eight dependent derives.

## Bytecode opportunities — 2026-12-31

Neovim 0.13, LuaJIT 2.1.1795877850, d16eb81 plus local alias-audit changes.
The benchmark runner compiled 894,914 bytes from the editor tree excluding
`std/test.vex`. Inspect a bundle without executing it from the repo root:

```sh
nvim --headless -u NONE -i NONE -l engine/bench/vex/bytecode.lua editor/dist/vex.ljbc
```

The installed bundle may differ. The fresh benchmark bundle contained
2,244 prototypes and 130,665 instructions excluding function headers.
27,159 were MOV. The [counter](../../engine/bench/vex/bytecode.lua) matches
adjacent instructions. It does not establish execution frequency, register
liveness or safe elimination. Counts include bundled runtime prototypes.

| Candidate                              | Static sites | First experiment                                                                          |
| -------------------------------------- | -----------: | ----------------------------------------------------------------------------------------- |
| Comparison materialized then tested    |        2,915 | Emit a conditional jump directly for primitive comparisons in if and while.               |
| Short integer loaded before arithmetic |        2,107 | Try VN variants when the numeric pool index fits. Include pool bytes in size comparisons. |
| Copy immediately before single return  |        1,310 | Return the original register only when cleanup cannot overwrite it.                       |
| Two copies feeding arithmetic          |          267 | Reuse local registers when both operands are pure local reads.                            |

### First experiment — branch emission

[emitBinary](../../engine/src/lang/vex/backend/ljbc_expr.zig#L455) builds a
boolean with a comparison, two jumps and two KPRI instructions.
[Statement lowering](../../engine/src/lang/vex/backend/ljbc.zig#L429) then
uses ISF and JMP. Select a branch-specific emitter while the IR still
distinguishes conditions from values. Preserve the value path for a returned
or stored Bool. Preserve operand order, short-circuit behavior, jump targets,
line information and LuaJIT comparison semantics including NaN. Verify
inverted comparisons against the oracle. Avoid algebraic rewrites that
assume a total order.

Seven instructions reduced to two would save five per eligible site.
At four bytes per instruction, all 2,915 matches together represent an
optimistic 58,300 instruction bytes. This estimate excludes metadata and
includes sites that might be unreachable by that emitter. Measure the
actual bundle delta and JIT-off dispatch cost before claiming a gain.

### Separate cold and warm measurements

One five-run invocation of [the runner](../../engine/bench/vex/runner.lua#L20)
gave these medians for direct bytecode. The timer includes trace formation
after a JIT flush. Heap growth is sampled separately with GC stopped.

| Workload             |   µs/op |   KiB/op | NYI aborts across runs |
| -------------------- | ------: | -------: | ---------------------: |
| Load and initialize  | 763.083 | 1945.115 |                     17 |
| Status line          |   0.641 |    0.348 |                      0 |
| Project 50-row popup |  50.435 |   44.933 |                    354 |
| Append to 5,000 rows |  51.822 |  200.457 |                      9 |

For each candidate, run identical inputs with JIT off, cold JIT and a
separately warmed JIT. Collect trace locations in a separate profiling run.
Check popup output and final appended rows. Compare time, heap growth,
bundle size and peak frame slots. Investigate append allocations by varying
history size with a fixed viewport. Attribute aborts to source locations
before changing the emitter. These are baseline observations only.

## Host manifests and viewport painting

The same command on ea34f9f (manifest) and the viewport implementation gave
the following median / p95 times in microseconds. The bytecode bundle grew
from 37,216 to 39,185 bytes. Both runs reported zero nested runtime loads.

| Scenario                     |            Before |             After |
| ---------------------------- | ----------------: | ----------------: |
| Bytecode load and initialize |     24.04 / 42.21 |     24.13 / 69.46 |
| Bytecode statusline          |      9.72 / 10.53 |      9.29 / 10.46 |
| Bytecode popup               |   127.25 / 130.81 |   132.81 / 134.73 |
| Bytecode append              | 4453.78 / 4481.47 | 1580.27 / 1601.71 |
| Lua append                   | 4554.50 / 4624.05 | 1726.71 / 1743.46 |
| Bytecode simple action       |     0.426 / 0.468 |     0.395 / 0.403 |
| Bytecode fallible action     |     0.434 / 0.446 |     0.414 / 0.432 |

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

| Workload        |                µs | KiB per operation | NYI |
| --------------- | ----------------: | ----------------: | --: |
| Statusline      |      9.74 / 10.20 |              9.87 | 221 |
| Popup           |   123.54 / 127.61 |            217.63 | 246 |
| Append          | 1585.42 / 1604.59 |           3701.94 | 118 |
| Simple update   |     0.178 / 0.189 |             0.000 |  86 |
| Fallible update |     0.332 / 0.385 |             0.219 |  79 |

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

| Scenario                              |     Bytecode µs |          Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| ------------------------------------- | --------------: | --------------: | -----------: | -------------------: |
| Load and initialize                   |  84.83 / 122.13 | 764.42 / 837.33 |       107.72 |                0 / 2 |
| 500 statusline projections            |     2.78 / 2.88 |     2.84 / 3.02 |         3.72 |              69 / 56 |
| 500 projections of 50 diagnostics     |   67.80 / 68.12 |   69.99 / 70.44 |       104.37 |            266 / 265 |
| 100 appends after 5,000 rows          | 415.11 / 417.77 | 421.07 / 423.31 |       926.95 |              68 / 40 |
| 10,000 simple actions                 |   0.173 / 0.185 |   0.106 / 0.106 |        0.000 |              98 / 21 |
| 10,000 fallible actions, success path |   0.367 / 0.376 |   0.375 / 0.386 |        0.219 |              82 / 75 |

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

| Scenario                              |         Bytecode µs |          Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| ------------------------------------- | ------------------: | --------------: | -----------: | -------------------: |
| Load and initialize                   |      85.33 / 127.96 | 804.33 / 883.21 |       114.06 |                0 / 0 |
| 500 statusline projections            |   **0.523 / 1.873** |   0.809 / 1.693 |    **0.366** |            **0 / 0** |
| 500 projections of 50 diagnostics     |   **42.93 / 44.42** |   43.13 / 46.64 |    **49.56** |            247 / 265 |
| 100 appends after 5,000 rows          | **111.98 / 113.77** | 115.61 / 118.31 |   **321.42** |            **9 / 5** |
| 10,000 simple actions                 |   **0.107 / 0.112** |   0.108 / 0.110 |        0.036 |              23 / 30 |
| 10,000 fallible actions, success path |   **0.321 / 0.373** |   0.374 / 0.395 |        0.219 |              74 / 88 |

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

| Scenario                              |        Bytecode µs |          Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| ------------------------------------- | -----------------: | --------------: | -----------: | -------------------: |
| Load and initialize                   |     98.00 / 152.79 | 814.04 / 870.54 |       117.69 |                0 / 1 |
| 500 statusline projections            |  **0.596 / 1.615** |   0.528 / 1.683 |    **0.365** |            **0 / 0** |
| 500 projections of 50 diagnostics     |  **32.46 / 33.23** |   41.36 / 41.94 |    **44.92** |            225 / 214 |
| 100 appends after 5,000 rows          | **98.36 / 102.06** | 102.97 / 106.99 |   **200.68** |          **10 / 11** |
| 10,000 simple actions                 |  **0.107 / 0.110** |   0.106 / 0.109 |        0.038 |              29 / 29 |
| 10,000 fallible actions, success path |  **0.369 / 0.393** |   0.368 / 0.378 |        0.219 |              83 / 97 |

Cumulative wins vs. `b64c77e` baseline:

- **5,000-row streaming append:** `4,172.7 → 98.36 µs` (**42.4× faster**), heap `4,324 → 200.7 KiB` (**-95.4% / 21.5× less memory**).
- **50-row diagnostics popup:** `117.9 → 32.46 µs` (**3.6× faster**, **27% faster than Lua**), heap `212.1 → 44.9 KiB` (**-78.8%**).
- **Statusline projection:** `8.67 → 0.596 µs` (**14.5× faster**), **0 aborts / 0 NYI**.

## Milestone 4: Self-Hosted Vex Runtime (`views.ljproto` & `host.ljproto` Deleted)

After deleting `nvim_bridge`, `writeHost`/`host.ljproto`, and `writeViews`/`views.ljproto`
(gutting `runtime.zig` to `658` total LOC / `338` embedded Lua lines) and self-hosting the
view/buffer/host runtime in `editor/hosts/nvim/{api,buffer,window,pane,host,view}.vex` with
portable `editor/std/{layout,host,primitives}.vex`, `cd engine && zig build bench` across
the full 54-module `editor/` bundle (`401,560` B bytecode vs. `1,592,781` B Lua source,
`0` nested loads, `0` nested source bytes) measured:

| Scenario                                  |         Bytecode µs |              Lua µs | Bytecode KiB | NYI (Bytecode / Lua) |
| ----------------------------------------- | ------------------: | ------------------: | -----------: | -------------------: |
| Load and initialize (54-module `editor/`) | **409.33 / 603.29** | 9,176.58 / 9,198.67 |     1,018.37 |              15 / 28 |
| 500 statusline projections                |   **0.658 / 1.649** |       1.729 / 1.784 |    **0.348** |            **0 / 0** |
| 500 projections of 50 diagnostics         |   **44.14 / 45.14** |       51.56 / 53.40 |    **44.94** |            366 / 337 |
| 100 appends after 5,000 rows              |   **41.45 / 44.73** |       49.40 / 57.24 |   **200.46** |              15 / 14 |
| 10,000 simple actions                     |   **0.108 / 0.129** |       0.107 / 0.130 |        0.038 |              28 / 29 |
| 10,000 fallible actions, success path     |   **0.315 / 0.332** |       0.294 / 0.331 |        0.219 |              87 / 78 |

Highlights vs. prior Lua-in-Zig runtime:

- **5,000-row streaming append:** `98.36 → 41.45 µs` (**2.37× faster** than the old Lua `views.ljproto`, **100.7× faster** than the `b64c77e` baseline) via typed `RenderPlan` + O(1) `rawget`/`rawset` prefix/suffix diffing with zero `BC_LEN` probes.
- **Full 54-module cold load+init:** **`0.41 ms`** (`22.4×` faster than `--emit nvim`'s `9.18 ms`, under the `<= 0.5 ms` gate).
- **Statusline projection:** **`0.658 µs`**, **0 aborts / 0 NYI** (`2.6×` faster than `--emit nvim`).
- **Neovim startup (`make bench-startup`, 20 runs):** `headless 61.87 ms` median, `tui 213.81 ms` median.

## Direct comparison branches — 2026-12-31

Three invocations per compiler, five runs per scenario in each invocation.
The direct bytecode bundle shrank from 894,914 to 832,163 bytes (7.0%).
A separate instruction census using the same editor sources found 130,665
instructions before and 118,175 after. Compare-then-test sequences dropped
from 2,915 to 417. The difference is exactly five instructions per removed
sequence. The 62,751-byte bundle saving includes metadata.

Median of the three scenario medians in microseconds, before and after:
load 922.625 → 822.625, popup50 50.791 → 49.978 and append5000 51.884 →
53.413. Compile medians were 1,227.99 and 1,220.27 ms. Timings varied across
runs. The repeatable result is smaller bytecode. No general speedup established.
