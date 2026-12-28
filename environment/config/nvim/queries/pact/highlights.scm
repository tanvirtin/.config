; Comments
(comment) @comment

; Keywords
[
  "use"
  "from"
] @keyword.import

[
  "export"
  "component"
  "view"
  "statusline"
  "popup"
  "model"
  "port"
  "state"
  "derive"
  "timer"
  "in"
  "out"
] @keyword

[
  "when"
  "let"
  "if"
  "then"
  "else"
] @keyword.conditional

[
  "for"
  "key"
] @keyword.repeat

[
  "and"
  "or"
  "not"
] @keyword.operator

; Declarations & types
(model_declaration
  name: (type_identifier) @type.definition)

(port_declaration
  name: (type_identifier) @type.definition)

(component_declaration
  name: (type_identifier) @function)

(host_declaration
  name: (type_identifier) @function)

(host_option
  name: (field_name) @property)

(type_identifier) @type
(generic_type
  name: (type_identifier) @type.builtin)

(import_name) @type

; Fields, parameters, and reactive state
(model_field
  name: (field_name) @property)

(port_source
  name: (field_name) @property)

(port_intent
  name: (field_name) @function.method)

(parameter
  name: (field_name) @variable.parameter)

(state_declaration
  name: (identifier) @variable)

(derive_declaration
  name: (identifier) @variable)

(timer_declaration
  name: (identifier) @function.method
  mode: _ @keyword)

(for_statement
  item: (identifier) @variable)

(when_statement
  binding: (identifier) @variable)

(member_expression
  property: (field_name) @property)

(call_expression
  function: (identifier) @function.call)

(call_expression
  function: (member_expression
    property: (field_name) @function.method.call))

(record_field
  name: (field_name) @property)

; SVG & Pact tags
(svg_tag) @tag
(component_tag) @type

(attribute
  name: (attribute_name) @tag.attribute)

(event_attribute
  "on:" @keyword.directive
  event: (attribute_name) @function.method)

(element_text) @string.special

; Literals
(string) @string
(number) @number
(boolean) @boolean
(none_literal) @constant.builtin

; Operators & punctuation
[
  "="
  "=="
  "!="
  "<"
  "<="
  ">"
  ">="
  "+"
  "-"
  "*"
  "/"
  "%"
  "&&"
  "||"
  "!"
  "?"
  "|"
] @operator

[
  "<"
  ">"
  "</"
  "/>"
] @tag.delimiter

[
  "("
  ")"
  "{"
  "}"
  "["
  "]"
] @punctuation.bracket

[
  ","
  ":"
  "."
  ";"
] @punctuation.delimiter
