# Linking the Vex host runtime

The `ljbc` backend emits one LuaJIT 2.1 little-endian FR2 dump. Neovim
loads the artifact once. Execution does not compile source or load an inner
bytecode string. Pure modules need no runtime prototypes. Runtime users
share the minimal `core` prototype tree (`extern` boundary checks and store
cells). View and `editor.*` users link the self-hosted Vex view runtime
(`editor/hosts/nvim/buffer.vex` + `editor/hosts/nvim/view.vex`), compiled straight
through the Vex compiler with zero embedded Lua source.

Both backends walk the same extern metadata, including return schemas and
FFI declarations. The bytecode backend constructs tables with instructions.

## Updating the minimal core kernel

Keep `core.ljproto` in sync with `runtime.zig`. Ordinary compiler builds
require no LuaJIT executable. After modifying `writeCore`, run these
commands from `engine/` with LuaJIT 2.1 FR2 on PATH:

```sh
zig run src/lang/vex/regen_runtime.zig
zig build test-vex
zig build
```

The generator invokes LuaJIT on the minimal core kernel only. It uses
deterministic stripped dumps and checks the header and root upvalue count.
The file contains an eight-byte little-endian source fingerprint and the
child-first prototype records. Each record carries a zero debug length
for compatibility with the surrounding debug-enabled Vex dump. The file is a
linker input, not a standalone LuaJIT chunk. The fingerprint detects stale
source in compiler tests.

Opcode and frame conventions must match the target VM. Vex-generated
functions — including the self-hosted view runtime — retain their `.vex`
line tables. The host suite disables nested compilation for both standalone
and bundled initialization and exercises repeated loading, extern bindings,
state isolation and cleanup.
