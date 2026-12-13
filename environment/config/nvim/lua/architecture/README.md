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

- `support/rules.lua` holds policy and references the exception lists.
- `support/check.lua` formats diagnostics and enforces exact allowlist counts.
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

Choose a module scope with `project.scan` or one of the project selectors.
Use a syntax extractor from `support/source.lua` and report each violation
through `check.modules`. Keep policy constants in `support/rules.lua`.

```lua
it('never aliases require or lazy', function()
  eq({}, check.modules(project.agent_ui(), function(module, report)
    for _, alias in ipairs(source.aliases(module.root, module.source)) do
      report(alias.line, 'local ... = ' .. alias.name)
    end
  end))
end)
```

`report(line, message, key)` adds the module path and line to a diagnostic.
The optional key defaults to the module path. Use a stable symbol or call edge
when an exception must apply to a particular site. For a new syntax shape, use
`source.walk` or add an extractor in `support/source.lua` with a small parser
fixture.

An optional third argument accepts `{ allow = rules.EXCEPTIONS, allowlist_name = 'EXCEPTIONS' }`.
Use `true` for one occurrence or a number for several. The runner reports both
excess occurrences and unused entries, including exceptions for deleted files.
This keeps the list shrink-only. Rules that compare modules to each other can
continue to use the cached project scan directly.
