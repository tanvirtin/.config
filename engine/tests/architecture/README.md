# Zig architecture validation

Static AST checks about the shape and idioms of `engine/`, kept separate from
behavior tests so they can run on their own:

```sh
zig build architecture
```

`zig build test` runs them too, so CI guards every rule across all platforms.

## How code is read

Rules inspect Zig's bundled `std.zig.Ast` parse tree directly — never regexes
or line matching. Comments cannot satisfy or violate a rule, and formatting
is verified directly via `std.zig.Ast.renderAlloc`.

- `project.zig` discovers `.zig` files under `src/` and `tests/`, parses each
  once with `std.zig.Ast`, and exposes AST helpers.
- `check.zig` formats sorted `path:line: message` diagnostics and enforces
  exact shrink-only allowlists (reporting both excess findings and stale
  allowlist entries).
- `rules.zig` defines every rule as an independent `test "architecture: ..."`
  block.
