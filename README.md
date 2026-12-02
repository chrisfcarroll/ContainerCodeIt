# ContainerCodeIt

Sandbox your agentic AI properly: in a container, with access to a single working directory, where it can work free of permissions interruption.

Your agents get work done by having only a mounted directory, typically one containing a git repo or repos, where they can work and commit. Agents are configured to skip permissions — that's the point of running them inside a container.

## Contents

- [Prerequisites](#prerequisites) &middot; [Quick start](#quick-start) &middot; [Commands at a glance](#commands-at-a-glance)
- [Everyday usage](#everyday-usage) &middot; [Adding new agents and toolchains](#adding-new-agents-and-toolchains) &middot; [Extending ContainerCodeIt](#extending-containercodeit)
- [Isolating from upstream repos](#isolating-your-agent-from-upstream-origin-repos) &middot; [Tab completion](#tab-completion) &middot; [Troubleshooting & rough edges](#troubleshooting--rough-edges) &middot; [Tests](#tests)

## Prerequisites

- Apple Containers, or Windows WSL containers, or Docker, or compatible.
- bash, PowerShell, or pwsh
- Git is assumed but not required *(for instance, your `user.name`/`user.email` are forwarded to the container)*

**Windows notes:**
- Permit local PowerShell scripts once for your user: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`
- WSL containers require WSL 2.9.3+ (`wsl --update` and verify with `wslc version`).

## Quick start

`code-it` mounts the current directory (`.`) as the agent's workspace, so run it from your project directory (or pass `--work-dir` / `-workDir`):

```bash
/path/to/ContainerCodeIt/code-it.sh  # bash
/path/to/ContainerCodeIt/Code-It.ps1 # PowerShell/pwsh
```

For daily use, add the `ContainerCodeIt` directory to your `PATH` (in `~/.bashrc`, `~/.zshrc`, or PowerShell `$PROFILE`).

**On first run**, `code-it` asks for your preferred container runtime, toolchains, and agents, optionally copies your existing host logins into `~/.config/code-it`, configures each agent to skip permission prompts, and builds the image.

**Inside the container:**
- The container runs your agent inside `tmux` alongside a `zsh` shell (with git aliases like `gs`, `gco`, `glog`). Press `Ctrl-B S` and use the arrow keys to switch between the agent and the shell.
- Exit most agents with `Ctrl-C` or `Ctrl-D` twice. If an interactive agent fails, its error stays on screen until you press Enter unless you pass `--no-wait` (`-noWait`).

> Are you both appropriately paranoid and also comfortable maintaining your own Dockerfile? You may prefer [the XS version](XS/README.md) — a much smaller, human-verifiable codebase.

## Commands at a glance

| bash | PowerShell | Purpose |
|---|---|---|
| `code-it.sh` | `Code-It.ps1` | Launch a coding agent (or `--no-agent` zsh shell) in a container |
| `claude-it.sh` / `opencode-it.sh` | `Claude-It.ps1` / `OpenCode-It.ps1` | Shortcuts for `code-it --claude` and `code-it --opencode` |
| `code-it-first-run.sh` | `Code-It-FirstRun.ps1` | Interactive first-time setup (runtime, toolchains, agents, login copy) |
| `code-it-build.sh` | `Code-It-Build.ps1` | Build or rebuild an image with chosen toolchains, caches, and agents |
| `code-it-defaults.sh` | `Code-It-Defaults.ps1` | Save default agent, per-agent models, toolchain, trust, and runtime |
| `code-it-doctor.sh` | `Code-It-Doctor.ps1` | Diagnose setup and clipboard (OSC 52) issues, or fix them with `--fix` |
| `code-it-add-agent.sh` | `Code-It-Add-Agent.ps1` | Have an in-container agent add a new agent definition on a branch |
| `code-it-add-toolchain.sh` | `Code-It-Add-Toolchain.ps1` | Have an in-container agent add a new toolchain definition on a branch |
| - | `UseIsolatedAgentRepos.ps1` | Helper functions for a local-clone Git workflow isolated from remotes |
| `XS/code-it.sh` | `XS/Code-It.ps1` | Minimal, self-maintained Dockerfile version ([XS README](XS/README.md)) |

Run any script with `--help` (bash) or `-help` (PowerShell) for its full option list, and pass `--dry-run` (`-dryRun`) to inspect the exact container command without running it. [docs/running.md](docs/running.md) covers saved defaults, the run-args file, what each agent mount holds, and host package caches in more detail.

## Everyday usage

### Agents, prompts, and headless runs

Only the selected agent's state (under `~/.config/code-it`) and your working directory (`/work/<parent>/<name>`) are mounted into the container.

```bash
./code-it.sh --list-agents                              # installed + available agents
./code-it.sh -c "explain this repo"                     # Claude Code with opening prompt
./code-it.sh --agy                                      # Antigravity CLI (shortcut for --agent agy)
./code-it.sh --agent codex                              # OpenAI Codex (aliases: agy, oc)
./code-it.sh --no-agent                                 # plain zsh shell, no agent state mounted

# One-shot headless run (no TTY; output can be piped, exits with the agent's exit code)
./code-it.sh -o --headless "summarise the last 10 commits" > summary.txt

# Pass flags through to the agent after -- (works in bash and interactive PowerShell;
# in PowerShell, unrecognised --flags also pass through directly, or use -agentArgs '-c')
./claude-it.sh -- --continue --model opus
```

> Note: `--headless` produces no interactive progress output until the agent finishes.

### Toolchains, images, and defaults

The base image is Alpine 3.23 (musl) for your host architecture. Use `code-it-build` to build images with the toolchains and agents you need, and `code-it-defaults` to save your defaults and per-agent models:

```bash
./code-it-build.sh --list-toolchains                    # dotnet, node, bun, python, powershell, rust, go, clang
./code-it-build.sh -t node,bun --agent opencode,claude  # build a custom image
./code-it-build.sh -t node --rebuild                    # refresh unpinned installers & Alpine packages

./code-it-defaults.sh                                   # interactive: agent, models, toolchain, trust, runtime
./code-it-defaults.sh --agent claude --toolchain node --trust-work-dir yes
./code-it-defaults.sh --show
```

- **Runtime & locale**: auto-detects Apple `container` on macOS, else `docker`, else `wslc` on Windows (`--runtime` or `code-it-defaults` overrides it). Your host locale is forwarded automatically as `LANG` (`--locale` overrides it).
- **Read-only package caches**: `nuget` (implied by `dotnet`), `npm` (implied by `node`), and `bun` (opt-in via `--package-caches bun`) mount your host package cache read-only so downloads are reused without letting the container write back to your host.

### Environment variables, ports, and proxies

```bash
# Pass host env vars (bare NAME) or explicit KEY=VALUE; or load a file
./code-it.sh -c --env HTTPS_PROXY --env NO_PROXY=localhost,127.0.0.1 --env-file ~/proxy.env

# Pass flags verbatim to docker run / container run (e.g. port mapping, DNS)
./code-it.sh -c --run-arg -p --run-arg 8000:3000 --run-arg --dns=10.0.0.2
```

For settings every run needs (like a corporate proxy), put one argument per line in `~/.config/code-it/run-args` (`#` comments and blank lines are ignored). You can also pass an API key via `--env` (`ANTHROPIC_API_KEY`, a provider key for OpenCode, etc.) instead of keeping logins in the save dir.

### Multiple containers

- **Docker and `wslc`**: all containers share one Linux kernel, so multiple OpenCode or Codex containers share the same login and session database directly (OpenCode's ephemeral `~/.local/state/opencode` stays container-local so `service.json` never clashes).
- **Apple `container` (macOS)**: each container runs in its own Linux VM, where SQLite WAL locks cannot cross VM boundaries. `code-it` automatically gives concurrent OpenCode/Codex runs an isolated copy of their database directory so nothing is corrupted (OpenCode keeps its login inside that database, so a new slot starts logged out; Codex carries `auth.json` over).
- **Claude Code and Antigravity CLI** store plain files and run concurrently on every runtime.

## Adding new agents and toolchains

`code-it-add-agent` and `code-it-add-toolchain` launch a headless agent inside a container to vet an official install channel, add the data definition, tests, and completions on a new git branch, and commit (never pushing):

```bash
./code-it-add-agent.sh cursor --url https://docs.cursor.com/cli
./code-it-add-toolchain.sh java --url https://openjdk.org/install/
```

```powershell
.\Code-It-Add-Agent.ps1 cursor -url https://docs.cursor.com/cli
.\Code-It-Add-Toolchain.ps1 java -url https://openjdk.org/install/
```

## Extending ContainerCodeIt

See [docs/extending.md](docs/extending.md).

This project is just a bunch of scripts. Ask your agent to modify as you wish.

## Isolating your agent from upstream origin repos

If your upstream remotes require credentials, the container already cannot push to them. To also isolate your main working tree from agent commits, clone your repo locally on a dedicated branch:

```bash
mkdir ~/ReposForAgents && cd ~/ReposForAgents
git clone ~/MyRepos/Project1
cd Project1 && git checkout -b agent1 && git push --set-upstream origin agent1
```

The agent can then only push to your local clone; review and merge back from `~/MyRepos/Project1` (`git merge agent1 && git push`). On PowerShell, dot-source `UseIsolatedAgentRepos.ps1` for helper functions (`updateAgentFromOrigin`, `mergeFromAgent`, `updateAgentAndDiff`).

## Tab completion

The `completions/` directory completes launcher flags and, after `--`, the selected agent's flags:

```bash
# bash (~/.bashrc)
for f in /path/to/ContainerCodeIt/completions/*.bash; do source "$f"; done
```

```zsh
# zsh (~/.zshrc, before compinit)
fpath=(/path/to/ContainerCodeIt/completions $fpath)
autoload -Uz compinit && compinit
```

```powershell
# PowerShell ($PROFILE)
. /path/to/ContainerCodeIt/completions/CodeItCompletion.ps1
```

## Troubleshooting & rough edges

Run `./code-it-doctor.sh` (`.\Code-It-Doctor.ps1`) to diagnose runtime, image, save-dir, git identity, and clipboard issues — or pass `--fix` (or describe a problem in words) to have an in-container agent investigate on a new branch.

### Copying to the clipboard (OSC 52)

Pasting (`⌘V` / `Ctrl-Shift-V`) works normally, but copying from inside the container travels over OSC 52 through `tmux` to your terminal. If dragging to select doesn't copy:

| Terminal | OSC 52 | How to copy |
|---|---|---|
| Ghostty, WezTerm, kitty, Alacritty, VS Code, Windows Terminal | on | Drag to select — `tmux` copies on release (no `⌘C` needed) |
| iTerm2 | off by default | Settings > General > Selection > *Applications in terminal may access clipboard* (or Option-drag) |
| macOS Terminal.app | unsupported | Toggle View > Allow Mouse Reporting (`⌘R`), select & `⌘C`, then toggle back — or use another terminal |
| mintty (Git Bash) | off by default | Add `AllowSetSelection=yes` to `~/.minttyrc`, or Shift-drag |
| Host `tmux` | drops by default | Add `set -s set-clipboard on` to your host `~/.tmux.conf` |

For long multi-line answers, use the agent's own copy command (e.g. Claude Code's `/copy`), or disable container mouse capture with `Ctrl-B :set mouse off`. Pasting images from the host clipboard does not work — save the image into the work dir and give the agent its path.

### Other rough edges

- **Updating agents**: run `code-it-build -t <chains> --rebuild` for unpinned installers (Claude Code, Alpine packages, .NET, Bun); version-pinned installers (`opencode`, `codex`, `antigravity-cli`, `powershell`) need `git pull` or a version bump in their `install.dockerfile` first.
- **Slow `git status` on Windows**: alternating between Windows Git and the Linux container on a bind mount invalidates Git's stat cache. The image enables `core.fsmonitor`, `feature.manyFiles`, and index v4; enable the same on Windows (Git 2.37+):
  ```powershell
  git config --global core.fsmonitor true
  git config --global feature.manyFiles true
  ```
- Tested mostly on macOS and Windows 11. Coding agents are a moving target (especially permission flags). Putting `.sh` on bash scripts is surely a dubious design choice.

## Tests

No container runtime needed — tests stub `docker`, `container`, and `wslc` on `PATH`:

```bash
./tests/run-all-tests.sh                       # bash + pwsh suites (Linux / macOS)
```

```powershell
pwsh -NoProfile -File tests/Test-CodeIt.ps1    # PowerShell suite (Windows; see tests/ for others)
```
