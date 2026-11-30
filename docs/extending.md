# Extending ContainerCodeIt

Agents, toolchains, and package caches are defined as data directories so adding one normally requires no edits to the launcher or build scripts.

## Agents (`agents/<name>/`)

`code-it-add-agent NAME [--url URL]` can create a new agent definition for you on a branch. To add or edit one by hand, create `agents/<name>/`:

- `config`: `KEY=value` lines, sourced by bash and parsed by PowerShell (one key per line):

  | Key | Meaning |
  |---|---|
  | `AGENT_NAME` | Agent name, matching its directory |
  | `AGENT_SHORT` | Built-in shortcut letter (`c` for claude, `o` for opencode). Leave empty for new agents; use `AGENT_ALIASES` instead |
  | `AGENT_ALIASES` | Optional space-separated aliases accepted by `--agent`, `code-it-build --agent`, and `code-it-defaults` (e.g. `agy` for `antigravity-cli`, `oc` for `opencode`) |
  | `AGENT_COMMAND` | Command name on the host, used by first-run detection |
  | `AGENT_BINARY` | Absolute binary path inside the container image |
  | `AGENT_INSTALL` | Dockerfile fragment filename, usually `install.dockerfile` |
  | `AGENT_CONFIG_LABEL` | Human-readable config label in launcher messages (e.g. `'Claude Code settings'`) |
  | `AGENT_STATE_DIRS`, `AGENT_STATE_FILES` | `:`-separated paths relative to `$HOME`, stored under `--save-dir` and bind-mounted into the container |
  | `AGENT_SAVE_SUBDIR` | Optional subdirectory under `--save-dir` when state paths would clash (e.g. `opencode-v2` for OpenCode) |
  | `AGENT_MODEL_FILE` | Optional `path:key` JSON file under the agent's save dir where `code-it-defaults` reads/writes the default model |
  | `AGENT_PERMISSIONS` | Optional space-separated `file:key.path=value` JSON settings written on first run so the agent runs without permission prompts (`true`/`false` become JSON booleans) |
  | `AGENT_TRUST_ENV` | Optional `NAME=VALUE` env var set when `--trust-work-dir` is enabled (e.g. `CLAUDE_CODE_SANDBOXED=1`) |
  | `AGENT_EXCLUSIVE_DIRS` | Optional `:`-separated directories (subset of `AGENT_STATE_DIRS`) containing SQLite WAL databases that cannot be shared across VMs under Apple `container` |
  | `AGENT_EXCLUSIVE_CARRY` | Optional `:`-separated credential files inside `AGENT_EXCLUSIVE_DIRS` to copy into isolated Apple `container` slots |
  | `AGENT_CMD_INTERACTIVE_PROMPT`, `AGENT_CMD_INTERACTIVE_NO_PROMPT`, `AGENT_CMD_HEADLESS_PROMPT`, `AGENT_CMD_HEADLESS_NO_PROMPT` | Command templates using `{args}` (pass-through args) and `{prompt}` (opening prompt) |

- `install.dockerfile`: layers that install the agent as `agent1`. Include a `# last changed YYYY-MM-DD` comment on the install step so `code-it-build --rebuild` can bust the cache. If the binary needs Alpine libraries the base image lacks, switch to `USER root`, run `apk add --no-cache ...`, and switch back to `USER agent1`.
- `default-config/` (optional): files copied into the agent's save dir on first run if absent, preserving directory layout.
- `models.txt` (optional): one model name per line offered by `code-it-defaults` instead of the `lib/models.txt` provider/model catalog (used when an agent expects display labels rather than `provider/model` IDs).

### How builds assemble agents

The base `Dockerfile` carries the default agent (`opencode`) inside `@@CODE_IT_AGENTS_BEGIN@@` ... `@@CODE_IT_AGENTS_END@@` so building it directly works out of the box. `code-it-build` replaces that region with the selected agents' `install.dockerfile` fragments, pre-creates each agent's `AGENT_STATE_DIRS` owned by `agent1`, and labels the image with `code-it.agents` and `code-it.agent-binaries` so `code-it` refuses to run an agent the image lacks or whose binary path changed.

### Prompt translation reference

| Agent | Interactive | `--headless` |
|---|---|---|
| Claude Code | `claude PROMPT` | `claude -p PROMPT` |
| OpenCode | `opencode --prompt PROMPT` | `opencode run --standalone PROMPT` |
| Codex | `codex PROMPT` | `codex exec --skip-git-repo-check PROMPT` |
| Antigravity CLI | `agy -i PROMPT` | `agy -p PROMPT` |

## Toolchains (`toolchains/<name>/`) and package caches (`package-caches/<name>/`)

`code-it-add-toolchain NAME [--url URL]` can create a new toolchain definition on a branch. Each toolchain directory contains:

- `config`: `KEY=value` lines:
  - `TOOLCHAIN_INSTALL=install.dockerfile`
  - `TOOLCHAIN_DETECT`: `:`-separated host commands used for first-run detection
  - `TOOLCHAIN_ALIASES`: optional space-separated aliases (e.g. `js-node ts-node` for `node`)
  - `TOOLCHAIN_PACKAGE_CACHE`: optional implied package cache name (e.g. `dotnet` -> `nuget`, `node` -> `npm`; `bun` is opt-in via `--package-caches bun`)
- `install.dockerfile`: root-run, self-contained Alpine/musl install layer with a `# last changed YYYY-MM-DD` line and a passwordless `doas` rule appended to `/etc/doas.d/doas.conf` so the user or agent can install related packages in the container.

### How builds assemble toolchains

`code-it-build` splices only the selected toolchain and package-cache fragments into `@@CODE_IT_TOOLCHAIN_INSTALLS@@` and `@@CODE_IT_PACKAGE_CACHE_INSTALLS@@`, labelling the image with `code-it.toolchains`, `code-it.package-caches`, and `code-it.locale`. Unselected toolchains add nothing to the generated Dockerfile — this keeps it below Apple `container`'s ~16 KB gRPC header limit (`apple/container#735`). For the same reason, `go.zsh`, `zshrc`, and `tmux.conf` live in `image-sources/` and are `COPY`'d in rather than inlined as heredocs.

- **Package caches** (`package-caches/<name>/`): host caches are mounted **read-only** so a container can reuse downloads without leaking anything back to the host. NuGet uses `~/.nuget/packages-host` as a `fallbackPackageFolder`; npm (`~/.npm-host`) and Bun (`~/.bun-host`) are seeded into container-local caches by `image-sources/go.zsh` at startup. Python's `uv` requires a writable cache, so it stays container-local (`UV_CACHE_DIR`).
- **Swift note**: Alpine has no Swift `apk` or native musl toolchain; cross-compile static musl binaries from a glibc host using Swift's [Static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html) and run them in the container.

## Model catalog and `news/`

- `lib/models.txt` ships a default provider/model catalog for `code-it-defaults`; `code-it-defaults --refresh-models` fetches an updated copy from [models.dev](https://models.dev) into `<save dir>/model-catalog.txt`.
- `news/update-opencode-news.ps1` (PowerShell-only) refreshes `news/opencode/opencode-go-models-2026.html` from models.dev.

## Architecture notes & testing

- Read [HumansAndAgents.md](../HumansAndAgents.md) and `Specs/` for design conventions and historical specs.
- Run `./tests/run-all-tests.sh` (Linux/macOS; works with stock macOS bash 3.2 and stubs all container runtimes).
- PowerShell scripts must remain **Windows PowerShell 5.1 compatible**: pure ASCII (no UTF-8 BOM or non-ASCII punctuation) and no `$PSScriptRoot` in `param()` defaults. On Windows, set `$env:CODE_IT_TEST_PWSH = 'powershell.exe'` to run scenarios under 5.1.
