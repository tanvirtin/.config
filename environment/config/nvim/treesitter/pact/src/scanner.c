#include "tree_sitter/parser.h"
#include <stdbool.h>
#include <stddef.h>

enum TokenType {
  STATEMENT_END,
};

void *tree_sitter_pact_external_scanner_create(void) { return NULL; }
void tree_sitter_pact_external_scanner_destroy(void *payload) { (void)payload; }
unsigned tree_sitter_pact_external_scanner_serialize(void *payload, char *buffer) {
  (void)payload;
  (void)buffer;
  return 0;
}
void tree_sitter_pact_external_scanner_deserialize(void *payload, const char *buffer, unsigned length) {
  (void)payload;
  (void)buffer;
  (void)length;
}

static bool is_ident_char(int32_t c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

static bool match_keyword(TSLexer *lexer, const char *kw) {
  for (size_t i = 0; kw[i] != '\0'; i++) {
    if (lexer->lookahead != kw[i]) return false;
    lexer->advance(lexer, false);
  }
  return !is_ident_char(lexer->lookahead);
}

bool tree_sitter_pact_external_scanner_scan(void *payload, TSLexer *lexer, const bool *valid_symbols) {
  (void)payload;
  if (!valid_symbols[STATEMENT_END]) return false;

  bool saw_newline = false;
  while (lexer->lookahead == ' ' || lexer->lookahead == '\t' || lexer->lookahead == '\r') {
    lexer->advance(lexer, true);
  }

  if (lexer->lookahead == ';') {
    lexer->advance(lexer, false);
    lexer->mark_end(lexer);
    lexer->result_symbol = STATEMENT_END;
    return true;
  }

  if (lexer->lookahead == '\n') {
    saw_newline = true;
    lexer->mark_end(lexer);
  }

  if (!saw_newline) {
    if (lexer->lookahead == '}' || lexer->eof(lexer)) {
      lexer->mark_end(lexer);
      lexer->result_symbol = STATEMENT_END;
      return true;
    }
    return false;
  }

  while (lexer->lookahead == ' ' || lexer->lookahead == '\t' || lexer->lookahead == '\r' ||
         lexer->lookahead == '\n') {
    lexer->advance(lexer, false);
  }

  if (lexer->eof(lexer) || lexer->lookahead == '<' || lexer->lookahead == '}') {
    lexer->result_symbol = STATEMENT_END;
    return true;
  }

  if (lexer->lookahead == '/') {
    lexer->advance(lexer, false);
    if (lexer->lookahead == '/') {
      lexer->result_symbol = STATEMENT_END;
      return true;
    }
    return false;
  }

  if (lexer->lookahead == 's' && match_keyword(lexer, "state")) {
    lexer->result_symbol = STATEMENT_END;
    return true;
  }
  if (lexer->lookahead == 'd' && match_keyword(lexer, "derive")) {
    lexer->result_symbol = STATEMENT_END;
    return true;
  }
  if (lexer->lookahead == 'w' && match_keyword(lexer, "when")) {
    lexer->result_symbol = STATEMENT_END;
    return true;
  }
  if (lexer->lookahead == 'f' && match_keyword(lexer, "for")) {
    lexer->result_symbol = STATEMENT_END;
    return true;
  }

  return false;
}
