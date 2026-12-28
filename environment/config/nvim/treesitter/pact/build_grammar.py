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


def repeat1(content):
    return {"type": "REPEAT1", "content": content}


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


def prec_dyn(value, content):
    return {"type": "PREC_DYNAMIC", "value": value, "content": content}


def token(content):
    return {"type": "TOKEN", "content": content}


def imm_token(content):
    return {"type": "IMMEDIATE_TOKEN", "content": content}


def sep_by(rule, sep):
    return optional(sep_by1(rule, sep))


def sep_by1(rule, sep):
    return seq(rule, repeat(seq(sep, rule)), optional(sep))


grammar = {
    "name": "pact",
    "word": "identifier",
    "extras": [pat(r"\s"), sym("comment")],
    "externals": [sym("_statement_end")],
    "rules": {
        "source_file": repeat(sym("_top_item")),
        "_top_item": choice(
            sym("import_declaration"),
            sym("model_declaration"),
            sym("port_declaration"),
            sym("host_declaration"),
            sym("component_declaration"),
            sym("_node"),
        ),
        "comment": token(seq(str_tok("//"), pat(r"[^\n]*"))),
        "import_declaration": seq(
            str_tok("use"),
            choice(
                seq(str_tok("{"), sep_by1(sym("import_name"), str_tok(",")), str_tok("}")),
                sep_by1(sym("import_name"), str_tok(",")),
            ),
            str_tok("from"),
            field("source", sym("string")),
            optional(str_tok(";")),
        ),
        "import_name": sym("identifier"),
        "model_declaration": seq(
            str_tok("model"),
            field("name", sym("type_identifier")),
            str_tok("{"),
            repeat(sym("model_field")),
            str_tok("}"),
        ),
        "model_field": seq(
            field("name", sym("field_name")),
            str_tok(":"),
            field("type", sym("_type")),
            optional(choice(str_tok(","), str_tok(";"))),
        ),
        "port_declaration": seq(
            str_tok("port"),
            field("name", sym("type_identifier")),
            str_tok("{"),
            repeat(choice(sym("port_source"), sym("port_intent"))),
            str_tok("}"),
        ),
        "port_source": seq(
            str_tok("in"),
            field("name", sym("field_name")),
            str_tok(":"),
            field("type", sym("_type")),
            optional(str_tok(";")),
        ),
        "port_intent": seq(
            str_tok("out"),
            field("name", sym("field_name")),
            str_tok("("),
            sep_by(sym("parameter"), str_tok(",")),
            str_tok(")"),
            optional(str_tok(";")),
        ),
        "host_declaration": seq(
            optional(str_tok("export")),
            field("kind", choice(str_tok("statusline"), str_tok("popup"))),
            field("name", sym("type_identifier")),
            optional(seq(str_tok("("), sep_by(sym("host_option"), str_tok(",")), str_tok(")"))),
            field("body", sym("block")),
        ),
        "host_option": seq(
            field("name", sym("field_name")),
            str_tok("="),
            field("value", sym("_expression")),
        ),
        "component_declaration": seq(
            optional(str_tok("export")),
            field("kind", choice(str_tok("component"), str_tok("view"))),
            field("name", sym("type_identifier")),
            str_tok("("),
            sep_by(sym("parameter"), str_tok(",")),
            str_tok(")"),
            field("body", sym("block")),
        ),
        "parameter": seq(
            field("name", sym("field_name")),
            str_tok(":"),
            field("type", sym("_type")),
            optional(seq(str_tok("="), field("default", sym("_expression")))),
        ),
        "block": seq(
            str_tok("{"),
            repeat(sym("_body_item")),
            str_tok("}"),
        ),
        "_body_item": choice(
            sym("state_declaration"),
            sym("derive_declaration"),
            sym("timer_declaration"),
            sym("_node"),
        ),
        "state_declaration": seq(
            str_tok("state"),
            field("name", sym("identifier")),
            optional(seq(str_tok(":"), field("type", sym("_type")))),
            str_tok("="),
            field("value", sym("_expression")),
            sym("_statement_end"),
        ),
        "derive_declaration": seq(
            str_tok("derive"),
            field("name", sym("identifier")),
            str_tok("="),
            field("value", sym("_expression")),
            sym("_statement_end"),
        ),
        "timer_declaration": seq(
            str_tok("timer"),
            field("name", sym("identifier")),
            field("mode", choice(str_tok("every"), str_tok("after"))),
            field("delay", sym("_expression")),
            optional(seq(str_tok("when"), field("condition", sym("_expression")))),
            str_tok("{"),
            field("action", sym("_expression")),
            optional(str_tok(";")),
            str_tok("}"),
            optional(str_tok(";")),
        ),
        "_node": choice(
            sym("self_closing_element"),
            sym("element"),
            sym("when_statement"),
            sym("for_statement"),
        ),
        "when_statement": seq(
            str_tok("when"),
            choice(
                seq(
                    str_tok("let"),
                    field("binding", sym("identifier")),
                    str_tok("="),
                    field("value", sym("_expression")),
                ),
                field("condition", sym("_expression")),
            ),
            field("consequence", sym("block")),
            optional(seq(str_tok("else"), field("alternative", choice(sym("when_statement"), sym("block"))))),
        ),
        "for_statement": seq(
            str_tok("for"),
            field("item", sym("identifier")),
            str_tok("in"),
            field("iterable", sym("_expression")),
            optional(seq(str_tok("key"), field("key", sym("_expression")))),
            field("body", sym("block")),
        ),
        "self_closing_element": seq(
            str_tok("<"),
            field("name", sym("tag_name")),
            repeat(sym("_attribute")),
            str_tok("/>"),
        ),
        "element": seq(
            sym("open_tag"),
            repeat(sym("_child")),
            sym("close_tag"),
        ),
        "open_tag": seq(
            str_tok("<"),
            field("name", sym("tag_name")),
            repeat(sym("_attribute")),
            str_tok(">"),
        ),
        "close_tag": seq(
            str_tok("</"),
            field("name", sym("tag_name")),
            str_tok(">"),
        ),
        "_child": choice(
            sym("self_closing_element"),
            sym("element"),
            sym("when_statement"),
            sym("for_statement"),
            sym("interpolation"),
            sym("element_text"),
        ),
        "interpolation": seq(str_tok("{"), sym("_expression"), str_tok("}")),
        "element_text": prec(-1, pat(r"[^<>{}\s]+")),
        "_attribute": choice(sym("event_attribute"), sym("attribute")),
        "event_attribute": seq(
            str_tok("on:"),
            field("event", sym("attribute_name")),
            str_tok("="),
            field("handler", sym("interpolation")),
        ),
        "attribute": seq(
            field("name", sym("attribute_name")),
            optional(seq(str_tok("="), field("value", choice(sym("string"), sym("interpolation"))))),
        ),
        "tag_name": choice(sym("component_tag"), sym("svg_tag")),
        "component_tag": pat(r"[A-Z][A-Za-z0-9_]*"),
        "svg_tag": pat(r"[a-z][A-Za-z0-9_-]*"),
        "attribute_name": pat(r"[A-Za-z_][A-Za-z0-9_:-]*"),
        "_type": choice(
            sym("union_type"),
            sym("optional_type"),
            sym("generic_type"),
            sym("type_identifier"),
            sym("string"),
        ),
        "union_type": prec_left(1, seq(sym("_type"), str_tok("|"), sym("_type"))),
        "optional_type": prec(2, seq(sym("_type"), str_tok("?"))),
        "generic_type": prec(
            3,
            seq(
                field("name", sym("type_identifier")),
                str_tok("<"),
                field("argument", sym("_type")),
                str_tok(">"),
            ),
        ),
        "type_identifier": pat(r"[A-Z][A-Za-z0-9_]*"),
        "field_name": choice(
            sym("identifier"),
            str_tok("model"),
            str_tok("port"),
            str_tok("state"),
            str_tok("derive"),
            str_tok("key"),
            str_tok("in"),
            str_tok("out"),
            str_tok("from"),
            str_tok("use"),
            str_tok("view"),
            str_tok("component"),
            str_tok("statusline"),
            str_tok("popup"),
            str_tok("export"),
            str_tok("when"),
            str_tok("let"),
            str_tok("for"),
            str_tok("if"),
            str_tok("then"),
            str_tok("else"),
            str_tok("none"),
        ),
        "_expression": choice(
            sym("assignment_expression"),
            sym("if_expression"),
            sym("conditional_expression"),
            sym("binary_expression"),
            sym("unary_expression"),
            sym("call_expression"),
            sym("member_expression"),
            sym("index_expression"),
            sym("_primary_expression"),
        ),
        "assignment_expression": prec_right(
            1,
            seq(field("left", sym("identifier")), str_tok("="), field("right", sym("_expression"))),
        ),
        "if_expression": prec_right(
            2,
            seq(
                str_tok("if"),
                field("condition", sym("_expression")),
                str_tok("then"),
                field("consequence", sym("_expression")),
                str_tok("else"),
                field("alternative", sym("_expression")),
            ),
        ),
        "conditional_expression": prec_right(
            2,
            seq(
                field("condition", sym("_expression")),
                str_tok("?"),
                field("consequence", sym("_expression")),
                str_tok(":"),
                field("alternative", sym("_expression")),
            ),
        ),
        "binary_expression": choice(
            prec_left(3, seq(sym("_expression"), choice(str_tok("||"), str_tok("or")), sym("_expression"))),
            prec_left(4, seq(sym("_expression"), choice(str_tok("&&"), str_tok("and")), sym("_expression"))),
            prec_left(5, seq(sym("_expression"), choice(str_tok("=="), str_tok("!=")), sym("_expression"))),
            prec_left(
                6,
                seq(
                    sym("_expression"),
                    choice(str_tok("<"), str_tok("<="), str_tok(">"), str_tok(">=")),
                    sym("_expression"),
                ),
            ),
            prec_left(7, seq(sym("_expression"), choice(str_tok("+"), str_tok("-")), sym("_expression"))),
            prec_left(8, seq(sym("_expression"), choice(str_tok("*"), str_tok("/"), str_tok("%")), sym("_expression"))),
        ),
        "unary_expression": prec_right(
            9,
            seq(choice(str_tok("!"), str_tok("not"), str_tok("-")), sym("_expression")),
        ),
        "call_expression": prec_left(
            10,
            seq(
                field("function", sym("_expression")),
                str_tok("("),
                sep_by(sym("_expression"), str_tok(",")),
                str_tok(")"),
            ),
        ),
        "member_expression": prec_left(
            11,
            seq(field("object", sym("_expression")), str_tok("."), field("property", sym("field_name"))),
        ),
        "index_expression": prec_left(
            11,
            seq(field("object", sym("_expression")), str_tok("["), field("index", sym("_expression")), str_tok("]")),
        ),
        "_primary_expression": choice(
            sym("string"),
            sym("number"),
            sym("boolean"),
            sym("none_literal"),
            sym("identifier"),
            sym("array_literal"),
            sym("record_literal"),
            sym("parenthesized_expression"),
        ),
        "parenthesized_expression": seq(str_tok("("), sym("_expression"), str_tok(")")),
        "array_literal": seq(str_tok("["), sep_by(sym("_expression"), str_tok(",")), str_tok("]")),
        "record_literal": seq(str_tok("{"), sep_by(sym("record_field"), str_tok(",")), str_tok("}")),
        "record_field": seq(field("name", sym("field_name")), str_tok(":"), field("value", sym("_expression"))),
        "string": token(seq(str_tok('"'), repeat(choice(pat(r'[^"\\]+'), seq(str_tok("\\"), pat(r".")))), str_tok('"'))),
        "number": token(pat(r"[0-9]+(\.[0-9]+)?")),
        "boolean": choice(str_tok("true"), str_tok("false")),
        "none_literal": str_tok("none"),
        "identifier": pat(r"[A-Za-z_][A-Za-z0-9_]*"),
    },
}

out_path = Path(__file__).parent / "grammar.json"
out_path.write_text(json.dumps(grammar, indent=2) + "\n")
print(f"Wrote {out_path}")
