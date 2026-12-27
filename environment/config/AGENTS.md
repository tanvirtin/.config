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
- Start named Lua functions and methods with an action such as `find_image_output`
  or `build_request`. Predicates such as `is_ready` and metamethods are fine.
  See `nvim/lua/architecture/support/rules.lua` for accepted names.
- Define helpers before their callers. Put private helpers on the owning class
  (`Class:_name`) or module (`store._get_dir`). Keep related operations together.
- Run `make architecture` from `environment/config/nvim` after changing Lua structure.
  The directory budgets in `nvim/lua/architecture/support/budgets.lua` and the
  class helper baseline are shrink-only. Reduce them when fixing existing
  violations. Never trade a removed violation for a new one.

## Reading and refining Neovim code

- Apply the `tin-engineering` readability guidance while writing new code and
  during refinement. Trace a keymap, command or event to the decision owner
  and its visible result. Check what happens on failure or cancellation.
- Keep public commands searchable. Follow forwarding calls through to the
  decision before simplifying them. Preserve lazy loading, registration timing
  and the public API.
- Group specs by observable behavior. Read their names as a description of
  the feature. Keep distinct coverage for failure, recovery and teardown.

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
