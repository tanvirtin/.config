#!/bin/sh
set -eu

root="$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export LLAMA_MODELS_DIR="$work/models"
export PATH="$work:$PATH"
launcher="$root/environment/bin/llama-local"

reject() {
  if "$@" >"$work/output" 2>&1; then
    echo "Unexpected success: $*" >&2
    exit 1
  fi
}

cat >"$work/llama-server" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" >"$LLAMA_MODELS_DIR/launched"
EOF
cat >"$work/curl" <<'EOF'
#!/bin/sh
touch "$LLAMA_MODELS_DIR/network"
exit 1
EOF
chmod +x "$work/llama-server" "$work/curl"
mkdir "$LLAMA_MODELS_DIR"
unset LLAMA_SHA256 LLAMA_HOST LLAMA_LOCAL_MODEL
reject "$launcher" fetch https://example.invalid/test.gguf
reject env LLAMA_SHA256=0000000000000000000000000000000000000000000000000000000000000000 "$launcher" fetch http://example.invalid/test.gguf
reject "$launcher" missing
test ! -e "$LLAMA_MODELS_DIR/network"

first=demo-00001-of-00002.gguf
last=demo-00002-of-00002.gguf
printf 'trusted input' >"$work/fixture"
"$launcher" import "$work/fixture" "$first"
reject "$launcher" demo
"$launcher" import "$work/fixture" "$last"
reject "$launcher" demo --host 0.0.0.0
reject "$launcher" demo --model unverified
reject "$launcher" demo --no-offline
test ! -e "$LLAMA_MODELS_DIR/launched"
"$launcher" demo
grep -qx -- --offline "$LLAMA_MODELS_DIR/launched"
rm "$LLAMA_MODELS_DIR/launched"
printf 'changed' >"$LLAMA_MODELS_DIR/$last"
reject "$launcher" demo
reject "$launcher" verify demo
test ! -e "$LLAMA_MODELS_DIR/launched"
printf 'Workstation launcher checks passed\n'
