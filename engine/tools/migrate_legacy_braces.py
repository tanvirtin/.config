#!/usr/bin/env python3
"""Rewrite legacy brace blocks in Vex files to end-only syntax."""

from __future__ import annotations

import argparse
import difflib
import json
import subprocess
import sys
from pathlib import Path


KEYWORDS = {
    'if': 'if',
    'for': 'for',
    'while': 'while',
    'fn': 'fn',
    'struct': 'struct',
    'enum': 'enum',
    'view': 'view',
    'statusline': 'statusline',
    'popup': 'popup',
    'panel': 'panel',
    'extern': 'extern',
    'store': 'store',
    'timer': 'timer',
    'test': 'test',
    'invariant': 'invariant',
    'match': 'match',
    'catch': 'catch',
    'defer': 'defer',
}

DECLARATIONS = {
    'fn',
    'struct',
    'enum',
    'view',
    'statusline',
    'popup',
    'panel',
    'extern',
    'store',
    'timer',
    'test',
    'invariant',
}


def lex(source: str) -> list[tuple[str, int, int, str]]:
    tokens: list[tuple[str, int, int, str]] = []
    i = 0
    n = len(source)
    while i < n:
        ch = source[i]
        if ch in ' \t\r':
            i += 1
            continue
        if ch == '/' and i + 1 < n and source[i + 1] == '/':
            i += 2
            while i < n and source[i] != '\n':
                i += 1
            continue
        start = i
        if ch == '\n':
            tokens.append(('newline', i, i + 1, '\n'))
            i += 1
            continue
        if ch == '"':
            i += 1
            while i < n:
                if source[i] == '\\':
                    i += 2
                elif source[i] == '"':
                    i += 1
                    break
                else:
                    i += 1
            tokens.append(('string', start, i, source[start:i]))
            continue
        if ch.isalpha() or ch == '_':
            i += 1
            while i < n and (source[i].isalnum() or source[i] == '_'):
                i += 1
            text = source[start:i]
            tokens.append(('word', start, i, text))
            continue
        if ch.isdigit():
            i += 1
            while i < n and (source[i].isalnum() or source[i] in '._'):
                i += 1
            tokens.append(('number', start, i, source[start:i]))
            continue
        if ch == '{':
            tokens.append(('lbrace', start, i + 1, '{'))
            i += 1
            continue
        if ch == '}':
            tokens.append(('rbrace', start, i + 1, '}'))
            i += 1
            continue
        if ch == ';':
            tokens.append(('semicolon', start, i + 1, ';'))
            i += 1
            continue
        tokens.append(('punct', start, i + 1, ch))
        i += 1
    return tokens


def line_offsets(source: str) -> list[int]:
    starts = [0]
    for index, ch in enumerate(source):
        if ch == '\n':
            starts.append(index + 1)
    return starts


def offset_from_location(starts: list[int], line: int, col: int) -> int:
    return starts[line - 1] + col - 1


def significant(tokens, index, direction):
    i = index + direction
    while 0 <= i < len(tokens):
        if tokens[i][0] != 'newline':
            return i
        i += direction
    return None


def header_tokens(tokens, brace_index):
    result = []
    i = brace_index - 1
    while i >= 0:
        kind = tokens[i][0]
        if kind in ('lbrace', 'rbrace', 'semicolon', 'newline'):
            break
        result.append(tokens[i])
        i -= 1
    result.reverse()
    return result


def classify_block(tokens, open_index, close_index):
    prev = significant(tokens, open_index, -1)
    if prev is not None and tokens[prev][0] == 'word' and tokens[prev][3] == 'else':
        next_index = significant(tokens, close_index, 1)
        if next_index is not None and tokens[next_index][0] == 'word' and tokens[next_index][3] == 'else':
            return None, 'unsupported chained else branch'
        return ('else', '', 'end'), None

    header = header_tokens(tokens, open_index)
    words = [tok[3] for tok in header if tok[0] == 'word']
    if 'else' in words and 'if' in words:
        return None, 'unsupported else-if chain'

    keyword = None
    for tok in header:
        if tok[0] == 'word' and tok[3] in KEYWORDS:
            keyword = tok[3]
    if keyword is None:
        return None, 'unsupported bare brace block'

    next_index = significant(tokens, close_index, 1)
    close_followed_by_else = next_index is not None and tokens[next_index][0] == 'word' and tokens[next_index][3] == 'else'

    if keyword == 'if':
        return ('if', 'then', '' if close_followed_by_else else 'end'), None
    if keyword in ('for', 'while'):
        return (keyword, 'do', '' if close_followed_by_else else 'end'), None
    if keyword in DECLARATIONS:
        return (keyword, '', '' if close_followed_by_else else 'end'), None
    if keyword == 'defer' and 'on_cancel' in words:
        return ('defer', 'do', '' if close_followed_by_else else 'end'), None
    if keyword == 'match':
        return None, 'unsupported match braces'
    if keyword == 'catch':
        return None, 'unsupported catch braces'
    return None, f'unsupported {keyword} braces'


def migrate_file(path: Path, entries, check_only: bool):
    source = path.read_text()
    starts = line_offsets(source)
    tokens = lex(source)
    brace_by_offset = {tok[1]: index for index, tok in enumerate(tokens) if tok[0] in ('lbrace', 'rbrace')}
    edits = []
    decisions = []
    for entry in entries:
        start = offset_from_location(starts, entry['line'], entry['col'])
        end = offset_from_location(starts, entry['end_line'], entry['end_col'])
        open_index = brace_by_offset.get(start)
        close_index = brace_by_offset.get(end)
        if open_index is None or close_index is None:
            raise ValueError(f'{path}: inventory brace not found in token stream')
        decision, error = classify_block(tokens, open_index, close_index)
        if error:
            raise ValueError(f'{path}:{entry["line"]}:{entry["col"]}: {error}')
        kind, open_text, close_text = decision
        edits.append((start, start + 1, open_text))
        edits.append((end, end + 1, close_text))
        decisions.append((kind, open_index, close_index))
    for kind, open_index, close_index in decisions:
        if kind not in ('struct', 'enum'):
            continue
        depth = 0
        paren = 0
        bracket = 0
        for index in range(open_index + 1, close_index):
            token_kind = tokens[index][0]
            if token_kind == 'lbrace':
                depth += 1
            elif token_kind == 'rbrace':
                depth -= 1
            elif token_kind == 'punct' and tokens[index][3] == '(':
                paren += 1
            elif token_kind == 'punct' and tokens[index][3] == ')':
                paren -= 1
            elif token_kind == 'punct' and tokens[index][3] == '[':
                bracket += 1
            elif token_kind == 'punct' and tokens[index][3] == ']':
                bracket -= 1
            elif token_kind == 'punct' and tokens[index][3] == ',' and depth == 0 and paren == 0 and bracket == 0:
                if index + 1 < len(tokens) and tokens[index + 1][0] == 'newline':
                    edits.append((tokens[index][1], tokens[index][2], ''))
    edits.sort()
    pieces = []
    cursor = 0
    for start, end, replacement in edits:
        if start < cursor:
            raise ValueError(f'{path}: overlapping legacy brace edits')
        pieces.append(source[cursor:start])
        pieces.append(replacement)
        cursor = end
    pieces.append(source[cursor:])
    migrated = ''.join(pieces)
    if migrated == source:
        return None
    diff = ''.join(
        difflib.unified_diff(
            source.splitlines(keepends=True),
            migrated.splitlines(keepends=True),
            fromfile=str(path),
            tofile=str(path),
        )
    )
    if not check_only:
        path.write_text(migrated)
    return diff


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('files', nargs='+', type=Path)
    parser.add_argument('--check', action='store_true', help='print diffs without writing')
    parser.add_argument('--vex', type=Path, default=None, help='path to vex binary')
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parents[2]
    vex = args.vex or (repo_root / 'engine' / 'zig-out' / 'bin' / 'vex')
    paths = [str(path) for path in args.files]
    result = subprocess.run(
        [str(vex), 'inventory', '--json', *paths],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        sys.stderr.write(result.stderr)
        return result.returncode
    entries = json.loads(result.stdout)
    by_path = {path.resolve(): [] for path in args.files}
    for entry in entries:
        key = Path(entry['path']).resolve()
        if key not in by_path:
            by_path[key] = []
        by_path[key].append(entry)

    failed = False
    for path in args.files:
        file_entries = by_path[path.resolve()]
        if not file_entries:
            continue
        try:
            diff = migrate_file(path, file_entries, args.check)
        except ValueError as err:
            failed = True
            sys.stderr.write(f'{err}\n')
            continue
        if diff:
            sys.stdout.write(diff)
    return 1 if failed else 0


if __name__ == '__main__':
    raise SystemExit(main())
