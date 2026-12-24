#!/bin/sh
set -eu

TIN_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
export TIN_DIR

info() { printf '[bootstrap] %s\n' "$*"; }
die() {
  printf '[bootstrap] ERROR: %s\n' "$*" >&2
  exit 1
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
    brew install zig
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

seed_tinrc() {
  cfg_dir="$HOME/.config/tin"
  cfg="$cfg_dir/tinrc.yml"
  if [ -f "$cfg" ]; then
    info "Keeping existing $cfg"
    return 0
  fi

  name="${TIN_IDENTITY_NAME:-$(git config --global user.name 2>/dev/null || printf 'Your Name')}"
  email="${TIN_IDENTITY_EMAIL:-$(git config --global user.email 2>/dev/null || printf 'example@example.com')}"

  case "$name$email" in
  *[[:cntrl:]]*) die "Git identity must be single-line text" ;;
  esac
  name="$(printf '%s' "$name" | sed "s/'/''/g")"
  email="$(printf '%s' "$email" | sed "s/'/''/g")"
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
    - zsh
    - starship
    - zsh-autosuggestions

  editor:
    - neovim
    - libghostty-vt

  dev:
    - git
    - gh
    - ripgrep

  agents:
    - antigravity-cli
    - llama-cpp

install:
  - link
  - fonts
  - recipes: shell
  - recipes: editor
  - recipes: dev
  - recipes: agents
EOF
  info "Created $cfg"
}

seed_skills() {
  src_root="$TIN_DIR/environment/config/tin/skills"
  dst_root="$HOME/.config/tin/artifacts/skills"
  [ -d "$src_root" ] || return 0

  (
    cd "$src_root"
    find . -type f -name '*.yml' | while IFS= read -r rel; do
      rel="${rel#./}"
      dst="$dst_root/$rel"
      if [ ! -e "$dst" ]; then
        mkdir -p "$(dirname "$dst")"
        cp "$src_root/$rel" "$dst"
      fi
    done
  )
  info "Seeded tracked skills into $dst_root"
}

start_qwen4_background() {
  [ "$(uname -s)" = "Darwin" ] || return 0
  mem_bytes="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
  if [ "$mem_bytes" -lt 42949672960 ] 2>/dev/null && [ -z "${TIN_FORCE_QWEN4:-}" ]; then
    return 0
  fi

  models_dir="${LLAMA_MODELS_DIR:-$HOME/models}"
  mkdir -p "$models_dir"
  s1="$models_dir/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf"
  s2="$models_dir/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf"
  if [ -f "$s1" ] && [ -f "$s1.sha256" ] && [ -f "$s2" ] && [ -f "$s2.sha256" ]; then
    info "Qwen4-35B-A3B-UD-Q4_K_M already present in $models_dir"
    return 0
  fi

  if [ -n "${TIN_QWEN4_SYNC:-}" ]; then
    "$TIN_DIR/bin/tin" recipe qwen4 --locked
    return 0
  fi

  log="$models_dir/.qwen4-download.log"
  pid_file="$models_dir/.qwen4-download.pid"
  if [ -f "$pid_file" ]; then
    old_pid="$(cat "$pid_file" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
      info "Qwen4 download already running (pid $old_pid) -> tail -f $log"
      return 0
    fi
  fi

  if command -v caffeinate >/dev/null 2>&1; then
    nohup caffeinate -i "$TIN_DIR/bin/tin" recipe qwen4 --locked >"$log" 2>&1 </dev/null &
  else
    nohup "$TIN_DIR/bin/tin" recipe qwen4 --locked >"$log" 2>&1 </dev/null &
  fi
  pid=$!
  printf '%s\n' "$pid" >"$pid_file"
  info "Started background Qwen4 download (pid $pid) -> tail -f $log"
}

main() {
  [ "$(id -u)" != 0 ] || die "Run as the target user, never as root"
  ensure_homebrew
  ensure_zig
  install_tin_binary

  export PATH="$PATH:$TIN_DIR/bin:$HOME/.local/bin"
  seed_tinrc
  seed_skills

  info "Running tin install..."
  "$TIN_DIR/bin/tin" install --locked

  info "Exporting skills for Antigravity (~/.agents/skills)..."
  "$TIN_DIR/bin/tin" artifact export

  mkdir -p "${LLAMA_MODELS_DIR:-$HOME/models}"
  start_qwen4_background

  cat <<'EOF'

[bootstrap] Workstation setup complete.

Next steps:
  1. Start a fresh shell (`exec zsh`) and sign into Antigravity:
       agy login
  2. Monitor or resume Qwen4 download (running in background on >=40 GB Macs):
       tail -f ~/models/.qwen4-download.log
       # or run manually: tin recipe qwen4 --locked
     Once downloaded, start offline:
       llama-local
  3. Open Neovim and run `:checkhealth agent_ui` to verify Antigravity + native llama-cpp.
EOF
}

main "$@"
