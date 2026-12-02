# How code-it runs

Reference detail for `code-it.sh` / `Code-It.ps1`. For the option list, run `--help` (bash) or `-help` (PowerShell); for everyday use, see the [README](../README.md).

## Saved defaults

Defaults saved by `code-it-defaults` fill in whatever the command line does not say:

- **Agent**: `--agent`, `--claude`, `--opencode` and `--agy` win over the saved default agent.
- **Toolchain**: `--toolchain` and `--image` win over the saved default toolchain, which in turn beats the remembered-image heuristic (`SAVE-DIR/image-history`).
- **`--trust-work-dir`** and **`--runtime`**.

Each agent's model comes from its own configuration under the save dir (`AGENT_MODEL_FILE`); run `code-it-defaults` to set it there.

## Prompts and pass-through arguments

The prompt and any arguments after `--` are translated into each agent's own command line from the `AGENT_CMD_*` templates in `agents/<name>/config`. See the [prompt translation table](extending.md#prompt-translation-reference).

## The run-args file

`SAVE-DIR/run-args` (default `~/.config/code-it/run-args`), if it exists, holds container run arguments for every run, like `devcontainer.json`'s `runArgs`: one argument per line, not quoted; blank lines and lines starting with `#` are ignored.

```text
# Behind the office proxy
-e
HTTPS_PROXY
--dns=10.0.0.2
```

These come after code-it's own run arguments and before `--env`, `--env-file` and `--run-arg`, so with Docker a later `-e` of the same name wins.

## Agent state mounts

Volume mounts preserve the selected agent's state between container runs, so you can destroy the container and start a new one without logging in again. Only the paths in that agent's `AGENT_STATE_DIRS` and `AGENT_STATE_FILES` are mounted, from `SAVE-DIR` (or `SAVE-DIR/AGENT_SAVE_SUBDIR`):

| Agent | Mounted from the save dir | Contains |
|---|---|---|
| Claude Code | `~/.claude/`, `~/.claude.json` | Credentials, settings, memory, sessions; OAuth session data, MCP config, preferences |
| OpenCode | `~/.config/opencode/`, `~/.local/share/opencode/` (under `opencode-v2/`) | Configuration (`opencode.json`, `tui.json`); data, sessions and login |
| Codex | `~/.codex/` | Configuration (`config.toml`), login (`auth.json`), sessions |
| Antigravity CLI | `~/.gemini/antigravity-cli/`, `~/.gemini/antigravity/`, `~/.gemini/config/` | Settings, login and session data |

`agents/<name>/config` is the source of truth; this table describes the shipped agents. `--no-agent` mounts no agent state.

Instead of keeping logins in the save dir, you can pass an API key with `--env` (e.g. `ANTHROPIC_API_KEY` for Claude Code, or a provider key for OpenCode).

Git author name and email are captured from the environment or your git config.

## Concurrent runs under Apple `container`

Under Apple's container runtime, each container runs in its own VM, and SQLite WAL databases cannot be shared across VMs. So only one container at a time may use an agent's `AGENT_EXCLUSIVE_DIRS` (OpenCode's and Codex's databases). When another Apple container run is using them, code-it warns and mounts a copy of its own, `SAVE-DIR/.code-it-instances/<agent>/<n>/...`, with the agent's credentials (`AGENT_EXCLUSIVE_CARRY`) copied in. Sessions made there stay in that copy.

Under Docker and `wslc`, containers share one Linux kernel and share agent state directly.

## Host package caches

Host package caches are mounted read-only (never written) for the package repos in `--package-caches` when a cache is found on the host, so downloads are reused:

| Cache | Mounted at | Notes |
|---|---|---|
| `nuget` | `~/.nuget/packages-host` | A `fallbackPackageFolder`. The host cache is looked up from `NUGET_PACKAGES`, then the `globalPackagesFolder` setting in the user-level `NuGet.Config`, then the default `~/.nuget/packages` |
| `npm` | `~/.npm-host` | Seeded into the container's own `~/.npm` at startup |
| `bun` | `~/.bun-host` | Seeded into `~/.bun/install/cache` at startup |

`code-it-build --list-package-caches` lists the caches defined in `package-caches/`.
