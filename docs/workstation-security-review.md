# Tin workstation security review

Reviewed commit `b1fe1db67643819f3a19c78213b7d6d4466893ea` against one Darwin arm64 host. The deployment target is a fresh account using the README clone into `~/.tin` and `bootstrap.sh`. Other entry points have different effects. File references below are relative to the repository, with Neovim paths relative to `environment/config/nvim`.

**Decision — hold unattended replication on a workstation with credentials.** A disposable, unprivileged test account is appropriate. Bootstrap delegates execution to moving upstreams, the editor installs a separate toolchain, and existing local state changes behavior. There is no evidence here of a compromise.

## Remediation after the snapshot

The inventory and findings below describe the **pre-fix** commit. See [current provisioning instructions](../README.md) for the hardened workflow. The installer is now embedded in Tin. A separate trusted archive digest gates release execution. Login shell registration is manual. The recipes pin Neovim and autosuggestions, and the editor checks lazy.nvim before loading it. Native execution and editor writes ask by default. The local model launcher requires a fetch digest and checks the full shard set at startup.

On the reference Mac the eight affected Mason trees were replaced after staging with npm lifecycle scripts disabled. Installed versions were checked again with npm ls. The resolved patches were minimatch 3.1.5, 4.2.6 and 10.2.6, picomatch 2.3.2 and lodash 4.18.1. Bash and YAML language server package roots needed explicit npm overrides. All seven language servers answered initialize and Stylelint reported 17.0.0. The managed VGit checkout was replaced with its locked revision after preserving local edits. The CSV remains historical evidence.

Mason reinstalls can replace these local patches. Re-run dependency checks after upgrades. Native platform packages and external runtimes still require independent provisioning and verification.

## Findings in priority order

1. **High — install and upgrade execute code before checking provenance.** `bootstrap.sh:13–29` executes Homebrew's HEAD installer when missing. `environment/recipes/antigravity-cli.yml:8–12` pipes a live script to Bash or executes a pre-existing user binary. Linux `starship.yml:10` evaluates downloaded shell text. The latter can even return success for an empty failed download. The README CLI pipeline similarly trusts main. `engine/src/tin/core/upgrade.zig:7` defaults to master while README and the observed origin HEAD use main. `engine/src/tin/commands/upgrade.zig:127–147` downloads and invokes that script with sh. A changed publisher, ref or local executable controls user-level execution before later archive checks. Resolve a signed release manifest through a separately provisioned trust key, verify each platform artifact before execution, reject unexpected refs and stop on download failure. Prefer pre-provisioned Homebrew and vendor binaries over installer scripts that fetch more code. Never give the whole bootstrap root privileges.

2. **High — native agent tools can run with the editor user's authority without a prompt.** `lua/agent_ui/agent.lua:14,33–87` selects Antigravity by default and sets built-in auto_allow policies. Native defaults to llama-cpp. `session/SessionHub.lua:152–174` under agent_ui includes shell, Lua, edit and save in native auto-tools. `lua/agent_ui/permissions.lua:177–191` permits matching requests before asking, and the general read/write tier can also return early. A top-level native session can act on untrusted project or model content. This requires starting a session. Restricted children have additional controls. Default to read-only sessions for unfamiliar trees, require explicit confirmation for execution and writes at both decision sites, and test root, child and delegated requests. Avoid giving an editor handling untrusted files access to cloud tokens or an SSH agent. A local worker can return source text to a cloud parent.

3. **Confirmed affected packages — prioritize before opening untrusted workspaces.** I matched the following package.json versions inside the local Mason installations against published advisories. Reachability depends on how callers use the library and whether workspace input reaches those functions. These are version matches, not demonstrated attacks.

| Installed dependency               | Affected Mason directories on this Mac                                                                 | Evidence and minimum fix for the cited issue                                                                                                                                                            |
| ---------------------------------- | ------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| minimatch 10.0.1 / 4.2.3 and 3.1.2 | bash-language-server / graphql-language-service-cli                                                    | [CVE-2026-26996](https://github.com/advisories/GHSA-3ppc-4f35-3m26) pattern processing can exhaust CPU. Fixed in 10.2.1, 4.2.4 and 3.1.3 respectively.                                                  |
| picomatch 2.3.1                    | bash-language-server, css-lsp, eslint-lsp, html-lsp, json-lsp, stylelint, graphql-language-service-cli | [CVE-2026-33672](https://github.com/advisories/GHSA-3v7f-55p6-f55p) incorrect matching. Fixed in 2.3.2 on this branch. Also review [CVE-2026-33671](https://github.com/advisories/GHSA-c2c7-rcm5-vvqj). |
| lodash 4.17.21                     | yaml-language-server                                                                                   | [CVE-2025-13465](https://github.com/advisories/GHSA-xxjr-mmjv-4gpg) prototype pollution in specific path operations. Fixed in 4.17.23 for lodash.                                                       |

Rebuild the eight tool roots with current compatible patches in a staging profile, check nested versions again, test LSP and save hooks, then promote. Do not copy this host's node_modules. The minimum fixes above address individual advisories only. A separate check of [libgit2 CVE-2026-5917](https://github.com/libgit2/libgit2/security/advisories/GHSA-qqwh-747c-fpx2) places the recipe's 1.9.8 beyond the affected 1.9.0–1.9.6 range.

4. **High — code origins drift on first start and on reuse.** `lua/config/lazy.lua:1–14` loads a stable-branch clone or existing directory before any restore. `lua/plugins/git.lua:1–9` silently prefers VGIT_DIR or an existing ~/workspace/vgit.nvim. This Mac has that checkout at ab6b611391ba60f42324c30bb88edb0a729578e7 with five status entries. Its managed VGit copy is at 7fc2b35d29c2b8c4629fc3f69ec9371879fc840b. Both differ from the lock below. Confirm active runtime paths before export. Make developer overrides opt-in, pin lazy before require, use [Lazy restore](https://lazy.folke.io/usage/lockfile) in a clean profile, and pin Neovim, registry, native modules and parsers separately. Linux Neovim reuses and builds an existing Git tree without checking origin or cleanliness. Build in a fresh verified tree.

5. **High on a reused account — shell registration trusts PATH.** `bootstrap.sh:155` puts Tin and user bin directories first. `zsh.yml:16–33` takes command -v zsh, can register it through sudo tee in /etc/shells, then calls chsh. A shadow binary can become the login shell when the change branch is taken. This does not itself run that binary as root. The macOS lookup passes a home path to dscl and suppresses errors. Use the account record and a verified absolute system shell, check directory ownership and require a separate shell-change decision. Review PATH before running any step.

6. **Medium — model integrity and network boundaries.** `environment/bin/llama-local:126–159,189–217,287–307` accepts HTTP as well as HTTPS, resolves Hugging Face shorthand on main, resumes a .part by filename and creates a sidecar after replacing the destination. That detects subsequent drift only. Launch does not require verification. A missing local model falls through to -hf, which can trigger a network request. Pin a [full Hub revision](https://huggingface.co/docs/huggingface_hub/guides/download), require trusted per-shard hashes before rename and launch, enforce HTTPS across redirects and make offline mode fail closed. Keep 127.0.0.1:8080. LLAMA_HOST can widen exposure and the wrapper supplies no API key by default. Require authenticated private transport for remote use.

7. **Medium — existing data and configuration can diverge or be lost.** `install.sh:139–147,369–427` ignores untracked files and promotes whole directories including environment. A binary or separately cloned source upgrade can discard local-only files on successful backup removal. In-place source staging copies the current tree. `engine/src/tin/core/symlink.zig:100–137` uses .tin.bak and the nvim recipe uses .bak. Retain independent versioned backups including ignored files. Bootstrap preserves an existing user tinrc and seeds missing skills only. Compare effective local configuration before assuming the default plan. Use a YAML serializer for identity values interpolated at `bootstrap.sh:67–70`.

## Entry points and installation inventory

- **Workstation** — README and `bootstrap.sh:41–165`. A clean tracked checkout invokes install.sh --from-source using the local Git tree. Tracked edits instead build Tin directly in place with Zig ReleaseSafe. Verify the checkout and untracked build inputs first. Existing Zig is accepted without a version check. Use a compatible 0.17 toolchain for the VT build. [Homebrew installation prerequisites and prefixes](https://docs.brew.sh/Installation) differ between Apple Silicon and Intel. Git and developer tools must work before the initial clone.
- **CLI** — `install.sh:204–308,430–478` checks archive paths/types and SHA-256, rejects missing/mismatched checksums and supports source fallback on unavailable archives. A same-release sidecar shares the release trust boundary. `Formula/tin.rb` pins v0.1.3 hashes for macOS and Linux on ARM64 and Intel x86-64. The formula and CLI install do not seed the bootstrap workstation plan. The checked-in tinrc.yml has only placeholder identity.
- **Local material** — links .zshrc, nvim, Ghostty config and llama-local. Installs five JetBrains Mono Nerd Font Complete Mono faces from Git (Regular, Medium, Bold, Italic, Bold Italic). Seeds tin/engineering.yml and zig.yml and configures skill exports for ~/.agents, ~/.claude and ~/.config/opencode. Inspect exported instructions before trusting them. Ghostty the application is separate. Shell startup evaluates Starship, sources autosuggestions, disables Neovim file logging via /dev/null and changes the macOS mouse acceleration preference every time (`environment/config/.zshrc:8–35`).

### All 13 recipes in environment/recipes

| Recipe              | Installed component and purpose                           | Platform, trust and missing steps                                                                                                                               |
| ------------------- | --------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| zsh                 | Interactive login shell                                   | Brew or apt, potentially changes system shell list. Existing zsh may stay selected.                                                                             |
| starship            | Prompt code executed by zsh                               | Brew on Mac, live installer on Linux. Ensure it resolves before .zshrc runs.                                                                                    |
| zsh-autosuggestions | Interactive shell plugin with access to typed commands    | Unpinned zsh-users Git clone under ~/.zsh. Observed HEAD a411ef3e0992d4839f0732ebeb9823024afaaaa8.                                                              |
| neovim              | Editor, plugin host and native ACP process                | Brew HEAD install or upgrade on Mac. Linux shallow clone or pull, make into ~/.local/nvim-nightly. Links ~/.local/bin/nvim after a vim.async check.             |
| libgit2             | Nested by neovim, shared VGit library with SSH and GSSAPI | v1.9.8 checked against 22ebbe6b04048de51b74d4735de48503f9f3a7b6 before CMake. Tests disabled. Installed under ~/.local/opt/libgit2-1.9.8.                       |
| libghostty-vt       | Terminal output parser loaded in-process                  | 1.0.2 tar checked with SHA-256 1dcafa8a3357f3a6bbf4f2696e61de611400c5469518716793dfffd35f008b3e before Zig ReleaseFast build. ~/.local/share/tin/libghostty-vt. |
| git                 | Global Git identity and core.editor=nvim                  | Configuration only. Identity failures suppressed. Git must already exist for clone.                                                                             |
| gh                  | GitHub CLI with repository and account access             | Brew or apt. Authenticate separately with minimum scopes.                                                                                                       |
| ripgrep             | rg text search                                            | Brew or apt. Search output may be passed to agents.                                                                                                             |
| antigravity-cli     | agy acp, default cloud agent                              | Mutable installer into ~/.local/bin, manual agy login. Version command checks execution only.                                                                   |
| llama-cpp           | llama-server inference and llama-local wrapper            | Brew llama.cpp on Mac. Linux requires a preinstalled server. Wrapper source hardcodes ~/.tin. Model download and startup are manual.                            |
| claude-code-acp     | Optional @agentclientprotocol/claude-agent-acp 0.93.0     | Node via Brew only on Mac, npm prefix ~/.local/share/tin/claude-agent-acp. Check Claude CLI and login separately.                                               |
| codex-acp           | Optional @agentclientprotocol/codex-acp 2.14.0 plus codex | Similar Node requirement, npm prefix ~/.local/share/tin/codex-acp. Observed @openai/codex 0.176.1 in local lock.                                                |

The last two recipes are outside the ten default roots. Both expose binaries via ~/.local/bin. The repository pins the adapters but supplies no npm dependency lock for a fresh prefix. Review [npm lifecycle scripts](https://docs.npmjs.com/cli/v11/using-npm/scripts/) and use reviewed immutable dependency sets. OpenCode and Copilot have profiles without corresponding recipes. MLX, Ollama, LM Studio and vLLM require separate servers if chosen. The suggested two Qwen4-35B-A3B UD-Q4_K_M shards are manual inputs, with availability, origin, license and memory fit still to validate.

### Host requirements and platform gaps

- Preflight Git, sh, Bash, curl, tar, mktemp, awk, sed, grep, standard file tools, a C/C++ compiler, make, Zig and **shasum** for the VT recipe. The CLI installer has additional checksum fallbacks. Verify login shell tools dscl or getent, chsh and sudo. On macOS verify Command Line Tools, Brew shellenv in a new login, cmake and libssh2. Bootstrap's shellenv is process-local. A fresh .zshrc puts ~/.local/bin on PATH after initializing Starship.
- Linux uses apt-get directly (`engine/src/foundation/platform/linux.zig:13`, neovim.yml:23 and libgit2.yml:15). An ordinary user may fail during package installation. Split privileged provisioning from the user steps. Pre-provision zsh, gh, ripgrep, build-essential, cmake, ninja-build, gettext, curl, pkg-config, unzip, git, libssh2-1-dev, libssl-dev, libkrb5-dev and zlib1g-dev. The existing Linux scripts still call apt-get, so adapt that phase before unattended execution. Supply Zig, shasum and llama-server separately. Other Linux package managers have no equivalent plan here.
- Provide Node/npm, Go and Python with pip/venv for the observed installer ecosystems. Ensure Rust/Cargo and rustfmt, gofmt and zig fmt work in target projects. Check zls compatibility with Zig, especially the 0.15.1 versus 0.17.1 versions observed here. For Neovim development, the Makefile also expects LuaRocks, vusted, luacheck and StyLua. Its check targets can skip absent validators.

## Neovim first launch

`lua/plugins/lsp/mason.lua:5–34` requests a registry update at build time, ensures servers and runs the tool installer at VeryLazy with tool auto-update disabled. `lua/plugins/lsp/init.lua:34` enables clients explicitly. `lua/config/init.lua:5–89` defines 13 servers, seven tools, parsers and save hooks. Tool names resolve through the [Mason registry](https://mason-registry.dev/registry/list). Each language tool can read project data. Treat workspace configuration, local plugins and auto-formatting as code or file-write boundaries.

### Plugin inventory

20 declared plugins including the manager plus one additional lock record. Compared the 21 managed Git HEADs with lazy-lock.json. Twenty matched, with VGit the exception. Two extra local directories, render-markdown.nvim and tokyonight.nvim, are outside this lock. Presence alone does not prove activation. Native LuaSnip jsregexp and Blink fuzzy binaries were present on this machine. Verify them separately from plugin Git SHAs.

| Plugin                    | Role                                                           | Locked commit                              |
| ------------------------- | -------------------------------------------------------------- | ------------------------------------------ |
| LuaSnip                   | Snippet expansion, make install_jsregexp builds native code    | `642b0c595e11608b4c18219e93b88d7637af27bc` |
| blink.cmp                 | Completion, observed native fuzzy dylib and checksum file      | `78336bc89ee5365633bcf754d93df01678b5c08f` |
| bufferline.nvim           | Tab and buffer UI                                              | `655133c3b4c3e5e05ec549b9f8cc2894ac6f51b3` |
| conform.nvim              | Formatter dispatch on save                                     | `016802de402556da54c36bd7359b441266b01cdd` |
| friendly-snippets         | Snippet data                                                   | `b4d01b0fdf3c9a549961c2f9ffe8dc09be166219` |
| guess-indent.nvim         | Indent detection                                               | `84a4987ff36798c2fc1169cbaff67960aed9776f` |
| lazy.nvim                 | Plugin installation and execution                              | `306a05526ada86a7b30af95c5cc81ffba93fef97` |
| lualine.nvim              | Status line                                                    | `221ce6b2d999187044529f49da6554a92f740a96` |
| mason-lspconfig.nvim      | Maps LSP identifiers to Mason packages                         | `00b5473cca4db5b410ff4bae724e3b6e21f2687f` |
| mason-tool-installer.nvim | Starts tool installation                                       | `443f1ef8b5e6bf47045cb2217b6f748a223cf7dc` |
| mason.nvim                | Registry and executable management                             | `2a6940af80375532e5e9e7c1f2fc6319a1b7a69d` |
| monokai.nvim              | Theme                                                          | `759be78d722e306e4a3aac9cc0738f1be86a1ab8` |
| nvim-autopairs            | Insert-mode pair handling                                      | `3172f40c16563db871a58f20d205c710ad782311` |
| nvim-lint                 | Linter dispatch                                                | `f6230a5c06ba59e6059c14637f1dbe29a7978b9b` |
| nvim-lspconfig            | LSP defaults and client configuration                          | `ac062d0d01c019c0dbdb798968f3e5d8b35c3853` |
| nvim-treesitter           | Native grammar installation and syntax                         | `1a4f47b03dfe92d28de7d5654c67327ef008c9e6` |
| nvim-web-devicons         | File icons                                                     | `ec309a0eaff6ea967e58c275996155ab5c16938d` |
| plenary.nvim              | Locked utility library, no direct declaration found in plugins | `74b06c6c75e4eeb3108ec01852001636d85a932b` |
| snacks.nvim               | Explorer, picker and UI                                        | `882c996cf28183f4d63640de0b4c02ec886d01f2` |
| vgit.nvim                 | Git UI and native libgit2 access                               | `ab6b611391ba60f42324c30bb88edb0a729578e7` |
| which-key.nvim            | Keybinding help                                                | `3aab2147e74890957785941f0c1ad87d0a44c15a` |

### Mason receipt inventory

These are observed sources, not guaranteed versions on the next machine. The extra shfmt receipt is outside the configured twenty.

| Package                      | Client or job                           | Source recorded locally                               |
| ---------------------------- | --------------------------------------- | ----------------------------------------------------- |
| basedpyright                 | basedpyright • Python types             | `pkg:pypi/basedpyright@1.28.1`                        |
| bash-language-server         | bashls • Shell analysis                 | `pkg:npm/bash-language-server@5.6.0`                  |
| css-lsp                      | cssls • CSS                             | `pkg:npm/vscode-langservers-extracted@4.10.0`         |
| eslint-lsp                   | eslint • JS linting                     | `pkg:npm/vscode-langservers-extracted@4.10.0`         |
| goimports                    | goimports • Go import organization      | `pkg:golang/golang.org/x/tools@v0.41.0#cmd/goimports` |
| golangci-lint                | golangci-lint • Go linting              | `pkg:github/golangci/golangci-lint@v2.8.0`            |
| gopls                        | gopls • Go                              | `pkg:golang/golang.org/x/tools/gopls@v0.17.1`         |
| graphql-language-service-cli | graphql • GraphQL                       | `pkg:npm/graphql-language-service-cli@3.5.0`          |
| html-lsp                     | html • HTML                             | `pkg:npm/vscode-langservers-extracted@4.10.0`         |
| json-lsp                     | jsonls • JSON                           | `pkg:npm/vscode-langservers-extracted@4.10.0`         |
| lua-language-server          | lua_ls • Lua                            | `pkg:github/luals/lua-language-server@3.13.5`         |
| prettier                     | prettier • Web and data formatting      | `pkg:npm/prettier@3.8.1`                              |
| ruff                         | ruff • Python format and lint           | `pkg:pypi/ruff@0.14.14`                               |
| rust-analyzer                | rust_analyzer • Rust                    | `pkg:github/rust-lang/rust-analyzer@2025-01-13`       |
| shfmt                        | extra • shell formatter                 | `pkg:github/mvdan/sh@v3.10.0`                         |
| stylelint                    | stylelint • Stylesheets                 | `pkg:npm/stylelint@17.0.0`                            |
| stylua                       | stylua • Lua formatting                 | `pkg:github/johnnymorganz/stylua@v2.0.2`              |
| tree-sitter-cli              | tree-sitter-cli • Grammar build tooling | `pkg:github/tree-sitter/tree-sitter@v0.27.0`          |
| typescript-language-server   | ts_ls • JS and TypeScript               | `pkg:npm/typescript-language-server@4.3.3`            |
| yaml-language-server         | yamlls • YAML                           | `pkg:npm/yaml-language-server@1.19.2`                 |
| zls                          | zls • Zig                               | `pkg:github/zigtools/zls@0.15.1`                      |

### Tree-sitter

`lua/plugins/treesitter.lua:5–13` runs TSUpdate at build and requests installation into the data site. All 26 requested parser .so filenames were present under site/parser. Record source revisions, platform and hashes of these native modules before copying a baseline. Rebuild for the target architecture.

c, cpp, go, gomod, gowork, lua, python, rust, typescript, javascript, tsx, html, css, json, yaml, toml, markdown, markdown_inline, cmake, bash, vim, vimdoc, graphql, sql, dockerfile, zig.

### Reference machine dependency evidence

[Companion npm inventory](workstation-npm-inventory.csv) groups 708 package entries from ten Mason and two optional adapter package-lock.json files into 514 rows by name, version, integrity, install script flag and optional flag. The final field lists contributing roots separated by |, with repeats for nested copies. Entries can include optional binaries for other platforms. Integrity strings are lock metadata. No package content verification was performed. core-js carries install-script flags under css-lsp, eslint-lsp, html-lsp, json-lsp and graphql-language-service-cli.

Homebrew INSTALL_RECEIPT.json runtime dependency records follow. These capture historical install inputs, including a second Neovim and optional Node, and can differ from libraries linked today. The active Brew nvim symlink selected HEAD-aa7da04. Both pinned native library filenames were present. Rebuild rather than transplanting paths between machines.

| Local keg           | Recorded runtime dependencies                                                                                                                                                                                                                                                                                                                                       |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| cmake@4.5.1         | None recorded                                                                                                                                                                                                                                                                                                                                                       |
| gh@2.102.0          | None recorded                                                                                                                                                                                                                                                                                                                                                       |
| libssh2@1.11.1      | ca-certificates@2024-09-24, openssl@3@3.3.2                                                                                                                                                                                                                                                                                                                         |
| llama.cpp@1.2.0     | libomp@23.1.8, ggml@1.3.0, ca-certificates@2026-12-03, openssl@4@4.1.1                                                                                                                                                                                                                                                                                              |
| neovim@0.12.5_1     | libuv@1.52.1, lpeg@1.1.0, luajit@2.1.1788460057, luv@1.52.1-0, tree-sitter@0.27.0, unibilium@2.1.4, utf8proc@2.11.3, json-c@0.19, libunistring@1.4.2, gettext@1.0                                                                                                                                                                                                   |
| neovim@HEAD-aa7da04 | libuv@1.53.0, lpeg@1.1.0, luajit@2.1.1795877850, luv@1.53.0-1, tree-sitter@0.27.2, unibilium@2.1.4, utf8proc@2.12.0, json-c@0.19, libunistring@1.5, gettext@1.0                                                                                                                                                                                                     |
| node@26.15.0        | abseil@20260817.0, fmt@12.2.1, icu4c@79@79.1, simdutf@9.5.1, ada-url@4.1.1, brotli@1.2.1, c-ares@1.34.9, hdrhistogram_c@0.12.1, libffi@3.8.3, libnghttp2@1.71.0, libuv@1.53.0, llhttp@9.5.0, merve@1.2.3, nbytes@0.1.5, ca-certificates@2026-12-03, openssl@4@4.1.1, simdjson@5.4.1, readline@8.3.6, sqlite@3.55.0, uvwasi@0.0.23, lz4@1.11.1, xz@5.8.5, zstd@1.6.0 |
| ripgrep@15.2.0      | pcre2@10.47                                                                                                                                                                                                                                                                                                                                                         |
| starship@1.27.0     | None recorded                                                                                                                                                                                                                                                                                                                                                       |
| zig@0.17.1          | lz4@1.11.1, xz@5.8.4, zstd@1.6.0, llvm@22@22.1.8, lld@22@22.1.8                                                                                                                                                                                                                                                                                                     |
| zsh@5.9.2           | ncurses@6.6, pcre2@10.49                                                                                                                                                                                                                                                                                                                                            |

## Acceptance plan for each variant

1. Use a disposable user and snapshot home state. Record CPU, OS, shell, toolchain, package sources and intended Tin commit. Verify the source through an independent trusted channel. Exclude tokens, personal Git settings and existing plugin trees.
2. Resolve dependencies in staging. Capture artifact hashes, package receipts, npm locks, Python and Go dependencies, parsers and plugin revisions. Run a full advisory scan on that resolution. Review changes before promoting. Fail on a missing artifact, checksum mismatch or unexpected network fallback.
3. Compare before and after filesystem and shell state. Check the four links, five fonts, exported skills, Git globals, /etc/shells and login PATH. Start a fresh login, verify binary origins, tin help, nvim with vim.async, both FFI libraries and Git operations on a scratch repo.
4. Open Neovim using a fresh data directory, finish installs and restart offline. Inspect Lazy, Mason and checkhealth, attach each required LSP to a minimal project and exercise formatting, linting and all parser loads. Check actual plugin paths. Verify all validators are installed before make check and make test.
5. Run native inference with verified local shards and egress denied. Check loopback binding and model discovery. Verify read-only workers reject shell, Lua and edits, and privileged actions require approval according to the chosen policy. Only then authenticate cloud tools individually and test ACP with disposable data.
6. Repeat installation with a pre-existing config and unrelated local files. Validate rollback from a failed upgrade and compare the second run with the first. Require a separate successful run on Apple Silicon, Intel Mac and the intended Linux target before claiming parity.

**Verification limits.** Static source review, shell syntax checks, reference-host metadata comparison and selected advisory lookups only. No bootstrap, upgrades, package installs, remote installer execution, model loads, credential access or clean-machine runs. No complete upstream code audit, malware analysis, full CVE scan or comprehensive transitive SBOM. Package managers, native builds and first-launch downloads resolve outside this repository. No exact future machine inventory can be certified from this checkout alone.
