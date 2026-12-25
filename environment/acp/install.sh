#!/bin/sh
set -eu

adapter=$1
case "$adapter" in
  codex-acp|claude-agent-acp) ;;
  *) exit 2 ;;
esac

source_dir="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/$adapter"
root="$HOME/.local/share/tin/acp"
bin="$HOME/.local/bin"
cd "$root"
export PATH="$root/runtime:$PATH"

stage="$(mktemp -d "$root/.$adapter.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/new"
cp "$source_dir/package.json" "$source_dir/package-lock.json" "$stage/new/"
(
  cd "$stage/new"
  "$root/runtime/npm" ci --ignore-scripts --no-audit --no-fund
  test -x "node_modules/.bin/$adapter"
  if [ "$adapter" = codex-acp ]; then
    node_modules/.bin/codex --version
  fi
)

launcher="$stage/launcher"
cat > "$launcher" <<SCRIPT
#!/bin/sh
root="\$HOME/.local/share/tin/acp"
prefix="\$root/$adapter"
export PATH="\$root/runtime:\$prefix/node_modules/.bin:\$PATH"
exec "\$root/runtime/node" "\$prefix/node_modules/.bin/$adapter" "\$@"
SCRIPT
chmod 755 "$launcher"

if [ -d "$adapter" ]; then mv "$adapter" "$stage/previous"; fi
if ! mv "$stage/new" "$adapter"; then
  if [ -d "$stage/previous" ]; then mv "$stage/previous" "$adapter"; fi
  exit 1
fi
mv -f "$launcher" "$bin/$adapter"
