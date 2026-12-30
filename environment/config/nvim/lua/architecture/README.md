# Lua architecture checks

Run `make architecture` for a focused check of the remaining Lua modules.
The full editor suite includes these tests.

The checks cover dependency cycles and direction, protocol boundaries,
module registration, feature and transcript contracts, and Lua return values.
They use Neovim’s bundled Tree-sitter parser. They apply only to Lua sources.
Run `make vex-test` for Vex coverage.
