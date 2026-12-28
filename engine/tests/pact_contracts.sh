#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
pact=${PACT_BIN:-"$root/zig-out/bin/pact"}
test -x "$pact" || { echo "Build pact first with zig build in engine/" >&2; exit 2; }
dir=$(mktemp -d)
trap 'rm -f "$dir/probe.pact" "$dir/errors"; rmdir "$dir"' EXIT
failures=0

probe() {
    name=$1 expected=$2 field=$3 action=$4 expression=$5
    cat > "$dir/probe.pact" <<EOF
model Card {
  label: $field
  kind: "permission" | "elicitation"
}
port Ask {
  in card: Card
  out choose(label: Text)
}
export view Probe(ask: Ask${6-}) {
  ${7-}
  <svg>
    ${8-}
    <text on:activate={$action}>{$expression}</text>
    ${9-}
  </svg>
}
EOF
    if "$pact" --emit nvim "$dir/probe.pact" >/dev/null 2>"$dir/errors"; then
        actual=accept
    elif grep -Eq 'probe\.pact:[0-9]+:[0-9]+: error:' "$dir/errors"; then
        actual=reject
    else
        cat "$dir/errors" >&2
        exit 2
    fi
    if [ "$actual" = reject ] && [ -n "${10-}" ] && ! grep -Fq "${10}" "$dir/errors"; then
        actual=wrong-diagnostic
    fi
    if [ "$actual" != "$expected" ]; then
        echo "FAIL $name (expected $expected, got $actual)"
        cat "$dir/errors" >&2
        failures=$((failures + 1))
    else
        echo "PASS $name"
    fi
}

choose='ask.choose(ask.card.label)'
probe valid accept Text "$choose" ask.card.label
probe explicit-any accept Any 'ask.choose("ok")' ask.card.label
probe unknown-field reject Text "$choose" ask.card.typo
probe missing-argument reject Text 'ask.choose()' ask.card.label
probe unknown-type reject Txet 'ask.choose("ok")' ask.card.label
probe wrong-argument reject Text 'ask.choose(false)' ask.card.label
probe scalar-member reject Text "$choose" ask.card.label.typo
probe valid-variant accept Text "$choose" 'ask.card.kind == "permission" ? "yes" : "no"'
probe unknown-variant reject Text "$choose" 'ask.card.kind == "permisson" ? "yes" : "no"'
probe bad-param reject Text "$choose" title ', title: Txet'
probe bad-default reject Text "$choose" title ', title: Text = false'
probe param-member reject Text "$choose" title.typo ', title: Text'
probe param-argument reject Text 'ask.choose(flag)' flag ', flag: Bool'
probe param-variant reject Text "$choose" 'card.kind == "permisson"' ', card: Card'
probe bad-state reject Text "$choose" title '' 'state title: Txet = "abc"'
probe bad-initializer reject Text "$choose" title '' 'state title: Text = false'
probe bad-assignment reject Text 'title = false' title '' 'state title = "abc"'
probe state-member reject Text "$choose" title.typo '' 'state title = ask.card.label'
probe state-argument reject Text 'ask.choose(flag)' flag '' 'state flag: Bool = false'
probe state-variant reject Text "$choose" 'kind == "permisson"' '' 'state kind = ask.card.kind'
probe derived-member reject Text "$choose" title.typo '' 'derive title = upper(ask.card.label)'
probe derived-argument reject Text 'ask.choose(flag)' flag '' 'derive flag = false'
probe derived-variant reject Text "$choose" '"permisson" == kind' '' 'derive kind = ask.card.kind'
probe bad-loop-type reject Text "$choose" ask.card.label ', cards: List<Txet>'
probe bad-iterable reject Text "$choose" label ', labels: Text' '' 'for label in labels key label {' '}'
rows='for card in rows key card.label {'
probe loop-member reject Text "$choose" card.label.typo ', rows: List<Card>' '' "$rows" '}'
probe loop-argument reject Text 'ask.choose(card)' card.label ', rows: List<Card>' '' "$rows" '}'
probe loop-variant reject Text "$choose" 'card.kind == "permisson"' ', rows: List<Card>' '' "$rows" '}'
probe valid-chain accept Text 'ask.choose(card.label)' 'card.kind == "permission" ? card.label : "skip"' ', cards: List<Card>' 'state items = cards
  derive rows = slice(items, 1)' "$rows" '}'
probe valid-optional accept Text 'selected = ask.card.label' ask.card.label '' 'state selected: Text? = none'
probe derived-branches reject Text 'ask.choose(label)' label '' 'derive label = true ? "ok" : false'
probe optional-branch accept Text 'selected = none' ask.card.label '' 'state selected = true ? none : ask.card.label'
bind='when let message = ask.card.label {'
probe narrowed-member reject 'Text?' 'ask.choose(message)' message.typo '' '' "$bind" '}' "cannot read field 'typo' on Text"
probe narrowed-argument reject 'Bool?' 'ask.choose(message)' message '' '' "$bind" '}' 'expects Text, got Bool'
probe narrowed-variant reject '"permission" | "elicitation"?' 'ask.choose(message)' 'message == "permisson"' '' '' "$bind" '}' "Did you mean 'permission'?"
probe else-scope reject 'Text?' 'ask.choose(message)' message '' '' "$bind" '} else { <text>{message}</text> }' "unknown identifier 'message'"
probe after-scope reject 'Text?' 'ask.choose(message)' message '' '' "$bind" '} <text>{message}</text>' "unknown identifier 'message'"
probe empty-string accept Text 'ask.choose(message)' message '' 'state valueText: Text? = ""' 'when let message = valueText {' '}'
probe populated-string accept Text 'ask.choose(message)' message '' 'state valueText: Text? = "ready"' 'when let message = valueText {' '}'
probe suggest-type reject Txet "$choose" ask.card.label '' '' '' '' "Did you mean 'Text'?"
probe suggest-field reject Text "$choose" ask.card.lable '' '' '' '' "Did you mean 'label'?"
probe direction-typo reject Text "$choose" ask.card.label '' '' '<g direction="rwo">' '</g>' "Did you mean 'row'?"
probe direction-expression reject Text "$choose" ask.card.label '' '' '<g direction={"colum"}>' '</g>' "Did you mean 'column'?"
for direction in row column horizontal vertical ltr rtl; do
    probe "direction-$direction" accept Text "$choose" ask.card.label '' '' "<g direction=\"$direction\">" '</g>'
done
test "$failures" -eq 0
