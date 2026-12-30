local ast = require('architecture.support.ast')
local imports = require('architecture.support.imports')
local functions = require('architecture.support.functions')
local identifiers = require('architecture.support.identifiers')

return {
  tree = ast.parse_tree,
  calls = imports.collect_calls,
  requires = imports.collect_requires,
  aliases = imports.collect_require_aliases,
  functions = functions.collect_methods,
  vim_accesses = identifiers.collect_vim_accesses,
  assigned_strings = identifiers.collect_assigned_strings,
  words = identifiers.collect_words,
}
