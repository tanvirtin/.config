#!/bin/sh
set -eu

root="$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)"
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
grep -qx -- --presence-penalty "$LLAMA_MODELS_DIR/launched"
grep -qx -- --reasoning-budget "$LLAMA_MODELS_DIR/launched"
grep -qx -- 8192 "$LLAMA_MODELS_DIR/launched"
rm "$LLAMA_MODELS_DIR/launched"
LLAMA_REASONING_BUDGET=-1 LLAMA_PRESENCE_PENALTY=0 "$launcher" demo
if grep -qx -- --reasoning-budget "$LLAMA_MODELS_DIR/launched"; then
  echo "Unexpected --reasoning-budget when disabled" >&2
  exit 1
fi
rm "$LLAMA_MODELS_DIR/launched"
printf 'changed' >"$LLAMA_MODELS_DIR/$last"
reject "$launcher" demo
reject "$launcher" verify demo
test ! -e "$LLAMA_MODELS_DIR/launched"

cat >"$work/curl" <<'EOF'
#!/bin/sh
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-o" ]; then out="$2"; shift 2; continue; fi
  shift
done
count_file="$LLAMA_MODELS_DIR/curl-attempts"
n="$(cat "$count_file" 2>/dev/null || echo 0)"
n=$((n + 1))
printf '%s' "$n" >"$count_file"
if [ "$n" -eq 1 ]; then
  printf 'part1' >"$out"
  exit 18
fi
printf 'part1part2' >"$out"
EOF
chmod +x "$work/curl"
resumed_sha="$(printf 'part1part2' | shasum -a 256 | awk '{print $1}')"
LLAMA_FETCH_RETRIES=3 LLAMA_FETCH_DELAY=0 LLAMA_SHA256="$resumed_sha" "$launcher" fetch https://example.invalid/resumed.gguf
test -f "$LLAMA_MODELS_DIR/resumed.gguf"
test "$(cat "$LLAMA_MODELS_DIR/curl-attempts")" = "2"
"$launcher" verify resumed

printf 'extra model' >"$LLAMA_MODELS_DIR/extra.gguf"
"$launcher" seal extra
"$launcher" verify extra
"$launcher" import "$work/fixture" "$last"
XDG_CACHE_HOME="$work/cache" "$launcher"
grep -qx -- --models-preset "$LLAMA_MODELS_DIR/launched"
grep -qx -- --models-autoload "$LLAMA_MODELS_DIR/launched"
grep -qx -- --offline "$LLAMA_MODELS_DIR/launched"
grep -Fq '[demo]' "$work/cache/tin/llama-local/models.ini"
grep -Fq '[extra]' "$work/cache/tin/llama-local/models.ini"
grep -Fq '[resumed]' "$work/cache/tin/llama-local/models.ini"
if grep -Fq '00002-of-00002' "$work/cache/tin/llama-local/models.ini"; then
  echo "Unexpected secondary shard in router preset" >&2
  exit 1
fi
rm "$LLAMA_MODELS_DIR/launched"
printf 'tampered' >"$LLAMA_MODELS_DIR/extra.gguf"
reject env XDG_CACHE_HOME="$work/cache" "$launcher"

"$root/bootstrap.sh" --help | grep -Fq -- --with-native
reject "$root/bootstrap.sh" --unknown-flag

printf 'Workstation launcher checks passed\n'
