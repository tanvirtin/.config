# Vex bytecode backend and runtime

## Linking model

The `ljbc` backend emits one little-endian LuaJIT 2.1 FR2 bytecode dump. Neovim
loads the artifact once; execution never compiles source or loads an inner
bytecode string. Pure modules need no runtime prototypes. Runtime users share the
minimal `core` prototype tree (`extern` boundary checks and store cells). View
and `editor.*` users link the self-hosted Vex view runtime
(`editor/hosts/nvim/buffer.vex` and `editor/hosts/nvim/view.vex`), compiled
through the Vex compiler with zero embedded Lua source.

Both backends walk the same extern metadata, including return schemas and FFI
declarations. The bytecode backend constructs tables with explicit instructions.
Vex-generated functions, including the self-hosted view runtime, retain `.vex`
line tables.

## Updating the minimal core kernel

Keep `core.ljproto` in sync with `engine/src/lang/vex/backend/runtime.zig`. Normal
compiler builds do not require a LuaJIT executable. After changing `writeCore`,
run from `engine/` with LuaJIT 2.1 FR2 on `PATH`:

```sh
zig run src/lang/vex/regen_runtime.zig
zig build test-vex
zig build
```

The generator invokes LuaJIT on the minimal core kernel only. It uses
deterministic stripped dumps and checks header and root upvalue size. The file
contains an eight-byte little-endian source fingerprint and child-first prototype
records. Each record carries a zero debug length for compatibility with the
surrounding debug-enabled Vex dump. The file is a linker input, not a standalone
LuaJIT chunk; the fingerprint detects stale source in compiler tests.

Opcode and frame conventions must match the target VM. The host suite disables
nested compilation for standalone and bundled initialization and exercises
repeated loading, extern bindings, state isolation, and cleanup.
