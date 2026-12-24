# config

## Workstation setup

Use a normal user account. Install Git, developer tools and Homebrew on macOS from verified distributions. Provision the Antigravity executable at `~/.local/bin/agy`. Obtain its platform-specific SHA-256 independently and export it as `TIN_AGY_SHA256`. Never use the hash of an unverified download as its own expected value.

```sh
git clone https://github.com/tanvirtin/.config.git ~/.tin
git -C ~/.tin checkout --detach "${TIN_SOURCE_COMMIT:?set the reviewed full commit}"
~/.tin/bootstrap.sh
```

Bootstrap builds Tin, seeds a missing user configuration, links configs and fonts, installs the pinned Neovim source with libgit2 and libghostty-vt, verifies agy, sets up llama.cpp on macOS and exports skills. Existing user configuration controls subsequent runs. Login shell changes are manual. Use `chsh -s /bin/zsh` only after checking the system shell list.

On Debian-family Linux, have an administrator provision zsh, gh, ripgrep, fontconfig, build-essential, cmake, ninja-build, gettext, curl, pkg-config, unzip, git, shasum, libssh2-1-dev, libssl-dev, libkrb5-dev and zlib1g-dev first. Provide Zig 0.17, llama-server and /usr/local/bin/starship, with the trusted digest in `TIN_STARSHIP_SHA256`. The default build does not provision other Linux package managers.

For Neovim, install Node/npm, Python with pip and venv, Go, Rust and the project toolchains you need. Run `:Lazy restore` on a fresh profile. Update the pinned lazy.nvim revision in lua/config/lazy.lua alongside lazy-lock.json. Set VGIT_DIR only to opt into a trusted developer checkout. After Mason installs and upgrades, run `node ~/.tin/environment/bin/check-mason.mjs` to check the three dependency families from the [workstation review](docs/workstation-security-review.md). The check returns an error for older versions or unreviewed major releases. It covers the default profile or an explicit Mason packages directory. Agent writes and execution now ask by default. Keep auto_allow disabled for untrusted projects.

Next steps

1. Start a new shell (`exec zsh`) and sign into Antigravity: `agy login`
2. On macOS with >=40 GB RAM, `bootstrap.sh` automatically runs the `qwen4` recipe (`environment/recipes/qwen4.yml`) to download and SHA-256-verify both pinned Unsloth `Qwen4-35B-A3B-UD-Q4_K_M` shards (**35.18 GB** total, commit `3260a77d6f04ad2a5b227b1915b6a1d148140fad`) into `~/models/` with `.sha256` sidecars (resumable and idempotent). Start it offline with:

   ```sh
   llama-local
   ```

   You can also run `tin recipe qwen4 --locked` standalone, or import pre-downloaded shards with `LLAMA_SHA256=... llama-local import <file>`. Once migrated, remove `environment/recipes/qwen4.yml` (and `- qwen4` from `bootstrap.sh`) and refresh `tin lock`.

   (`llama-local` auto-selects shard 1, runs with `--offline` + `--fit on`, Qwen sampling defaults, and 128K ctx + `q8_0` KV cache on a 48 GB M4 Pro.)

3. Open Neovim and run `:checkhealth agent_ui` to verify `antigravity` and local `native` (`llama-cpp`).

## YAML lockfiles

Tin discovers recipes by name, with personal recipes taking precedence. The portable [lockfile](environment/tin.lock.yml) records their origins and SHA-256 digests. A project can optionally declare additional files in [lock-inputs.yml](environment/lock-inputs.yml), relative to the environment directory. Files are hashed in chunks. Tin rejects missing files, duplicate paths, symlinks in declared paths, path traversal and circular recipe references.

| Command                    | Behavior                                                                                  |
| -------------------------- | ----------------------------------------------------------------------------------------- |
| `tin lock`                 | Generate or refresh a portable lock after reviewing changes.                              |
| `tin lock --check`         | Verify local inputs and lock structure without installing or running version probes.      |
| `tin lock --capture`       | Record versions from this machine for enabled install and probe steps across the catalog. |
| `tin install`              | Automatically use the lock when present.                                                  |
| `tin install --locked`     | Require a lock before applying the plan. Bootstrap uses this mode.                        |
| `tin recipe NAME --locked` | Require a lock for one recipe and its nested dependencies.                                |

Commit the reviewed YAML alongside its inputs. A matching lock assumes a trusted source checkout. A lock covers all effective recipes, including optional ones. A changed personal override therefore needs a fresh lock. Recipe references must be static in locked mode. Tin reads the verified recipes into memory before running steps.

### Provider versions

The shared lock stays portable. Use `tin lock --capture` in a separate deployment checkout to bind its lock to the current OS and architecture. Capture runs version probes and requires the relevant packages to be installed. A captured lock must be refreshed with the same flag. Brew and Debian packages declared with `install` use the platform adapter. Other installers can declare a probe as an argument list.

```yaml
name: example
steps:
  - run: ./install-example
    probe: [example, --version]
```

Use a probe that prints one stable, non-sensitive line and fails when the tool is absent. With a captured version, Tin skips matching steps, stops on an existing mismatch, and checks the result after installation. A provider can install a different version before the final check fails. Tin does not roll back provider changes or resolve transitive dependencies. Arbitrary shell steps without probes are covered by recipe hashes only. Personal tinrc values and undeclared files remain outside the lock.

## CLI Only

Run the reviewed checkout's `./install.sh --from-source` or choose the formula below. For a binary install, set `TIN_ARCHIVE_SHA256` to the independently verified release archive digest and run `./install.sh --from-binary --version "$TAG"`. The release sidecar must also match. Remote source builds require a trusted `TIN_SOURCE_COMMIT` or a locally resolved tag. Tin upgrades run the installer embedded in the built binary. Review and move `$TIN_DIR/.tin-previous` after a replacement before upgrading again.

```sh
brew tap tanvirtin/config https://github.com/tanvirtin/.config
brew install tanvirtin/config/tin
```
