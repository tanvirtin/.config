# tin

One-command workstation bootstrap for the `tin` environment control plane and
Neovim native agent workspace.

## Install

```sh
git clone https://github.com/tanvirtin/.config.git ~/.tin && ~/.tin/bootstrap.sh
```

```sh
brew tap tanvirtin/config https://github.com/tanvirtin/.config
brew install tanvirtin/config/tin
```

## Layout

- `engine/` — Zig 0.17 `tin` CLI and Vex compiler.
- `editor/` — Vex sources for the portable editor runtime, UI, and Neovim host
  bindings.
- `environment/` — Neovim configuration, native agent runtime, recipes, and
  workstation skills.
- `docs/vex/` — Vex language, grammar, roadmap, testing, backend, and benchmark
  documentation. Start at [docs/vex/README.md](docs/vex/README.md).
