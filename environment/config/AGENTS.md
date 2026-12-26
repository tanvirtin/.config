# Agent rules

## Code

- A Lua function may return nothing, one result, or `result, err`. The second
  value must be an error or `nil`. Return `nil, err` on failure, or `false, err`
  for boolean operations. Success may omit the trailing `nil`.
- Group multiple outputs in one table with descriptive fields, such as
  `return { names = names, metadata = metadata }`. Keep warnings, pagination
  cursors and other successful outputs in that table.
- Normalize multi-value library calls at the boundary. In Lua a final call can
  expand into several values. For example, use `return (text:gsub(pattern, replacement))`
  when only the text is needed. Preserve signatures required by external APIs
  at their boundary, including test doubles for those APIs.
- Check the return contract with `make architecture` in `environment/config/nvim`.

- Do not add explanatory comments. Code has to be self-explanatory. The
  architecture suite rejects prose comments; only Lua annotations (`---@`) and
  tool directives (`-- luacheck:`, `-- stylua:`) are allowed.
- Name every named function and method as an action: start with a verb such as
  `get`, `find`, `build`, or `validate` (`_find_image_output`, not `_image`).
  Predicates (`is_ready`, `has_`) and metamethods are fine. The architecture
  suite enforces this; `FUNCTION_NAME_EXCEPTIONS` is a shrink-only baseline, so
  never add entries to it. Rename the function instead.
- No free-standing helpers at module scope. In a class, a helper is a private
  method (`Class:_name`). In a utility module, it is a private function on the
  module table (`store._get_dir`). `MODULE_HELPERS` and `CLASS_HELPERS` are
  shrink-only baselines, so never add entries to them.

- Start names of Lua functions and methods with an action, such as `find_image_output`,
  `build_request`, or `is_ready`. Check the accepted actions in
  `nvim/lua/architecture/support/rules.lua`.
- Run `make architecture` from `environment/config/nvim` after changing Lua structure.
  When renaming a grandfathered function, remove its entry from the naming allowlist
  in the same change. Keep that list shrink-only.

## Harness structure

- Use one term for each concept across modules, types, fields, events, and tests.
  Follow the existing naming and structure for equivalent responsibilities.
  Translate protocol-specific terminology at the boundary.
- Make entry points read in execution order. Give each function one clear
  responsibility. When a function mixes distinct steps such as setup, execution,
  and completion, extract those steps into private methods named for what they do.
- Keep related state and behavior with the module or class that owns them.
  Reuse that implementation when multiple paths perform the same work. Extract a
  class when it owns a distinct lifecycle, and keep simple operations inline.
- Preserve caller-visible behavior during structural refactors. Run the harness
  tests, including the agent scenario specs, in addition to the architecture suite.

## Commits and pull requests

- Never add an AI agent as an author or co-author. No `Co-Authored-By:` trailers
  for Claude or any other assistant, and no "Generated with" footers, in commit
  messages or pull request descriptions. Commits are authored by the user alone.
- Before every push, check every commit being pushed, not only the new ones,
  for such trailers or footers, and remove them first.
