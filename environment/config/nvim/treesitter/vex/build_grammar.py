#!/usr/bin/env python3
import json
from pathlib import Path


def sym(name):
    return {"type": "SYMBOL", "name": name}


def str_tok(val):
    return {"type": "STRING", "value": val}


def pat(regex):
    return {"type": "PATTERN", "value": regex}


def seq(*members):
    return {"type": "SEQ", "members": list(members)}


def choice(*members):
    return {"type": "CHOICE", "members": list(members)}


def repeat(content):
    return {"type": "REPEAT", "content": content}


def optional(content):
    return {"type": "CHOICE", "members": [content, {"type": "BLANK"}]}


def field(name, content):
    return {"type": "FIELD", "name": name, "content": content}


def prec(value, content):
    return {"type": "PREC", "value": value, "content": content}


def prec_left(value, content):
    return {"type": "PREC_LEFT", "value": value, "content": content}


def prec_right(value, content):
    return {"type": "PREC_RIGHT", "value": value, "content": content}


def token(content):
    return {"type": "TOKEN", "content": content}


def sep_by(rule, sep):
    return optional(sep_by1(rule, sep))


def sep_by1(rule, sep):
    return seq(rule, repeat(seq(sep, rule)), optional(sep))


grammar = {
    "name": "vex",
    "word": "identifier",
    "extras": [pat(r"\s"), sym("comment")],
    "rules": {
        "source_file": repeat(sym("_item")),
        "comment": token(seq(str_tok("//"), pat(r"[^\n]*"))),
        "_item": choice(
            sym("use_declaration"),
            sym("const_declaration"),
            sym("struct_declaration"),
            sym("enum_declaration"),
            sym("fn_declaration"),
            sym("extern_declaration"),
            sym("store_declaration"),
            sym("view_declaration"),
            sym("test_declaration"),
        ),
        "use_declaration": seq(
            str_tok("use"),
            field("path", sym("module_path")),
            optional(choice(
                seq(str_tok("{"), sep_by1(seq(sym("identifier"), optional(seq(str_tok("as"), sym("identifier")))), str_tok(",")), str_tok("}")),
                seq(str_tok("as"), sym("identifier")),
            )),
        ),
        "module_path": token(pat(r"(\./|(\.\./)+)?[A-Za-z_][A-Za-z0-9_/-]*(\.vex)?")),
        "test_declaration": seq(
            optional(str_tok("async")),
            str_tok("test"),
            field("name", sym("string")),
            sym("block"),
        ),
        "const_declaration": seq(
            optional(str_tok("export")),
            str_tok("const"),
            field("name", choice(sym("identifier"), sym("const_identifier"))),
            optional(seq(str_tok(":"), sym("_type"))),
            str_tok("="),
            sym("_expression"),
        ),
        "struct_declaration": seq(
            optional(str_tok("export")),
            str_tok("struct"),
            field("name", sym("type_identifier")),
            str_tok("{"),
            repeat(sym("struct_field")),
            str_tok("}"),
        ),
        "struct_field": seq(
            field("name", sym("identifier")),
            str_tok(":"),
            sym("_type"),
            optional(seq(str_tok("="), sym("_expression"))),
            optional(str_tok(",")),
        ),
        "enum_declaration": seq(
            optional(str_tok("export")),
            str_tok("enum"),
            field("name", sym("type_identifier")),
            optional(seq(str_tok(":"), sym("type_identifier"))),
            str_tok("{"),
            sep_by(sym("enum_variant"), str_tok(",")),
            str_tok("}"),
        ),
        "enum_variant": seq(
            field("name", sym("identifier")),
            optional(choice(
                seq(str_tok("("), sep_by(sym("parameter"), str_tok(",")), str_tok(")")),
                seq(str_tok("="), sym("_expression")),
            )),
        ),
        "fn_declaration": seq(
            optional(str_tok("export")),
            optional(str_tok("async")),
            str_tok("function"),
            choice(
                seq(sym("type_identifier"), str_tok("."), field("name", sym("identifier"))),
                field("name", choice(sym("identifier"), sym("type_identifier"))),
            ),
            str_tok("("),
            sep_by(sym("parameter"), str_tok(",")),
            str_tok(")"),
            optional(sym("return_type")),
            sym("block"),
        ),
        "parameter": seq(
            field("name", sym("identifier")),
            str_tok(":"),
            sym("_type"),
            optional(seq(str_tok("="), sym("_expression"))),
        ),
        "return_type": prec_right(1, seq(
            str_tok("->"),
            sym("_type"),
            optional(seq(str_tok(","), sym("_type"))),
        )),
        "extern_declaration": seq(
            optional(str_tok("export")),
            str_tok("extern"),
            optional(str_tok("checked")),
            sym("string"),
            optional(sym("string")),
            str_tok("{"),
            repeat(sym("_extern_member")),
            str_tok("}"),
        ),
        "_extern_member": choice(
            seq(str_tok("opaque"), sym("type_identifier")),
            seq(
                optional(str_tok("async")),
                str_tok("function"),
                choice(
                    seq(sym("type_identifier"), str_tok("."), sym("identifier")),
                    choice(sym("identifier"), sym("type_identifier")),
                ),
                optional(sym("string")),
                str_tok("("),
                sep_by(sym("parameter"), str_tok(",")),
                str_tok(")"),
                optional(sym("return_type")),
                optional(seq(str_tok("="), sym("string"))),
            ),
            seq(
                str_tok("event"),
                sym("identifier"),
                str_tok("("),
                sep_by(sym("parameter"), str_tok(",")),
                str_tok(")"),
                str_tok("="),
                sym("identifier"),
                str_tok("("),
                sep_by(sym("_expression"), str_tok(",")),
                str_tok(")"),
            ),
        ),
        "store_declaration": seq(
            optional(str_tok("export")),
            str_tok("store"),
            field("name", sym("type_identifier")),
            optional(seq(str_tok("("), sym("parameter"), str_tok(")"))),
            str_tok("{"),
            repeat(choice(
                sym("state_declaration"),
                sym("derive_declaration"),
                sym("async_derive_declaration"),
                sym("async_action_declaration"),
                sym("on_declaration"),
                seq(str_tok("invariant"), sym("string"), str_tok("{"), sym("_expression"), str_tok("}")),
                sym("fn_declaration"),
            )),
            str_tok("}"),
        ),
        "state_declaration": seq(
            str_tok("state"),
            field("name", sym("identifier")),
            str_tok(":"),
            sym("_type"),
            str_tok("="),
            sym("_expression"),
        ),
        "derive_declaration": seq(
            str_tok("derive"),
            field("name", sym("identifier")),
            optional(seq(str_tok(":"), sym("_type"))),
            str_tok("="),
            sym("_expression"),
        ),
        "async_action_declaration": seq(
            str_tok("async"),
            str_tok("("),
            field("mode", choice(str_tok("drop"), str_tok("queue"), str_tok("latest"))),
            str_tok(")"),
            str_tok("function"),
            field("name", sym("identifier")),
            str_tok("("),
            sep_by(sym("parameter"), str_tok(",")),
            str_tok(")"),
            optional(sym("return_type")),
            sym("block"),
        ),
        "async_derive_declaration": seq(
            str_tok("async"),
            str_tok("derive"),
            field("name", sym("identifier")),
            str_tok("("),
            field("parameter", sym("identifier")),
            str_tok(":"),
            field("source", sym("identifier")),
            repeat(seq(str_tok(","), sym("identifier"), str_tok(":"), choice(sym("number"), sym("boolean")))),
            optional(str_tok(",")),
            str_tok(")"),
            str_tok("->"),
            sym("_type"),
            sym("block"),
        ),
        "on_declaration": seq(
            str_tok("on"),
            sep_by1(seq(sym("identifier"), optional(seq(str_tok("."), sym("identifier")))), str_tok(",")),
            sym("block"),
        ),
        "timer_declaration": seq(
            str_tok("timer"),
            sym("identifier"),
            sym("identifier"),
            sym("_expression"),
            optional(seq(str_tok("when"), sym("_expression"))),
            sym("block"),
        ),
        "view_declaration": seq(
            optional(str_tok("export")),
            choice(str_tok("view"), str_tok("statusline"), str_tok("popup"), str_tok("panel")),
            field("name", sym("type_identifier")),
            optional(seq(str_tok("("), sep_by(choice(sym("parameter"), sym("host_option")), str_tok(",")), str_tok(")"))),
            str_tok("{"),
            repeat(choice(
                sym("state_declaration"),
                sym("derive_declaration"),
                sym("timer_declaration"),
                sym("const_declaration"),
                sym("fn_declaration"),
            )),
            sym("_svg_node"),
            str_tok("}"),
        ),
        "host_option": seq(
            choice(sym("identifier"), str_tok("key")),
            str_tok(":"),
            sym("_expression"),
        ),
        "fn_type_return": seq(
            str_tok("->"),
            sym("_type"),
            optional(seq(str_tok(","), sym("_type"))),
        ),
        "_type": prec_right(1, seq(
            choice(
                seq(
                    sym("type_identifier"),
                    optional(seq(str_tok("<"), sep_by1(sym("_type"), str_tok(",")), str_tok(">"))),
                ),
                seq(str_tok("function"), str_tok("("), sep_by(sym("_type"), str_tok(",")), str_tok(")"), optional(sym("fn_type_return"))),
            ),
            optional(str_tok("?")),
        )),
        "block": seq(str_tok("{"), repeat(sym("_statement")), str_tok("}")),
        "_statement": choice(
            sym("binding_statement"),
            sym("defer_statement"),
            sym("return_statement"),
            str_tok("break"),
            str_tok("continue"),
            sym("while_statement"),
            sym("for_statement"),
            sym("assign_statement"),
            sym("_expression"),
            str_tok(";"),
        ),
        "binding_statement": seq(
            choice(str_tok("const"), str_tok("let")),
            sym("identifier"),
            optional(seq(str_tok(":"), sym("_type"))),
            optional(seq(str_tok(","), sym("identifier"))),
            str_tok("="),
            sym("_expression"),
        ),
        "assign_statement": prec_right(1, seq(
            sym("_expression"),
            choice(str_tok("="), str_tok("+="), str_tok("-="), str_tok("*="), str_tok("/=")),
            sym("_expression"),
        )),
        "defer_statement": prec_right(1, seq(str_tok("defer"), choice(sym("_statement"), seq(str_tok("on_cancel"), sym("block"))))),
        "return_statement": prec_right(1, seq(
            str_tok("return"),
            optional(seq(sym("_expression"), optional(seq(str_tok(","), sym("_expression"))))),
        )),
        "while_statement": seq(str_tok("while"), sym("_expression"), sym("block")),
        "for_statement": seq(
            str_tok("for"),
            sym("identifier"),
            optional(seq(str_tok(","), sym("identifier"))),
            str_tok("in"),
            sym("_expression"),
            optional(seq(str_tok("key"), sym("_expression"))),
            sym("block"),
        ),
        "_expression": choice(
            sym("number"),
            sym("string"),
            sym("boolean"),
            sym("none"),
            sym("identifier"),
            sym("const_identifier"),
            sym("type_identifier"),
            sym("enum_shorthand"),
            sym("list_literal"),
            sym("struct_literal"),
            sym("block"),
            sym("if_expression"),
            sym("match_expression"),
            sym("closure_expression"),
            sym("try_catch_expression"),
            sym("unary_expression"),
            sym("binary_expression"),
            sym("call_expression"),
            sym("member_expression"),
            sym("index_expression"),
            sym("paren_expression"),
            sym("_svg_node"),
        ),
        "paren_expression": seq(str_tok("("), sym("_expression"), str_tok(")")),
        "enum_shorthand": prec(11, seq(
            str_tok("."),
            sym("identifier"),
            optional(seq(str_tok("("), sep_by(sym("_call_arg"), str_tok(",")), str_tok(")"))),
        )),
        "list_literal": seq(str_tok("["), sep_by(sym("_expression"), str_tok(",")), str_tok("]")),
        "struct_literal": prec(2, seq(
            sym("type_identifier"),
            str_tok("{"),
            sep_by(choice(
                seq(sym("identifier"), optional(seq(str_tok(":"), sym("_expression")))),
                seq(choice(sym("string"), sym("number")), str_tok(":"), sym("_expression")),
            ), str_tok(",")),
            str_tok("}"),
        )),
        "if_expression": prec_right(1, seq(
            str_tok("if"),
            choice(
                seq(str_tok("let"), sym("identifier"), str_tok("="), sym("_expression")),
                sym("_expression"),
            ),
            sym("block"),
            optional(seq(str_tok("else"), choice(sym("if_expression"), sym("block")))),
        )),
        "match_expression": seq(
            str_tok("match"),
            sym("_expression"),
            str_tok("{"),
            repeat(sym("match_arm")),
            str_tok("}"),
        ),
        "match_arm": seq(
            sym("_pattern"),
            str_tok("=>"),
            sym("_expression"),
            optional(str_tok(",")),
        ),
        "_pattern": choice(
            sym("number"),
            sym("string"),
            sym("boolean"),
            sym("none"),
            sym("identifier"),
            seq(str_tok("."), sym("identifier"), optional(seq(str_tok("("), sep_by(sym("identifier"), str_tok(",")), str_tok(")")))),
            seq(sym("type_identifier"), str_tok("."), sym("identifier"), optional(seq(str_tok("("), sep_by(sym("identifier"), str_tok(",")), str_tok(")")))),
            seq(str_tok("some"), str_tok("("), sym("identifier"), str_tok(")")),
        ),
        "closure_expression": seq(
            str_tok("function"),
            str_tok("("),
            sep_by(sym("parameter"), str_tok(",")),
            str_tok(")"),
            optional(sym("return_type")),
            choice(sym("block"), seq(str_tok("=>"), sym("_expression"))),
        ),
        "try_catch_expression": prec_right(9, seq(
            str_tok("try"),
            sym("_expression"),
            str_tok("catch"),
            optional(sym("identifier")),
            sym("block"),
        )),
        "unary_expression": prec_right(9, seq(
            choice(str_tok("-"), str_tok("!"), str_tok("not"), str_tok("try"), str_tok("await")),
            sym("_expression"),
        )),
        "binary_expression": choice(
            prec_left(2, seq(sym("_expression"), str_tok("or"), sym("_expression"))),
            prec_left(3, seq(sym("_expression"), str_tok("and"), sym("_expression"))),
            prec_right(4, seq(sym("_expression"), str_tok("??"), sym("_expression"))),
            prec_left(5, seq(sym("_expression"), choice(str_tok("=="), str_tok("!=")), sym("_expression"))),
            prec_left(6, seq(sym("_expression"), choice(str_tok("<"), str_tok("<="), str_tok(">"), str_tok(">=")), sym("_expression"))),
            prec_left(7, seq(sym("_expression"), choice(str_tok(".."), str_tok("..=")), sym("_expression"))),
            prec_left(8, seq(sym("_expression"), choice(str_tok("+"), str_tok("-")), sym("_expression"))),
            prec_left(9, seq(sym("_expression"), choice(str_tok("*"), str_tok("/"), str_tok("%")), sym("_expression"))),
        ),
        "_call_arg": seq(optional(seq(sym("identifier"), str_tok(":"))), sym("_expression")),
        "call_expression": prec_left(10, seq(
            sym("_expression"),
            str_tok("("),
            sep_by(sym("_call_arg"), str_tok(",")),
            str_tok(")"),
        )),
        "member_expression": prec_left(10, seq(sym("_expression"), str_tok("."), sym("identifier"))),
        "index_expression": prec_left(10, seq(sym("_expression"), str_tok("["), sym("_expression"), str_tok("]"))),
        "_svg_node": choice(sym("svg_fragment"), sym("svg_self_closing"), sym("svg_text_element"), sym("svg_element")),
        "svg_fragment": seq(
            str_tok("<>"),
            repeat(choice(
                sym("_svg_node"),
                sym("svg_interpolation"),
                sym("if_expression"),
                sym("for_statement"),
                sym("match_expression"),
            )),
            str_tok("</>"),
        ),
        "svg_self_closing": seq(
            choice(sym("component_open"), sym("svg_text_open"), sym("svg_open")),
            repeat(sym("_svg_attr")),
            str_tok("/>"),
        ),
        "svg_text_element": seq(
            sym("svg_text_open_tag"),
            repeat(choice(
                sym("svg_fragment"),
                sym("svg_text_element"),
                sym("svg_self_closing"),
                sym("svg_element"),
                sym("svg_interpolation"),
                sym("if_expression"),
                sym("for_statement"),
                sym("match_expression"),
                sym("svg_text"),
            )),
            sym("svg_text_close_tag"),
        ),
        "svg_text_open_tag": seq(
            sym("svg_text_open"),
            repeat(sym("_svg_attr")),
            str_tok(">"),
        ),
        "svg_text_close_tag": seq(
            str_tok("</"),
            sym("svg_text_tag"),
            str_tok(">"),
        ),
        "svg_text_open": token(prec(2, seq(str_tok("<"), choice(str_tok("text"), str_tok("tspan"))))),
        "svg_text_tag": choice(str_tok("text"), str_tok("tspan")),
        "svg_element": seq(
            sym("svg_open_tag"),
            repeat(choice(
                sym("_svg_node"),
                sym("svg_interpolation"),
                sym("if_expression"),
                sym("for_statement"),
                sym("match_expression"),
            )),
            sym("svg_close_tag"),
        ),
        "svg_open_tag": seq(
            choice(sym("component_open"), sym("svg_open")),
            repeat(sym("_svg_attr")),
            str_tok(">"),
        ),
        "svg_close_tag": seq(
            str_tok("</"),
            choice(sym("component_tag"), sym("svg_tag")),
            str_tok(">"),
        ),
        "_svg_attr": choice(sym("svg_event_attribute"), sym("svg_attribute")),
        "svg_event_attribute": seq(
            str_tok("on:"),
            field("event", sym("attribute_name")),
            str_tok("="),
            sym("block"),
        ),
        "svg_attribute": seq(
            field("name", sym("attribute_name")),
            optional(seq(str_tok("="), choice(sym("string"), sym("svg_interpolation")))),
        ),
        "svg_interpolation": seq(str_tok("{"), sym("_expression"), str_tok("}")),
        "svg_open": token(prec(1, seq(str_tok("<"), pat(r"[a-z][A-Za-z0-9_-]*")))),
        "component_open": token(prec(1, seq(str_tok("<"), pat(r"[A-Z][A-Za-z0-9_]*")))),
        "svg_tag": token(pat(r"[a-z][A-Za-z0-9_-]*")),
        "component_tag": token(pat(r"[A-Z][A-Za-z0-9_]*")),
        "attribute_name": token(pat(r"[a-z][A-Za-z0-9_-]*")),
        "svg_text": prec(-1, pat(r"[^<>{}\s]+")),
        "const_identifier": token(pat(r"[A-Z][A-Z0-9_]+")),
        "type_identifier": token(pat(r"[A-Z][a-z][A-Za-z0-9_]*|[A-Z]")),
        "identifier": token(pat(r"[A-Za-z_][A-Za-z0-9_]*")),
        "number": token(pat(r"0[xX][0-9a-fA-F_]+|[0-9][0-9_]*(\.[0-9_]+)?([eE][+-]?[0-9_]+)?")),
        "string": token(seq(str_tok('"'), repeat(choice(pat(r'[^"\\\n]+'), pat(r'\\.'))), str_tok('"'))),
        "boolean": choice(str_tok("true"), str_tok("false")),
        "none": str_tok("none"),
    },
    "conflicts": [
        ["enum_shorthand"],
        ["fn_type_return"],
    ],
}

out = Path(__file__).parent / "grammar.json"
out.write_text(json.dumps(grammar, indent=2) + "\n")
print(f"Wrote {out}")
