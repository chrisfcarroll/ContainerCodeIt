# ContainerCodeIt

Sandbox your agentic AI properly: in a container, with access to a single working directory, where it can work free of permissions interruption.

Your agents get work done by having only a mounted directory, typically one containing a git repo or repos, where they can work and commit. Agents are configured to skip permissions. That's the point of having them inside a container.

## Contents

- [Quick start](#quick-start) &middot; [Commands at a glance](#commands-at-a-glance) &middot; [First run](#first-run)
- [Add new agents](#add-new-agents) &middot; [Add new toolchains and languages](#add-new-toolchains-and-languages)
- CLI reference: [code-it](#code-it-options) &middot; [code-it-build](#code-it-build-options) &middot; [code-it-defaults](#code-it-defaults-options) &middot; [code-it-doctor](#code-it-doctor)
- Deep dives: [Toolchains](#toolchains) &middot; [Agents](#agents) &middot; [Locale](#locale) &middot; [Runtime detection](#runtime-detection) &middot; [Volume mounts](#volume-mounts) &middot; [Package caches](#package-caches) &middot; [Copying to the clipboard](#copying-to-the-clipboard)
- [Tab completion](#tab-completion-in-bash-zsh-powershell) &middot; [Isolating from upstream repos](#isolating-your-agent-from-upstream-origin-repos) &middot; [Rough edges](#rough-edges) &middot; [Tests](#tests)

## Prerequisites

- Docker, Apple Containers, or Windows WSL containers
- bash or PowerShell or pwsh
- Git

See also [Prerequisites for Windows](#prerequisites-for-windows).

## Quick start

`code-it` mounts the current directory (`.`) as the agent's workspace, so run it from your project directory (or pass `--work-dir` / `-workDir`):

```bash
# Run from your project directory (bash/zsh)
cd ~/my-project
/path/to/ContainerCodeIt/code-it.sh

# Or point at a project from anywhere
./code-it.sh --work-dir ~/my-project
```

```powershell
# Run from your project directory (PowerShell / pwsh)
Set-Location ~/my-project
/path/to/ContainerCodeIt/Code-It.ps1

# Or point at a project from anywhere
.\Code-It.ps1 -workDir ~/my-project
```

For daily use, add the `ContainerCodeIt` directory to your `PATH` (in `~/.bashrc`, `~/.zshrc`, or PowerShell `$PROFILE`), then run `code-it.sh` / `Code-It.ps1` directly from any repo.

### Commands at a glance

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

### Exiting a container

`Ctrl-C` or `Ctrl-D` twice in succession works in most agents. Otherwise exit a container with `Ctrl-D`.

If the agent fails, its error stays on screen until you press Enter, unless you pass `--no-wait` (`-noWait`).

### The XS Version

If you are not only appropriately paranoid but also comfortable editing your own 
Dockerfile, you will prefer [the XS version](XS/README.md), which is a much smaller, 
human-verifiable codebase for containerising your agents. It leaves you to 
manage the Dockerfile yourself.

If you are not comfortable with editing Dockerfiles, you can ask your agent to review 
this repo for exfiltration or other cyberattacks.

## First run

`code-it` first run checks for Git, asks your preferences for container runtime,
toolchains and agents, and then builds a Dockerfile image. Existing state and login can
be copied over for the contained agent to use. Copied or not, first run then sets Claude
Code to `bypassPermissions`, OpenCode to `auto-accept`, Antigravity CLI to
`always-proceed`, etc.

Use `code-it-defaults` and `code-it-build` to change your setup. 

See help with `--help` (bash) or `-help` (PowerShell).

If your desired toolchain or agent is missing, add it with `code-it-add-agent` or `code-it-add-toolchain`.

### Prerequisites for Windows

- **Script blocking**: Windows blocks PowerShell scripts by default. Allow local ones
  once, for your user: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`
- **To use wslc** WSL 2.9.3 and later. `wsl --update`, then check with `wslc version`
  (https://learn.microsoft.com/windows/wsl/tutorials/wsl-containers).
  
## Add new agents

`code-it-add-agent NAME [--url URL]` will use code-it to attempt to add agent NAME 
to your setup. The agent doing the install is prompted to first check, “is NAME a 
well-known, maintained agent with official docs and an official install channel?”.
If it passes, it will read its docs, adds the definition, add tests, extend the README, 
add completions, run the tests, then commit.

```bash
./code-it-add-agent.sh cursor --url https://docs.cursor.com/cli
./code-it-add-agent.sh cursor --dry-run     # show the prompt and command only
.\Code-It-Add-Agent.ps1 cursor -url https://docs.cursor.com/cli
```

## Add new toolchains and languages

`code-it-add-toolchain NAME [--url URL]` will use code-it to attempt to add a new
supported toolchain to your repo and image.
The agent doing the install is prompted to first check whether NAME is a well-known 
language/runtime whose toolchain installs securely (Alpine repos or the vendor's 
HTTPS distribution with checksum or signature verification where published; 
musl builds for x86_64 and aarch64; actively maintained).

It adds a `toolchains/NAME/` definition (`config` and `install.dockerfile`) exactly like
the existing ones, an optional `package-caches/NAME/` read-only cache, completions and
README, tests, and a commit.

```bash
./code-it-add-toolchain.sh java --url https://openjdk.org/install/
./code-it-add-toolchain.sh java --dry-run
.\Code-It-Add-Toolchain.ps1 java -url https://openjdk.org/install/
```

### What does the script do?

Something like this:

```bash
# docker build . -t code-it-alpine-toolchainname:latest

docker run -it --rm \
    -e CODE_AGENT=opencode \
    -e CODE_IT_WORK_DIR=/work/dev/my-repos \
    -e LANG=en_GB.UTF-8 \
    -e GIT_AUTHOR_NAME="Agent1 for $(git config --get user.name)" \
    -e GIT_AUTHOR_EMAIL="$(git config --get user.email)" \
    -e GIT_COMMITTER_NAME="Agent1 for $(git config --get user.name)" \
    -e GIT_COMMITTER_EMAIL="$(git config --get user.email)" \
    -v ~/dev/my-repos:/work/dev/my-repos \
    -v ~/.config/code-it/opencode-v2/.config/opencode:/home/agent1/.config/opencode \
    -v ~/.config/code-it/opencode-v2/.local/share/opencode:/home/agent1/.local/share/opencode \
    code-it-alpine-toolchainname:latest
```

`--dry-run` prints the exact command.

## Code-It options

`code-it.sh` and `Code-It.ps1` accept the same logical parameters:

| bash | PowerShell | Default | Description |
|---|---|---|---|
| `--agent`, `-a` | `-agent`, `-a` | `opencode`, or the saved default agent (`code-it-defaults`) | Run the agent defined in `agents/NAME`, or one of its aliases: `agy` for `antigravity-cli`, `oc` for `opencode`; only its state is mounted |
| `--list-agents` | `-listAgents` | - | List the agents in the default image and in the other code-it images, then those available to build, with their shortcut flags and aliases, and exit (`code-it-build --list-agents`) |
| `--list-toolchains` | `-listToolchains` | - | The same for toolchains (`code-it-build --list-toolchains`) |
| `--claude`, `-c` | `-claude`, `-c` | off | Shortcut for `--agent claude` |
| `--opencode`, `-o` | `-opencode`, `-o` | on (default) | Shortcut for `--agent opencode` |
| `--no-agent`, `--zsh` | `-noAgent`, `-zsh` | off | Run a plain interactive zsh in the container instead of a coding agent: no agent state is mounted and no login is needed. A prompt, `--headless`, or combining it with an agent selection is an error |
| `--prompt`, `-p`, or a bare argument | `-prompt`, or a bare argument | none | Opening prompt for the agent |
| `--headless` | `-headless` | off | Run the agent one-shot in the foreground instead of in tmux: no TTY, and the container exits with the agent's exit code |
| `--no-wait` | `-noWait` | off | If an interactive agent fails, its error stays on screen until you press Enter; with this, the container closes at once. An error with `--headless` or `--no-agent`, which never wait |
| `--` *agent-args* | *agent-args* (no separator) | none | Arguments passed to the coding agent verbatim |
| `--env`, `-e NAME[=VALUE]` (repeatable) | `-environment`, `-env`, `-e` *array* | none | Environment variable for the container; a bare `NAME` passes the host's value. See [Passing arguments to the container runtime](#passing-arguments-to-the-container-runtime) |
| `--env-file FILE` (repeatable) | `-envFile` *array* | none | File of `KEY=VALUE` environment variables for the container |
| `--run-arg ARG`, `--docker-arg ARG` (repeatable) | `-runArgs`, `-dockerArgs` *array* | none, plus `<save dir>/run-args` | One argument passed verbatim to `docker run` / `container run`; ports can be mapped this way (`--run-arg -p --run-arg 8000:3000`)  |
| `--work-dir`, `-w` | `-WorkDirToMount`, `-workDir`, `-w` | `.` | Host path mounted in the container at `/work/<parent>/<name>` (the parent's and its own names, so directories keep their names for agents' per-directory memory). A DIR whose parent is `/` mounts at `/work/<name>`; `/`, at `/work` |
| `--save-dir`, `-s` | `-saveDir`, `-s` | `~/.config/code-it` | Host path for agent state persistence |
| `--image`, `-i` | `-image`, `-i` | `code-it-alpine-<toolchains>` | Image name; derived from `--toolchain` (e.g. `code-it-alpine-node-bun`). If the derived image is missing, the most-recently built existing image whose label *contains* the requested chains is used instead; an explicit `--image` is used as-is |
| `--runtime`, `-r` | `-runtime`, `-r` | the saved default (`code-it-defaults`), else auto-detect | `docker`, `container` or `wslc`. See [Runtime detection](#runtime-detection) |
| `--locale`, `-l` | `-locale`, `-l` | `like-host` | The container's locale (`LANG`), e.g. `en_GB.UTF-8` or `en-GB`. See [Locale](#locale) |
| `--trust-work-dir`, `--no-trust-work-dir` | `-trustWorkDir`, `-trustWorkDir:$false` | off, or the saved default (`code-it-defaults`) | Tell the agent to trust the work dir, so it does not ask "do you trust this folder?". For Claude Code this sets `CLAUDE_CODE_SANDBOXED=1` (the agent's `AGENT_TRUST_ENV`). Only for code you trust: the folder's own hooks and settings then run unasked |
| `--agent-name` | `-agentName` | `Agent1` | Agent name, used for git attribution; must match the Dockerfile USER |
| `--toolchain LIST`, `-t`, `--stack` | `-toolchain LIST`, `-t`, `-stack` | none: those of `--image`, else of the saved default toolchain (`code-it-defaults`), else of the remembered/existing code-it image, else first-run | Comma-separated toolchains: `dotnet`, `node`, `bun`, `python`, `powershell`, `rust`, `go`, `clang` (aliases `js-node`/`ts-node` for `node`, `js-bun`/`ts-bun` for `bun`, `uv` for `python`, `pwsh` for `powershell`, `llvm` for `clang`; see `code-it-build --list-toolchains`) |
| `--package-caches LIST` | `-packageCaches LIST` | implied by `toolchain` | Comma-separated package repos to mount read-only: `nuget`, `npm`, `bun` |
| `--dry-run`, `-d` | `-dryRun`, `-d` | off | Print the run command without executing |

When the image derived from `--toolchain` (e.g. `code-it-alpine-dotnet`) does not
exist, `code-it` uses the most-recently built existing image whose
`code-it.toolchains` label contains every requested chain (e.g.
`code-it-alpine-dotnet-bun` for `dotnet`), and says which image it chose. If no image
contains them, it warns, builds the missing image with `code-it-build` (the requested
toolchains, package caches and locale; the default agents plus the one about to run),
then runs it. An explicit `--image` is used as-is and is an error if missing.

Otherwise `code-it` runs images; it does not rebuild them. Rebuild with `code-it-build`,
or let first run build the first one. (The old `--build-image`, `--rebuild-image` and
`--dockerfile-dir` options are gone: `code-it` chooses one agent to run, while an image
holds a set, so rebuilding from `code-it` lost the image's other agents.)

## tmux, zsh, --no-agent, -noAgent

The container includes tmux and starts a shell as well as your agent inside the container.
Press `Ctrl-B S` then use the up/down arrow keys to switch between the agent session and the shell.
Press `Ctrl-B S` again to switch back.

The shell is zsh, with some common git abbreviations defined (`gco`, `glog`, `gs`, …)

Start a container without an agent with --no-agent / -noAgent

## code-it-build options

`code-it-build.sh` and `Code-It-Build.ps1` build the image (and label it with its
toolchains and package caches). They accept the same logical parameters:

| bash | PowerShell | Default | Description |
|---|---|---|---|
| `--toolchain LIST`, `-t`, `--stack` | `-toolchain LIST`, `-t`, `-stack` | none | Toolchains to build (aliases as above). With none, the container has no toolchain; `--interactive` detects host toolchains and asks which to include |
| `--package-caches LIST` | `-packageCaches LIST` | implied by `toolchain` | Package repos to support; an explicit empty list means none |
| `--agent`, `--agents`, `-a LIST` | `-agent`, `-agents`, `-a LIST` | `opencode,claude` for parameterized builds | Agents to install, by name or alias (`agy`, `oc`); interactive setup preselects detected agents |
| `--list-agents` | `-listAgents` | - | List the agents in the default image (the one `code-it` runs without `--toolchain` or `--image`) and in each other code-it image, then those available for a new build, and exit |
| `--list-toolchains` | `-listToolchains` | - | The same for toolchains and their aliases |
| `--list-package-caches` | `-listPackageCaches` | - | List the available package caches and exit |
| `--rebuild` | `-rebuild` | off | Bump the `# last changed` dates in the Dockerfile and selected fragments to today, busting the layer cache to refresh unpinned installers (Claude Code, Bun, .NET, Alpine packages). For version-pinned installers (`opencode`, `codex`, `antigravity-cli`, `powershell`), `git pull` or update the pinned version in their `install.dockerfile` first |
| `--locale`, `-l` | `-locale`, `-l` | `like-host` | The image's locale (`LANG`). See [Locale](#locale) |
| `--image`, `-i` | `-image`, `-i` | `code-it-alpine-<chains>` | Image name to build |
| `--dockerfile-dir` | `-dockerfileDir` | script's directory | Directory containing the Dockerfile |
| `--runtime`, `-r` | `-runtime`, `-r` | the saved default (`code-it-defaults`), else auto-detect | `docker`, `container` or `wslc`. See [Runtime detection](#runtime-detection) |
| `--save-dir`, `-s` | `-saveDir`, `-s` | `~/.config/code-it` | Where the saved default runtime is read from |
| `--dry-run`, `-d` | `-dryRun`, `-d` | off | Print the build command without executing it |
| `--yes`, `-y` | `-yes`, `-y` | off | Accept detected/default interactive selections and build without asking |
| `--interactive` | `-interactive` | off | Prompt for any omitted selections; used by first-run |

With no parameters, `code-it-build` builds the plain base image (`code-it-alpine`) with
no toolchain and the default agents — a toolchain-free container is valid. `--interactive`
runs the same toolchain and agent selection used by first-run; `--yes` accepts the
detected toolchains and agents without prompting. `code-it-build --toolchain node --dry-run`
remains a non-interactive build.

The image is labelled `code-it.toolchains=<chains>` and
`code-it.package-caches=<caches>`; `code-it` reads that label to warn if the image was
built for a different toolchain set, falling back to the image-name guess for images
that predate the label.
It is also labelled `code-it.agents=<agents>` and
`code-it.agent-binaries=<agent>=<path>,...`. `code-it` refuses to run an agent the image
lacks, or one the image installed at a different path from the one its
`agents/<name>/config` now names, because the image is out of date and would run the
wrong binary. Images that predate the binaries label get a warning instead.

The included Dockerfile is based on Alpine 3.23, which uses musl, and the architecture (amd64 or aarch64)
of your host machine.

## code-it-defaults options

`code-it-defaults.sh` and `Code-It-Defaults.ps1` save your usual choices in
`<save dir>/defaults` (default `~/.config/code-it/defaults`), and each agent's default
model in the agent's own configuration under the save dir, where every run picks it up:

```bash
./code-it-defaults.sh                 # interactive: agent, models, toolchain, trust, runtime
./code-it-defaults.sh --agent claude --toolchain node,bun
./code-it-defaults.sh --trust-work-dir yes   # no "do you trust this folder?" prompt
./code-it-defaults.sh --runtime wslc  # docker, container, wslc, or none to auto-detect
./code-it-defaults.sh --model 'opencode=opencode-go/glm-5.3' --model 'claude=opus'
./code-it-defaults.sh --show          # print the saved defaults
./code-it-defaults.sh --refresh-models   # update the model list from https://models.dev
```

```powershell
.\Code-It-Defaults.ps1                # interactive
.\Code-It-Defaults.ps1 -agent claude -toolchain node,bun
.\Code-It-Defaults.ps1 -trustWorkDir yes
.\Code-It-Defaults.ps1 -runtime wslc
.\Code-It-Defaults.ps1 -model 'claude=opus'
.\Code-It-Defaults.ps1 -show
.\Code-It-Defaults.ps1 -refreshModels
```

They accept `--agent/-agent` (an alias such as `agy` saves the agent's own name; `none` clears it),
`--model/-model AGENT=MODEL` (an empty MODEL clears it),
`--toolchain/-toolchain` (`none` clears it), `--trust-work-dir/-trustWorkDir yes|no`,
`--runtime/-runtime docker|container|wslc|none`, `--show/-show`, `--refresh-models/-refreshModels`,
`--save-dir/-saveDir` and `--dry-run/-dryRun`; see `--help`.

With no parameters code-it-defaults asks, reading answers from stdin (so they can be
scripted); a blank answer keeps the current value. With any of `--agent`, `--model`,
`--toolchain`, `--trust-work-dir`, `--runtime`, it asks nothing and sets exactly those.

`code-it` uses the saved defaults only when its own options do not say:
`--agent`/`-c`/`-o` beats the saved agent, and `--toolchain` and `--image` beat the
saved toolchain — which in turn beats the remembered-image heuristic of
[Specs 09/10](Specs/10-default-first-run-or-existing-image.md) — and
`--no-trust-work-dir` / `-trustWorkDir:$false` beats a saved `trust-work-dir=yes`, and
`--runtime` beats the saved runtime, which `code-it-build` and `code-it-doctor` use too. When it launches the
saved agent it says so (`Using saved default agent: …`), because the agent brings its
own state with it: each agent's state, and its login, live in its own directory under
the save dir, so switching the default agent switches those too — opencode
keeps its login in the database under its own state directory, and its first run
there can ask you to log in
again. Models are data: the catalog offered by the interactive picker (from
`lib/models.txt`, or `<save dir>/model-catalog.txt` after `--refresh-models`) is best
effort and always incomplete, and any model string is accepted. Where opencode-go —
the provider OpenCode itself runs on — serves a model, the picker offers it as
`opencode-go/MODEL` rather than under the provider the catalog names (Claude Code,
which takes bare Anthropic model names, is unaffected). An agent whose models are
not provider/model ids offers its own list instead, from `agents/NAME/models.txt`:
Antigravity CLI's is the labels agy saves its model by, such as
`Gemini 4 Neon (Medium)`. `--show` names the
file each agent's model was set in.

## Locale

By default the container gets the host's locale, so .NET, Node.js and other tools
that read `LANG` format dates and numbers the way they do on your host.
`--locale like-host` (the default) reads, in order:

1. `LC_ALL`, then `LANG`, unless they are only `C` or `POSIX`
2. macOS: `defaults read -g AppleLocale`
3. Windows: the user's culture. PowerShell uses `Get-Culture`; Git Bash, MSYS2,
   Cygwin and WSL (whose distro `LANG` is often only `C.UTF-8`) read
   `HKCU\Control Panel\International\LocaleName` with `reg.exe`

Windows and macOS spell locales differently from Linux, so the name is translated as
best it can be, and the codeset is always UTF-8: `en-GB` becomes `en_GB.UTF-8`,
`sr-Latn-RS` becomes `sr_RS.UTF-8@latin`, `zh-Hans-CN` becomes `zh_CN.UTF-8`, and
macOS's `en_GB@rg=gbzzzz` becomes `en_GB.UTF-8`. If nothing can be told, it is
`C.UTF-8`. Pass `--locale` / `-locale` with any of those spellings to choose one.

`code-it-build` bakes the locale into the image as `LANG` (and labels the image
`code-it.locale=<locale>`); `code-it` also passes it to each run as `-e LANG=...`, so
a different `--locale` takes effect without a rebuild. Alpine's `musl-locales`
supplies the translated messages it has; musl itself has no locale-specific
collation.

## Toolchains

Toolchains, package caches and agents are data, not branches. Each toolchain is
one directory, `toolchains/<name>/`:

| File | Purpose |
|---|---|
| `config` | `key=value`: the install fragment name, host detect command(s), aliases, and any package cache it implies |
| `install.dockerfile` | a root-run, self-contained install layer (its packages, its `doas` permits) with a `# last changed YYYY-MM-DD` cache-bust line |

Package caches are the same, in `package-caches/<name>/`. `code-it-build` assembles
only the selected fragments into the Dockerfile, replacing the
`@@CODE_IT_TOOLCHAIN_INSTALLS@@` / `@@CODE_IT_PACKAGE_CACHE_INSTALLS@@` markers.
Unselected toolchains cost **nothing** in the assembled Dockerfile, which matters
because Apple's `container` builder sends it in a gRPC header and fails above ~16 KB
(`apple/container#735`): adding a toolchain does not grow every build. For the same
reason the container's entrypoint (`go.zsh`) and its `zshrc` and `tmux.conf` live in
`image-sources/` and are copied in, rather than written as heredocs; they are not
executable in the repo, so a host `PATH` that includes it cannot run them.
`code-it-build --list-toolchains` shows the toolchains in the default image and in
each other code-it image, then those defined; `--list-package-caches` shows the
package caches defined.

The launchers expose them as two comma-separated lists:

- `--toolchain` / `-toolchain` (alias `--stack` / `-stack`) — toolchains to build:
  `dotnet`, `node`, `bun`, `python`, `powershell`, `rust`, `go`, `clang`.
  There is no default list: without it,
  `code-it` uses those of `--image`, else of the remembered image, else of an existing
  code-it image, else runs the first-run setup (see below), and `code-it-build` builds
  with none (a container with no toolchain is valid).
  `js-node` and `ts-node` are aliases for `node`; `js-bun` and `ts-bun` are aliases for
  `bun`; `uv` is an alias for `python`; `pwsh` is an alias for `powershell`; `llvm` is an
  alias for `clang`. Aliases resolve to the canonical name, so
  `--toolchain ts-node` is `--toolchain node` and produces the same image name.
- `--package-caches` / `-packageCaches` — package repos whose host cache is mounted
  read-only: `nuget`, `npm`, `bun` (`package-caches/<name>/`). Default: the repos
  implied by `--toolchain`, from each toolchain's `config`
  (`dotnet`->`nuget`, `node`->`npm`; `bun` is opt-in with `--package-caches bun`, so
  `node,bun` does not mount a Bun cache unless requested). Python has no host cache mount: uv must write
  its own cache, so the container keeps it in the agent's home (`UV_CACHE_DIR`).

Each enabled toolchain also adds a passwordless `doas` rule to the container, so you (or your
agent) can install further related tools.

Adding a toolchain means adding one `toolchains/<name>/` directory (and optionally a
`package-caches/<name>/` one): no script edits. Versioned variants (`dotnet8`,
`node22`, ...) can be added the same way later.

**Swift is harder**: there is no Swift apk package for Alpine, and no native musl build of 
the toolchain is published. The supported way to build Swift for Alpine is cross-compilation 
from a glibc host (Ubuntu, Fedora, macOS) with Swift's official
[Static Linux SDK](https://www.swift.org/documentation/articles/static-linux-getting-started.html),
which produces fully-static musl binaries that run in the container as-is: build
them outside, run them here.

Subsequent calls to `code-it` with no --toolchain specified will reuse your most-used recent toolchain.

```bash

# A Bun-only sandbox with a read-only host Bun cache
./code-it-build.sh --toolchain bun --package-caches bun
./code-it.sh --toolchain bun

# Node.js and Bun, but npm only (e.g. you drive Bun through npm)
./code-it-build.sh --toolchain node,bun --package-caches npm

# Python 3 with uv ( --stack is an alias for --toolchain )
./code-it-build.sh --stack python
```

```powershell
.\Code-It-Build.ps1 -toolchain 'node,bun' -packageCaches npm
.\Code-It.ps1 -toolchain 'node,bun'
```

## Agents

```bash
./code-it-build.sh -t node --agent opencode              # a leaner image, OpenCode only
./code-it.sh -t node --agent opencode                    # run it
./code-it.sh -t node --agent codex --headless "summarise this repo"   # OpenAI Codex
./code-it.sh --agent agy                                 # Antigravity CLI, by its alias
./code-it.sh --list-agents                               # what is available
```

OpenCode (v2) keeps its binary in `~/.opencode-v2/bin` and its state under
`<save dir>/opencode-v2/` (`AGENT_SAVE_SUBDIR=opencode-v2`). The names date from when
v1 and v2 were built side by side; they are kept so existing state and images still
work.

### Multiple containers

On Docker and `wslc`, all containers share one Linux kernel, so multiple OpenCode or
Codex containers can share the same login and session database directly (OpenCode's
ephemeral `~/.local/state/opencode` is kept container-local so each container's
background service record never clashes).

On Apple's `container` runtime on macOS, each container runs in its own Linux VM.
SQLite WAL locks cannot cross VM boundaries, so two Apple containers writing the same
database would corrupt it. Under Apple `container`, `code-it` detects a running
instance and gives each additional container its own isolated copy of any directory in
`AGENT_EXCLUSIVE_DIRS` (below), carrying over credentials listed in
`AGENT_EXCLUSIVE_CARRY`. OpenCode keeps its login inside its SQLite database, so a
new Apple `container` copy starts logged out (later runs that get that copy keep its
login).

Multiple Claude agents get on fine, and multiple Antigravity CLI agents too: their
state is plain files (with no OS keyring in the container, the Antigravity CLI
keeps its Google login in files under its save dir).

### Agent definitions

Each agent is a directory, `agents/<name>/`, so adding one needs no script changes
(`code-it-add-agent` writes one for you):

- `config`: `KEY=value` lines, sourced by bash and parsed by PowerShell, one per line:

  | Key | Meaning |
  |---|---|
  | `AGENT_NAME` | The agent's name, the same as its directory |
  | `AGENT_SHORT` | Built-in shortcut letter (`c` for claude, `o` for opencode), shown by `--list-agents`. Leave empty for new agents (short flags are built into the launchers); use `AGENT_ALIASES` instead |
  | `AGENT_ALIASES` | Optional space-separated other names that `--agent`, `code-it-build --agent` and `code-it-defaults` take for it, shown by `--list-agents`: `agy` for antigravity-cli, `oc` for opencode |
  | `AGENT_COMMAND` | Its command on the host, used by first-run to detect it |
  | `AGENT_BINARY` | Its absolute path in the image |
  | `AGENT_INSTALL` | The Dockerfile fragment that installs it, usually `install.dockerfile` |
  | `AGENT_CONFIG_LABEL` | How messages name its config, e.g. `'Claude Code settings'` |
  | `AGENT_STATE_DIRS`, `AGENT_STATE_FILES` | `:`-separated paths, relative to home, kept under the save dir and mounted into the container |
  | `AGENT_SAVE_SUBDIR` | Optional subdirectory of the save dir for its state, when it would clash with another agent's |
  | `AGENT_MODEL_FILE` | Optional `path:key`: the JSON file, under the agent's save dir, whose top-level `key` holds its default model; how `code-it-defaults` sets the model. Claude: `.claude/settings.json:model`; opencode: `.config/opencode/opencode.json:model`; Antigravity CLI: `.gemini/antigravity-cli/settings.json:model` |
  | `AGENT_PERMISSIONS` | Optional space-separated `file:key.path=value` settings, files under the agent's save dir, that first-run makes whether or not it copied host state, so the agent runs without permission prompts. `true`/`false` are JSON booleans. Claude: `permissions.defaultMode=bypassPermissions` and `skipDangerousModePermissionPrompt=true` in `.claude/settings.json`; opencode: `session.permissions=autoaccept` in `.config/opencode/tui.json`; Antigravity CLI: `toolPermission=always-proceed` in `.gemini/antigravity-cli/settings.json` |
  | `AGENT_TRUST_ENV` | Optional `NAME=VALUE` environment variable set in the container when `--trust-work-dir` is enabled, so the agent skips its "do you trust this folder?" prompt (e.g. `CLAUDE_CODE_SANDBOXED=1` for Claude Code) |
  | `AGENT_EXCLUSIVE_DIRS` | Optional `:`-separated directories, from `AGENT_STATE_DIRS`, that only one container at a time may use on per-VM runtimes (Apple `container`). See [Multiple containers](#multiple-containers) |
  | `AGENT_EXCLUSIVE_CARRY` | Optional `:`-separated files, relative to home, inside those directories (credentials), copied into a run's own copy |
  | `AGENT_CMD_INTERACTIVE_PROMPT`, `AGENT_CMD_INTERACTIVE_NO_PROMPT`, `AGENT_CMD_HEADLESS_PROMPT`, `AGENT_CMD_HEADLESS_NO_PROMPT` | Its command line in each mode, where `{args}` is the arguments after `--` and `{prompt}` the opening prompt |

- `install.dockerfile`: the layers that install it, run as `agent1`. `code-it-build`
  splices the selected agents' fragments into the Dockerfile. Keep a `# last changed
  yyyy-mm-dd` comment on the install line, so `--rebuild` can bump it.

  The base Dockerfile carries the default agent (opencode) in a region marked
  `@@CODE_IT_AGENTS_BEGIN@@` ... `@@CODE_IT_AGENTS_END@@`, so building it directly,
  with no args, gives a working image with no toolchains. `code-it-build` replaces that
  whole region, so an assembled image contains exactly the agents it was asked for, and
  pre-creates each selected agent's state directories agent1-owned, so the bind mounts
  have a writable parent.
- `default-config/` (optional): files copied into the agent's save dir on first run,
  if not already there, keeping their layout.
- `models.txt` (optional): the models `code-it-defaults` offers for the agent, one per
  line, in place of the provider/model catalog, for an agent whose models are not
  provider/model ids (Antigravity CLI's are display labels).

## Agent-specific Prompts, parameters and flags

Anything you want the coding agent itself to see can be passed through the launcher.

```bash
./code-it.sh -c "explain this repo"        # opens Claude Code with that first prompt
./claude-it.sh "explain this repo"         # the same, using the claude-it alias script

# One-shot: the agent answers the prompt, exits, and the container shuts down
./code-it.sh -c --headless "run the tests and fix any failures"
./code-it.sh -o --headless "summarise the last 10 commits" > summary.txt

# Everything after -- goes to the agent verbatim
./claude-it.sh -- --continue --model opus
./claude-it.sh --headless "tidy the imports" -- --max-turns 5
```
⚠️ Note! --headless provides no feedback. You may be looking at a blank screen until the agent finishes the prompt.

```powershell
.\Code-It.ps1 -c "explain this repo"
.\Code-It.ps1 -c -headless "run the tests and fix any failures"

# PowerShell has no usable `--` for scripts, so agent flags need no separator:
# anything Code-It.ps1 does not recognise is passed to the agent
.\Claude-It.ps1 --continue --model opus
.\Claude-It.ps1 -headless -prompt "tidy the imports" --max-turns 5
```

### Passing arguments to the container runtime

Arguments go to three places: code-it's own options; the container runtime; and the
coding agent, after `--` (bash) or as unrecognised arguments (PowerShell). Runtime
arguments get their own repeatable options, one argument each, like `gcc -Xlinker`, so
nothing is word-split and quoting works the same in bash and PowerShell:

```bash
# Environment variables: a bare NAME passes the host's value, if it is set
./code-it.sh -c --env HTTPS_PROXY --env NO_PROXY=localhost,127.0.0.1
./code-it.sh -c --env-file ~/proxy.env

# Anything else docker run accepts: an option and its value are two --run-args,
# or one if joined with =
./code-it.sh -c --run-arg --network=host --run-arg --dns --run-arg 10.0.0.2 -- --continue
```

```powershell
.\Code-It.ps1 -c -env 'HTTPS_PROXY','NO_PROXY=localhost,127.0.0.1'
.\Code-It.ps1 -c -runArgs '--network=host','--dns','10.0.0.2' --continue
```

For settings every run needs, such as a proxy, put them in `<save dir>/run-args`
(default `~/.config/code-it/run-args`), as devcontainer.json's `runArgs`: one argument
per line, not quoted, `#` comments and blank lines ignored:

```text
# Behind the office proxy
-e
HTTPS_PROXY
-e
NO_PROXY
--dns=10.0.0.2
```

The file's arguments come first, then `--env`, `--env-file` and `--run-arg` in the order
given, all after code-it's own, so with docker a later `-e` of the same name wins. The
runtime arguments are passed verbatim, and docker, Apple `container` and `wslc` take
different flags, so check them against your runtime. `--env` and `--env-file` work with
all three: Docker reads a bare `-e NAME` from the host itself, and for Apple `container`
and `wslc` code-it fills in the host's value. Either way the printed command does not
show the value.

If the network problem is an HTTP proxy, Docker can also inject one into every
container from `~/.docker/config.json`
([docs](https://docs.docker.com/engine/cli/proxy/)), with no code-it options at all.

The launcher translates the prompt into each agent's own command line
([Claude Code](https://code.claude.com/docs/en/cli-reference),
[OpenCode](https://opencode.ai/v2/docs/cli/),
[Antigravity CLI](https://antigravity.google/docs/cli/reference/)):

| | interactive | `--headless` |
|---|---|---|
| Claude Code | `claude PROMPT` | `claude -p PROMPT` |
| OpenCode | `opencode --prompt PROMPT` | `opencode run --standalone PROMPT` |
| Codex | `codex PROMPT` | `codex exec --skip-git-repo-check PROMPT` |
| Antigravity CLI | `agy -i PROMPT` | `agy -p PROMPT` |

Interactively the agent still runs inside tmux. With `--headless` it runs in the
foreground with no TTY allocated (`docker run -i`), so output can be piped or redirected
and the container's exit code is the agent's.

## tab completion in bash, zsh, powershell

The `completions/` directory completes the launchers' own options, and, after `--`, the
flags of whichever agent is selected — `claude-it.sh` completes Claude Code flags,
`opencode-it.sh` completes OpenCode flags, and `--agent codex` / `--agent agy`
complete Codex / Antigravity CLI flags. Edit the flag lists in those files to add your
own favourites.

```bash
# bash: in ~/.bashrc
source /path/to/ContainerCodeIt/completions/code-it.bash
source /path/to/ContainerCodeIt/completions/code-it-build.bash
source /path/to/ContainerCodeIt/completions/code-it-add-agent.bash
source /path/to/ContainerCodeIt/completions/code-it-add-toolchain.bash
source /path/to/ContainerCodeIt/completions/code-it-first-run.bash
source /path/to/ContainerCodeIt/completions/code-it-doctor.bash
source /path/to/ContainerCodeIt/completions/code-it-defaults.bash
```

```zsh
# zsh: in ~/.zshrc, before compinit
fpath=(/path/to/ContainerCodeIt/completions $fpath)
autoload -Uz compinit && compinit
```

```powershell
# PowerShell: in $PROFILE. Parameters such as -claude, -prompt, -headless and -runtime
# complete without this; it adds the agent's own flags after -agentArgs, and the agent
# names of -agent / AGENT= prefixes of -model in Code-It-Defaults.ps1.
. /path/to/ContainerCodeIt/completions/CodeItCompletion.ps1
```
## News

`news/` holds generated summary pages, pwsh-only. `news/opencode/opencode-go-models-2026.html`
lists the models OpenCode serves with their prices, from
[models.dev](https://models.dev) — the registry OpenCode itself reads — and cites it
in the page header. Refresh the page's model list and prices with:

```bash
pwsh -File news/update-opencode-news.ps1
```

which updates the page inline (its whole table is rendered from one data array) and
the "snapshot" date. See `pwsh -File news/update-opencode-news.ps1 -help` for the
options and the link to the source of the data.

## Rough Edges

### I can't Copy and Paste

The agent runs inside tmux in the container, with `mouse on`, so tmux takes the mouse
from your terminal. A drag selects in tmux, not in your terminal, and tmux sends the
selection to your clipboard as an OSC 52 escape sequence when you let go. If your
terminal ignores OSC 52, the selection vanishes and nothing is copied. Pasting is
just typing, so ⌘V, Ctrl-Shift-V or a right-click paste normally works; it is copying
that goes wrong. See [Copying to the clipboard](#copying-to-the-clipboard) for the
whole path, and run `code-it-doctor` to check yours.

- **macOS Terminal.app** does not support OSC 52 at all. To copy, turn **View > Allow
  Mouse Reporting** (⌘R) off, drag to select, ⌘C, then turn Allow Mouse Reporting on
  again, so that tmux and the agent get the mouse back for scrolling and clicking.
- **iTerm2** ignores OSC 52 until you allow it in Settings > General > Selection.
  Holding ⌥ while you drag selects in iTerm2 itself, bypassing tmux.
- **Windows**: Windows Terminal and the VS Code terminal accept OSC 52. The old console
  window (conhost) and mintty (Git Bash, unless `AllowSetSelection=yes`) do not; in those,
  Shift-drag selects in the terminal itself.
- **Linux**: most terminals accept OSC 52, and Shift-drag selects in the terminal itself.
  Over ssh, the copy lands on the clipboard of the machine whose terminal you are looking
  at, which is usually what you want.
- **tmux or screen on the host**: a host tmux drops OSC 52 unless it has
  `set -s set-clipboard on`; screen drops it.
- **A selection is cut at the edge of the pane**, and a wrapped line copies as several
  lines. Use the agent's own copy (Claude Code's `/copy`) for long answers.
- **Pasting images** does not work: the agent looks for an image on a clipboard it
  cannot reach from the container. Save the image into the work dir and give the agent
  its path.
- To keep the mouse in your terminal for the whole session, `Ctrl-B :set mouse off` in
  the container. Your terminal then selects and copies as usual, but the mouse wheel
  no longer scrolls the agent's history.

### Other Rough Edges

- Tested mostly on MacOs and Win11.
- To update the agent harnesses, rebuild the image (`code-it-build --toolchain <chains> --rebuild` / `Code-It-Build.ps1 -toolchain <chains> -rebuild`). `--rebuild` refreshes unpinned installers (Claude Code, Alpine packages, .NET, Bun); version-pinned installers (`opencode`, `codex`, `antigravity-cli`, `powershell`) need `git pull` (or a version bump in their `install.dockerfile`) first.
- Putting .sh on the bash scripts is surely a dubious design choice.
- Git configuration and indexing on Windows
  - When Git alternates between Windows and the Linux container on a bind-mounted
    working tree, the two filesystems can report different file metadata. Git then
    rechecks files whose cached stat information no longer matches, which can make
    `git status` appear to re-index the whole repository after each switch. This 
    becomes noticeable in large repositories. 
    The image enables Git's built-in filesystem monitor and `feature.manyFiles`, and
    upgrades mounted repository indexes to index format 4 when the container starts.
    On Windows, use a recent Git for Windows (2.37 or newer) and enable the same optimizations:
    ```powershell
    git config --global core.fsmonitor true
    git config --global feature.manyFiles true
    ```
- Coding agents are a moving target, especially permissions. Full `code-it` writes
  permission-skipping settings into each agent's state directory (`bypassPermissions` for
  Claude Code, `autoaccept` / `allow` for OpenCode, `never` / `danger-full-access` for
  Codex, and `always-proceed` for Antigravity CLI); the `XS` version passes
  `--dangerously-skip-permissions` to Claude Code and `--auto` to OpenCode on the CLI.

## Runtime detection

`code-it.sh` and `Code-It.ps1` use `--runtime` (`-runtime`) if given, else the default
runtime saved in `<save dir>/defaults` as `default-runtime=` — which first run asks for,
and `code-it-defaults --runtime NAME` (`-runtime NAME`) changes, `none` clearing it.
With neither, they choose a container runtime automatically:

1. On **macOS**, they use the **Apple container CLI** (`container`) if installed
2. Otherwise they use **Docker** if installed
3. Otherwise, on **Windows**, they use WSL Containers if installed
4. Otherwise they exit with a suggestion for the best runtime to install on your platform

Or specify `--runtime docker`, `--runtime container` (macOS) or `--runtime wslc`
(Windows); `-runtime` in PowerShell.

`container` means Apple's container CLI, so it is only found, offered or accepted on
macOS. WSL installs its own container CLI on Windows as both `wslc.exe` and
`container.exe`; that `container.exe` is wslc, so code-it ignores it there, and
`--runtime container` on Windows tells you to use `wslc`.

## Volume mounts

The launcher scripts keep the chosen agent's state under one save dir (default `~/.config/code-it`, created on first run), so your sessions and logins are saved. Only the selected agent's paths (from its `agents/<name>/config`) are mounted.

| Mount point | Purpose |
|---|---|
| `/work/<parent>/<name>` | Host directory containing git repos for the agent to work on, keeping the host directory's own (and its parent's) name so agents' per-directory memory does not collide between projects |
| `/home/agent1/.claude` | Claude only: credentials, settings, permissions, memory |
| `/home/agent1/.claude.json` | Claude only: OAuth session data, MCP configs, preferences |
| `/home/agent1/.config/opencode` | OpenCode: configuration, including `opencode.json` and `tui.json`, from `<save dir>/opencode-v2/` |
| `/home/agent1/.local/share/opencode` | OpenCode: session data and provider auth database (note: `~/.local/state/opencode` is intentionally kept container-local so ephemeral `service.json` records do not clash across containers) |
| `/home/agent1/.codex` | Codex: configuration (`config.toml`), auth, and sessions |
| `/home/agent1/.gemini/antigravity-cli` | Antigravity CLI: settings, conversations, cache |
| `/home/agent1/.gemini/antigravity` | Antigravity CLI: shared agent harness state (brain, artifacts, transcripts) |
| `/home/agent1/.gemini/config` | Antigravity CLI: shared configuration (skills, workflows, MCP servers) |
| `/home/agent1/.nuget/packages-host` | **Read-only.** Host NuGet package cache (a `fallbackPackageFolder`), if `nuget` is enabled and a cache is found |
| `/home/agent1/.npm-host` | **Read-only.** Host npm cache, if `npm` is enabled and a cache is found; seeded into `~/.npm` at startup |
| `/home/agent1/.bun-host` | **Read-only.** Host Bun cache, if `bun` is enabled and a cache is found; seeded into `~/.bun/install/cache` at startup |

Alternatively, pass `--env ANTHROPIC_API_KEY` (claude), a provider API key env var
(opencode), or `--env GEMINI_API_KEY -- --settings '{"modelProvider":"gemini"}'`
(antigravity-cli: agy uses the key only with that `modelProvider`, and refuses to start
with it and no key) instead of mounting state.

## Isolating your agent from upstream origin repos

You don't need to do this if your upstream repos need credentials, because your credentials won't be available inside the container. But to isolate your upstream repo from your agents, git clone your working tree locally. Git works fine with origin repos on the local filesystem. 

This works easiest if you give the agent its own branch (to avoid the git error, 'updating the current branch in a non-bare repository is denied') as well as its own cloned repo.

```bash
mkdir ~/ReposForAgents
cd ~/ReposForAgents
git clone ~/MyRepos/Project1 # local clone of your working tree
cd Project1
git checkout -b agent1
git push --set-upstream origin agent1
```
Now the agent can only push to your own local working tree. To push upstream, you have to be in your original repo, outside the container.
```
cd ~/MyRepos/Project1
git merge agent1
git push
```

### UseIsolatedAgentRepos.ps1

`UseIsolatedAgentRepos.ps1` caters to this workflow, using a mostly-one-way dataflow.

```
. UseIsolatedAgentRepos.ps1 -defaultOriginalBranchName <defaults to main> -defaultAgentBranchName <defaults to agent1>
cd ~/ReposForAgents/Project1
updateAgentFromOrigin
cd ~/Repos/Project1
mergeFromAgent
```
“Mostly” one-way because there's also:
```
cd ~/Repos/Project1
updateAgentAndDiff
```
which helps if you want to review agent changes in your repo before merging to main. The alternative is to review agent changes in the agent's repo.


## Package caches

To avoid giving agents access to your non-public package sources, and also to avoid a myriad duplicate downloads, we can give the container read-only access to your package caches. The read-only flag prevents this becoming a way to leak out of the sandbox.

### NuGet

If you use NuGet, the launcher scripts mounts your NuGet package cache at `/home/agent1/.nuget/packages-host`, where `dotnet restore` etc can use it. NuGet downloads added in the container will go in `~/.nuget/packages` and will disappear when the container exits. (See [Managing the global packages and cache folders](https://learn.microsoft.com/en-us/nuget/consume-packages/managing-the-global-packages-and-cache-folders) to understand nuget package cache locations).

### npm

`npm` (in `--package-caches`, implied by `--toolchain node`) mounts your npm cache read-only at
`/home/agent1/.npm-host`. The container's `go.zsh` seeds its own writable `~/.npm` from
that mount at startup, so packages already downloaded on the host are reused and the
host cache is never written to.

### Bun

`bun` (in `--package-caches`) mounts your Bun cache read-only at `/home/agent1/.bun-host`,
seeded at startup into `~/.bun/install/cache` in the same way.

### PyPi, etc.

To do.

## Copying to the clipboard

Nothing in the container can reach your clipboard directly: there is no `pbcopy` in
there, and no display. A copy travels as an escape sequence, OSC 52, along this path:

```
agent (Claude Code /copy, opencode's select) or tmux mouse selection
  -> tmux in the container (set-clipboard on: passes OSC 52 on)
  -> docker / Apple container (a plain terminal stream)
  -> tmux on your host, if any (needs set -s set-clipboard on; the default drops it)
  -> your terminal, which must accept OSC 52
```

The image already does its part. When copying fails, the cause is almost always the
host end:

| Terminal | OSC 52 | To copy from the container |
|---|---|---|
| macOS Terminal.app | **not supported** | turn mouse reporting off with View > Allow Mouse Reporting (⌘R), drag, ⌘C, ⌘R again; or `Ctrl-B :set mouse off` in the container; or use another terminal |
| iTerm2 | off by default | Settings > General > Selection > *Applications in terminal may access clipboard*, or `defaults write com.googlecode.iterm2 AllowClipboardAccess -bool true` and restart iTerm2 |
| Ghostty, WezTerm, kitty, Alacritty, VS Code, Windows Terminal | on | select with the mouse: tmux copies on release, no ⌘C needed |
| mintty (Git Bash) | off by default | `AllowSetSelection=yes` in `~/.minttyrc` |

`code-it-doctor` checks all of this for you, and can try the round trip itself.

## code-it-doctor

`code-it-doctor` checks your setup and says how to fix each problem it finds: the
container runtime and its service, the image (and its tmux settings), the save dir
(including opencode's database), your git identity, and the clipboard path above: which
terminal you use and whether it accepts OSC 52, and tmux or screen on the host.

The clipboard round trip (asked for first, or `--yes`) puts a marker on your clipboard
with OSC 52, from the shell and then from tmux inside the image, and reads it back with
`pbpaste`, `wl-paste`, `xclip`, `xsel` or PowerShell; text that was on the clipboard is
restored. It is skipped over ssh, where this host's clipboard is not yours.

It exits 0 if it found no problem and 1 if it did.

```bash
./code-it-doctor.sh
./code-it-doctor.sh --yes                          # run the clipboard round trip without asking
./code-it-doctor.sh "opencode can't create a session"   # then have an agent fix it
./code-it-doctor.sh --fix --dry-run               # show the prompt and command only
```

```powershell
.\Code-It-Doctor.ps1
.\Code-It-Doctor.ps1 "opencode can't create a session"
```

With `--fix`, or a problem described in words, it then runs code-it headless on this
repository, like `code-it-add-agent`, handing the agent the problem and the report (the
agent cannot see your host). The agent investigates inside a code-it container, and
either fixes the repository, with tests and a commit, on a new branch
`doctor/<timestamp>`, or tells you exactly what to change on the host. It refuses a
dirty repository, never commits to your current branch and never pushes.

| bash | PowerShell | Default | Description |
|---|---|---|---|
| *PROBLEM* | *Problem* | none | The problem, in words; implies `--fix` |
| `--runtime`, `-r` | `-runtime`, `-r` | the saved default (`code-it-defaults`), else auto-detect | `docker`, `container` or `wslc`. See [Runtime detection](#runtime-detection) |
| `--image`, `-i` | `-image`, `-i` | the most recently used code-it image | Image to check |
| `--save-dir`, `-s` | `-saveDir`, `-s` | `~/.config/code-it` | code-it's save dir |
| `--no-live-test` | `-noLiveTest` | off | Skip the clipboard round trip |
| `--yes`, `-y` | `-yes`, `-y` | off | Run the clipboard round trip without asking |
| `--fix` | `-fix` | off | Have code-it investigate and fix what was found |
| `--agent`, `-a NAME` | `-agent`, `-a NAME` | code-it's default | Coding agent for `--fix` |
| `--repo` | `-repo` | script's directory | Repository for `--fix` |
| `--code-it` | `-codeIt` | `code-it.sh` / `Code-It.ps1` | Launcher for `--fix` |
| `--branch` | `-branch` | `doctor/<yyyymmdd-HHMMSS>` | Branch for `--fix` |
| `--dry-run`, `-d` | `-dryRun`, `-d` | off | With `--fix`, print the prompt and command only |

## Tests

No container runtime needed. The tests stub `docker`/`container`/`wslc`/`uname` on the PATH and assert on `--dry-run` output, so they run on any machine, not just inside a container.

```bash
# Linux / macOS (runs the bash suite, then the pwsh suite if pwsh is installed)
./tests/run-all-tests.sh
```

```powershell
pwsh -NoProfile -File tests/Test-CodeIt.ps1
pwsh -NoProfile -File tests/Test-CodeItDoctor.ps1
pwsh -NoProfile -File tests/Test-CodeItDefaults.ps1
pwsh -NoProfile -File tests/Test-UpdateOpencodeNews.ps1
pwsh -NoProfile -File tests/xs/Test-CodeItXS.ps1
```

- **macOS**: `./tests/run-all-tests.sh` works with the stock bash 3.2; the Apple-container detection paths are exercised via stubs, so neither Docker nor the `container` CLI needs to be installed.
- **Windows**: run the PowerShell suite; the bash suite additionally works under Git Bash or WSL. The suite stubs docker with a `.cmd` shim and only needs `git` and PowerShell 7+. To run its scenarios in Windows PowerShell 5.1, set `$env:CODE_IT_TEST_PWSH = 'powershell.exe'` first. Wherever the suite runs, it checks the scripts stay 5.1-compatible: ASCII-only, no `$PSScriptRoot` in `param()` defaults, and, if `PSScriptAnalyzer` is installed, its 5.1 compatibility rules.
