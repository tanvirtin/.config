#!/bin/zsh

WORKSPACE_PATH="$HOME/workspace"
PROFILE_PATH="$HOME/.zshrc"

export WORKSPACE_PATH
export PROFILE_PATH
export NVIM_LOG_FILE=/dev/null

function configure_homebrew {
  local brew
  for brew in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [[ -x "$brew" ]]; then
      eval "$("$brew" shellenv)"
      return
    fi
  done
}

function configure_starship {
  local binary
  for binary in /opt/homebrew/bin/starship /usr/local/bin/starship; do
    if [[ -x "$binary" ]]; then
      eval "$("$binary" init zsh)"
      return
    fi
  done
}

function configure_mise {
  local binary
  for binary in /opt/homebrew/bin/mise /usr/local/bin/mise; do
    if [[ -x "$binary" ]]; then
      eval "$("$binary" activate zsh)"
      return
    fi
  done
}

function configure_zsh_autosuggestions {
  local plugin="$HOME/.zsh/zsh-autosuggestions/zsh-autosuggestions.zsh"
  if [[ -f "$plugin" && "$(/usr/bin/git hash-object --no-filters -- "$plugin")" == b19cac73a554880196e17249b3dcc8dc07eee7dd ]]; then
    source "$plugin"
  fi
}

function configure_settings {
  if [[ "$(uname)" == "Darwin" ]]; then
    defaults write .GlobalPreferences com.apple.mouse.scaling -1
  fi
}

function main {
  configure_homebrew
  export PATH="$HOME/.local/bin:$HOME/.tin/bin:$PATH"
  configure_mise
  configure_starship
  configure_settings
  configure_zsh_autosuggestions
}

main

# opencode
export PATH=/Users/tanvirtin/.opencode/bin:$PATH
