# config

## New Mac Setup (One Command)

```sh
git clone https://github.com/tanvirtin/.config.git ~/.tin && ~/.tin/bootstrap.sh
```

`bootstrap.sh` installs Homebrew/Zig if needed, builds `tin`, creates `~/.config/tin/tinrc.yml` (if absent), links configs/fonts, installs Neovim nightly (`libgit2`, `libghostty-vt`), `antigravity-cli`, and `llama-cpp` (`llama-local`), and exports skills to `~/.agents/skills/`.

Then:

1. Start a new shell (`exec zsh`) and sign into Antigravity: `agy login`
2. Place your standalone raw Qwen 4 `.gguf` file in `~/models/` (copied from your cloud/SSD, or downloaded once with `llama-local fetch <url|org/repo/file.gguf>` which writes a `.sha256` sidecar), then start it offline:
   ```sh
   llama-local verify
   llama-local
   ```
   (`llama-local` auto-selects a single `.gguf` in `~/models/`, runs with `--offline` + `--fit on`, Qwen sampling defaults, and 128K ctx + `q8_0` KV cache on a 48 GB M4 Pro.)
3. Open Neovim and run `:checkhealth agent_ui` to verify `antigravity` and local `native` (`llama-cpp`).

## CLI Only

```sh
curl -fsSL https://raw.githubusercontent.com/tanvirtin/.config/main/install.sh | sh
tin install
```

```sh
brew tap tanvirtin/config https://github.com/tanvirtin/.config
brew install tanvirtin/config/tin
```
