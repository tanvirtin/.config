# Architecture validation

Static checks about the shape of the config, kept separate from the behaviour
specs so they can run on their own:

```sh
make architecture
```

`make test` picks them up too (every `_spec.lua` under `lua/`), so CI guards
them; `make architecture` is the focused loop while changing structure.

## The code is the source of truth

This README deliberately does not list rules, patterns, or exceptions. Each
`_spec.lua` in this directory is one group, and its `describe`/`it` names plus
its failure messages are the rule text.

- `support/rules.lua` holds policy and every exception as data.
- `support/source.lua` turns Lua source into the questions rules ask.
- `support/project.lua` discovers modules and caches one parse per module.

## How code is read

Rules work from a treesitter parse, never from line matching. A rule is about
syntax rather than text: a `require` is a call expression, a Neovim reach is an
index expression, a class is an extension call. Comments cannot satisfy or
violate a rule, and a string is only inspected where the rule is explicitly
about string values.

The parser is bundled with Neovim, so checks stay synchronous and need no LSP
process, network, or extra tooling.

## Writing a rule

1. Put the policy in `support/rules.lua`; keep literals out of the specs.
2. Ask a question through `support/source.lua`; add a helper there if the same
   shape is needed twice.
3. Report `path:line` and what was expected, so the failure is the fix.
4. If existing code must be grandfathered, give it a budget in `rules.lua` and
   add a tight check in the same spec that fails when the budget is no longer
   used. A cleanup then removes the code and its entry together.

## Allowlists

Every allowlist is shrink-only: the paired tight check makes a stale entry a
failure, so the suite cannot quietly accumulate permission for code that no
longer exists.

Adding a rule means adding a check, not updating this file.
