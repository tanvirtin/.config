; Comments
(comment) @comment

; Keywords
[
  "use"
  "as"
] @keyword.import

[
  "export"
  "extern"
  "checked"
  "opaque"
  "event"
  "store"
  "struct"
  "enum"
  "function"
  "test"
  "async"
  "await"
  "on_cancel"
  "invariant"
  "view"
  "statusline"
  "popup"
  "panel"
  "const"
  "let"
  "state"
  "derive"
  "on"
  "timer"
  "defer"
  "try"
  "in"
] @keyword

(try_catch_expression "catch" @keyword)

[
  "if"
  "else"
  "match"
  "when"
] @keyword.conditional

[
  "for"
  "while"
  "key"
  "break"
  "continue"
] @keyword.repeat

[
  "return"
] @keyword.return

[
  "and"
  "or"
  "not"
] @keyword.operator

; Literals
(boolean) @boolean
(none) @constant.builtin
(number) @number
(string) @string

; Types & declarations
(struct_declaration
  name: (type_identifier) @type.definition)

(enum_declaration
  name: (type_identifier) @type.definition)

(store_declaration
  name: (type_identifier) @type.definition)

(view_declaration
  name: (type_identifier) @function)

(fn_declaration
  name: (identifier) @function)

(async_action_declaration
  mode: _ @keyword.modifier
  name: (identifier) @function)

(const_identifier) @constant
(type_identifier) @type

; SVG tags & attributes
(svg_open) @tag
(svg_text_open) @tag
(svg_tag) @tag
(svg_text_tag) @tag
(component_open) @type
(component_tag) @type

(svg_attribute
  name: (attribute_name) @tag.attribute)

(svg_event_attribute
  "on:" @keyword.directive
  event: (attribute_name) @function.method)

(svg_text) @string.special

; Operators & punctuation
[
  "->"
  "=>"
  "??"
  ".."
  "..="
  "=="
  "!="
  "<="
  ">="
  "+="
  "-="
  "*="
  "/="
  "+"
  "-"
  "*"
  "/"
  "%"
  "!"
  "="
] @operator

[
  "("
  ")"
  "{"
  "}"
  "["
  "]"
  "<"
  ">"
  "/>"
  "</"
] @punctuation.bracket

[
  ","
  "."
  ":"
  ";"
  "?"
] @punctuation.delimiter
