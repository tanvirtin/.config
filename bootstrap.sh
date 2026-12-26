#!/bin/sh
set -eu

TIN_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
export TIN_DIR

info() { printf '[bootstrap] %s\n' "$*"; }
die() {
  printf '[bootstrap] ERROR: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [options]

Options:
  --with-native          Install local native agent stack (llama-cpp + model recipe + LaunchAgent)
  -h, --help             Show this help

Environment:
  TIN_WITH_NATIVE=1             Same as --with-native
  TIN_NATIVE_MODEL_RECIPE=name  Model recipe to install with --with-native (default: qwen4)
  TIN_NATIVE_MODEL_SYNC=1       Wait for model download instead of running in background
  TIN_NATIVE_MODEL_MIN_RAM_GB   Minimum RAM in GB before downloading model (default: 40)
  TIN_FORCE_NATIVE_MODEL=1      Bypass the RAM guard for model download
  TIN_NO_LAUNCHAGENT=1          Skip installing/starting the macOS llama-local LaunchAgent
EOF
}

ensure_homebrew() {
  [ "$(uname -s)" = "Darwin" ] || return 0
  if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [ -x /usr/local/bin/brew ]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
  if ! command -v brew >/dev/null 2>&1; then
    info "Installing Homebrew..."
    /bin/bash -c "$(curl -q --proto '=https' --proto-redir '=https' -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    if [ -x /opt/homebrew/bin/brew ]; then
      eval "$(/opt/homebrew/bin/brew shellenv)"
    elif [ -x /usr/local/bin/brew ]; then
      eval "$(/usr/local/bin/brew shellenv)"
    fi
  fi
  command -v brew >/dev/null 2>&1 || die "Homebrew installation failed"
}

ensure_zig() {
  if command -v zig >/dev/null 2>&1; then return 0; fi
  if command -v brew >/dev/null 2>&1; then
    info "Installing Zig via Homebrew..."
    NONINTERACTIVE=1 HOMEBREW_NO_AUTO_UPDATE=1 brew install zig
  else
    die "zig is required to build tin from source; install Zig 0.17+ and re-run"
  fi
}

install_tin_binary() {
  dirty="$(git -C "$TIN_DIR" status --porcelain --untracked-files=no)" || die "Cannot check source tree"
  if [ -n "${TIN_SOURCE_COMMIT:-}" ]; then
    [ -z "$dirty" ] && [ "$(git -C "$TIN_DIR" rev-parse HEAD)" = "$TIN_SOURCE_COMMIT" ] || die "Expected a clean checkout at TIN_SOURCE_COMMIT"
  fi
  if [ -z "$dirty" ]; then
    info "Building and installing tin from $TIN_DIR..."
    "$TIN_DIR/install.sh" --from-source
  else
    info "Checkout has uncommitted edits; building tin in place..."
    (cd "$TIN_DIR/engine" && zig build install-tin -Doptimize=ReleaseSafe)
    mkdir -p "$TIN_DIR/bin"
    cp "$TIN_DIR/engine/zig-out/bin/tin" "$TIN_DIR/bin/tin"
    chmod +x "$TIN_DIR/bin/tin"
  fi
}

emit_yaml_list() {
  for item in $1; do
    printf '    - %s\n' "$item"
  done
}

seed_tinrc() {
  cfg_dir="$HOME/.config/tin"
  cfg="$cfg_dir/tinrc.yml"
  shell_recipes="zsh starship zsh-autosuggestions"
  editor_recipes="editor-runtimes neovim libghostty-vt"
  dev_recipes="git gh ripgrep vusted"
  agent_recipes="antigravity-cli codex-acp claude-code-acp"
  macos_recipes=""
  if [ "$(uname -s)" = "Darwin" ]; then
    macos_recipes="macos-input macos-mouse"
  fi

  if [ -f "$cfg" ]; then
    info "Keeping existing $cfg"
    missing=""
    for recipe in $shell_recipes $editor_recipes $dev_recipes $agent_recipes $macos_recipes; do
      if ! grep -Eq "^[[:space:]]*-[[:space:]]+${recipe}([[:space:]]|$)" "$cfg"; then
        missing="${missing:+$missing, }$recipe"
      fi
    done
    if [ -n "$missing" ]; then
      info "NOTE: $cfg does not list default recipe(s): $missing"
      info "      Add them under recipes: or run: tin recipe <name> --locked"
    fi
    return 0
  fi

  name="${TIN_IDENTITY_NAME:-$(git config --global user.name 2>/dev/null || printf 'Your Name')}"
  email="${TIN_IDENTITY_EMAIL:-$(git config --global user.email 2>/dev/null || printf 'example@example.com')}"

  case "$name$email" in
  *[[:cntrl:]]*) die "Git identity must be single-line text" ;;
  esac
  name="$(printf '%s' "$name" | sed "s/'/''/g")"
  email="$(printf '%s' "$email" | sed "s/'/''/g")"
  macos_recipe_block=""
  macos_install_entry=""
  if [ -n "$macos_recipes" ]; then
    macos_recipe_block="$(printf '\n\n  macos:\n%s' "$(emit_yaml_list "$macos_recipes")")"
    macos_install_entry="$(printf '\n  - recipes: macos')"
  fi
  mkdir -p "$cfg_dir"
  cat >"$cfg" <<EOF
identity:
  name: '$name'
  email: '$email'

symlinks:
  shell:
    - source: environment/config/.zshrc
      target: ~/.zshrc

  editor:
    - source: environment/config/nvim
      target: ~/.config/nvim

  terminal:
    - source: environment/config/ghostty/config
      target: ~/.config/ghostty/config

  bin:
    - source: environment/bin/llama-local
      target: ~/.local/bin/llama-local

  skills:
    - source: environment/config/tin/skills
      target: ~/.config/tin/artifacts/skills

fonts: environment/config/fonts

exports:
  agents:
    dir: ~/.agents/skills

  claude:
    dir: ~/.claude/skills

  opencode:
    dir: ~/.config/opencode/skills

recipes:
  shell:
$(emit_yaml_list "$shell_recipes")

  editor:
$(emit_yaml_list "$editor_recipes")

  dev:
$(emit_yaml_list "$dev_recipes")

  agents:
$(emit_yaml_list "$agent_recipes")$macos_recipe_block

install:
  - link
  - fonts
  - recipes: shell
  - recipes: editor
  - recipes: dev
  - recipes: agents$macos_install_entry
EOF
  info "Created $cfg"
}

seed_skills() {
  src_root="$TIN_DIR/environment/config/tin/skills"
  dst_root="$HOME/.config/tin/artifacts/skills"
  [ -d "$src_root" ] || return 0
  [ ! -L "$dst_root" ] || return 0

  (
    cd "$src_root"
    find . -type f -name '*.yml' | while IFS= read -r rel; do
      rel="${rel#./}"
      dst="$dst_root/$rel"
      if [ ! -e "$dst" ] && [ ! -L "$dst" ]; then
        mkdir -p "$(dirname "$dst")"
        ln -s "$src_root/$rel" "$dst"
      elif [ -f "$dst" ] && [ ! -L "$dst" ] && cmp -s "$src_root/$rel" "$dst"; then
        ln -sf "$src_root/$rel" "$dst"
      fi
    done
  )
  info "Linked tracked skills into $dst_root"
}

has_local_model() {
  models_dir="$1"
  [ -d "$models_dir" ] || return 1
  for file in "$models_dir"/*.gguf; do
    [ -f "$file" ] && [ -f "${file}.sha256" ] && return 0
  done
  return 1
}

ensure_llama_launchagent() {
  [ "$(uname -s)" = "Darwin" ] || return 0
  [ -z "${TIN_NO_LAUNCHAGENT:-}" ] || return 0

  account_home="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
  if [ -z "$account_home" ] || [ "$HOME" != "$account_home" ]; then
    return 0
  fi

  uid="$(id -u)"
  if ! launchctl print "gui/$uid" >/dev/null 2>&1; then
    return 0
  fi

  launcher="$HOME/.local/bin/llama-local"
  [ -x "$launcher" ] || return 0

  models_dir="${LLAMA_MODELS_DIR:-$HOME/models}"
  has_local_model "$models_dir" || return 0

  case "$HOME$models_dir" in
  *[[:cntrl:]]* | *'&'* | *'<'* | *'>'* | *'"'* | *"'"*)
    die "Unsafe characters in HOME or LLAMA_MODELS_DIR"
    ;;
  esac

  label="com.tin.llama-local"
  agents_dir="$HOME/Library/LaunchAgents"
  log_dir="$HOME/Library/Logs"
  plist="$agents_dir/$label.plist"
  tmp="$plist.tmp.$$"
  mkdir -p "$agents_dir" "$log_dir"
  [ ! -L "$plist" ] || die "Refusing symlink plist: $plist"
  [ ! -L "$tmp" ] || die "Refusing symlink temp plist: $tmp"

  trap 'rm -f "$tmp"' EXIT HUP INT TERM
  cat >"$tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$label</string>
  <key>ProgramArguments</key>
  <array>
    <string>$launcher</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>$HOME/.local/bin:$HOME/.tin/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>LLAMA_MODELS_DIR</key>
    <string>$models_dir</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$log_dir/tin-llama-local.log</string>
  <key>StandardErrorPath</key>
  <string>$log_dir/tin-llama-local.log</string>
</dict>
</plist>
EOF

  changed=1
  if [ -f "$plist" ] && cmp -s "$tmp" "$plist"; then
    changed=0
    rm -f "$tmp"
  else
    mv -f "$tmp" "$plist"
  fi
  trap - EXIT HUP INT TERM

  if launchctl print "gui/$uid/$label" >/dev/null 2>&1; then
    if [ "$changed" -eq 1 ]; then
      launchctl bootout "gui/$uid/$label" 2>/dev/null || true
      waited=0
      while [ "$waited" -lt 10 ] && launchctl print "gui/$uid/$label" >/dev/null 2>&1; do
        sleep 1
        waited=$((waited + 1))
      done
      launchctl bootstrap "gui/$uid" "$plist"
      info "Reloaded LaunchAgent $label (logs: $log_dir/tin-llama-local.log)"
    else
      info "LaunchAgent $label already loaded (logs: $log_dir/tin-llama-local.log)"
    fi
  else
    launchctl bootstrap "gui/$uid" "$plist"
    info "Started LaunchAgent $label (logs: $log_dir/tin-llama-local.log)"
  fi
}

setup_native_agent() {
  with_native="${1:-0}"
  [ "$(uname -s)" = "Darwin" ] || return 0

  models_dir="${LLAMA_MODELS_DIR:-$HOME/models}"
  model_recipe="${TIN_NATIVE_MODEL_RECIPE:-qwen4}"
  min_ram_gb="${TIN_NATIVE_MODEL_MIN_RAM_GB:-40}"
  force_model="${TIN_FORCE_NATIVE_MODEL:-${TIN_FORCE_QWEN4:-}}"
  sync_model="${TIN_NATIVE_MODEL_SYNC:-${TIN_QWEN4_SYNC:-}}"

  has_model=0
  if has_local_model "$models_dir"; then
    has_model=1
  fi

  if [ "$with_native" -ne 1 ]; then
    if [ "$has_model" -eq 1 ]; then
      info "Verified local model already present in $models_dir"
      ensure_llama_launchagent
    else
      info "Skipping optional local native agent (pass --with-native to install llama-cpp + $model_recipe)"
    fi
    return 0
  fi

  info "Installing optional local native agent stack (llama-cpp + $model_recipe)..."
  "$TIN_DIR/bin/tin" recipe llama-cpp --locked

  mem_bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
  min_bytes=$((min_ram_gb * 1073741824))
  if [ "$mem_bytes" -lt "$min_bytes" ] 2>/dev/null && [ -z "$force_model" ]; then
    info "Skipping model recipe '$model_recipe': requires >=${min_ram_gb} GB RAM (set TIN_FORCE_NATIVE_MODEL=1 to override)"
    return 0
  fi

  mkdir -p "$models_dir"
  if [ "$has_model" -eq 1 ]; then
    info "Verified local model already present in $models_dir"
    ensure_llama_launchagent
    return 0
  fi

  if [ -n "$sync_model" ]; then
    "$TIN_DIR/bin/tin" recipe "$model_recipe" --locked
    ensure_llama_launchagent
    return 0
  fi

  log="$models_dir/.model-download.log"
  pid_file="$models_dir/.model-download.pid"
  if [ -f "$pid_file" ]; then
    old_pid="$(cat "$pid_file" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
      info "Model download ($model_recipe) already running (pid $old_pid) -> tail -f $log"
      return 0
    fi
  fi

  if command -v caffeinate >/dev/null 2>&1; then
    nohup caffeinate -i sh -c '"$1/bin/tin" recipe "$2" --locked && "$1/bootstrap.sh" --ensure-llama-service' _ "$TIN_DIR" "$model_recipe" >"$log" 2>&1 </dev/null &
  else
    nohup sh -c '"$1/bin/tin" recipe "$2" --locked && "$1/bootstrap.sh" --ensure-llama-service' _ "$TIN_DIR" "$model_recipe" >"$log" 2>&1 </dev/null &
  fi
  pid=$!
  printf '%s\n' "$pid" >"$pid_file"
  info "Started background model download ($model_recipe, pid $pid) -> tail -f $log"
}

main() {
  with_native=0
  if [ -n "${TIN_WITH_NATIVE:-}" ] || [ -n "${TIN_INSTALL_QWEN4:-}" ]; then
    with_native=1
  fi

  while [ $# -gt 0 ]; do
    case "$1" in
    --with-native | --with-qwen4)
      with_native=1
      ;;
    --ensure-llama-service)
      ensure_llama_launchagent
      return 0
      ;;
    -h | --help)
      usage
      return 0
      ;;
    *)
      die "unknown option: $1 (see --help)"
      ;;
    esac
    shift
  done

  [ "$(id -u)" != 0 ] || die "Run as the target user, never as root"
  export NONINTERACTIVE=1
  export HOMEBREW_NO_AUTO_UPDATE=1
  ensure_homebrew
  ensure_zig
  install_tin_binary

  export PATH="$HOME/.local/bin:$TIN_DIR/bin:$PATH"
  seed_tinrc
  seed_skills

  info "Running tin install..."
  "$TIN_DIR/bin/tin" install --locked

  info "Exporting skills for Antigravity (~/.agents/skills)..."
  "$TIN_DIR/bin/tin" artifact export

  mkdir -p "${LLAMA_MODELS_DIR:-$HOME/models}"
  setup_native_agent "$with_native"

  info "Running post-bootstrap verification..."
  "$TIN_DIR/bin/tin" lock --check
  if command -v nvim >/dev/null 2>&1; then
    nvim --headless -u NONE -c 'quit'
    info "nvim: $(nvim --version | head -n 1)"
  fi
  for tool in vusted luacheck stylua; do
    if command -v "$tool" >/dev/null 2>&1; then
      info "$tool: $(command -v "$tool")"
    fi
  done

  cat <<'EOF'

[bootstrap] Workstation setup complete.

Next steps:
  1. Start a fresh login shell (`exec zsh -l`) and sign into Antigravity:
       agy login
  2. Optional — install/enable the local native agent (llama-cpp + Qwen4):
       ~/.tin/bootstrap.sh --with-native
  3. Open Neovim and run `:checkhealth agent_ui` to verify Antigravity + native llama-cpp.
EOF
}

main "$@"
