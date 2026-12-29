#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)"
tin="${1:-$root/engine/zig-out/bin/tin}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export HOME="$work" TIN_DIR="$work/dist" TIN_RECIPES="$work/overrides"
unset TIN_CONFIG
envdir="$TIN_DIR/environment"
lock="$envdir/tin.lock.yml"
mkdir -p "$TIN_DIR/engine/src/lang/schema" "$TIN_RECIPES" "$envdir/recipes" "$envdir/assets"
cp -R "$root/engine/src/lang/schema/schemas" "$TIN_DIR/engine/src/lang/schema"
reject() {
  if "$tin" "$@" >"$work/error" 2>&1; then
    echo "unexpected success: $*" >&2
    exit 1
  fi
}
cat >"$TIN_DIR/tinrc.yml" <<'EOF'
recipes:
  tools:
    - parent
install:
  - recipes: tools
EOF
cat >"$envdir/recipes/child.yml" <<'EOF'
name: child
steps:
  - run: touch "$HOME/executed"
EOF
cat >"$envdir/recipes/parent.yml" <<'EOF'
name: parent
steps:
  - recipe: child
EOF
reject install --locked
"$tin" lock
cp "$lock" "$work/first"
"$tin" lock
cmp "$lock" "$work/first"
"$tin" lock --check
cp "$envdir/recipes/child.yml" "$TIN_RECIPES/child.yml"
reject install
reject recipe parent
test ! -e "$work/executed"
rm "$TIN_RECIPES/child.yml"
"$tin" install --locked
test -f "$work/executed"
rm "$work/executed"
printf 'files:\n  - assets/catalog.txt\n' >"$envdir/lock-inputs.yml"
reject lock
printf 'sample' >"$envdir/assets/catalog.txt"
"$tin" lock
printf 'changed' >"$envdir/assets/catalog.txt"
reject install
test ! -e "$work/executed"
cp "$lock" "$work/previous"
printf 'files:\n  - ../tinrc.yml\n' >"$envdir/lock-inputs.yml"
reject lock
cmp "$lock" "$work/previous"
rm "$envdir/lock-inputs.yml"
cat >"$envdir/recipes/child.yml" <<'EOF'
name: child
steps:
  - recipe: parent
EOF
reject lock
cat >"$envdir/recipes/child.yml" <<EOF
name: child
steps:
  - run: touch "$work/executed"
    probe: [cat, "$work/version"]
EOF
cat >"$envdir/recipes/optional.yml" <<EOF
name: optional
steps:
  - run: touch "$work/optional"
    probe: [cat, "$work/missing-optional-version"]
EOF
printf '1.2.3' >"$work/version"
"$tin" lock --capture
"$tin" lock --check
"$tin" install
test ! -e "$work/executed"
rm "$envdir/recipes/optional.yml"
"$tin" lock --capture
printf '2.0.0' >"$work/version"
reject recipe parent
test ! -e "$work/executed"
reject lock
printf '1.2.3' >"$work/version"
printf 'version: 99\ninputs: []\n' >"$lock"
reject install
rm "$lock"
cat >"$envdir/recipes/parent.yml" <<'EOF'
name: parent
steps:
  - run: printf 'invalid' > "$TIN_DIR/environment/recipes/child.yml"
  - recipe: child
EOF
"$tin" lock
"$tin" install
test -f "$work/executed"
reject lock --check
printf 'lock checks passed\n'
