local ast = require('architecture.support.ast')
local imports = require('architecture.support.imports')
local functions = require('architecture.support.functions')
local identifiers = require('architecture.support.identifiers')

return {
  first = ast.get_first,
  child = ast.find_child,
  text = ast.get_text,
  tree = ast.parse_tree,
  walk = ast.walk_nodes,
  line = ast.get_line,
  inside = ast.is_inside,
  top_returns = ast.find_top_returns,
  find_returned_name = ast.find_returned_name,
  calls = imports.collect_calls,
  strings = imports.collect_string_arguments,
  first_argument = imports.get_first_argument,
  requires = imports.collect_requires,
  aliases = imports.collect_require_aliases,
  require_declarations = imports.collect_require_declarations,
  class_calls = functions.collect_class_calls,
  defines_class = functions.has_class_definition,
  extended_classes = functions.collect_extended_classes,
  returns_class = functions.is_class_return,
  functions = functions.collect_methods,
  local_functions = functions.collect_local_functions,
  module_local_functions = functions.collect_module_local_functions,
  find_unowned_module_functions = functions.find_unowned_module_functions,
  find_nested_helpers = functions.find_nested_helpers,
  named_functions = functions.collect_named_functions,
  forward_calls = functions.collect_forward_calls,
  exported_names = functions.collect_exported_names,
  vim_accesses = identifiers.collect_vim_accesses,
  private_accesses = identifiers.collect_private_accesses,
  assigned_strings = identifiers.collect_assigned_strings,
  words = identifiers.collect_words,
}
