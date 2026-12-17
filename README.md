# config

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/tanvirtin/.config/master/install.sh | sh
tin install
```

```bash
brew tap tanvirtin/config https://github.com/tanvirtin/.config
brew install tanvirtin/config/tin
```

## Neovim and VGit

Run `tin recipe neovim` to install nightly Neovim and build libgit2 for VGit.
If Neovim is already installed, run `tin recipe libgit2` alone. Restart Neovim
and run `:checkhealth vgit` to check the loaded version. VGit can use the Git
CLI when the library is absent.

Neovim uses an existing checkout at `~/workspace/vgit.nvim` for development.
Set `VGIT_DIR` to select another checkout. Without a local checkout, lazy.nvim
installs the revision recorded in `lazy-lock.json`.
