[
  (block)
  (struct_declaration)
  (enum_declaration)
  (extern_declaration)
  (store_declaration)
  (view_declaration)
  (match_expression)
  (svg_fragment)
  (svg_element)
  (svg_text_element)
  (list_literal)
  (struct_literal)
] @indent.begin

[
  "}"
  "]"
  ")"
  "</>"
  (svg_close_tag)
  (svg_text_close_tag)
] @indent.end

[
  "}"
  "]"
  ")"
  "</>"
  (svg_close_tag)
  (svg_text_close_tag)
] @indent.branch
