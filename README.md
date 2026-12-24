# config

## New Mac Setup (One Command)

```sh
git clone https://github.com/tanvirtin/.config.git ~/.tin && ~/.tin/bootstrap.sh
```

`bootstrap.sh` installs Homebrew/Zig if needed, builds `tin`, creates `~/.config/tin/tinrc.yml` (if absent), links configs/fonts, installs Neovim nightly (`libgit2`, `libghostty-vt`), `antigravity-cli`, and `llama-cpp` (`llama-local`), and exports skills to `~/.agents/skills/`.

Then:

1. Start a new shell (`exec zsh`) and sign into Antigravity: `agy login`
2. Download Unsloth `Qwen4-35B-A3B-UD-Q4_K_M` (2 standalone raw shards, **35.18 GB** total) into `~/models/` (with `.sha256` sidecars for cloud backup):

   ```sh
   llama-local fetch unsloth/Qwen4-35B-A3B-GGUF/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf
   llama-local fetch unsloth/Qwen4-35B-A3B-GGUF/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf
   llama-local verify
   llama-local
   ```

   Direct browser download links (drop both files into `~/models/`):
   - Shard 1 (23.66 GB): https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf?download=true
   - Shard 2 (11.52 GB): https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf?download=true
   - Repo: https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/tree/main/UD-Q4_K_M

   (`llama-local` auto-selects shard 1, runs with `--offline` + `--fit on`, Qwen sampling defaults, and 128K ctx + `q8_0` KV cache on a 48 GB M4 Pro.)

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
