#!/usr/bin/env bash
#
# Tests for code-it.sh and its alias scripts.
#
# No container runtime is required: the tests place stub `docker`, `container` and
# `uname` executables on the PATH and run the scripts with --dry-run, asserting on
# the printed run command. Run with:
#   ./tests/test-code-it.sh

set -uo pipefail

tests_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script_dir=$(dirname "$tests_dir")
code_it="$script_dir/code-it.sh"
# shellcheck source=../lib/code-it-common.sh
. "$script_dir/lib/code-it-common.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

assert() {
    local desc="$1"; local ok="$2"
    if [[ "$ok" == "0" ]]; then
        echo "  ok: $desc"
        pass=$((pass+1))
    else
        echo "  FAIL: $desc"
        fail=$((fail+1))
    fi
}

assert_contains() {
    local desc="$1"; local haystack="$2"; local needle="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        assert "$desc" 0
    else
        assert "$desc (missing: $needle)" 1
    fi
}

# ---------------------------------------------------------------------------
# Stub runtimes
# ---------------------------------------------------------------------------
stub_docker="$tmp/stub-docker"
mkdir -p "$stub_docker"
cat > "$stub_docker/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) [ -n "${STUB_IMAGES_FAIL:-}" ] && exit 1; echo "code-it-alpine-dotnet-node:latest" ;;
    image)  case "$2" in inspect) case "$*" in *code-it.agent-binaries*) echo "${STUB_IMAGE_AGENT_BINARIES-}" ;; *code-it.agents*) echo "${STUB_IMAGE_AGENTS-}" ;; *) echo "${STUB_IMAGE_TOOLCHAINS-dotnet,node}" ;; esac ;; *) echo "stub docker: $*" ;; esac ;;
    build)  [ -n "${STUB_BUILD_FAIL:-}" ] && exit 3; echo "STUB-DOCKER-BUILD $*" ;;
    run)    echo "STUB-DOCKER-RUN $*" ;;
    *)      echo "stub docker: $*" ;;
esac
EOF
chmod +x "$stub_docker/docker"

stub_container="$tmp/stub-container"
mkdir -p "$stub_container"
cat > "$stub_container/container" <<'EOF'
#!/bin/sh
case "$1" in
    image)  case "$2" in
                ls)      if [ -n "${STUB_CONTAINER_DOWN:-}" ] && [ ! -e "$STUB_CONTAINER_DOWN" ]; then
                             echo "Error: interrupted: XPC connection error: Connection invalid" >&2; exit 1
                         fi
                         echo "code-it-alpine-dotnet-node  latest" ;;
                inspect) case "$*" in *code-it.agent-binaries*) echo "${STUB_IMAGE_AGENT_BINARIES-}" ;; *code-it.agents*) echo "${STUB_IMAGE_AGENTS-}" ;; *) echo "${STUB_IMAGE_TOOLCHAINS-dotnet,node}" ;; esac ;;
                *)       echo "stub container: $*" ;;
            esac ;;
    system) [ "$2" = start ] || { echo "stub container: $*"; exit 0; }
            [ -n "${STUB_CONTAINER_START_FAIL:-}" ] && exit 1
            [ -n "${STUB_CONTAINER_DOWN:-}" ] && : > "$STUB_CONTAINER_DOWN"
            echo "STUB-CONTAINER-SYSTEM-START" ;;
    build)  echo "STUB-CONTAINER-BUILD $*" ;;
    run)    echo "STUB-CONTAINER-RUN $*"; printf '[%s]' "$@"; echo ;;
    *)      echo "stub container: $*" ;;
esac
EOF
chmod +x "$stub_container/container"

# Stub of WSL's container CLI. Like the real wslc, its image list --format json is one
# compact object per line and its image inspect is a pretty-printed JSON array, with
# no Go templates.
stub_wslc="$tmp/stub-wslc"
mkdir -p "$stub_wslc"
cat > "$stub_wslc/wslc" <<'EOF'
#!/bin/sh
case "$1" in
    image)  case "$2" in
                list)    [ -n "${STUB_IMAGES_FAIL:-}" ] && exit 1
                         [ "$3 $4" = "--format json" ] || { echo "REPOSITORY  TAG"; exit 0; }
                         echo '{"Containers":0,"CreatedAt":"2026-11-01 10:00:00","CreatedSince":"2 weeks ago","Id":"abc123","Repository":"code-it-alpine-dotnet-node","Size":"1.2GB","Tag":"latest"}' ;;
                inspect) [ -n "${STUB_WSLC_NO_IMAGE:-}" ] && { echo "Image not found: $3" >&2; echo "[]"; exit 1; }
                         cat <<JSON
[
    {
        "Architecture": "amd64",
        "Config": {
            "Cmd": null,
            "Labels": {
                "code-it.agent-binaries": "${STUB_IMAGE_AGENT_BINARIES-}",
                "code-it.agents": "${STUB_IMAGE_AGENTS-}",
                "code-it.locale": "en_GB.UTF-8",
                "code-it.toolchains": "${STUB_IMAGE_TOOLCHAINS-dotnet,node}"
            },
            "WorkingDir": ""
        },
        "Id": "sha256:abc123",
        "RepoTags": ["$3"]
    }
]
JSON
                         ;;
                *)       echo "stub wslc: $*" ;;
            esac ;;
    build)  echo "STUB-WSLC-BUILD $*" ;;
    run)    echo "STUB-WSLC-RUN $*"; printf '[%s]' "$@"; echo ;;
    *)      echo "stub wslc: $*" ;;
esac
EOF
chmod +x "$stub_wslc/wslc"

stub_darwin="$tmp/stub-darwin"
mkdir -p "$stub_darwin"
cat > "$stub_darwin/uname" <<'EOF'
#!/bin/sh
echo Darwin
EOF
chmod +x "$stub_darwin/uname"

# A minimal PATH with the tools the script needs but no container runtime,
# to test the "suggest what to install" branch hermetically even on machines
# where docker is installed.
cleanbin="$tmp/cleanbin"
mkdir -p "$cleanbin"
for cmd in bash sh sed grep tr uname realpath dirname basename mkdir cat git touch echo; do
    src=$(command -v "$cmd" 2>/dev/null) && ln -s "$src" "$cleanbin/$cmd"
done

save="$tmp/save"
# Pre-create the save dir: code-it now runs first-run when the save dir is missing.
mkdir -p "$save"
common_args=(--dry-run --work-dir "$script_dir" --save-dir "$save")

# ---------------------------------------------------------------------------
echo "1. Syntax checks (bash -n)"
for f in code-it.sh code-it-build.sh code-it-first-run.sh code-it-add-agent.sh \
         code-it-add-toolchain.sh code-it-defaults.sh lib/code-it-common.sh claude-it.sh opencode-it.sh \
         tests/test-code-it.sh tests/test-code-it-defaults.sh \
         completions/code-it.bash completions/code-it-build.bash \
         completions/code-it-add-agent.bash completions/code-it-add-toolchain.bash \
         completions/code-it-first-run.bash completions/code-it-defaults.bash; do
    bash -n "$script_dir/$f"
    assert "bash -n $f" "$?"
done
if command -v zsh &>/dev/null; then
    for f in completions/_code-it completions/_code-it-build completions/_code-it-add-agent \
             completions/_code-it-add-toolchain completions/_code-it-first-run \
             completions/_code-it-defaults; do
        zsh -n "$script_dir/$f"
        assert "zsh -n $f" "$?"
    done
else
    echo "  skip: zsh -n completions (no zsh)"
fi
# Files the bash scripts read or source must check out as LF even where Git
# converts text to CRLF (Windows), or every value read carries a trailing \r
if git -C "$script_dir" rev-parse --git-dir &>/dev/null; then
    for f in "$script_dir"/agents/*/config "$script_dir"/toolchains/*/config \
             "$script_dir"/package-caches/*/config "$script_dir"/lib/models.txt \
             "$script_dir"/agents/*/models.txt \
             "$script_dir"/completions/_code-it*; do
        f=${f#"$script_dir/"}
        [[ "$(git -C "$script_dir" check-attr eol -- "$f")" == *": eol: lf" ]]
        assert "checks out LF: $f" "$?"
    done
else
    echo "  skip: LF checkout attributes (not a git checkout)"
fi

# ---------------------------------------------------------------------------
echo "2. --help exits 0 and prints usage"
out=$(PATH="$stub_docker:$PATH" "$code_it" --help)
assert "--help exit code" "$?"
assert_contains "--help shows usage" "$out" "Usage:"
assert_contains "--help documents -c" "$out" "--claude, -c"
assert_contains "--help documents -o" "$out" "--opencode, -o"
assert_contains "--help documents --agy" "$out" "--agy"
assert_contains "--help documents --prompt" "$out" "--prompt, -p TEXT"
assert_contains "--help documents --headless" "$out" "--headless"
assert_contains "--help documents the -- separator" "$out" "-- AGENT-ARGS..."
assert_contains "--help documents --locale" "$out" "--locale, -l LOCALE"
[[ "$out" != *--build-image* && "$out" != *--dockerfile-dir* ]]; assert "--help no longer offers building" "$?"
assert_contains "--help documents the remembered toolchain default" "$out" "SAVE-DIR/image-history"
assert_contains "--help points to --list-toolchains" "$out" "--list-toolchains lists the toolchains"
assert_contains "--help points to docs/running.md" "$out" "docs/running.md"
[[ "$out" != *"(alias llvm)"* && "$out" != *"Known: nuget"* ]]; assert "--help has no hand-written toolchain or cache list" "$?"
[[ "$out" != *"mapped now"* ]]; assert "--help does not talk about how ports used to be mapped" "$?"
out=$(PATH="$stub_docker:$PATH" "$script_dir/code-it-build.sh" --help)
assert_contains "code-it-build --help documents the no-toolchain default" "$out" "a container with no toolchain"
[[ "$out" != *"llvm)"* && "$out" != *"Known: nuget"* ]]; assert "code-it-build --help has no hand-written toolchain or cache list" "$?"
assert_contains "code-it-build --help points to --list-package-caches" "$out" "--list-package-caches lists them"
[[ -f "$script_dir/docs/running.md" ]]; assert "docs/running.md exists" "$?"
for agent_config in "$script_dir"/agents/*/config; do
    agent_first_dir=$( . "$agent_config"; printf '%s' "${AGENT_STATE_DIRS%%:*}" )
    grep -qF "~/$agent_first_dir/" "$script_dir/docs/running.md"
    assert "docs/running.md lists the mounts of $(basename "$(dirname "$agent_config")")" "$?"
done

# ---------------------------------------------------------------------------
echo "3. Default dry-run with docker: opencode agent, only its state mounted"
out=$(PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert "dry-run exit code" "$?"
assert_contains "dry run says it would create the OpenCode configuration" "$out" "(dry run: would create OpenCode configuration: $save/opencode-v2/"
[[ "$out" != *"    Created "* ]]; assert "dry run reports no creation" "$?"
[[ ! -e "$save/opencode-v2" ]]; assert "dry run creates no agent state" "$?"
assert_contains "uses docker runtime" "$out" "Using container runtime: docker"
assert_contains "defaults to opencode" "$out" 'CODE_AGENT="opencode"'
assert_contains "docker run command" "$out" "docker run -it"
assert_contains "dry-run line continuation has no empty extra backslash" "$out" "docker run -it --rm \\"
[[ "$out" != *"docker run -it --rm \\ \\"* ]]; assert "dry-run avoids double backslash when container_args is empty" "$?"
assert_contains "dry-run separates CODE_AGENT from trailing backslash" "$out" '-e CODE_AGENT="opencode" \'
assert_contains "image name" "$out" "code-it-alpine-dotnet-node:latest"
expected_work=$(ci_work_mount_path "$script_dir")
assert_contains "work dir mount" "$out" "$script_dir:$expected_work"
assert_contains "work dir env tells go.zsh where to cd" "$out" "CODE_IT_WORK_DIR=\"$expected_work\""
assert_contains "opencode config mount" "$out" "/.config/opencode:/home/agent1/.config/opencode"
assert_contains "opencode data mount" "$out" "/.local/share/opencode:/home/agent1/.local/share/opencode"
case "$out" in
    *"/home/agent1/.claude"*) assert "opencode run mounts no claude state" 1 ;;
    *)                        assert "opencode run mounts no claude state" 0 ;;
esac
case "$out" in
    *" -p "*) assert "no port is mapped by default" 1 ;;
    *)        assert "no port is mapped by default" 0 ;;
esac

# ---------------------------------------------------------------------------
echo "4. Save dir structure is created for first run"
# A real run (stub docker), in its own save dir so its image history does not
# steer later dry runs. The default agent is opencode: its state lives under
# save/opencode-v2/ (AGENT_SAVE_SUBDIR), where it has always lived
real_save="$tmp/save-real"; mkdir -p "$real_save"
real_args=(--work-dir "$script_dir" --save-dir "$real_save")
out=$(PATH="$stub_docker:$PATH" "$code_it" "${real_args[@]}" 2>&1)
assert "real run exit code" "$?"
assert_contains "reports OpenCode config creation" "$out" "Created OpenCode configuration"
save_dry="$save"; save="$real_save"
[[ -d "$save/opencode-v2/.config/opencode" ]];      assert "save/opencode-v2/.config/opencode created" "$?"
[[ -d "$save/opencode-v2/.local/share/opencode" ]]; assert "save/opencode-v2/.local/share/opencode created" "$?"
[[ ! -e "$save/opencode-v2/.local/state/opencode" ]]; assert "save/opencode-v2/.local/state/opencode is kept container-local" "$?"
[[ "$(tr -d '[:space:]' < "$save/opencode-v2/.config/opencode/opencode.json")" == '{"$schema":"https://opencode.ai/config.json","permissions":[{"action":"*","resource":"*","effect":"allow"}]}' ]]
assert "OpenCode config allows actions without prompts" "$?"
[[ ! -e "$save/.claude" ]];               assert "opencode run creates no claude state" "$?"
for agent in claude codex antigravity-cli; do
    out=$(PATH="$stub_docker:$PATH" "$code_it" --agent "$agent" "${real_args[@]}" 2>&1)
    case "$agent" in
        claude)          assert_contains "reports Claude settings creation" "$out" "Created Claude Code settings" ;;
        codex)           assert_contains "reports Codex config creation" "$out" "Created Codex configuration" ;;
        antigravity-cli) assert_contains "reports Antigravity CLI settings creation" "$out" "Created Antigravity CLI settings" ;;
    esac
done
[[ "$(tr -d '[:space:]' < "$save/.claude/settings.json")" == '{"permissions":{"defaultMode":"bypassPermissions"},"skipDangerousModePermissionPrompt":true}' ]]
assert "Claude settings bypass permissions and skip prompt" "$?"
[[ -f "$save/.claude.json" ]];            assert "save/.claude.json pre-created as a file" "$?"
grep -q 'approval_policy = "never"' "$save/.codex/config.toml"
assert "Codex config works free of permissions interruption" "$?"
grep -q 'sandbox_mode = "danger-full-access"' "$save/.codex/config.toml"
assert "Codex config treats the container as its sandbox" "$?"
tr -d '[:space:]' < "$save/.gemini/antigravity-cli/settings.json" | grep -q '"toolPermission":"always-proceed"'
assert "Antigravity CLI config works free of permissions interruption" "$?"
! grep -q 'modelProvider' "$save/.gemini/antigravity-cli/settings.json"
assert "Antigravity CLI default config leaves Google login usable without an API key" "$?"
save="$save_dry"

# ---------------------------------------------------------------------------
echo "5. Agent selection switches"
out=$(PATH="$stub_docker:$PATH" "$code_it" --opencode "${common_args[@]}")
assert_contains "--opencode selects opencode" "$out" 'CODE_AGENT="opencode"'
out=$(PATH="$stub_docker:$PATH" "$code_it" -o "${common_args[@]}")
assert_contains "-o selects opencode" "$out" 'CODE_AGENT="opencode"'
out=$(PATH="$stub_docker:$PATH" "$code_it" --claude "${common_args[@]}")
assert_contains "--claude selects claude" "$out" 'CODE_AGENT="claude"'
assert_contains "claude dir mount" "$out" "/.claude:/home/agent1/.claude"
assert_contains "claude.json mount" "$out" "/.claude.json:/home/agent1/.claude.json"
case "$out" in
    *"/home/agent1/.config/opencode"*) assert "claude run mounts no opencode state" 1 ;;
    *)                                 assert "claude run mounts no opencode state" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" -c "${common_args[@]}")
assert_contains "-c selects claude" "$out" 'CODE_AGENT="claude"'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent claude "${common_args[@]}")
assert_contains "--agent claude selects claude" "$out" 'CODE_AGENT="claude"'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent opencode "${common_args[@]}")
assert_contains "--agent opencode selects opencode" "$out" 'CODE_AGENT="opencode"'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent codex "${common_args[@]}")
assert_contains "--agent codex selects codex" "$out" 'CODE_AGENT="codex"'
assert_contains "codex mounts its state" "$out" "$save/.codex:/home/agent1/.codex"
case "$out" in
    *"/home/agent1/.claude"*|*"/home/agent1/.config/opencode"*) assert "codex mounts no other agent's state" 1 ;;
    *)                                                                assert "codex mounts no other agent's state" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent antigravity-cli "${common_args[@]}")
assert_contains "--agent antigravity-cli selects antigravity-cli" "$out" 'CODE_AGENT="antigravity-cli"'
assert_contains "antigravity-cli mounts its CLI state" "$out" "$save/.gemini/antigravity-cli:/home/agent1/.gemini/antigravity-cli"
assert_contains "antigravity-cli mounts the shared harness state" "$out" "$save/.gemini/antigravity:/home/agent1/.gemini/antigravity"
assert_contains "antigravity-cli mounts the shared config" "$out" "$save/.gemini/config:/home/agent1/.gemini/config"
case "$out" in
    *"/home/agent1/.claude"*|*"/home/agent1/.config/opencode"*) assert "antigravity-cli mounts no other agent's state" 1 ;;
    *)                                                          assert "antigravity-cli mounts no other agent's state" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" --list-agents)
assert "--list-agents exit code" "$?"
assert_contains "--list-agents lists claude" "$out" "claude"
assert_contains "--list-agents lists opencode" "$out" "opencode"
assert_contains "--list-agents lists codex" "$out" "codex"
assert_contains "--list-agents lists antigravity-cli" "$out" "antigravity-cli"
assert_contains "--list-agents shows the short flag" "$out" "-o"
assert_contains "--list-agents shows antigravity-cli's alias" "$out" "antigravity-cli  (aliases: agy)"
assert_contains "--list-agents shows opencode's alias" "$out" "-o (aliases: oc)"
# The agents' aliases select them as their own names do
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent agy "${common_args[@]}")
assert_contains "--agent agy selects antigravity-cli" "$out" 'CODE_AGENT="antigravity-cli"'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agy "${common_args[@]}")
assert_contains "--agy selects antigravity-cli" "$out" 'CODE_AGENT="antigravity-cli"'
assert_contains "--agy mounts antigravity-cli state" "$out" "$save/.gemini/antigravity-cli:/home/agent1/.gemini/antigravity-cli"
case "$out" in
    *"/home/agent1/.claude"*|*"/home/agent1/.config/opencode"*) assert "--agy mounts no other agent's state" 1 ;;
    *)                                                          assert "--agy mounts no other agent's state" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" -a oc "${common_args[@]}")
assert_contains "-a oc selects opencode" "$out" 'CODE_AGENT="opencode"'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent nosuchagent "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "unknown --agent fails" "$?"
assert_contains "unknown agent lists the available agents" "$out" "The available agents are:"
assert_contains "the agent list includes a short flag" "$out" "  opencode         -o"
assert_contains "unknown agent explains code-it-add-agent" "$out" "code-it-add-agent NAME adds a new one, if the agent has a recognised internet presence"

# ---------------------------------------------------------------------------
echo "6. Alias scripts"
out=$(PATH="$stub_docker:$PATH" "$script_dir/claude-it.sh" "${common_args[@]}")
assert "claude-it.sh exit code" "$?"
assert_contains "claude-it.sh selects claude" "$out" 'CODE_AGENT="claude"'
out=$(PATH="$stub_docker:$PATH" "$script_dir/opencode-it.sh" "${common_args[@]}")
assert "opencode-it.sh exit code" "$?"
assert_contains "opencode-it.sh selects opencode" "$out" 'CODE_AGENT="opencode"'
out=$(PATH="$stub_docker:$PATH" "$script_dir/claude-it.sh" -o "${common_args[@]}")
assert_contains "claude-it.sh: later -o wins over the alias" "$out" 'CODE_AGENT="opencode"'
out=$(PATH="$stub_docker:$PATH" "$script_dir/claude-it.sh" --agy "${common_args[@]}")
assert_contains "claude-it.sh: later --agy wins over the alias" "$out" 'CODE_AGENT="antigravity-cli"'

# ---------------------------------------------------------------------------
echo "7. Runtime detection"
# On (stubbed) macOS with the Apple container CLI present, prefer it over docker
out=$(PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "macOS prefers apple container" "$out" "Using container runtime: container"
assert_contains "container run command" "$out" "container run -it"
case "$out" in
    *" -p "*) assert "the Apple container runtime maps no port by default" 1 ;;
    *)         assert "the Apple container runtime maps no port by default" 0 ;;
esac
# On non-macOS with both available, prefer docker
out=$(PATH="$stub_container:$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "non-macOS prefers docker" "$out" "Using container runtime: docker"
# Forced runtime
out=$(PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" --runtime container "${common_args[@]}")
assert_contains "--runtime container forces apple container" "$out" "Using container runtime: container"
out=$(PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" --runtime container --work-dir "$script_dir" --save-dir "$save")
assert_contains "container run gets --memory and 3g as separate arguments" "$out" "[--memory][3g]"
# A stopped container system service is started, once, and the run goes on
container_state="$tmp/container-started"; rm -f "$container_state"
out=$(STUB_CONTAINER_DOWN="$container_state" PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" --runtime container "${common_args[@]}" 2>&1)
assert "a stopped container service is started and the run goes on" "$?"
assert_contains "says it starts the container service" "$out" "starting it with: container system start"
assert_contains "runs container system start" "$out" "STUB-CONTAINER-SYSTEM-START"
assert_contains "runs after starting the service" "$out" "container run -it"
rm -f "$container_state"
STUB_CONTAINER_DOWN="$container_state" STUB_CONTAINER_START_FAIL=1 PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" --runtime container "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "a container service that will not start fails" "$?"
# Invalid runtime
PATH="$stub_docker:$PATH" "$code_it" --runtime bogus "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--runtime bogus fails" "$?"

# ---------------------------------------------------------------------------
echo "8. No runtime found: fails and suggests an install for the platform"
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
        # Git Bash turns ln -s into DLL-less file copies, so the restricted-PATH
        # sandbox does not work there; run the bash suite under WSL for full coverage.
        echo "  skip: hermetic no-runtime tests (not supported on Windows bash)"
        ;;
    *)
        out=$(PATH="$cleanbin" "$code_it" "${common_args[@]}" 2>&1)
        rc="$?"
        [[ "$rc" != "0" ]]; assert "no runtime exits non-zero" "$?"
        assert_contains "no runtime warns" "$out" "No container runtime found"
        assert_contains "suggests an install link" "$out" "docs.docker.com"
        out=$(PATH="$stub_darwin:$cleanbin" "$code_it" "${common_args[@]}" 2>&1)
        assert_contains "macOS suggestion mentions Apple container" "$out" "Apple container"
        out=$(PATH="$stub_wslc:$cleanbin" "$code_it" "${common_args[@]}" 2>&1)
        assert_contains "without docker, wslc is detected" "$out" "Using container runtime: wslc"
        ;;
esac

# ---------------------------------------------------------------------------
echo "9. Error handling"
PATH="$stub_docker:$PATH" "$code_it" --nonsense >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "unknown option fails" "$?"
PATH="$stub_docker:$PATH" "$code_it" --dry-run --work-dir "$tmp/does-not-exist" --save-dir "$save" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "missing work dir fails" "$?"
PATH="$stub_docker:$PATH" "$code_it" --image no-such-image "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "unknown explicit image fails" "$?"
out=$(STUB_IMAGES_FAIL=1 PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "failure to list images fails" "$?"
assert_contains "failure to list images asks if the runtime is running" "$out" "Could not list docker images"

# ---------------------------------------------------------------------------
echo "10. code-it does not build"
for opt in --build-image -b --rebuild-image -B "--dockerfile-dir $tmp"; do
    # shellcheck disable=SC2086
    out=$(PATH="$stub_docker:$PATH" "$code_it" $opt "${common_args[@]}" 2>&1)
    [[ "$?" != "0" ]]; assert "removed ${opt%% *} fails" "$?"
    assert_contains "removed ${opt%% *} points to code-it-build" "$out" "has been removed: build images with code-it-build.sh"
    [[ "$out" != *STUB-DOCKER-BUILD* ]]; assert "removed ${opt%% *} does not build" "$?"
done

# ---------------------------------------------------------------------------
echo "10c. code-it-build: assembles fragments, labels, --tech, --rebuild"
build_it="$script_dir/code-it-build.sh"

# A stub docker that also copies the assembled build-context Dockerfile, so the
# tests can assert exactly which fragments were assembled.
capture="$tmp/captured.Dockerfile"
capturebin="$tmp/capturebin"; mkdir -p "$capturebin"
cat > "$capturebin/docker" <<EOF
#!/bin/sh
case "\$1" in
    build)
        for a in "\$@"; do last="\$a"; done
        cp "\$last/Dockerfile" "$capture"
        ls "\$last/ca-certificates" > "$capture.ca" 2>&1
        echo "\$last" > "$capture.ctx"
        LC_ALL=C ls "\$last/image-sources" | LC_ALL=C sort > "$capture.img" 2>&1
        [ ! -L "\$last/image-sources" ] && [ -d "\$last/image-sources" ] && echo "real-dir" > "$capture.img-type" || echo "not-dir" > "$capture.img-type"
        echo "STUB-DOCKER-BUILD \$*" ;;
    images) echo "code-it-alpine-dotnet-node:latest" ;;
    image)  echo dotnet,node ;;
    run)    echo "STUB-DOCKER-RUN \$*" ;;
    *)      echo "stub docker: \$*" ;;
esac
EOF
chmod +x "$capturebin/docker"
cp "$capturebin/docker" "$capturebin/container"
# do_capture ARGS...: build with the capture stub; the assembled file lands in $capture
do_capture() {
    rm -f "$capture"
    PATH="$capturebin:$PATH" "$build_it" "$@" >/dev/null 2>&1
}
assert_in_df() {
    local desc="$1" needle="$2"
    if grep -q -- "$needle" "$capture" 2>/dev/null; then assert "$desc" 0; else assert "$desc (missing: $needle)" 1; fi
}
assert_not_in_df() {
    local desc="$1" needle="$2"
    if grep -q -- "$needle" "$capture" 2>/dev/null; then assert "$desc (found: $needle)" 1; else assert "$desc" 0; fi
}

# With no toolchain, build defaults to no toolchain: a valid, toolchain-free container.
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" 2>&1)
assert "code-it-build without parameters builds with no toolchain" "$?"
assert_contains "no-toolchain build installs the default agents" "$out" "agents opencode,claude"
assert_contains "no-toolchain build names the plain base image" "$out" "-t code-it-alpine:latest"
assert_contains "no-toolchain build labels no toolchains" "$out" "--label code-it.toolchains="
case "$out" in
    *STUB-DOCKER-BUILD*) assert "no-toolchain dry-run does not build" 1 ;;
    *)                   assert "no-toolchain dry-run does not build" 0 ;;
esac

# An explicitly empty --toolchain list is the same as omitting it.
PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain , >/dev/null 2>&1
[[ "$?" == "0" ]]; assert "code-it-build with an empty --toolchain list builds with none" "$?"

# --interactive still asks which toolchains and agents to build; menu items select
# by name or number. The names, not the numbers, so the scenario does not depend
# on the menu's order.
out=$(printf 'dotnet\nclaude\ny\n' | PATH="$stub_docker:$PATH" "$build_it" --dry-run --interactive --dockerfile-dir "$script_dir" 2>&1)
assert "code-it-build --interactive offers selection" "$?"
assert_contains "interactive build asks about toolchains" "$out" "Toolchains to build"
assert_contains "interactive build asks about agents" "$out" "Agents to install"
assert_contains "interactive build selects the named toolchain" "$out" "toolchains dotnet"
assert_contains "interactive build selects the named agent" "$out" "agents claude"
[[ "$out" != *STUB-DOCKER-BUILD* ]]; assert "interactive build dry-run does not build" "$?"
do_capture --toolchain dotnet --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "code-it-build assembles the toolchain given" 'dotnet-sdk-$version-linux-musl'
assert_not_in_df "code-it-build builds only the toolchain given" "apk add --no-cache nodejs"

# --dry-run prints the build command (the same args code-it passes) without executing
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" 2>&1)
assert "code-it-build --dry-run exit code" "$?"
assert_contains "build dry-run prints the build command" "$out" "docker build"
assert_contains "build dry-run labels the toolchains" "$out" "--label code-it.toolchains=dotnet,node"
assert_contains "build dry-run labels the package caches" "$out" "--label code-it.package-caches=nuget,npm"
assert_contains "build dry-run derives the default image name" "$out" "-t code-it-alpine-dotnet-node:latest"
case "$out" in
    *STUB-DOCKER-BUILD*) assert "code-it-build --dry-run does not execute the build" 1 ;;
    *)                   assert "code-it-build --dry-run does not execute the build" 0 ;;
esac

# The build assembles the selected toolchains and their implied caches only
do_capture --toolchain dotnet,node --dockerfile-dir "$script_dir" --runtime docker
assert "code-it-build capture exit code" "$?"
assert_in_df "build assembles dotnet" 'dotnet-sdk-$version-linux-musl'
assert_in_df "dotnet SDKs are verified against Microsoft's SHA-512" 'sha512sum -c "$file.sha512"'
assert_in_df "dotnet installs both the 10.0 and 8.0 SDKs" 'for channel in 10.0 8.0'
assert_not_in_df "dotnet does not use Alpine's mismatched dotnet10-sdk apk" 'apk add --no-cache dotnet10-sdk dotnet8-sdk'
assert_in_df "build assembles node" "apk add --no-cache nodejs"
assert_in_df "dotnet implies the nuget package cache" "fallbackPackageFolders"
assert_in_df "node implies the npm package cache" "/home/agent1/.npm-host"
assert_not_in_df "build leaves bun out" "bun.sh/install"
assert_not_in_df "build leaves python out" "apk add --no-cache python3 uv"
assert_not_in_df "build leaves powershell out" "PowerShell/releases/download"
assert_not_in_df "build has no toolchain build switches" "ARG DOTNET"

# The new native-musl toolchains (Spec 18): rust and go from Alpine's own packages
do_capture --dockerfile-dir "$script_dir" --toolchain rust --runtime docker
assert_in_df "build assembles rust" "apk add --no-cache rust cargo"
assert_not_in_df "build --toolchain rust leaves go out" "apk add --no-cache go "
do_capture --dockerfile-dir "$script_dir" --toolchain go --runtime docker
assert_in_df "build assembles go" "apk add --no-cache go "
assert_in_df "go pins its toolchain to the image's own" "ENV GOTOOLCHAIN=local"
assert_not_in_df "build --toolchain go leaves rust out" "apk add --no-cache rust cargo"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain rust 2>&1)
assert_contains "rust derives the image name" "$out" "-t code-it-alpine-rust:latest"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain go 2>&1)
assert_contains "go derives the image name" "$out" "-t code-it-alpine-go:latest"

# The C toolchain (Spec 18): clang from Alpine's own packages
do_capture --dockerfile-dir "$script_dir" --toolchain clang --runtime docker
assert_in_df "build assembles clang" "apk add --no-cache clang"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain llvm 2>&1)
assert_contains "llvm aliases clang and derives its image name" "$out" "-t code-it-alpine-clang:latest"

# Names with '+' (as g++) match existing images and custom-named image labels
gpp_docker="$tmp/gpp-docker"; mkdir -p "$gpp_docker"
cat > "$gpp_docker/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) printf 'code-it-alpine-g++:latest\nmy-custom-cpp:latest\n' ;;
    image)  echo "g++" ;;
    run)    echo "STUB-DOCKER-RUN $*" ;;
esac
EOF
chmod +x "$gpp_docker/docker"
out=$(PATH="$gpp_docker:$PATH" "$code_it" --image code-it-alpine-g++ "${common_args[@]}" 2>&1)
assert "code-it --image code-it-alpine-g++ succeeds" "$?"
[[ "$(PATH="$gpp_docker:$PATH" ci_image_toolchain docker my-custom-cpp:latest)" == "g++" ]]
assert "ci_image_toolchain accepts '+' in code-it.toolchains label" "$?"

# All bash completion scripts with --toolchain dynamically complete every defined toolchain,
# and zsh completion scripts reference toolchains dynamically as well.
for pair in "code-it.bash:_code_it" "code-it-build.bash:_code_it_build" \
            "code-it-defaults.bash:_code_it_defaults" "code-it-first-run.bash:_code_it_first_run"; do
    comp="${pair%%:*}"; fn="${pair#*:}"
    got=$(
        source "$script_dir/completions/$comp"
        COMP_WORDS=(cmd --toolchain "")
        COMP_CWORD=2
        COMPREPLY=()
        "$fn"
        printf ' %s ' "${COMPREPLY[@]}"
    )
    for tc_dir in "$script_dir"/toolchains/*/; do
        tc=$(basename "$tc_dir")
        [[ "$got" == *" $tc "* ]]; assert "$comp completes toolchain $tc" "$?"
    done
done
for comp in "$script_dir"/completions/_code-it*; do
    grep -q -- '--toolchain' "$comp" || continue
    grep -q 'TOOLCHAIN_ALIASES' "$comp"
    assert "$(basename "$comp") discovers toolchains dynamically" "$?"
done

# --tech is the kept alias of --toolchain
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --tech bun 2>&1)
assert_contains "build --tech alias derives the image name" "$out" "-t code-it-alpine-bun:latest"
do_capture --dockerfile-dir "$script_dir" --tech bun --runtime docker
assert_in_df "build --tech alias assembles bun" "bun.sh/install"
assert_not_in_df "build --tech bun leaves dotnet out" 'dotnet-sdk-$version-linux-musl'

# --package-caches replaces the implied set
do_capture --dockerfile-dir "$script_dir" --toolchain bun --package-caches nuget --runtime docker
assert_in_df "build --package-caches nuget without dotnet assembles the cache" "fallbackPackageFolders"
assert_in_df "build --package-caches nuget adds its doas permit" "cmd nuget"
assert_not_in_df "build --package-caches nuget excludes npm" "/home/agent1/.npm-host"
do_capture --dockerfile-dir "$script_dir" --toolchain node --package-caches= --runtime docker
assert_in_df "empty --package-caches still assembles node" "apk add --no-cache nodejs"
assert_not_in_df "empty --package-caches assembles no cache" "/home/agent1/.npm-host"

# A Dockerfile without the assembly markers is a hard error
nomarker="$tmp/nomarker"; mkdir -p "$nomarker"
printf 'FROM alpine:3.24\n' > "$nomarker/Dockerfile"
cp -R "$script_dir/agents" "$nomarker/agents"
PATH="$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$nomarker" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build without assembly markers fails" "$?"

# Unknown names are hard errors
PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain cobol >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build unknown toolchain fails" "$?"
PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --package-caches pip >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build unknown package cache fails" "$?"

# --rebuild bumps the dates and then really builds; a plain build leaves them alone
today=$(date +%Y-%m-%d)
bdfdir="$tmp/build-dfdir"; mkdir -p "$bdfdir"
cp "$script_dir/Dockerfile" "$bdfdir/Dockerfile"
cp -R "$script_dir/agents" "$script_dir/toolchains" "$script_dir/package-caches" "$bdfdir/"
sed -i -E "s/# last changed [0-9]{4}-[0-9]{2}-[0-9]{2}/# last changed 2000-01-01/" "$bdfdir/agents/"*/install.dockerfile "$bdfdir/toolchains/"*/install.dockerfile
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dockerfile-dir "$bdfdir" --runtime docker 2>&1)
assert_contains "code-it-build invokes docker build" "$out" "STUB-DOCKER-BUILD"
grep -q "# last changed 2000-01-01" "$bdfdir/agents/opencode/install.dockerfile"
assert "code-it-build without --rebuild leaves the dates unchanged" "$?"
STUB_BUILD_FAIL=1 PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dockerfile-dir "$bdfdir" --runtime docker >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build failed build exits non-zero" "$?"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --rebuild --dockerfile-dir "$bdfdir" --runtime docker --agent opencode,claude,codex,antigravity-cli 2>&1)
assert "code-it-build --rebuild exit code" "$?"
assert_contains "code-it-build --rebuild invokes docker build" "$out" "STUB-DOCKER-BUILD"
grep -q "# last changed $today" "$bdfdir/agents/opencode/install.dockerfile"
assert "code-it-build --rebuild bumps the opencode fragment" "$?"
grep -q "# last changed $today" "$bdfdir/agents/claude/install.dockerfile"
assert "code-it-build --rebuild bumps the claude fragment" "$?"
grep -q "# last changed $today" "$bdfdir/agents/antigravity-cli/install.dockerfile"
assert "code-it-build --rebuild bumps the antigravity-cli fragment" "$?"
grep -q "# last changed $today" "$bdfdir/toolchains/dotnet/install.dockerfile"
assert "code-it-build --rebuild bumps the selected toolchain fragment" "$?"
grep -q "# last changed 2000-01-01" "$bdfdir/toolchains/bun/install.dockerfile"
assert "code-it-build --rebuild leaves unselected toolchain fragments alone" "$?"
# A missing Dockerfile is an error
PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$tmp" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build without a Dockerfile fails" "$?"
# Extra CA certificates next to the Dockerfile reach the build context, and the
# assembled Dockerfile trusts them before its first apk fetch. With no
# ca-certificates/ folder, the context still has an empty one for COPY.
out=$(PATH="$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$bdfdir" --runtime docker 2>&1)
[[ -f "$capture.ca" && ! -s "$capture.ca" ]]
assert "code-it-build without ca-certificates/ gives the context an empty one" "$?"
assert_contains "code-it-build says when no certificate trust was requested" "$out" "No additional certificate trust was requested"
# The context is named by its physical path even when TMPDIR runs through a
# symlink. With Apple's container, it is also staged under ~/Library/Caches/code-it
# rather than TMPDIR (/var/folders -> /private/var), because Foundation's
# URL.standardizedFileURL strips /private back off and Globber then drops every
# file inside a COPY'd directory (apple/container#2253).
mkdir -p "$tmp/real-tmp" && ln -sfn "$tmp/real-tmp" "$tmp/link-tmp"
real_tmp=$(cd "$tmp/real-tmp" && pwd -P)
TMPDIR="$tmp/link-tmp" PATH="$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$bdfdir" --runtime docker >/dev/null 2>&1
[[ "$(cat "$capture.ctx" 2>/dev/null)" == "$real_tmp"/* ]]
assert "code-it-build names the build context by its physical path" "$?"
ct_home="$tmp/ct-home"; mkdir -p "$ct_home"
real_ct_home=$(cd "$ct_home" && pwd -P)
rm -f "$capture.ctx" "$capture.img"
HOME="$ct_home" TMPDIR="$tmp/link-tmp" PATH="$stub_darwin:$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$bdfdir" --runtime container >/dev/null 2>&1
[[ "$(cat "$capture.ctx" 2>/dev/null)" == "$real_ct_home/Library/Caches/code-it/"* ]]
assert "code-it-build stages Apple container contexts under ~/Library/Caches/code-it, outside TMPDIR" "$?"
[[ "$(tr '\n' ' ' < "$capture.img")" == "go.zsh tmux.conf zshrc " ]]
assert "code-it-build copies image-sources/ into the Apple container context" "$?"
# image-sources/ (go.zsh, zshrc, tmux.conf) reaches the context, from next to this
# script when the Dockerfile's directory has none
[[ "$(tr '\n' ' ' < "$capture.img")" == "go.zsh tmux.conf zshrc " ]]
assert "code-it-build copies image-sources/ into the build context" "$?"
assert_in_df "assembled Dockerfile copies image-sources/" "COPY image-sources/ /tmp/image-sources/"
assert_in_df "go.zsh is the entrypoint" 'ENTRYPOINT \["/home/agent1/go.zsh"\]'
[[ "$(awk '/^USER /{u=$2} /COPY image-sources\/ \/tmp\/image-sources\//{print u; exit}' "$capture")" == "root" ]]
assert "Dockerfile copies and cleans up image-sources/ as root" "$?"
[[ "$(awk '/COPY image-sources\/ \/tmp\/image-sources\//{found=1; next} found && /^USER /{print $2; exit}' "$capture")" == "agent1" ]]
assert "Dockerfile returns to agent1 after installing image-sources/" "$?"
# A symlinked image-sources/ next to the Dockerfile copies its contents into a real
# directory in the context, rather than copying the symlink itself
ln -sfn "$script_dir/image-sources" "$bdfdir/image-sources"
rm -f "$capture.img" "$capture.img-type"
PATH="$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$bdfdir" --runtime docker >/dev/null 2>&1
[[ "$(cat "$capture.img-type" 2>/dev/null)" == "real-dir" && "$(tr '\n' ' ' < "$capture.img")" == "go.zsh tmux.conf zshrc " ]]
assert "code-it-build dereferences a symlinked image-sources/ into the context" "$?"
rm -f "$bdfdir/image-sources"
mkdir -p "$bdfdir/ca-certificates"
printf -- '-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----\n' > "$bdfdir/ca-certificates/test-proxy-ca.crt"
out=$(PATH="$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$bdfdir" --runtime docker 2>&1)
assert_contains "code-it-build lists the certificate files it adds trust for" "$out" "Adding certificate trust from ca-certificates/: test-proxy-ca.crt"
grep -qx "test-proxy-ca.crt" "$capture.ca" 2>/dev/null
assert "code-it-build copies ca-certificates/ into the build context" "$?"
assert_in_df "assembled Dockerfile copies the extra CA certificates" "COPY ca-certificates/"
awk '/COPY ca-certificates\//{c=NR} /apk add/{if(!a)a=NR} END{exit !(c && a && c<a)}' "$capture"
assert "extra CA certificates are trusted before the first apk add" "$?"
printf -- '-----BEGIN CERTIFICATE-----\nTEST\n-----END CERTIFICATE-----\n' > "$bdfdir/ca-certificates/corp-root.cer"
out=$(PATH="$capturebin:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$bdfdir" --runtime docker 2>&1)
assert "code-it-build with .crt and .cer but no .pem certificates succeeds" "$?"
assert_contains "code-it-build lists .crt and .cer certificates together" "$out" "test-proxy-ca.crt corp-root.cer"
rm -rf "$bdfdir/ca-certificates"

# The /etc/code-it-agents write happens after "USER agent1"; it is root-owned, so
# the assembled Dockerfile must switch to root for that write (and back to agent1).
do_capture --toolchain dotnet,node --dockerfile-dir "$script_dir" --runtime docker
assert "code-it-build captured the assembled Dockerfile" "$([[ -s "$capture" ]]; echo $?)"
[[ "$(wc -c < "$capture")" -lt 16384 ]]
assert "assembled Dockerfile is under Apple's 16KB limit" "$?"
# Docker creates a missing bind-mount parent as root, so the selected agents' state
# paths are pre-created agent-owned in the image before the launcher mounts them. A
# state file is not created as a directory: its parent (the home) exists.
assert_in_df "agent state dirs are pre-created for mounts" "~/.local/share/opencode"
do_capture --toolchain dotnet --agent claude --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "claude state dir is pre-created for mounts" "~/.claude"
assert_not_in_df "claude state file is not created as a directory" "~/.claude.json"
assert_not_in_df "an assembled image has only the selected agents" "opencode.ai/install"
do_capture --toolchain dotnet,node --dockerfile-dir "$script_dir" --runtime docker
[[ "$(awk '/^USER /{u=$2} /printf .* > \/etc\/code-it-agents/{print u; exit}' "$capture")" == "root" ]]
assert "assembled Dockerfile writes /etc/code-it-agents as root" "$?"
[[ "$(awk '/printf .* > \/etc\/code-it-agents/{found=1; next} found && /^USER /{print $2; exit}' "$capture")" == "agent1" ]]
assert "assembled Dockerfile drops back to agent1 after the root write" "$?"
# Each installed agent's binary directory goes on zsh's PATH, so a --no-agent
# shell can invoke any of them (Spec 18)
assert_in_df "each installed agent's binary dir goes on zsh's PATH" 'RUN echo '"'"'export PATH="/home/agent1/.opencode-v2/bin:/home/agent1/.local/bin:$PATH"'"'"' >> ~/.zshrc'
do_capture --toolchain dotnet --agent claude --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "a single agent's binary dir goes on zsh's PATH" 'RUN echo '"'"'export PATH="/home/agent1/.local/bin:$PATH"'"'"' >> ~/.zshrc'

echo "10f. code-it-build agents"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" 2>&1)
assert_contains "default build installs opencode and claude" "$out" "agents opencode,claude"
assert_contains "default build labels the agents" "$out" "--label code-it.agents=opencode,claude"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent opencode 2>&1)
assert_contains "--agent opencode selects only opencode" "$out" "agents opencode"
case "$out" in
    *"agents opencode,claude"*) assert "--agent opencode excludes claude" 1 ;;
    *)                         assert "--agent opencode excludes claude" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent codex 2>&1)
assert_contains "--agent codex selects the codex installer" "$out" "agents codex"
assert_contains "codex image label records the agent" "$out" "--label code-it.agents=codex"
assert_contains "codex image label records its binary" "$out" "--label code-it.agent-binaries=codex=/home/agent1/.local/bin/codex"
grep -q 'releases/download/rust-v0.164.0' "$script_dir/agents/codex/install.dockerfile"
assert "codex installs the pinned official release" "$?"
grep -qF 'mv "/tmp/codex-${arch}-unknown-linux-musl" ~/.local/bin/codex' "$script_dir/agents/codex/install.dockerfile"
assert "codex installs to its own AGENT_BINARY path" "$?"
[[ "$(grep -c '^RUN apk add' "$script_dir/agents/codex/install.dockerfile")" == "0" ]]
assert "codex needs no apk packages (its musl build is static)" "$?"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent antigravity-cli 2>&1)
assert_contains "--agent antigravity-cli selects the antigravity-cli installer" "$out" "agents antigravity-cli"
assert_contains "antigravity-cli image label records the agent" "$out" "--label code-it.agents=antigravity-cli"
assert_contains "antigravity-cli image label records its binary" "$out" "--label code-it.agent-binaries=antigravity-cli=/home/agent1/.local/bin/agy"
grep -q 'antigravity-public/antigravity-cli/1\.5\.18-' "$script_dir/agents/antigravity-cli/install.dockerfile"
assert "antigravity-cli installs the pinned official release" "$?"
grep -q 'sha512sum -c -' "$script_dir/agents/antigravity-cli/install.dockerfile"
assert "antigravity-cli verifies its download against the official SHA-512" "$?"
grep -qF 'mv /tmp/antigravity ~/.local/bin/agy' "$script_dir/agents/antigravity-cli/install.dockerfile"
assert "antigravity-cli installs to its own AGENT_BINARY path" "$?"
[[ "$(grep -c '^RUN apk add' "$script_dir/agents/antigravity-cli/install.dockerfile")" == "0" ]]
assert "antigravity-cli needs no apk packages (its musl build is static)" "$?"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent claude,opencode 2>&1)
assert_contains "agent-binaries label lists every agent" "$out" "--label code-it.agent-binaries=claude=/home/agent1/.local/bin/claude,opencode=/home/agent1/.opencode-v2/bin/opencode"
grep -q 'bash /tmp/opencode-v2-install.sh --version 2.0.6' "$script_dir/agents/opencode/install.dockerfile"
assert "opencode (v2) uses the official installer with a pinned version" "$?"
grep -q 'mv .*/\.opencode/bin/opencode ~/\.opencode-v2/bin/opencode' "$script_dir/agents/opencode/install.dockerfile"
assert "opencode (v2) installs to its own AGENT_BINARY path" "$?"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent claude,opencode 2>&1)
assert_contains "--agent accepts a list" "$out" "agents claude,opencode"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent agy,oc 2>&1)
assert_contains "code-it-build --agent resolves the agents' aliases" "$out" "agents antigravity-cli,opencode"
out=$(PATH="$stub_docker:$PATH" "$build_it" --list-agents)
assert "--list-agents exit code" "$?"
assert_contains "code-it-build --list-agents lists claude" "$out" "claude"
assert_contains "code-it-build --list-agents lists opencode" "$out" "opencode"
assert_contains "code-it-build --list-agents shows the aliases" "$out" "(aliases: agy)"
out=$(PATH="$stub_docker:$PATH" "$build_it" --list-toolchains)
assert "--list-toolchains exit code" "$?"
assert_contains "code-it-build --list-toolchains lists dotnet" "$out" "dotnet"
assert_contains "code-it-build --list-toolchains lists powershell" "$out" "powershell"
assert_contains "code-it-build --list-toolchains shows the pwsh alias" "$out" "aliases: pwsh"
out=$(PATH="$stub_docker:$PATH" "$build_it" --list-package-caches)
assert "--list-package-caches exit code" "$?"
assert_contains "code-it-build --list-package-caches lists nuget" "$out" "nuget"

# --list-toolchains / --list-agents show the default image, then the other code-it
# images, then what a new build can include
inv_docker="$tmp/inv-docker"; mkdir -p "$inv_docker"
cat > "$inv_docker/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) printf 'code-it-alpine-rust:latest\ncode-it-alpine-dotnet-node:latest\nubuntu:24.04\ncode-it-alpine:latest\n' ;;
    image)  [ "$2" = inspect ] || exit 0
            for last; do :; done
            case "$*" in
                *code-it.toolchains*) case "$last" in
                    code-it-alpine-rust:*) echo rust ;;
                    code-it-alpine-dotnet-node:*) echo dotnet,node ;;
                    code-it-alpine:*) echo ;;
                esac ;;
                *code-it.agents*) case "$last" in
                    code-it-alpine-rust:*) echo opencode,claude ;;
                    code-it-alpine-dotnet-node:*) echo opencode,claude,codex ;;
                esac ;;
                *) case "$last" in
                    code-it-alpine-rust:*|code-it-alpine-dotnet-node:*|code-it-alpine:*) ;;
                    *) exit 1 ;;
                esac ;;
            esac ;;
esac
EOF
chmod +x "$inv_docker/docker"
inv_save="$tmp/inv-save"; mkdir -p "$inv_save"
out=$(PATH="$inv_docker:$PATH" "$build_it" --list-toolchains --save-dir "$inv_save" --runtime docker)
assert "inventory --list-toolchains exit code" "$?"
assert_contains "the newest code-it image is the default with no saved setup" "$out" $'Toolchains in the default image, code-it-alpine-rust:latest (docker):\n  rust\n'
assert_contains "other code-it images are listed, aligned, with their toolchains" "$out" $'Toolchains in other code-it images:\n  code-it-alpine-dotnet-node:latest  dotnet, node\n  code-it-alpine:latest              none\n'
[[ "$out" != *ubuntu* ]]; assert "images that are not code-it's are not listed" "$?"
assert_contains "the toolchains for a new build come last" "$out" $'\n\nToolchains available for a new build (code-it-build --toolchain LIST):\n  bun '
printf 'default-toolchain=node,dotnet\n' > "$inv_save/defaults"
out=$(PATH="$inv_docker:$PATH" "$build_it" --list-toolchains --save-dir "$inv_save" --runtime docker)
assert_contains "the saved default toolchain's image, or one containing it, is the default" "$out" "Toolchains in the default image, code-it-alpine-dotnet-node:latest (docker):"
assert_contains "the newest image is then among the others" "$out" "  code-it-alpine-rust:latest  rust"
rm -f "$inv_save/defaults"
out=$(PATH="$inv_docker:$PATH" "$build_it" --list-agents --save-dir "$inv_save" --runtime docker)
assert_contains "--list-agents shows the default image's agents" "$out" $'Agents in the default image, code-it-alpine-rust:latest (docker):\n  opencode, claude\n'
assert_contains "--list-agents shows each other image's agents" "$out" "  code-it-alpine-dotnet-node:latest  opencode, claude, codex"
assert_contains "an image with no agents label is unknown" "$out" "  code-it-alpine:latest              unknown (not labelled)"
assert_contains "--list-agents ends with the agents for a new build" "$out" $'Agents available for a new build (code-it-build --agent LIST):\n  antigravity-cli  (aliases: agy)'
out=$(PATH="$cleanbin" "$build_it" --list-toolchains --save-dir "$inv_save")
assert "--list-toolchains with no runtime exit code" "$?"
assert_contains "with no runtime, no images are listed" "$out" "No container runtime found, so no images are listed."
assert_contains "with no runtime, the toolchains for a new build are still listed" "$out" "  dotnet"
empty_docker="$tmp/empty-docker"; mkdir -p "$empty_docker"
printf '#!/bin/sh\nexit 0\n' > "$empty_docker/docker"; chmod +x "$empty_docker/docker"
out=$(PATH="$empty_docker:$PATH" "$build_it" --list-toolchains --save-dir "$inv_save" --runtime docker)
assert_contains "with no code-it image there is no default yet" "$out" "Default image: none yet (docker). code-it-first-run sets one up."
assert_contains "with no code-it image there are no others" "$out" "No other code-it images."
# code-it hands its --list-toolchains / --list-agents to code-it-build
out=$(PATH="$inv_docker:$PATH" "$code_it" --list-toolchains --save-dir "$inv_save" --runtime docker)
assert "code-it --list-toolchains exit code" "$?"
assert_contains "code-it --list-toolchains is code-it-build's inventory" "$out" "Toolchains in the default image, code-it-alpine-rust:latest (docker):"
out=$(PATH="$inv_docker:$PATH" "$code_it" --list-agents --save-dir "$inv_save" -r docker)
assert_contains "code-it --list-agents is code-it-build's inventory" "$out" "Agents in other code-it images:"
PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --agent nosuch >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build unknown agent fails" "$?"

echo "10d. code-it reads the image label"
out=$(STUB_IMAGE_TOOLCHAINS=node,bun PATH="$stub_docker:$PATH" "$code_it" --toolchain dotnet,node --image code-it-alpine-dotnet-node "${common_args[@]}" 2>&1)
assert_contains "warns when the image label disagrees with --toolchain" "$out" "looks built for toolchains 'node,bun'"
# There is no default toolchain: --image alone takes the image's own toolchains
out=$(STUB_IMAGE_TOOLCHAINS=node,bun PATH="$stub_docker:$PATH" "$code_it" --image code-it-alpine-dotnet-node "${common_args[@]}" 2>&1)
assert "--image without --toolchain runs" "$?"
[[ "$out" != *"looks built for"* ]]; assert "--image without --toolchain does not assume dotnet,node" "$?"
[[ "$out" != *NuGet* ]]; assert "--image without --toolchain mounts the caches of the image's toolchains" "$?"
PATH="$stub_docker:$PATH" "$code_it" --toolchain , "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "an empty --toolchain list fails" "$?"
grep -qE '^ARG (DOTNET|NODE|BUN|PYTHON|POWERSHELL)=' "$script_dir/Dockerfile"
[[ "$?" != "0" ]]; assert "the base Dockerfile has no toolchain switches" "$?"
grep -q '^# @@CODE_IT_TOOLCHAIN_INSTALLS@@$' "$script_dir/Dockerfile"
assert "the base Dockerfile has the toolchain marker" "$?"

echo "10g. PowerShell toolchain (powershell / pwsh)"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain dotnet,node,powershell 2>&1)
assert_contains "--toolchain powershell derives the image name" "$out" "-t code-it-alpine-dotnet-node-powershell:latest"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain pwsh 2>&1)
assert_contains "pwsh aliases powershell" "$out" "-t code-it-alpine-powershell:latest"
do_capture --toolchain powershell,pwsh --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "powershell toolchain assembles pwsh" "PowerShell/releases/download"
assert_not_in_df "powershell does not drag the dotnet toolchain in" "dotnet workload update"
assert_in_df "powershell on aarch64 uses Microsoft's musl .NET SDK" 'dotnet-sdk-$version-linux-musl-arm64'
assert_in_df "powershell verifies the .NET SDK against Microsoft's SHA-512" 'sha512sum -c "$file.sha512"'
assert_not_in_df "powershell does not use Alpine's mismatched dotnet10-sdk apk" 'apk add --no-cache dotnet10-sdk'
assert_in_df "powershell reuses a 10.0 SDK the dotnet toolchain installed" 'ls /usr/share/dotnet/sdk'
do_capture --toolchain dotnet,node --dockerfile-dir "$script_dir" --runtime docker
assert_not_in_df "a build without powershell leaves it out" "PowerShell/releases/download"

echo "10e. Python toolchain (python / uv / --stack)"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --stack python 2>&1)
assert_contains "--stack python derives the image name" "$out" "-t code-it-alpine-python:latest"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain uv 2>&1)
assert_contains "uv canonical image name" "$out" "-t code-it-alpine-python:latest"
do_capture --toolchain uv --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "uv aliases python and assembles both" "apk add --no-cache python3 uv"
assert_in_df "python sets UV_CACHE_DIR in the agent home" "UV_CACHE_DIR=/home/agent1/.cache/uv"
assert_in_df "python adds its doas permit" "cmd python3"
do_capture --toolchain dotnet,node --dockerfile-dir "$script_dir" --runtime docker
assert_not_in_df "a build without python leaves it out" "python3"
out=$(PATH="$stub_docker:$PATH" "$code_it" --stack python "${common_args[@]}" 2>&1)
assert_contains "code-it --stack python looks for the python image" "$out" "image 'code-it-alpine-python' does not exist; building it"
# Python and uv are installed together, by the Python toolchain's fragment only.
grep -q "apk add --no-cache python3 uv" "$script_dir/toolchains/python/install.dockerfile"
assert "the python fragment installs uv with Python" "$?"
! grep -qE '^RUN apk add --no-cache uv[[:space:]]*$' "$script_dir/Dockerfile"
assert "Dockerfile does not install uv in the base image" "$?"
# The base layer installs tools only: no GUI packages, no Kerberos, no edge repo.
# Libraries come with the toolchain or agent that needs them.
! grep -qE 'apk .*(chromium|ttf-freefont|freetype-dev|krb5|[[:space:]]docs[[:space:]])' "$script_dir/Dockerfile"
assert "Dockerfile base installs no GUI, Kerberos or docs packages" "$?"
! grep -q 'edge/main' "$script_dir/Dockerfile"
assert "Dockerfile does not mix in the edge repository" "$?"
grep -qE 'apk add --no-cache .*musl-locales' "$script_dir/Dockerfile"
assert "Dockerfile base keeps musl-locales for international text" "$?"
grep -q '^RUN git config --global feature.manyFiles true$' "$script_dir/Dockerfile"
assert "Dockerfile enables Git's many-files feature globally" "$?"
grep -q '^RUN git config --global core.fsmonitor true$' "$script_dir/Dockerfile"
assert "Dockerfile enables Git filesystem monitoring globally" "$?"
grep -q 'apk add --no-cache libgcc libstdc++ icu-libs libssl3 && ' "$script_dir/toolchains/powershell/install.dockerfile"
assert "PowerShell tarball layer adds the libraries it needs" "$?"
grep -q '^RUN apk add --no-cache libstdc++$' "$script_dir/agents/opencode/install.dockerfile"
assert "opencode install fragment adds libstdc++" "$?"

# ---------------------------------------------------------------------------
echo "10g. Choosing an existing image that contains the requested toolchains"
superbin="$tmp/superbin"; mkdir -p "$superbin"
cat > "$superbin/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) printf '%s\n' $STUB_IMAGES ;;
    image)
        for a in "$@"; do last="$a"; done
        case "$last" in
            code-it-alpine-dotnet-bun*)  echo dotnet,bun ;;
            code-it-alpine-dotnet-node*) echo dotnet,node ;;
            code-it-alpine-dotnet*)      echo dotnet ;;
            *)                           echo "" ;;
        esac ;;
    *) echo "STUB $*" ;;
esac
EOF
chmod +x "$superbin/docker"
super_args=(--dry-run --work-dir "$script_dir" --save-dir "$save")

# The exact image, when it exists, is used unchanged
out=$(STUB_IMAGES="code-it-alpine-dotnet-bun:latest code-it-alpine-dotnet:latest" PATH="$superbin:$PATH" \
        "$code_it" --toolchain dotnet "${super_args[@]}")
assert_contains "uses the exact image when it exists" "$out" "code-it-alpine-dotnet:latest"
case "$out" in
    *"does not exist; using"*) assert "no substitution when the exact image exists" 1 ;;
    *)                         assert "no substitution when the exact image exists" 0 ;;
esac

# The exact image missing: the most-recently listed image containing the chain wins
out=$(STUB_IMAGES="code-it-alpine-dotnet-bun:latest code-it-alpine-dotnet-node:latest" PATH="$superbin:$PATH" \
        "$code_it" --toolchain dotnet "${super_args[@]}")
assert_contains "substitutes a superset image" "$out" "does not exist; using 'code-it-alpine-dotnet-bun'"
assert_contains "runs the superset image" "$out" "code-it-alpine-dotnet-bun:latest"
assert_contains "notes the extra toolchains" "$out" "also contains bun"

# Order decides: whichever qualifying image is listed first (most recently built)
out=$(STUB_IMAGES="code-it-alpine-dotnet-node:latest code-it-alpine-dotnet-bun:latest" PATH="$superbin:$PATH" \
        "$code_it" --toolchain dotnet "${super_args[@]}")
assert_contains "picks the most recent qualifying image" "$out" "using 'code-it-alpine-dotnet-node'"

# Every requested chain must be present: dotnet-node does not contain bun
out=$(PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet-node:latest" \
    "$code_it" --toolchain dotnet,bun "${super_args[@]}" 2>&1)
assert_contains "requires every requested chain to be present" "$out" "'code-it-alpine-dotnet-bun' does not exist; building it"

# No image contains the requested chain: warn, then build it and run it
out=$(PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet-node:latest code-it-alpine-dotnet-bun:latest" \
    "$code_it" --toolchain python "${super_args[@]}" 2>&1)
assert "builds when no image contains the requested chain" "$?"
assert_contains "warns that the image is missing" "$out" "image 'code-it-alpine-python' does not exist; building it with code-it-build.sh --toolchain python"
assert_contains "builds the missing image" "$out" "-t code-it-alpine-python:latest"
assert_contains "builds the default agents and the chosen one" "$out" "code-it.agents=opencode,claude "
assert_contains "then runs the built image" "$out" "docker run"
case "$out" in
    *"STUB build"*) assert "--dry-run passes --dry-run to the build" 1 ;;
    *)              assert "--dry-run passes --dry-run to the build" 0 ;;
esac

# The build is given the run's toolchains, package caches, locale, runtime and image,
# with the chosen agent added to the defaults
stub_build="$tmp/stub-build.sh"
printf '#!/bin/sh\necho "STUB-BUILD $*"\nexit ${STUB_BUILD_RC:-0}\n' > "$stub_build"; chmod +x "$stub_build"
out=$(CODE_IT_BUILD="$stub_build" PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet:latest" \
    "$code_it" --toolchain python --package-caches npm --locale en-GB --agent codex "${super_args[@]}" 2>&1)
assert_contains "build gets the toolchains and package caches" "$out" "STUB-BUILD --toolchain python --package-caches npm"
assert_contains "build gets the defaults plus the chosen agent" "$out" "--agent opencode,claude,codex"
assert_contains "build gets the save dir, for the saved defaults" "$out" "--save-dir "
assert_contains "build gets the locale, runtime and image" "$out" "--locale en-GB --runtime docker --image code-it-alpine-python --yes --dry-run"
out=$(CODE_IT_BUILD="$stub_build" PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet:latest" \
    "$code_it" --toolchain python --agent claude "${super_args[@]}" 2>&1)
assert_contains "an agent already in the defaults is not repeated" "$out" "--agent opencode,claude --save-dir"
out=$(CODE_IT_BUILD="$stub_build" PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet:latest" \
    "$code_it" --toolchain python --no-agent "${super_args[@]}" 2>&1)
assert_contains "--no-agent builds the default agents" "$out" "--agent opencode,claude --save-dir"
out=$(STUB_BUILD_RC=3 CODE_IT_BUILD="$stub_build" PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet:latest" \
    "$code_it" --toolchain python "${super_args[@]}" 2>&1)
[[ "$?" == "3" ]]; assert "a failed build exits with its code" "$?"
assert_contains "a failed build says so" "$out" "building 'code-it-alpine-python' failed"
case "$out" in
    *"docker run"*) assert "a failed build does not run" 1 ;;
    *)              assert "a failed build does not run" 0 ;;
esac

# An explicit --image is never substituted or built, and errors if missing
out=$(CODE_IT_BUILD="$stub_build" PATH="$superbin:$PATH" STUB_IMAGES="code-it-alpine-dotnet-bun:latest" \
    "$code_it" --toolchain dotnet --image code-it-alpine-nope "${super_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "explicit --image is used as-is and errors if missing" "$?"
case "$out" in
    *STUB-BUILD*) assert "explicit --image is not built" 1 ;;
    *)            assert "explicit --image is not built" 0 ;;
esac

# ---------------------------------------------------------------------------
echo "10h. Dockerfile comment stripping keeps the buildable Dockerfile small"
. "$script_dir/lib/code-it-common.sh"
stripped_df="$tmp/stripped.Dockerfile"
ci_strip_dockerfile_comments < "$script_dir/Dockerfile" > "$stripped_df"
stripped_size=$(wc -c < "$stripped_df")
[[ "$stripped_size" -lt 16384 ]]; assert "stripped Dockerfile is under Apple's 16KB limit ($stripped_size bytes)" "$?"
heredoc_out=$(printf "FROM x\n# gone\nRUN cat <<'EOF' > f\n# kept\nEOF\n" | ci_strip_dockerfile_comments)
[[ "$heredoc_out" == *"# kept"* && "$heredoc_out" != *"# gone"* ]]
assert "stripping preserves heredoc bodies" "$?"
! grep -q '<<' "$script_dir/Dockerfile"
assert "the Dockerfile has no heredocs: their bodies live in image-sources/" "$?"
# go.zsh, zshrc and tmux.conf are not executable on the host, even with the repo on PATH
if git -C "$script_dir" rev-parse --git-dir &>/dev/null; then
    for f in go.zsh zshrc tmux.conf; do
        [[ "$(git -C "$script_dir" ls-files -s "image-sources/$f" | cut -d' ' -f1)" == 100644 ]]
        assert "image-sources/$f is tracked, not executable" "$?"
        [[ "$(git -C "$script_dir" check-attr eol -- "image-sources/$f")" == *": eol: lf" ]]
        assert "checks out LF: image-sources/$f" "$?"
    done
else
    echo "  skip: image-sources modes (not a git checkout)"
fi
grep -q "apk add --no-cache git" "$stripped_df"
assert "stripping keeps RUN lines" "$?"
# The base file builds, with no args, into zsh/vim/tmux/git plus the default agent
# (opencode, which since v2's GA is v2)
grep -q "opencode.ai/v2/install" "$script_dir/Dockerfile"
assert "base Dockerfile carries the default opencode agent" "$?"
# Keep the default region in sync with the opencode definition (no drift)
grep -qF "$(grep -m1 'opencode.ai/v2/install' "$script_dir/agents/opencode/install.dockerfile")" "$script_dir/Dockerfile"
assert "base default agent region matches the opencode fragment" "$?"
grep -qF "'opencode=/home/agent1/.opencode-v2/bin/opencode'" "$script_dir/Dockerfile"
assert "base default agent region writes the opencode map" "$?"
grep -qF "RUN echo 'export PATH=\"/home/agent1/.opencode-v2/bin:\$PATH\"' >> ~/.zshrc" "$script_dir/Dockerfile"
assert "base Dockerfile puts the default agent's binary dir on zsh's PATH" "$?"

# ---------------------------------------------------------------------------
echo "11. Custom options"
# --port is gone: no port is mapped by default, and --run-arg is how ports are
# mapped now (Spec 18)
out=$(PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
case "$out" in
    *" -p "*) assert "no port is mapped by default" 1 ;;
    *)         assert "no port is mapped by default" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" --run-arg -p --run-arg 8000:3000 "${common_args[@]}" 2>&1)
assert "--run-arg maps a port exit code" "$?"
assert_contains "ports are mapped with --run-arg" "$out" "-p 8000:3000"
out=$(PATH="$stub_docker:$PATH" "$code_it" --port 8000 -o "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--port is no longer an option" "$?"
assert_contains "--port says it is unknown" "$out" "Unknown option: --port"
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent-name "MyAgent" "${common_args[@]}")
assert_contains "agent name lowercased in mounts" "$out" "/home/myagent/.config/opencode"
assert_contains "agent name in git author" "$out" 'GIT_AUTHOR_NAME="MyAgent for'
assert_contains "agent name in git committer" "$out" 'GIT_COMMITTER_NAME="MyAgent for'
assert_contains "git committer email passed" "$out" 'GIT_COMMITTER_EMAIL='
out=$(GIT_AUTHOR_NAME="Agent1 for Some One" PATH="$stub_docker:$PATH" "$code_it" --agent-name "MyAgent" "${common_args[@]}")
assert_contains "run inside an agent container does not repeat the agent prefix" "$out" 'GIT_AUTHOR_NAME="MyAgent for Some One"'

# ---------------------------------------------------------------------------
echo "11b. Short-form aliases"
out=$(PATH="$stub_docker:$PATH" "$code_it" -p "explain this" "${common_args[@]}")
assert_contains "-p is --prompt" "$out" '--prompt explain\ this'
out=$(PATH="$stub_docker:$PATH" "$code_it" -t node "${common_args[@]}")
assert_contains "-t is --toolchain" "$out" "'code-it-alpine-node' does not exist; using 'code-it-alpine-dotnet-node'"
out=$(PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" -r container -i code-it-alpine-dotnet-node -w "$script_dir" -s "$save" -d)
assert_contains "-r is --runtime" "$out" "Using container runtime: container"
assert_contains "-i is --image" "$out" "code-it-alpine-dotnet-node:latest"
case "$out" in
    *STUB-DOCKER-RUN*) assert "-d is --dry-run (no run)" 1 ;;
    *)                 assert "-d is --dry-run (no run)" 0 ;;
esac

# ---------------------------------------------------------------------------
echo "12. NuGet package cache: detection and read-only mount"
fakehome="$tmp/fakehome"; mkdir -p "$fakehome"
nuget_cache="$tmp/nuget-cache"; mkdir -p "$nuget_cache"

# (a) NUGET_PACKAGES override: mounted read-only, in both printout and run command
out=$(HOME="$fakehome" NUGET_PACKAGES="$nuget_cache" PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "NUGET_PACKAGES cache mounted read-only (printout)" "$out" "-v \"$nuget_cache:/home/agent1/.nuget/packages-host:ro\""
out=$(HOME="$fakehome" NUGET_PACKAGES="$nuget_cache" PATH="$stub_docker:$PATH" "$code_it" --work-dir "$script_dir" --save-dir "$save")
assert_contains "run command runs the stub" "$out" "STUB-DOCKER-RUN"
assert_contains "NUGET_PACKAGES cache mounted read-only (run)" "$out" "-v $nuget_cache:/home/agent1/.nuget/packages-host:ro"

# (b) globalPackagesFolder from the user-level NuGet.Config
mkdir -p "$fakehome/.nuget/NuGet"
cat > "$fakehome/.nuget/NuGet/NuGet.Config" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <config>
    <add key="globalPackagesFolder" value="$nuget_cache" />
  </config>
</configuration>
EOF
out=$(HOME="$fakehome" NUGET_PACKAGES= PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "globalPackagesFolder from NuGet.Config mounted" "$out" "$nuget_cache:/home/agent1/.nuget/packages-host:ro"

# ... read as XML: attributes in any order or quote style, across lines, CRLF, entities
mkdir -p "$tmp/nuget & cache"
printf '<configuration>\r\n  <config>\r\n    <add\r\n      value='"'"'%s'"'"'\r\n      key="globalPackagesFolder" />\r\n  </config>\r\n</configuration>\r\n' \
    "$tmp/nuget &amp; cache" > "$fakehome/.nuget/NuGet/NuGet.Config"
out=$(HOME="$fakehome" NUGET_PACKAGES= PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "globalPackagesFolder read like XML" "$out" "$tmp/nuget & cache:/home/agent1/.nuget/packages-host:ro"

# ... but not from a comment, nor from outside the <config> section
cat > "$fakehome/.nuget/NuGet/NuGet.Config" <<EOF
<configuration>
  <packageSources>
    <add key="globalPackagesFolder" value="$nuget_cache" />
  </packageSources>
  <config>
    <!-- <add key="globalPackagesFolder" value="$nuget_cache" /> -->
  </config>
</configuration>
EOF
out=$(HOME="$fakehome" NUGET_PACKAGES= PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
[[ "$out" != *packages-host* ]]; assert "globalPackagesFolder ignored in comments and outside <config>" "$?"
rm -f "$fakehome/.nuget/NuGet/NuGet.Config"

# (c) default ~/.nuget/packages
mkdir -p "$fakehome/.nuget/packages"
out=$(HOME="$fakehome" NUGET_PACKAGES= PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "default ~/.nuget/packages mounted" "$out" "$fakehome/.nuget/packages:/home/agent1/.nuget/packages-host:ro"

# (d) no cache found: no mount, and a note is printed
emptyhome="$tmp/emptyhome"; mkdir -p "$emptyhome"
out=$(HOME="$emptyhome" NUGET_PACKAGES= PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "no cache: note printed" "$out" "No NuGet package cache found"
case "$out" in
    *packages-host*) assert "no cache: no nuget mount line" 1 ;;
    *)               assert "no cache: no nuget mount line" 0 ;;
esac

# ---------------------------------------------------------------------------
echo "12b. Toolchain: --toolchain / --package-caches fragment assembly and read-only caches"
npm_cache="$tmp/npm-cache"; mkdir -p "$npm_cache"
bun_cache="$tmp/bun-cache"; mkdir -p "$bun_cache"

# dotnet,node and the package repos they imply (nuget, npm)
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain dotnet,node)
do_capture --toolchain dotnet,node --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "dotnet,node assembles dotnet" 'dotnet-sdk-$version-linux-musl'
assert_in_df "dotnet,node assembles node" "apk add --no-cache nodejs"
assert_not_in_df "dotnet,node leaves bun out" "bun.sh/install"
assert_in_df "dotnet implies the nuget cache" "fallbackPackageFolders"
assert_in_df "node implies the npm cache" "/home/agent1/.npm-host"
assert_contains "reports the resolved toolchains" "$out" "toolchains dotnet,node; package repos nuget,npm"

# --toolchain replaces the default set
do_capture --toolchain node,bun --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "--toolchain node,bun assembles node" "apk add --no-cache nodejs"
assert_in_df "--toolchain node,bun assembles bun" "bun.sh/install"
assert_not_in_df "--toolchain node,bun drops dotnet" 'dotnet-sdk-$version-linux-musl'
assert_not_in_df "--toolchain node,bun drops nuget (dotnet gone)" "fallbackPackageFolders"
assert_in_df "--toolchain node,bun keeps npm (node present)" "/home/agent1/.npm-host"

# --package-caches replaces the implied set, independently of --toolchain
do_capture --toolchain node,bun --package-caches npm --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "--package-caches npm keeps npm" "/home/agent1/.npm-host"
assert_not_in_df "--package-caches npm excludes the bun cache" "/home/agent1/.bun-host"
do_capture --toolchain node,bun --package-caches bun --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "--package-caches bun assembles the bun cache" "/home/agent1/.bun-host"
assert_not_in_df "--package-caches bun excludes npm" "/home/agent1/.npm-host"

# --package-caches nuget with no dotnet still assembles the NuGet cache
do_capture --toolchain bun --package-caches nuget --dockerfile-dir "$script_dir" --runtime docker
assert_in_df "nuget package cache without dotnet" "fallbackPackageFolders"

# The default image name follows --toolchain, so the built and run images agree
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain node,bun)
assert_contains "image name derives from --toolchain" "$out" "-t code-it-alpine-node-bun:latest"

# The old --tech spelling is kept as a hidden alias
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --tech bun)
assert_contains "--tech alias derives the bun image" "$out" "-t code-it-alpine-bun:latest"

# Toolchain aliases resolve to the canonical name: js-node/ts-node -> node, js-bun/ts-bun -> bun
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain js-node)
assert_contains "js-node canonical image name" "$out" "-t code-it-alpine-node:latest"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain ts-node)
assert_contains "ts-node canonical image name" "$out" "-t code-it-alpine-node:latest"
assert_contains "ts-node implies the npm package cache" "$out" "package repos npm"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain js-bun)
assert_contains "js-bun canonical image name" "$out" "-t code-it-alpine-bun:latest"
out=$(PATH="$stub_docker:$PATH" "$build_it" --dry-run --dockerfile-dir "$script_dir" --toolchain ts-bun,bun)
assert_contains "ts-bun aliases bun and dedupes with bun" "$out" "-t code-it-alpine-bun:latest"

# The old --packages spelling is gone, not an alias
PATH="$stub_docker:$PATH" "$code_it" --packages npm "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "removed --packages spelling fails" "$?"

# An image label that disagrees with --toolchain is called out
out=$(STUB_IMAGE_TOOLCHAINS=dotnet PATH="$stub_docker:$PATH" "$code_it" --toolchain node,bun --image code-it-alpine-dotnet-node "${common_args[@]}" 2>&1)
assert_contains "warns when the image label disagrees with --toolchain" "$out" "looks built for toolchains 'dotnet'"
# An image whose agents label lacks the chosen agent stops before docker run, readably
# (the stub answers the agents label lookup with STUB_IMAGE_AGENTS)
out=$(STUB_IMAGE_AGENTS=claude PATH="$stub_docker:$PATH" "$code_it" --agent opencode "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "image without the chosen agent fails" "$?"
assert_contains "names the agents the image has" "$out" "does not contain agent 'opencode'; it has: claude"
[[ "$out" != *STUB-DOCKER-RUN* ]]; assert "image without the chosen agent is not run" "$?"
out=$(STUB_IMAGE_AGENTS=claude PATH="$stub_docker:$PATH" "$code_it" --agent claude "${common_args[@]}" 2>&1)
assert "image with the chosen agent runs" "$?"
# An image whose recorded agent binary differs from the agent's definition is out of
# date (e.g. codex built when its definition named another path): stop before docker run
out=$(STUB_IMAGE_AGENTS=opencode,codex STUB_IMAGE_AGENT_BINARIES=opencode=/home/agent1/.opencode-v2/bin/opencode,codex=/home/agent1/.codex/bin/codex \
    PATH="$stub_docker:$PATH" "$code_it" --agent codex "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "image with an out-of-date agent binary fails" "$?"
assert_contains "names the recorded and expected binaries" "$out" "runs agent 'codex' from /home/agent1/.codex/bin/codex, but agents/codex/config now names /home/agent1/.local/bin/codex"
assert_contains "out-of-date agent binary suggests the rebuild" "$out" "code-it-build.sh --toolchain dotnet,node --agent opencode,codex"
[[ "$out" != *STUB-DOCKER-RUN* ]]; assert "image with an out-of-date agent binary is not run" "$?"
out=$(STUB_IMAGE_AGENTS=opencode,codex STUB_IMAGE_AGENT_BINARIES=opencode=/home/agent1/.opencode-v2/bin/opencode,codex=/home/agent1/.local/bin/codex \
    PATH="$stub_docker:$PATH" "$code_it" --agent codex "${common_args[@]}" 2>&1)
assert "image with the current agent binary runs" "$?"
[[ "$out" != *"out of date"* && "$out" != *predates* ]]; assert "current agent binary gives no out-of-date warning" "$?"
out=$(STUB_IMAGE_AGENTS=opencode,codex PATH="$stub_docker:$PATH" "$code_it" --agent codex "${common_args[@]}" 2>&1)
assert "image without agent-binaries label still runs" "$?"
assert_contains "image without agent-binaries label warns it may be out of date" "$out" "predates code-it recording its agents' binaries"
# Without a label (older images), fall back to the name-based guess
out=$(STUB_IMAGE_TOOLCHAINS="" PATH="$stub_docker:$PATH" "$code_it" --toolchain node,bun --image code-it-alpine-dotnet-node "${common_args[@]}" 2>&1)
assert_contains "falls back to the image-name guess without a label" "$out" "looks built for toolchains 'dotnet,node'"

# Unknown names are hard errors
PATH="$stub_docker:$PATH" "$code_it" --toolchain cobol "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--toolchain with an unknown name fails" "$?"
PATH="$stub_docker:$PATH" "$code_it" --package-caches pip "${common_args[@]}" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--package-caches with an unknown name fails" "$?"

# Host caches for enabled package repos are mounted read-only
out=$(HOME="$fakehome" NPM_CONFIG_CACHE="$npm_cache" PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "npm cache mounted read-only" "$out" "-v \"$npm_cache:/home/agent1/.npm-host:ro\""
out=$(HOME="$fakehome" BUN_INSTALL_CACHE_DIR="$bun_cache" PATH="$stub_docker:$PATH" "$code_it" --package-caches bun "${common_args[@]}")
assert_contains "bun cache mounted read-only" "$out" "-v \"$bun_cache:/home/agent1/.bun-host:ro\""

# Omitting a package repo from --package-caches suppresses its mount entirely
out=$(HOME="$fakehome" NPM_CONFIG_CACHE="$npm_cache" PATH="$stub_docker:$PATH" "$code_it" --toolchain node --package-caches= "${common_args[@]}")
case "$out" in
    *.npm-host*) assert "empty --package-caches: no npm mount" 1 ;;
    *)           assert "empty --package-caches: no npm mount" 0 ;;
esac
out=$(HOME="$fakehome" NUGET_PACKAGES="$nuget_cache" PATH="$stub_docker:$PATH" "$code_it" --toolchain dotnet --package-caches npm "${common_args[@]}")
case "$out" in
    *packages-host*) assert "packages without nuget: no nuget mount" 1 ;;
    *)               assert "packages without nuget: no nuget mount" 0 ;;
esac

# ---------------------------------------------------------------------------
echo "13. Prompt and agent arguments"
# A bare argument, or --prompt, is the agent's opening prompt, spelled each agent's way
out=$(PATH="$stub_docker:$PATH" "$code_it" -c "explain this repo" "${common_args[@]}")
assert_contains "claude: bare prompt appended to the image" "$out" 'code-it-alpine-dotnet-node:latest explain\ this\ repo'
out=$(PATH="$stub_docker:$PATH" "$code_it" -c --prompt "explain this repo" "${common_args[@]}")
assert_contains "claude: --prompt is the same as a bare prompt" "$out" 'code-it-alpine-dotnet-node:latest explain\ this\ repo'
out=$(PATH="$stub_docker:$PATH" "$code_it" -o "explain this repo" "${common_args[@]}")
assert_contains "opencode (v2): prompt becomes --prompt" "$out" 'code-it-alpine-dotnet-node:latest --prompt explain\ this\ repo'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent codex "explain this repo" "${common_args[@]}")
assert_contains "codex: bare argument is the prompt" "$out" 'code-it-alpine-dotnet-node:latest explain\ this\ repo'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent antigravity-cli "explain this repo" "${common_args[@]}")
assert_contains "antigravity-cli: prompt becomes -i" "$out" 'code-it-alpine-dotnet-node:latest -i explain\ this\ repo'
# No prompt and no agent args: nothing is appended, and the run stays interactive
out=$(PATH="$stub_docker:$PATH" "$code_it" -o "${common_args[@]}")
[[ "$out" == *"code-it-alpine-dotnet-node:latest" ]]; assert "opencode (v2): no prompt appends nothing" "$?"
assert_contains "opencode (v2): no-prompt run remains interactive" "$out" "docker run -it"
# No prompt and no agent args: nothing is appended, and the run stays interactive
out=$(PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}")
[[ "$out" == *"code-it-alpine-dotnet-node:latest" ]]; assert "no prompt appends nothing" "$?"
assert_contains "interactive runs allocate a TTY" "$out" "docker run -it"
[[ "$out" != *CODE_AGENT_HEADLESS* ]]; assert "interactive runs are not headless" "$?"
[[ "$out" != *CODE_IT_NO_WAIT* ]]; assert "a failing agent waits for Enter by default" "$?"

# --no-wait: go.zsh closes at once if the agent fails
out=$(PATH="$stub_docker:$PATH" "$code_it" -c --no-wait "${common_args[@]}")
assert_contains "--no-wait passes CODE_IT_NO_WAIT" "$out" "-e CODE_IT_NO_WAIT=1"
out=$(PATH="$stub_docker:$PATH" "$code_it" -c --no-wait --headless "fix it" "${common_args[@]}" 2>&1); rc=$?
[[ $rc -ne 0 ]]; assert "--no-wait with --headless fails" "$?"
assert_contains "--no-wait with --headless says why" "$out" "never wait for Enter"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent --no-wait "${common_args[@]}" 2>&1); rc=$?
[[ $rc -ne 0 ]]; assert "--no-wait with --no-agent fails" "$?"

# --headless: one-shot, no TTY, and the agent's non-interactive form
out=$(PATH="$stub_docker:$PATH" "$code_it" -c --headless "fix the build" "${common_args[@]}")
assert_contains "claude --headless uses -p" "$out" 'code-it-alpine-dotnet-node:latest -p fix\ the\ build'
assert_contains "--headless passes CODE_AGENT_HEADLESS" "$out" "-e CODE_AGENT_HEADLESS=1"
assert_contains "--headless allocates no TTY" "$out" "docker run -i --rm"
out=$(PATH="$stub_docker:$PATH" "$code_it" -o --headless "fix the build" "${common_args[@]}")
assert_contains "opencode (v2) --headless uses standalone run" "$out" 'code-it-alpine-dotnet-node:latest run --standalone fix\ the\ build'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent codex --headless "fix the build" "${common_args[@]}")
assert_contains "codex --headless uses exec" "$out" 'code-it-alpine-dotnet-node:latest exec --skip-git-repo-check fix\ the\ build'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent antigravity-cli --headless "fix the build" "${common_args[@]}")
assert_contains "antigravity-cli --headless uses -p" "$out" 'code-it-alpine-dotnet-node:latest -p fix\ the\ build'
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent antigravity-cli --headless --prompt "tidy" "${common_args[@]}" -- --model gemini-x)
assert_contains "antigravity-cli headless flags precede the prompt" "$out" "code-it-alpine-dotnet-node:latest --model gemini-x -p tidy"
out=$(PATH="$stub_docker:$PATH" "$code_it" -o --headless "${common_args[@]}" -- --session abc)
assert_contains "opencode (v2) headless no-prompt still runs headless" "$out" 'code-it-alpine-dotnet-node:latest run --standalone --session abc'

# -- passes the rest to the agent verbatim
out=$(PATH="$stub_docker:$PATH" "$code_it" -c "${common_args[@]}" -- --continue --model opus)
assert_contains "-- passes agent flags through" "$out" "code-it-alpine-dotnet-node:latest --continue --model opus"
out=$(PATH="$stub_docker:$PATH" "$code_it" -c --headless --prompt "tidy" "${common_args[@]}" -- --max-turns 5)
assert_contains "agent flags precede the prompt for claude" "$out" "code-it-alpine-dotnet-node:latest -p --max-turns 5 tidy"
out=$(PATH="$stub_docker:$PATH" "$code_it" -o --headless --prompt "tidy" "${common_args[@]}" -- --model example/coder)
assert_contains "opencode (v2) headless flags precede the prompt" "$out" "code-it-alpine-dotnet-node:latest run --standalone --model example/coder tidy"
out=$(PATH="$stub_docker:$PATH" "$code_it" -o --headless "${common_args[@]}" -- --session abc)
assert_contains "opencode (v2) headless with no prompt still uses run" "$out" "code-it-alpine-dotnet-node:latest run --standalone --session abc"
# --headless without a prompt leaves the agent command to the caller
out=$(PATH="$stub_docker:$PATH" "$code_it" -c --headless "${common_args[@]}" -- -p "count the files")
assert_contains "--headless with no prompt adds no -p of its own" "$out" 'code-it-alpine-dotnet-node:latest -p count\ the\ files'

# The prompt reaches the container as a single argument
out=$(PATH="$stub_darwin:$stub_container:$PATH" "$code_it" -c "explain this repo" --work-dir "$script_dir" --save-dir "$save")
assert_contains "prompt is passed as one argument" "$out" "[code-it-alpine-dotnet-node:latest][explain this repo]"
out=$(PATH="$stub_darwin:$stub_container:$PATH" "$code_it" -c --headless "fix it" --work-dir "$script_dir" --save-dir "$save")
assert_contains "headless run passes -i and the agent args" "$out" "[-i][--rm]"
assert_contains "headless run passes the prompt after -p" "$out" "[code-it-alpine-dotnet-node:latest][-p][fix it]"

# Two bare prompts is a mistake worth reporting
out=$(PATH="$stub_docker:$PATH" "$code_it" -c "one" "two" "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "two bare prompts fails" "$?"
assert_contains "two bare prompts explains itself" "$out" "Only one prompt"

# ---------------------------------------------------------------------------
echo "13b. --no-agent: a plain zsh shell instead of a coding agent"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent "${common_args[@]}")
assert_contains "--no-agent passes CODE_AGENT_SHELL" "$out" "-e CODE_AGENT_SHELL=1"
[[ "$out" != *CODE_AGENT=* ]]; assert "--no-agent passes no CODE_AGENT" "$?"
[[ "$out" == *"code-it-alpine-dotnet-node:latest" ]]; assert "--no-agent appends nothing after the image" "$?"
assert_contains "--no-agent stays interactive" "$out" "docker run -it"
assert_contains "--no-agent says it runs no agent" "$out" "Using code agent: none (zsh shell)"
case "$out" in
    *.config/opencode*) assert "--no-agent mounts no agent state" 1 ;;
    *)                  assert "--no-agent mounts no agent state" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" --zsh "${common_args[@]}")
assert_contains "--zsh is --no-agent" "$out" "-e CODE_AGENT_SHELL=1"
# No agent to give a prompt to, and nothing to run headlessly
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent "explain this repo" "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--no-agent with a prompt fails" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent --headless "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--no-agent with --headless fails" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent --claude "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--no-agent with --claude fails" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent --opencode "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--no-agent with --opencode fails" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent --agy "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--no-agent with --agy fails" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --no-agent --agent codex "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "--no-agent with --agent fails" "$?"

# ---------------------------------------------------------------------------
echo "14. Bash tab completion"
completions_out=$(
    source "$script_dir/completions/code-it.bash"
    comp() {
        COMP_WORDS=("$@")
        COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
        COMPREPLY=()
        _code_it
        (( ${#COMPREPLY[@]} )) && printf '%s\n' "${COMPREPLY[@]}"
    }
    echo "OPTS:$(comp ./code-it.sh --he | tr '\n' ' ')"
    echo "RUNTIME:$(comp ./code-it.sh --runtime '' | tr '\n' ' ')"
    echo "FREETEXT:$(comp ./code-it.sh --prompt '' | tr '\n' ' ')"
    echo "RUNOPTS:$(comp ./code-it.sh --env | tr '\n' ' ')"
    echo "ENVNAME:$(PATH_FOR_COMPLETION_TEST=1 comp ./code-it.sh -e PATH_FOR_COMP | tr '\n' ' ')"
    echo "RUNARG:$(comp ./code-it.sh --run-arg '' | tr '\n' ' ')"
    echo "CLAUDEALIAS:$(comp ./claude-it.sh -- --mod | tr '\n' ' ')"
    echo "CLAUDEFLAG:$(comp ./code-it.sh -c -- --perm | tr '\n' ' ')"
    echo "CLAUDEMODE:$(comp ./code-it.sh -c -- --permission-mode '' | tr '\n' ' ')"
    echo "OPENCODEDEF:$(comp ./code-it.sh -- --sta | tr '\n' ' ')"
    echo "OPENCODEALIAS:$(comp ./opencode-it.sh -- --se | tr '\n' ' ')"
    echo "CODEX:$(comp ./code-it.sh --agent codex -- --mo | tr '\n' ' ')"
    echo "AGY:$(comp ./code-it.sh --agent antigravity-cli -- --mo | tr '\n' ' ')"
    echo "AGYALIAS:$(comp ./code-it.sh --agent agy -- --mo | tr '\n' ' ')"
    echo "AGYOPT:$(comp ./code-it.sh --agy | tr '\n' ' ')"
    echo "AGYFLAG:$(comp ./code-it.sh --agy -- --mo | tr '\n' ' ')"
    echo "OCALIAS:$(comp ./code-it.sh -a oc -- --se | tr '\n' ' ')"
    echo "AGENTCOMP:$(comp ./code-it.sh --agent '' | tr '\n' ' ')"
    echo "NOAGENT:$(comp ./code-it.sh --no- | tr '\n' ' ')"
)
assert_contains "completes launcher options" "$completions_out" "OPTS:--headless"
assert_contains "completes --agent aliases dynamically" "$completions_out" "agy"
assert_contains "completes --no-agent and --zsh" "$completions_out" "NOAGENT:--no-agent"
assert_contains "completes --runtime values" "$completions_out" "RUNTIME:docker container wslc"
assert_contains "offers nothing for a free-text --prompt" "$completions_out" "FREETEXT:
"
assert_contains "completes --env and --env-file" "$completions_out" "RUNOPTS:--env --env-file"
assert_contains "completes --env with environment variable names" "$completions_out" "ENVNAME:PATH_FOR_COMPLETION_TEST"
assert_contains "offers nothing for a free-text --run-arg" "$completions_out" "RUNARG:
"
assert_contains "claude-it.sh completes claude flags after --" "$completions_out" "CLAUDEALIAS:--model"
assert_contains "-c completes claude flags after --" "$completions_out" "CLAUDEFLAG:--permission-mode"
assert_contains "completes claude --permission-mode values" "$completions_out" "CLAUDEMODE:default acceptEdits"
assert_contains "defaults to opencode (v2) flags after --" "$completions_out" "OPENCODEDEF:--standalone"
assert_contains "opencode-it.sh completes opencode (v2) flags after --" "$completions_out" "OPENCODEALIAS:--server"
assert_contains "codex completes its flags after --" "$completions_out" "CODEX:--model"
assert_contains "antigravity-cli completes its flags after --" "$completions_out" "AGY:--mode"
assert_contains "--agent agy completes antigravity-cli's flags after --" "$completions_out" "AGYALIAS:--mode"
assert_contains "completes --agy launcher option" "$completions_out" "AGYOPT:--agy"
assert_contains "--agy completes antigravity-cli's flags after --" "$completions_out" "AGYFLAG:--mode"
assert_contains "-a oc completes opencode's flags after --" "$completions_out" "OCALIAS:--server"

# ---------------------------------------------------------------------------
echo "15. Container entrypoint (go.zsh) passes its arguments to the agent"
if command -v zsh &>/dev/null; then
    # Point a copy of go.zsh at stubs instead of the image's own paths, so the
    # entrypoint's argument handling can be tested on the host. Inside a code-it
    # container the launcher has set CODE_IT_WORK_DIR, which would send the copy
    # to the real work dir instead of $gowork.
    unset CODE_IT_WORK_DIR
    gowork="$tmp/gowork"; gobin="$tmp/gobin"
    mkdir -p "$gowork/repo" "$gobin"
    sed -e "s#/etc/code-it-agents#$gobin/agents#" \
        -e "s#/work#$gowork#g" "$script_dir/image-sources/go.zsh" > "$tmp/go.zsh"
    chmod +x "$tmp/go.zsh"
    [[ -s "$tmp/go.zsh" ]]; assert "go.zsh copied from image-sources/" "$?"

    for agent in claude opencode codex; do
        cat > "$gobin/$agent" <<EOF
#!/bin/sh
printf 'AGENT-$agent'
printf '[%s]' "\$@"
echo
EOF
        chmod +x "$gobin/$agent"
    done
    # go.zsh resolves the agent binary from the build-time name=binary map
    printf 'opencode=%s/opencode\nclaude=%s/claude\ncodex=%s/codex\n' "$gobin" "$gobin" "$gobin" > "$gobin/agents"
    # tmux takes the command as one string: run it, so what the agent receives is visible
    cat > "$gobin/tmux" <<'EOF'
#!/bin/sh
case "$*" in *" -d"*) exit 0 ;; esac
case "$1" in
    set-window-option) exit 0 ;;
    capture-pane) printf 'Resume this session with --continue\n'; exit 0 ;;
esac
for a in "$@"; do last="$a"; done
TMUX_PANE=%1
export TMUX_PANE
eval "$last"
EOF
    chmod +x "$gobin/tmux"
    cat > "$gobin/git" <<'EOF'
#!/bin/sh
if [ -n "${GIT_CALLS:-}" ]; then printf '%s\n' "$*" >> "$GIT_CALLS"; fi
exit 0
EOF
    chmod +x "$gobin/git"

    git_calls="$tmp/git-calls"
    : > "$git_calls"
    out=$(PATH="$gobin:$PATH" GIT_CALLS="$git_calls" CODE_AGENT=claude zsh "$tmp/go.zsh" 2>&1)
    assert_contains "go.zsh upgrades mounted repo indexes to version 4" "$(<"$git_calls")" "-C $gowork/repo/ update-index --index-version 4"
    assert_contains "go.zsh runs the chosen agent in tmux" "$out" "AGENT-claude"
    assert_contains "go.zsh reprints the agent's final screen after tmux exits" "$out" "Resume this session with --continue"
    # The stub agent ends its output with a newline; go.zsh then adds two more, so
    # a blank line still separates the header from wherever the agent left the cursor.
    assert_contains "go.zsh puts a blank line between the agent's output and its reprinted screen" "$out" $'\n\n\n--- Agent screen at exit ---\n'
    # The launcher mounts the work dir at /work/<parent>/<name>, so go.zsh must trust
    # that path, not just /work and its immediate children. A work dir with no
    # subdirectories must not make zsh abort go.zsh on an empty glob.
    mkdir -p "$gowork/parent/leaf"
    : > "$git_calls"
    out=$(PATH="$gobin:$PATH" GIT_CALLS="$git_calls" CODE_IT_WORK_DIR="$gowork/parent/leaf" CODE_AGENT=claude zsh "$tmp/go.zsh" 2>&1)
    assert_contains "go.zsh marks the nested mounted work dir as a git safe.directory" "$(<"$git_calls")" "config --global --add safe.directory $gowork/parent/leaf"
    assert_contains "go.zsh starts the agent in a work dir with no subdirectories" "$out" "AGENT-claude"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=opencode zsh "$tmp/go.zsh" --prompt "explain this repo" 2>&1)
    assert_contains "go.zsh forwards arguments through tmux, unsplit" "$out" "AGENT-opencode[--prompt][explain this repo]"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=opencode CODE_AGENT_HEADLESS=1 zsh "$tmp/go.zsh" run --standalone "fix the build" 2>&1)
    assert_contains "go.zsh runs opencode (v2) with translated arguments" "$out" "AGENT-opencode[run][--standalone][fix the build]"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=codex zsh "$tmp/go.zsh" "explain this repo" 2>&1)
    assert_contains "go.zsh runs codex with its arguments" "$out" "AGENT-codex[explain this repo]"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=claude CODE_AGENT_HEADLESS=1 zsh "$tmp/go.zsh" -p "fix it; rm -rf /" 2>&1)
    assert_contains "headless go.zsh runs the agent directly" "$out" "AGENT-claude[-p][fix it; rm -rf /]"
    [[ "$out" != *AGENT-claude*AGENT-claude* ]]; assert "headless go.zsh does not also start tmux" "$?"
    # CODE_AGENT_SHELL=1 (code-it --no-agent) runs a plain zsh, never an installed agent.
    # This tmux stub prints the shell command instead of running it.
    shellstub="$tmp/goshell"; mkdir -p "$shellstub"
    cat > "$shellstub/tmux" <<'EOF'
#!/bin/sh
for a in "$@"; do last="$a"; done
printf 'TMUX-CMD:%s\n' "$last"
EOF
    chmod +x "$shellstub/tmux"
    out=$(PATH="$shellstub:$gobin:$PATH" CODE_AGENT_SHELL=1 zsh "$tmp/go.zsh" 2>&1)
    assert_contains "go.zsh --no-agent runs zsh in tmux" "$out" "TMUX-CMD:zsh"
    [[ "$out" != *AGENT-* ]]; assert "go.zsh --no-agent runs no agent" "$?"
    [[ "$out" != *"Press Enter"* ]]; assert "go.zsh --no-agent zsh never waits for Enter" "$?"
    # A failing agent's error stays on screen until Enter, unless CODE_IT_NO_WAIT
    cat > "$gobin/failing" <<'EOF'
#!/bin/sh
echo agent error; exit 3
EOF
    chmod +x "$gobin/failing"
    printf 'claude=%s/claude\nfailing=%s/failing\n' "$gobin" "$gobin" > "$gobin/agents"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=failing zsh "$tmp/go.zsh" </dev/null 2>&1); rc=$?
    assert_contains "go.zsh keeps a failing agent's error on screen" "$out" "agent error"
    assert_contains "go.zsh shows a failing agent's status, waiting for Enter" "$out" "failing exited with status 3. Press Enter to close."
    [[ "$rc" == "3" ]]; assert "go.zsh preserves the failing agent's exit status after waiting" "$?"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=claude zsh "$tmp/go.zsh" </dev/null 2>&1)
    [[ "$out" != *"Press Enter"* ]]; assert "go.zsh closes at once when the agent succeeds" "$?"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=failing CODE_IT_NO_WAIT=1 zsh "$tmp/go.zsh" </dev/null 2>&1)
    assert_contains "go.zsh with CODE_IT_NO_WAIT still shows the agent's error" "$out" "agent error"
    [[ "$out" != *"Press Enter"* ]]; assert "go.zsh with CODE_IT_NO_WAIT closes at once" "$?"
    # an agent missing from the image is an error, never another agent given its arguments
    printf 'claude=%s/claude\n' "$gobin" > "$gobin/agents"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=opencode zsh "$tmp/go.zsh" --prompt "hi" 2>&1)
    [[ "$?" != "0" ]]; assert "go.zsh fails for an agent the image lacks" "$?"
    assert_contains "go.zsh names the missing agent" "$out" "Agent 'opencode' is not installed in this image. It has: claude"
    [[ "$out" != *AGENT-claude* ]]; assert "go.zsh does not fall back to another agent" "$?"
    printf 'claude=%s/no-such-claude\n' "$gobin" > "$gobin/agents"
    out=$(PATH="$gobin:$PATH" CODE_AGENT=claude zsh "$tmp/go.zsh" 2>&1)
    [[ "$?" != "0" ]]; assert "go.zsh fails when the agent binary is missing" "$?"
    assert_contains "go.zsh reports the missing binary" "$out" "no-such-claude is missing from this image"
else
    echo "  skip: go.zsh tests (no zsh)"
fi

# ---------------------------------------------------------------------------
echo "16. code-it-add-agent"
add_agent="$script_dir/code-it-add-agent.sh"
stub_ci="$tmp/stub-code-it.sh"
cat > "$stub_ci" <<'EOF'
#!/bin/sh
echo "STUB-CODE-IT $*"
exit "${STUB_CODE_IT_EXIT:-0}"
EOF
chmod +x "$stub_ci"

mkrepo() {
    local d="$1"
    mkdir -p "$d"
    git -C "$d" init -q
    git -C "$d" config user.email a@b.c
    git -C "$d" config user.name T
    echo x > "$d/x"
    git -C "$d" add -A
    git -C "$d" commit -qm init
}

# (a) --dry-run prints the prompt and the command, and changes nothing
repo_a="$tmp/addagent-a"; mkrepo "$repo_a"
out=$(PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_a" --code-it "$stub_ci" --dry-run 2>&1)
assert "add-agent --dry-run exit code" "$?"
assert_contains "add-agent prompt names the agent" "$out" "Agent to add: cursor"
assert_contains "add-agent prompt includes the gate" "$out" "Gate first"
assert_contains "add-agent prompt requires an official install channel" "$out" "official install channel"
assert_contains "add-agent dry-run prints the command" "$out" "code-it.sh"
assert_contains "add-agent dry-run prints code-it --headless" "$out" "--headless"
[[ -z "$(git -C "$repo_a" branch --list 'add-agent/*')" ]]; assert "add-agent --dry-run creates no branch" "$?"

# (b) --url is included in the prompt
out=$(PATH="$stub_docker:$PATH" "$add_agent" cursor --url "https://docs.example/cursor" --repo "$repo_a" --code-it "$stub_ci" --dry-run 2>&1)
assert_contains "add-agent prompt includes the docs URL" "$out" "https://docs.example/cursor"

# (c) a dirty repo is refused
printf 'y\n' >> "$repo_a/x"
PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_a" --code-it "$stub_ci" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "add-agent refuses a dirty repo" "$?"
git -C "$repo_a" checkout -q -- .

# (d) it creates the branch, runs code-it, and prints the branch and summary
out=$(PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_a" --code-it "$stub_ci" 2>&1)
assert "add-agent run exit code" "$?"
assert_contains "add-agent runs code-it headless" "$out" "STUB-CODE-IT"
[[ "$(git -C "$repo_a" rev-parse --abbrev-ref HEAD)" == "add-agent/cursor" ]]
assert "add-agent checks out the new branch" "$?"
assert_contains "add-agent prints the branch" "$out" "Branch: add-agent/cursor"
assert_contains "add-agent prints a changes summary" "$out" "Changes:"

# (e) a non-zero code-it exit (the gate refusal) is propagated
repo_b="$tmp/addagent-b"; mkrepo "$repo_b"
STUB_CODE_IT_EXIT=3 PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_b" --code-it "$stub_ci" >/dev/null 2>&1
[[ "$?" == "3" ]]; assert "add-agent propagates a non-zero gate refusal" "$?"
[[ "$(git -C "$repo_b" symbolic-ref --short HEAD)" != "add-agent/cursor" ]]
assert "add-agent goes back to the starting branch after a failure with no changes" "$?"
[[ -z "$(git -C "$repo_b" branch --list 'add-agent/cursor')" ]]
assert "add-agent removes the empty branch after a failure" "$?"
STUB_CODE_IT_EXIT=3 PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_b" --code-it "$stub_ci" >/dev/null 2>&1
[[ "$?" == "3" ]]; assert "add-agent can be retried after a failure with no changes" "$?"

# (e2) a failure that leaves commits keeps the branch for inspection
stub_ci_commit="$tmp/stub-code-it-commit.sh"
cat > "$stub_ci_commit" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" = --work-dir ] && dir="$2"; shift; done
echo y > "$dir/y"; git -C "$dir" add y; git -C "$dir" commit -qm partial
exit 3
EOF
chmod +x "$stub_ci_commit"
repo_b2="$tmp/addagent-b2"; mkrepo "$repo_b2"
PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_b2" --code-it "$stub_ci_commit" >/dev/null 2>&1
[[ "$(git -C "$repo_b2" symbolic-ref --short HEAD)" == "add-agent/cursor" ]]
assert "add-agent keeps a failed branch that has commits" "$?"

# (f) an existing branch is refused
repo_c="$tmp/addagent-c"; mkrepo "$repo_c"
git -C "$repo_c" branch "add-agent/cursor"
PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_c" --code-it "$stub_ci" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "add-agent refuses an existing branch" "$?"
out=$(PATH="$stub_docker:$PATH" "$add_agent" cursor --repo "$repo_c" --code-it "$stub_ci" 2>&1)
assert_contains "add-agent says how to delete an existing branch" "$out" "branch -D 'add-agent/cursor'"

# ---------------------------------------------------------------------------
echo "17. code-it-add-toolchain"
add_tc="$script_dir/code-it-add-toolchain.sh"

# (a) --dry-run prints the prompt (with the security gate) and the command
repo_d="$tmp/addtc-a"; mkrepo "$repo_d"
out=$(PATH="$stub_docker:$PATH" "$add_tc" java --repo "$repo_d" --code-it "$stub_ci" --dry-run 2>&1)
assert "add-toolchain --dry-run exit code" "$?"
assert_contains "add-toolchain prompt names the toolchain" "$out" "Toolchain to add: java"
assert_contains "add-toolchain prompt includes the gate" "$out" "Gate first"
assert_contains "add-toolchain prompt requires a secure install" "$out" "installs securely"
assert_contains "add-toolchain prompt requires musl builds" "$out" "musl builds for x86_64 and aarch64"
assert_contains "add-toolchain dry-run prints the command" "$out" "--headless"
[[ -z "$(git -C "$repo_d" branch --list 'add-toolchain/*')" ]]; assert "add-toolchain --dry-run creates no branch" "$?"

# (b) --url is included
out=$(PATH="$stub_docker:$PATH" "$add_tc" java --url "https://openjdk.org/install/" --repo "$repo_d" --code-it "$stub_ci" --dry-run 2>&1)
assert_contains "add-toolchain prompt includes the docs URL" "$out" "https://openjdk.org/install/"

# (c) dirty repo refusal
printf 'y\n' >> "$repo_d/x"
PATH="$stub_docker:$PATH" "$add_tc" java --repo "$repo_d" --code-it "$stub_ci" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "add-toolchain refuses a dirty repo" "$?"
git -C "$repo_d" checkout -q -- .

# (d) branch creation and summary
out=$(PATH="$stub_docker:$PATH" "$add_tc" java --repo "$repo_d" --code-it "$stub_ci" 2>&1)
assert "add-toolchain run exit code" "$?"
[[ "$(git -C "$repo_d" rev-parse --abbrev-ref HEAD)" == "add-toolchain/java" ]]
assert "add-toolchain checks out the new branch" "$?"
assert_contains "add-toolchain prints the branch" "$out" "Branch: add-toolchain/java"

# (e) gate refusal exit code is propagated
repo_e="$tmp/addtc-b"; mkrepo "$repo_e"
STUB_CODE_IT_EXIT=4 PATH="$stub_docker:$PATH" "$add_tc" java --repo "$repo_e" --code-it "$stub_ci" >/dev/null 2>&1
[[ "$?" == "4" ]]; assert "add-toolchain propagates a gate refusal" "$?"

# ---------------------------------------------------------------------------
echo "18. code-it-first-run"
first_run="$script_dir/code-it-first-run.sh"
stub_first_build="$tmp/stub-first-build.sh"
cat > "$stub_first_build" <<'EOF'
#!/bin/sh
selection_file="" toolchain=node agents=opencode dry_run=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --selection-file) selection_file="$2"; shift 2 ;;
        --toolchain) toolchain="$2"; shift 2 ;;
        --agent) agents="$2"; shift 2 ;;
        --dry-run) dry_run=true; shift ;;
        *) shift ;;
    esac
done
printf 'toolchains=%s\nagents=%s\n' "$toolchain" "$agents" > "$selection_file"
[ "$dry_run" = true ] || touch "$STUB_FIRST_BUILD_MARKER"
echo "STUB-FIRST-BUILD"
EOF
chmod +x "$stub_first_build"

firsthome="$tmp/firsthome"; mkdir -p "$firsthome"

out=$(HOME="$firsthome" STUB_FIRST_BUILD_MARKER="$tmp/first-build-ran" PATH="$stub_docker:$PATH" \
        bash "$first_run" --yes --dry-run --toolchain node --agents opencode \
        --code-it-build "$stub_first_build" 2>&1)
assert "first-run delegation exit code" "$?"
assert_contains "first-run asks build to own selection" "$out" "--interactive"
assert_contains "first-run forwards the explicit toolchain" "$out" "--toolchain node"
assert_contains "first-run forwards the explicit agent" "$out" "--agent opencode"
assert_contains "first-run forwards yes and dry-run" "$out" "--yes --dry-run"
[[ ! -e "$tmp/first-build-ran" ]]; assert "first-run dry-run does not build" "$?"

# (d) copy carries state over but never overwrites
fh="$tmp/firstcopy-home"; fs="$tmp/firstcopy-save"
# opencode has AGENT_SAVE_SUBDIR, so its copy goes under opencode-v2/
mkdir -p "$fh/.config/opencode" "$fs/opencode-v2/.config/opencode"
echo ORIGINAL > "$fh/.config/opencode/config.json"
echo NEW > "$fh/.config/opencode/new.json"
echo KEEP > "$fs/opencode-v2/.config/opencode/config.json"
out=$(HOME="$fh" STUB_FIRST_BUILD_MARKER="$tmp/first-build-ran" PATH="$stub_docker:$PATH" bash "$first_run" --yes --toolchain node --agents opencode \
        --save-dir "$fs" --code-it-build "$stub_first_build" 2>&1)
assert "first-run copy exit code" "$?"
assert_contains "first-run invoked the build" "$out" "STUB-FIRST-BUILD"
[[ "$(cat "$fs/opencode-v2/.config/opencode/config.json")" == "KEEP" ]]; assert "first-run never overwrites existing state" "$?"
[[ "$(cat "$fs/opencode-v2/.config/opencode/new.json")" == "NEW" ]]; assert "first-run copies missing state into the agent's save subdir" "$?"
[[ ! -e "$fs/.config/opencode/new.json" ]]; assert "first-run copies nothing to the save dir root for opencode" "$?"
assert_contains "first-run warns that credentials are copied" "$out" "credentials"
assert_contains "first-run prints the start command" "$out" "code-it.sh --agent opencode"

# (e) --dry-run makes no changes and copies nothing
rm -f "$tmp/first-build-ran"
fd="$tmp/firstdry"; mkdir -p "$fd"
out=$(HOME="$fh" STUB_FIRST_BUILD_MARKER="$tmp/first-build-ran" PATH="$stub_docker:$PATH" bash "$first_run" --yes --dry-run --toolchain node --agents opencode \
        --save-dir "$fd/save" --code-it-build "$stub_first_build" 2>&1)
[[ ! -e "$fd/save" ]]; assert "first-run --dry-run creates no save dir" "$?"
assert_contains "first-run --dry-run says build was delegated" "$out" "--dry-run"
assert_contains "first-run --dry-run says what it would copy" "$out" "would copy"
assert_contains "first-run --dry-run says what permissions it would set" "$out" "would set session.permissions to autoaccept"
[[ ! -e "$tmp/first-build-ran" ]]; assert "first-run --dry-run ran no build" "$?"

# (f) copied state is edited to run without permission prompts, keeping the rest. Spec 19.
ph="$tmp/firstperm-home"; ps="$tmp/firstperm-save"
mkdir -p "$ph/.claude" "$ph/.config/opencode"
printf '{\n  "model": "opus",\n  "permissions": {\n    "defaultMode": "default",\n    "allow": ["Bash(ls)"]\n  }\n}\n' > "$ph/.claude/settings.json"
printf '{\n  "theme": "dark"\n}\n' > "$ph/.config/opencode/tui.json"
out=$(HOME="$ph" STUB_FIRST_BUILD_MARKER="$tmp/first-build-ran" PATH="$stub_docker:$PATH" bash "$first_run" --yes --toolchain node --agents claude,opencode \
        --save-dir "$ps" --code-it-build "$stub_first_build" 2>&1)
assert "first-run permissions exit code" "$?"
settings=$(tr -d '[:space:]' < "$ps/.claude/settings.json")
assert_contains "copied Claude settings are set to bypassPermissions" "$settings" '"defaultMode":"bypassPermissions"'
assert_contains "copied Claude settings skip the dangerous-mode prompt" "$settings" '"skipDangerousModePermissionPrompt":true'
assert_contains "copied Claude settings keep their model" "$settings" '"model":"opus"'
assert_contains "copied Claude settings keep their allow list" "$settings" '"allow":["Bash(ls)"]'
tui=$(tr -d '[:space:]' < "$ps/opencode-v2/.config/opencode/tui.json")
assert_contains "copied OpenCode TUI config auto-accepts permissions" "$tui" '"session":{"permissions":"autoaccept"}'
assert_contains "copied OpenCode TUI config keeps its theme" "$tui" '"theme":"dark"'
[[ -f "$ps/opencode-v2/.config/opencode/opencode.json" ]]; assert "first-run fills in OpenCode's default config" "$?"
assert_contains "first-run says what permissions it set" "$out" "set permissions.defaultMode to bypassPermissions"

# (g) with nothing copied, the settings are created
nh="$tmp/firstperm-nohome"; nsv="$tmp/firstperm-nosave"; mkdir -p "$nh"
out=$(HOME="$nh" STUB_FIRST_BUILD_MARKER="$tmp/first-build-ran" PATH="$stub_docker:$PATH" bash "$first_run" --yes --toolchain node --agents claude,opencode \
        --save-dir "$nsv" --code-it-build "$stub_first_build" 2>&1)
assert "first-run permissions without host state exit code" "$?"
[[ "$(tr -d '[:space:]' < "$nsv/.claude/settings.json")" == '{"permissions":{"defaultMode":"bypassPermissions"},"skipDangerousModePermissionPrompt":true}' ]]
assert "first-run creates Claude settings that bypass permissions" "$?"
[[ "$(tr -d '[:space:]' < "$nsv/opencode-v2/.config/opencode/tui.json")" == '{"session":{"permissions":"autoaccept"}}' ]]
assert "first-run creates an OpenCode TUI config that auto-accepts" "$?"

# (h) ci_json_set_path: nested keys in a new file, and a file that is not an object
(
    . "$script_dir/lib/code-it-common.sh"
    ci_json_set_path "$tmp/jsp/new.json" a.b.c x && ci_json_set_path "$tmp/jsp/new.json" a.d true
) 2>/dev/null
assert "ci_json_set_path creates and extends nested keys" "$?"
assert_contains "ci_json_set_path writes nested keys" "$(tr -d '[:space:]' < "$tmp/jsp/new.json")" '"b":{"c":"x"}'
assert_contains "ci_json_set_path writes booleans" "$(tr -d '[:space:]' < "$tmp/jsp/new.json")" '"d":true'
echo '[1, 2]' > "$tmp/jsp/array.json"
out=$(. "$script_dir/lib/code-it-common.sh"; ci_json_set_path "$tmp/jsp/array.json" a x 2>&1)
[[ "$?" != 0 ]]; assert "ci_json_set_path refuses a file that is not an object" "$?"
assert_contains "ci_json_set_path says to set it by hand" "$out" "by hand"
[[ "$(cat "$tmp/jsp/array.json")" == '[1, 2]' ]]; assert "ci_json_set_path leaves that file alone" "$?"

# ---------------------------------------------------------------------------
echo "19. Image memory and default toolchains"
histbin="$tmp/histbin"; mkdir -p "$histbin"
cat > "$histbin/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) printf '%s\n' code-it-alpine-dotnet:latest code-it-alpine-dotnet-node:latest code-it-alpine-python:latest code-it-alpine-dotnet-node-cobol:latest code-it-alpine-dotnet-node-powershell:latest ;;
    image)
        for a in "$@"; do last="$a"; done
        case "$last" in
            *python*)      echo python ;;
            *cobol*)       echo dotnet,node,cobol ;;
            *powershell*)  echo dotnet,node,powershell ;;
            *dotnet-node*) echo dotnet,node ;;
            *dotnet*)      echo dotnet ;;
            *)             echo "" ;;
        esac ;;
    run)   echo "HIST-RUN $*" ;;
    build) echo "HIST-BUILD $*" ;;
    *)     echo "STUB $*" ;;
esac
EOF
chmod +x "$histbin/docker"

stub_first_run="$tmp/stub-first-run.sh"
cat > "$stub_first_run" <<'EOF'
#!/bin/sh
echo "STUB-FIRST-RUN $*"
exit 0
EOF
chmod +x "$stub_first_run"

# (a) save dir exists with history: the 70% weighted rule (Spec 09) chooses
hsel="$tmp/histselect"; mkdir -p "$hsel"
printf '20260101 code-it-alpine-dotnet-node\n20260102 code-it-alpine-python\n20260103 code-it-alpine-python\n20260104 code-it-alpine-python\n20260105 code-it-alpine-python\n' > "$hsel/image-history"
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hsel" 2>&1)
assert "default selection exit code" "$?"
assert_contains "uses the remembered image (70% rule)" "$out" "Using remembered image: code-it-alpine-python"
assert_contains "runs that image" "$out" "code-it-alpine-python:latest"

# (b) explicit --toolchain bypasses the default selection
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hsel" --toolchain dotnet 2>&1)
case "$out" in
    *"Using remembered image"*|*"Using existing image"*) assert "explicit --toolchain bypasses the default" 1 ;;
    *)                                                   assert "explicit --toolchain bypasses the default" 0 ;;
esac
assert_contains "explicit --toolchain is honoured" "$out" "code-it-alpine-dotnet:latest"

# (c) explicit --image bypasses the default selection
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hsel" --image code-it-alpine-dotnet-node 2>&1)
case "$out" in
    *"Using remembered image"*|*"Using existing image"*) assert "explicit --image bypasses the default" 1 ;;
    *)                                                   assert "explicit --image bypasses the default" 0 ;;
esac

# (k) a remembered image labelled with a toolchain this checkout does not know (built
# by another branch) is still used, for the chains that are known
hunk="$tmp/histunknown"; mkdir -p "$hunk"
printf '20260101 code-it-alpine-dotnet-node-cobol\n' > "$hunk/image-history"
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hunk" 2>&1)
assert "an unknown chain in the remembered image's label is not an error" "$?"
[[ "$out" != *"Unknown toolchain"* ]]; assert "an unknown label chain gives no unknown-toolchain warning" "$?"
assert_contains "notes the unknown label chain" "$out" "has toolchains this code-it does not know (dotnet,node,cobol); using dotnet,node"
assert_contains "runs the image with the unknown label chain" "$out" "code-it-alpine-dotnet-node-cobol:latest"
assert_contains "the known label chains decide the package caches" "$out" "NuGet package cache"

# (l) powershell is a known chain: its remembered image is used with no note
hpwsh="$tmp/histpwsh"; mkdir -p "$hpwsh"
printf '20260101 code-it-alpine-dotnet-node-powershell\n20260102 code-it-alpine-dotnet-node-powershell\n' > "$hpwsh/image-history"
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hpwsh" 2>&1)
assert_contains "uses the remembered powershell image" "$out" "Using remembered image: code-it-alpine-dotnet-node-powershell"
[[ "$out" != *"does not know"* ]]; assert "powershell in a label is known" "$?"

# (d) save dir exists but no history: the most recently built existing code-it image
hnone="$tmp/histnone"; mkdir -p "$hnone"
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hnone" 2>&1)
assert_contains "no history: uses the most recently built existing image" "$out" "Using existing image: code-it-alpine-dotnet"
assert_contains "no history: runs that image" "$out" "code-it-alpine-dotnet:latest"

# (j) history exists but no remembered image covers 70%: fall back to the most recent
# existing code-it image
hfall="$tmp/histfallback"; mkdir -p "$hfall"
printf '20260101 code-it-alpine-dotnet\n20260102 code-it-alpine-node\n20260103 code-it-alpine-bun\n20260104 code-it-alpine-python\n20260105 code-it-alpine-dotnet\n' > "$hfall/image-history"
out=$(PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hfall" 2>&1)
assert_contains "no 70% cover: falls back to an existing image" "$out" "Using existing image: code-it-alpine-dotnet"
assert_contains "no 70% cover: runs that image" "$out" "code-it-alpine-dotnet:latest"

# (g) save dir missing: run first-run
ns="$tmp/nosave-first-run"
out=$(CODE_IT_FIRST_RUN="$stub_first_run" PATH="$histbin:$PATH" "$code_it" --work-dir "$script_dir" --save-dir "$ns" 2>&1)
assert "missing save dir exits 0 via first-run" "$?"
assert_contains "missing save dir runs first-run" "$out" "STUB-FIRST-RUN"
assert_contains "first-run is given --save-dir" "$out" "--save-dir"

# (h) save dir exists but no code-it image: run first-run
emptybin="$tmp/emptybin"; mkdir -p "$emptybin"
# docker images succeeds with no output, but image inspect fails (no such image)
printf '#!/bin/sh\ncase "$1" in image) exit 1;; esac\nexit 0\n' > "$emptybin/docker"; chmod +x "$emptybin/docker"
out=$(CODE_IT_FIRST_RUN="$stub_first_run" PATH="$emptybin:$PATH" "$code_it" --work-dir "$script_dir" --save-dir "$hsel" 2>&1)
assert_contains "no code-it image runs first-run" "$out" "STUB-FIRST-RUN"

# (i) --dry-run with a missing save dir: report, do not run first-run
out=$(CODE_IT_FIRST_RUN="$stub_first_run" PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$tmp/nosave-first-run2" 2>&1)
assert_contains "dry-run says it would run first-run" "$out" "would run"
case "$out" in
    *STUB-FIRST-RUN*) assert "dry-run does not run first-run" 1 ;;
    *)                assert "dry-run does not run first-run" 0 ;;
esac

# (e) every non-dry-run invocation is recorded, keeping only the newest 15
hrec="$tmp/histrecord"; mkdir -p "$hrec"
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    printf '202601%02d code-it-alpine-dotnet-node\n' "$i" >> "$hrec/image-history"
done
oldest_before=$(head -1 "$hrec/image-history")
PATH="$histbin:$PATH" "$code_it" --work-dir "$script_dir" --save-dir "$hrec" --toolchain dotnet,node >/dev/null 2>&1
assert "history recording run exit code" "$?"
[[ "$(wc -l < "$hrec/image-history")" == "15" ]]; assert "history keeps only 15 lines" "$?"
grep -qE "^[0-9]{8} code-it-alpine-dotnet-node$" "$hrec/image-history"
assert "history records 'yyyymmdd image-name'" "$?"
[[ "$(head -1 "$hrec/image-history")" != "$oldest_before" ]]; assert "history forgets the oldest line" "$?"

# (f) --dry-run records nothing
hdry="$tmp/histdry"; mkdir -p "$hdry"
PATH="$histbin:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$hdry" --toolchain dotnet,node >/dev/null 2>&1
[[ ! -e "$hdry/image-history" ]]; assert "--dry-run records no history" "$?"

# ---------------------------------------------------------------------------
echo "20. Locale: --locale, defaulting to the host's"
common_lib="$script_dir/lib/code-it-common.sh"
# Run a command with LC_ALL and LANG unset, so only the ones it is given apply
no_locale_env() { env -u LC_ALL -u LANG "$@"; }

# Windows, macOS and POSIX spellings all become a POSIX UTF-8 name
while IFS='|' read -r raw want; do
    got=$(bash -c '. "$1"; ci_normalise_locale "$2"' _ "$common_lib" "$raw")
    [[ "$got" == "$want" ]]; assert "normalise '$raw' -> '$want' (got '$got')" "$?"
done <<'LOCALES'
en_GB.UTF-8|en_GB.UTF-8
en_GB.utf8|en_GB.UTF-8
en_US.ISO-8859-1|en_US.UTF-8
en-GB|en_GB.UTF-8
sr-Latn-RS|sr_RS.UTF-8@latin
sr_RS@latin|sr_RS.UTF-8@latin
zh-Hans-CN|zh_CN.UTF-8
zh-Hans_CN|zh_CN.UTF-8
en_GB@rg=gbzzzz|en_GB.UTF-8
de_DE@euro|de_DE.UTF-8
es-419|es.UTF-8
fr|fr.UTF-8
C|C.UTF-8
POSIX|C.UTF-8
C.UTF-8|C.UTF-8
LOCALES
for raw in "" 123 x-IV "en GB"; do
    bash -c '. "$1"; ci_normalise_locale "$2"' _ "$common_lib" "$raw" >/dev/null
    [[ "$?" != "0" ]]; assert "normalise rejects '$raw'" "$?"
done

# Host detection, with stub uname (-s and -r), macOS defaults and Windows reg.exe
locale_bin() {
    local dir="$tmp/locale-$1"
    mkdir -p "$dir"
    printf '#!/bin/sh\ncase "$1" in -r) echo "%s" ;; *) echo "%s" ;; esac\n' "$3" "$2" > "$dir/uname"
    printf '#!/bin/sh\n[ "$*" = "read -g AppleLocale" ] && echo "en_AU@rg=auzzzz"\n' > "$dir/defaults"
    # reg.exe prints CRLF lines; it must receive /v unmangled by MSYS path conversion
    cat > "$dir/reg.exe" <<'REG'
#!/bin/sh
[ "$3" = "/v" ] && [ "$4" = "LocaleName" ] || exit 1
printf '\r\nHKEY_CURRENT_USER\\Control Panel\\International\r\n    LocaleName    REG_SZ    de-CH\r\n\r\n'
REG
    chmod +x "$dir/uname" "$dir/defaults" "$dir/reg.exe"
    printf '%s' "$dir"
}
linux_bin=$(locale_bin linux Linux 6.1.0-generic)
wsl_bin=$(locale_bin wsl Linux 6.18.40.1-microsoft-standard-WSL2)
mingw_bin=$(locale_bin mingw MINGW64_NT-10.0 3.4.10)
darwin_bin=$(locale_bin darwin Darwin 23.0.0)
# resolve_locale PATH_PREFIX RAW [VAR=VALUE...]: ci_resolve_locale RAW in a fresh bash
resolve_locale() {
    local bin="$1" raw="$2"
    shift 2
    no_locale_env "$@" PATH="$bin:$PATH" bash -c '. "$1"; ci_resolve_locale "$2"' _ "$common_lib" "$raw"
}

out=$(resolve_locale "$linux_bin" like-host LANG=fr_FR.UTF-8)
[[ "$out" == "fr_FR.UTF-8" ]]; assert "like-host reads LANG (got '$out')" "$?"
out=$(resolve_locale "$linux_bin" "" LC_ALL=it_IT.UTF-8 LANG=fr_FR.UTF-8)
[[ "$out" == "it_IT.UTF-8" ]]; assert "LC_ALL wins over LANG, and empty means like-host (got '$out')" "$?"
out=$(resolve_locale "$linux_bin" like-host LANG=C.UTF-8)
[[ "$out" == "C.UTF-8" ]]; assert "Linux with only C.UTF-8 falls back to C.UTF-8 (got '$out')" "$?"
out=$(resolve_locale "$darwin_bin" like-host LANG=C.UTF-8)
[[ "$out" == "en_AU.UTF-8" ]]; assert "macOS falls back to AppleLocale (got '$out')" "$?"
out=$(resolve_locale "$mingw_bin" like-host)
[[ "$out" == "de_CH.UTF-8" ]]; assert "Git Bash reads the Windows locale from the registry (got '$out')" "$?"
out=$(resolve_locale "$wsl_bin" like-host LANG=C.UTF-8)
[[ "$out" == "de_CH.UTF-8" ]]; assert "WSL with only C.UTF-8 reads the Windows locale (got '$out')" "$?"
out=$(resolve_locale "$wsl_bin" like-host LANG=pt_BR.UTF-8)
[[ "$out" == "pt_BR.UTF-8" ]]; assert "WSL with a real LANG keeps it (got '$out')" "$?"
out=$(resolve_locale "$linux_bin" nb-NO LANG=fr_FR.UTF-8)
[[ "$out" == "nb_NO.UTF-8" ]]; assert "an explicit locale overrides the host's (got '$out')" "$?"
resolve_locale "$linux_bin" '!!' >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "an unreadable locale is an error" "$?"

# code-it-build passes the locale as a build arg and labels the image with it
out=$(LANG=en_GB.UTF-8 PATH="$linux_bin:$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" 2>&1)
assert_contains "build defaults LOCALE to the host's" "$out" "--build-arg LOCALE=en_GB.UTF-8"
assert_contains "build labels the image's locale" "$out" "--label code-it.locale=en_GB.UTF-8"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --locale de-DE 2>&1)
assert_contains "build --locale translates a Windows name" "$out" "--build-arg LOCALE=de_DE.UTF-8"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" -l C 2>&1)
assert_contains "build -l is the short form" "$out" "--build-arg LOCALE=C.UTF-8"
PATH="$stub_docker:$PATH" "$build_it" --toolchain dotnet,node --dry-run --dockerfile-dir "$script_dir" --locale '!!' >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it-build unreadable --locale fails" "$?"
grep -q '^ARG LOCALE=C.UTF-8$' "$script_dir/Dockerfile" && grep -q '^ENV LANG=\$LOCALE$' "$script_dir/Dockerfile"
assert "Dockerfile sets LANG from the LOCALE build arg" "$?"

# code-it passes the locale to the run
out=$(LANG=en_GB.UTF-8 PATH="$linux_bin:$stub_docker:$PATH" "$code_it" "${common_args[@]}" --toolchain dotnet,node 2>&1)
assert_contains "code-it runs with the host's locale" "$out" '-e LANG="en_GB.UTF-8"'
out=$(PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}" --toolchain dotnet,node --locale sv-SE 2>&1)
assert_contains "code-it --locale sets the run's LANG" "$out" '-e LANG="sv_SE.UTF-8"'
PATH="$stub_docker:$PATH" "$code_it" "${common_args[@]}" --toolchain dotnet,node --locale '!!' >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "code-it unreadable --locale fails" "$?"

# ---------------------------------------------------------------------------
echo "21. Extra run arguments: --env, --env-file, --run-arg and SAVE-DIR/run-args"
ra_save="$tmp/run-args-save"; mkdir -p "$ra_save"
ra_args=(--work-dir "$script_dir" --save-dir "$ra_save" --toolchain dotnet)
ra_envfile="$tmp/proxy.env"; echo "HTTP_PROXY=http://proxy:8080" > "$ra_envfile"

# (a) each option becomes run arguments, in command-line order, after code-it's own
out=$(PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" --dry-run \
    --env FOO=1 -e BAR --env-file "$ra_envfile" --run-arg --network=host --docker-arg --dns --docker-arg 10.0.0.2 2>&1)
assert "dry-run with extra run arguments exit code" "$?"
assert_contains "--env NAME=VALUE is printed" "$out" "-e FOO=1"
assert_contains "-e NAME is printed without a value" "$out" "-e BAR \\"
assert_contains "--env-file is printed" "$out" "--env-file $ra_envfile"
assert_contains "--run-arg is printed" "$out" "--network=host"
assert_contains "--docker-arg values join their option's line" "$out" "--dns 10.0.0.2 \\"
out=$(BAR=host-bar PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" \
    --env FOO=1 -e BAR --env-file "$ra_envfile" --run-arg --network=host --run-arg "--label=a b" 2>&1)
assert_contains "extra run arguments keep their command-line order" "$out" \
    "-e FOO=1 -e BAR --env-file $ra_envfile --network=host --label=a b"
assert_contains "extra run arguments follow the mounted agent state" "$out" \
    "$ra_save/opencode-v2/.config/opencode:/home/agent1/.config/opencode"
assert_contains "extra run arguments precede the mounted agent data" "$out" \
    "$ra_save/opencode-v2/.local/share/opencode:/home/agent1/.local/share/opencode"
case "$out" in
    *host-bar*) assert "docker reads a bare -e NAME itself, so its value is not passed" 1 ;;
    *)          assert "docker reads a bare -e NAME itself, so its value is not passed" 0 ;;
esac

# (b) bad --env and missing --env-file are errors
PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" --dry-run --env "NOT A NAME=1" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--env with an invalid name fails" "$?"
PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" --dry-run --env-file "$tmp/no-such.env" >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--env-file that does not exist fails" "$?"

# (c) SAVE-DIR/run-args: one argument per line, trimmed, CRLF, comments and blanks skipped,
# before the command line's
printf '# Behind the office proxy\r\n  -e\r\nHTTPS_PROXY  \r\n\r\n--dns=10.0.0.2\r\n--label=x y\n' > "$ra_save/run-args"
out=$(PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" --env FOO=1 2>&1)
assert_contains "run-args file is reported" "$out" "Using run arguments from $ra_save/run-args"
assert_contains "run-args file comes first, then the command line's" "$out" \
    "-e HTTPS_PROXY --dns=10.0.0.2 --label=x y -e FOO=1"
case "$out" in
    *Behind*) assert "run-args comments are skipped" 1 ;;
    *)        assert "run-args comments are skipped" 0 ;;
esac
out=$(PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" --dry-run 2>&1)
assert_contains "run-args file is printed, quoted" "$out" "--label=x\\ y"
rm "$ra_save/run-args"
out=$(PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" 2>&1)
case "$out" in
    *"Using run arguments"*) assert "no run-args file, no extra arguments" 1 ;;
    *)                       assert "no run-args file, no extra arguments" 0 ;;
esac

# (d) the Apple container CLI is given the host's value for a bare -e NAME, and an
# unset NAME is dropped, as docker does; the printout still shows no value
out=$(BAR=host-bar PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" "$code_it" -r container "${ra_args[@]}" \
    -e BAR -e UNSET_NAME_FOR_TEST -e FOO=1 --run-arg --env --run-arg BAZ=2 2>&1)
assert_contains "container: bare -e NAME gets the host's value" "$out" "[-e][BAR=host-bar][-e][FOO=1][--env][BAZ=2]"
assert_contains "container: image follows runtime arguments" "$out" "[code-it-alpine-dotnet"
assert_contains "container: printout shows the bare name" "$out" "-e BAR \\"

# (e) the agent's -- arguments still go to the agent, not the runtime
out=$(PATH="$stub_docker:$PATH" "$code_it" "${ra_args[@]}" --run-arg --network=host -- --continue 2>&1)
case "$out" in
    *"--network=host"*"code-it-alpine-"*":latest --continue"*) assert "-- still goes to the agent, after the image" 0 ;;
    *)                                                         assert "-- still goes to the agent, after the image" 1 ;;
esac

# (f) --help documents the options
out=$(PATH="$stub_docker:$PATH" "$code_it" --help)
assert_contains "--help documents --env" "$out" "--env, -e NAME[=VALUE]"
assert_contains "--help documents --env-file" "$out" "--env-file FILE"
assert_contains "--help documents --run-arg" "$out" "--run-arg ARG"
assert_contains "--help documents the run-args file" "$out" "SAVE-DIR/run-args"

# ---------------------------------------------------------------------------
echo
echo "22. Exclusive agent state: Apple container locking vs Docker/wslc sharing"
excl="$tmp/save-excl"; mkdir -p "$excl"
excl_args=(--work-dir "$script_dir" --save-dir "$excl")
excl_container_args=(--runtime container "${excl_args[@]}")
excl_container_path="$stub_darwin:$stub_container:$PATH"
# codex keeps its state at the save-dir root and carries auth.json into a copy;
# its lock dir is named for it
excl_locks="$excl/.code-it-instances/codex"
slot1_mount="-v \"$excl/.codex:/home/agent1/.codex\""
# A pid that is certainly not running: a child that has already exited
sh -c 'exit 0' & dead_pid=$!; wait "$dead_pid"

# (a) Apple container, no lock: slot 1, no warning, and a dry run takes no lock
out=$(PATH="$excl_container_path" "$code_it" --agent codex --dry-run "${excl_container_args[@]}" 2>&1)
assert_contains "no lock: slot 1 is mounted" "$out" "$slot1_mount"
[[ "$out" != *"Another codex container"* ]]; assert "no lock: no warning" "$?"
[[ ! -e "$excl_locks/1.lock" ]]; assert "dry run takes no lock" "$?"

# (b) Apple container, slot 1 held by a live process (this test): warn and mount slot 2
mkdir -p "$excl_locks" "$excl/.codex"
echo '{"anthropic":{"type":"api"}}' > "$excl/.codex/auth.json"
echo "$$" > "$excl_locks/1.lock"
out=$(PATH="$excl_container_path" "$code_it" --agent codex --dry-run "${excl_container_args[@]}" 2>&1)
assert_contains "held lock: warns of the other container" "$out" "Warning: Another codex container is using $excl/.codex"
assert_contains "held lock: slot 2 is mounted" "$out" "-v \"$excl_locks/2/.codex:/home/agent1/.codex\""
[[ ! -e "$excl_locks/2" ]]; assert "dry run copies nothing" "$?"

# (c) Apple container, a real (stub) run holds slot 2's lock while the container runs,
# carries auth.json over, and frees the lock afterwards
stub_locks="$tmp/stub-locks"; mkdir -p "$stub_locks"
cat > "$stub_locks/container" <<'EOF'
#!/bin/sh
case "$1" in
    image)  case "$2" in
                ls)      echo "code-it-alpine-dotnet-node  latest" ;;
                inspect) case "$*" in *code-it.agent-binaries*) echo "${STUB_IMAGE_AGENT_BINARIES-}" ;; *code-it.agents*) echo "${STUB_IMAGE_AGENTS-}" ;; *) echo "${STUB_IMAGE_TOOLCHAINS-dotnet,node}" ;; esac ;;
                *)       echo "stub container: $*" ;;
            esac ;;
    run)    echo "STUB-CONTAINER-RUN $*"; echo "LOCKS-DURING-RUN: $(cd "$STUB_LOCK_DIR" && ls *.lock | tr '\n' ' ')" ;;
    *)      echo "stub container: $*" ;;
esac
EOF
chmod +x "$stub_locks/container"
excl_locks_path="$stub_darwin:$stub_locks:$PATH"
out=$(STUB_LOCK_DIR="$excl_locks" PATH="$excl_locks_path" "$code_it" --agent codex "${excl_container_args[@]}" 2>&1)
assert_contains "real run mounts slot 2" "$out" "-v $excl_locks/2/.codex:/home/agent1/.codex"
assert_contains "real run holds slot 2's lock while running" "$out" "LOCKS-DURING-RUN: 1.lock 2.lock"
[[ "$out" != *"no saved login"* ]]; assert "auth.json to carry: no login note" "$?"
[[ ! -e "$excl_locks/2.lock" ]]; assert "real run frees its lock afterwards" "$?"
[[ -e "$excl_locks/1.lock" ]]; assert "real run leaves the other run's lock alone" "$?"
cmp -s "$excl/.codex/auth.json" "$excl_locks/2/.codex/auth.json"
assert "auth.json is carried into the copy" "$?"

# (d) a newer auth.json in slot 1 refreshes the copy's; an older one does not
echo '{"anthropic":{"type":"oauth"}}' > "$excl/.codex/auth.json"
touch -t 203001010000 "$excl/.codex/auth.json"
STUB_LOCK_DIR="$excl_locks" PATH="$excl_locks_path" "$code_it" --agent codex "${excl_container_args[@]}" >/dev/null 2>&1
cmp -s "$excl/.codex/auth.json" "$excl_locks/2/.codex/auth.json"
assert "a newer auth.json refreshes the copy" "$?"
echo '{"in":"copy"}' > "$excl_locks/2/.codex/auth.json"
touch -t 203101010000 "$excl_locks/2/.codex/auth.json"
STUB_LOCK_DIR="$excl_locks" PATH="$excl_locks_path" "$code_it" --agent codex "${excl_container_args[@]}" >/dev/null 2>&1
grep -q '"in":"copy"' "$excl_locks/2/.codex/auth.json"
assert "an older auth.json leaves the copy's alone" "$?"

# (e) slots 1 and 2 held: slot 3
echo "$$" > "$excl_locks/2.lock"
out=$(PATH="$excl_container_path" "$code_it" --agent codex --dry-run "${excl_container_args[@]}" 2>&1)
assert_contains "slots 1 and 2 held: slot 3 is mounted" "$out" "$excl_locks/3/.codex:/home/agent1/.codex"
rm -f "$excl_locks/2.lock"

# (f) a stale lock (its process has exited): slot 1, no warning; a real run replaces it
echo "$dead_pid" > "$excl_locks/1.lock"
out=$(PATH="$excl_container_path" "$code_it" --agent codex --dry-run "${excl_container_args[@]}" 2>&1)
assert_contains "stale lock: slot 1 is mounted" "$out" "$slot1_mount"
[[ "$out" != *"Another codex container"* ]]; assert "stale lock: no warning" "$?"
out=$(STUB_LOCK_DIR="$excl_locks" PATH="$excl_locks_path" "$code_it" --agent codex "${excl_container_args[@]}" 2>&1)
assert_contains "stale lock: a real run takes slot 1" "$out" "LOCKS-DURING-RUN: 1.lock"
[[ ! -e "$excl_locks/1.lock" ]]; assert "stale lock: removed after the run" "$?"

# (g) an agent without AGENT_EXCLUSIVE_DIRS takes no lock even under Apple container
rm -rf "$excl/.code-it-instances"
PATH="$excl_container_path" "$code_it" -c "${excl_container_args[@]}" >/dev/null 2>&1
[[ ! -e "$excl/.code-it-instances" ]]; assert "claude takes no lock" "$?"

# (h) opencode (the default agent) under Apple container: its data dir is exclusive,
# locked under its own save subdir apart from codex's, while ~/.local/state/opencode
# stays container-local (not mounted)
v2_locks="$excl/opencode-v2/.code-it-instances/opencode"
mkdir -p "$v2_locks"; echo "$$" > "$v2_locks/1.lock"
out=$(PATH="$excl_container_path" "$code_it" --agent opencode --dry-run "${excl_container_args[@]}" 2>&1)
assert_contains "v2 held lock: warns of the other container" "$out" "Warning: Another opencode container is using $excl/opencode-v2/.local/share/opencode"
assert_contains "v2 held lock: data from slot 2" "$out" "-v \"$v2_locks/2/.local/share/opencode:/home/agent1/.local/share/opencode\""
[[ "$out" != *".local/state/opencode"* ]]; assert "v2 held lock: .local/state/opencode is not mounted" "$?"
assert_contains "v2 held lock: config is still shared" "$out" "-v \"$excl/opencode-v2/.config/opencode:/home/agent1/.config/opencode\""
assert_contains "v2 new copy: says it has no saved login" "$out" "This copy has no saved login"
mkdir -p "$excl/opencode-v2/.local/share/opencode"
echo '{"old":"style"}' > "$excl/opencode-v2/.local/share/opencode/auth.json"
out=$(STUB_LOCK_DIR="$v2_locks" PATH="$excl_locks_path" "$code_it" --agent opencode "${excl_container_args[@]}" 2>&1)
assert_contains "v2 real run holds slot 2's lock" "$out" "LOCKS-DURING-RUN: 1.lock 2.lock"
[[ ! -e "$v2_locks/2/.local/state/opencode" ]]; assert "v2 copy creates no host .local/state/opencode" "$?"
[[ ! -e "$v2_locks/2/.local/share/opencode/auth.json" ]]; assert "v2 carries no auth.json (its login is in its database)" "$?"
out=$(STUB_LOCK_DIR="$v2_locks" PATH="$excl_locks_path" "$code_it" --agent opencode "${excl_container_args[@]}" 2>&1)
[[ "$out" != *"no saved login"* ]]; assert "v2 reused copy: no login note (it keeps its own)" "$?"
rm -f "$v2_locks/1.lock"
out=$(PATH="$excl_container_path" "$code_it" --agent opencode --dry-run "${excl_container_args[@]}" 2>&1)
assert_contains "v2 free: slot 1 data is mounted" "$out" "-v \"$excl/opencode-v2/.local/share/opencode:/home/agent1/.local/share/opencode\""
[[ "$out" != *".local/state/opencode"* ]]; assert "v2 free: .local/state/opencode is not mounted" "$?"
mkdir -p "$excl_locks"; echo "$$" > "$excl_locks/1.lock"
out=$(PATH="$excl_container_path" "$code_it" --agent opencode --dry-run "${excl_container_args[@]}" 2>&1)
[[ "$out" != *"Another opencode container"* ]]; assert "a codex lock does not affect opencode" "$?"

# (i) Docker and wslc share one Linux kernel: ignore locks, take no lock, and share slot 1 directly
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent codex --dry-run "${excl_args[@]}" 2>&1)
assert_contains "docker codex with live lock: still mounts slot 1" "$out" "$slot1_mount"
[[ "$out" != *"Another codex container"* ]]; assert "docker codex with live lock: no warning" "$?"
rm -rf "$excl/.code-it-instances" "$excl/opencode-v2/.code-it-instances"
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent opencode "${excl_args[@]}" 2>&1)
assert_contains "docker opencode: mounts slot 1 directly" "$out" "-v $excl/opencode-v2/.local/share/opencode:/home/agent1/.local/share/opencode"
[[ "$out" != *"Another opencode container"* ]]; assert "docker opencode: no exclusive-state warning" "$?"
[[ ! -e "$excl/opencode-v2/.code-it-instances" ]]; assert "docker opencode: creates no lock dir" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --agent codex "${excl_args[@]}" 2>&1)
assert_contains "docker codex: mounts slot 1 directly" "$out" "-v $excl/.codex:/home/agent1/.codex"
[[ ! -e "$excl/.code-it-instances" ]]; assert "docker codex: creates no lock dir" "$?"
out=$(PATH="$stub_wslc:$PATH" "$code_it" --runtime wslc --agent opencode "${excl_args[@]}" 2>&1)
assert_contains "wslc opencode: mounts slot 1 directly" "$out" "-v $excl/opencode-v2/.local/share/opencode:/home/agent1/.local/share/opencode"
[[ ! -e "$excl/opencode-v2/.code-it-instances" ]]; assert "wslc opencode: creates no lock dir" "$?"

# (j) help documents it
out=$(PATH="$stub_docker:$PATH" "$code_it" --help)
assert_contains "--help documents exclusive state" "$out" "AGENT_EXCLUSIVE_DIRS"

# ---------------------------------------------------------------------------
echo "23. Work dir mounts at /work/<parent>/<name> (Spec 18)"
[[ "$(ci_work_mount_path "/")" == "/work" ]]
assert "mount path of / is /work" "$?"
[[ "$(ci_work_mount_path "/tmp")" == "/work/tmp" ]]
assert "a work dir with no parent to name mounts at /work/<name>" "$?"
[[ "$(ci_work_mount_path "/tmp/x")" == "/work/tmp/x" ]]
assert "mount path uses the parent directory's name" "$?"
[[ "$(ci_work_mount_path "/a/b/c/d")" == "/work/c/d" ]]
assert "mount path uses the nearest names only" "$?"
[[ "$(ci_work_mount_path "/a/b:c/d")" == "/work/b-c/d" ]]
assert "a ':' in a directory name cannot break -v syntax" "$?"
[[ "$(ci_work_mount_path "/a/b/")" == "/work/a/b" ]]
assert "a trailing slash does not change the mount path" "$?"
mkdir -p "$tmp/work-parent/work-dir"
out=$(PATH="$stub_docker:$PATH" "$code_it" --dry-run --work-dir "$tmp/work-parent/work-dir" --save-dir "$save")
assert "dry-run with a nested work dir exit code" "$?"
assert_contains "nested work dir mounts at /work/<parent>/<name>" "$out" "work-parent/work-dir:/work/work-parent/work-dir"
assert_contains "nested work dir env tells go.zsh where to cd" "$out" 'CODE_IT_WORK_DIR="/work/work-parent/work-dir"'

# ---------------------------------------------------------------------------
echo "24. wslc, WSL's own container CLI, as a runtime"
# Detection prefers docker when both are present
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$code_it" "${common_args[@]}")
assert_contains "docker is preferred over wslc" "$out" "Using container runtime: docker"
# Forced runtime: its images are listed from JSON, and the run command is wslc's
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$code_it" --runtime wslc "${common_args[@]}" 2>&1)
assert "--runtime wslc exit code 0" "$?"
assert_contains "--runtime wslc forces wslc" "$out" "Using container runtime: wslc"
assert_contains "wslc run command" "$out" "wslc run -it --rm"
assert_contains "wslc runs the image it listed" "$out" "code-it-alpine-dotnet-node:latest"
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$code_it" -r wslc --work-dir "$script_dir" --save-dir "$save" 2>&1)
assert_contains "wslc is run, not docker" "$out" "STUB-WSLC-RUN"
case "$out" in
    *"[--memory]"*) assert "wslc gets no --memory (WSL's settings own it)" 1 ;;
    *)              assert "wslc gets no --memory (WSL's settings own it)" 0 ;;
esac
# A failure to list images is reported
out=$(STUB_IMAGES_FAIL=1 PATH="$stub_wslc:$PATH" "$code_it" -r wslc "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "wslc: failure to list images fails" "$?"
assert_contains "wslc: failure to list images asks if it is running" "$out" "Could not list wslc images"
# Labels are read from wslc's inspect JSON
out=$(STUB_IMAGE_AGENTS=claude PATH="$stub_wslc:$PATH" "$code_it" -r wslc --agent opencode "${common_args[@]}" 2>&1)
[[ "$?" != "0" ]]; assert "wslc: image without the chosen agent fails" "$?"
assert_contains "wslc: agents label read from JSON" "$out" "does not contain agent 'opencode'; it has: claude"
out=$(STUB_IMAGE_TOOLCHAINS=dotnet PATH="$stub_wslc:$PATH" "$code_it" -r wslc --toolchain node,bun --image code-it-alpine-dotnet-node "${common_args[@]}" 2>&1)
assert_contains "wslc: toolchains label read from JSON" "$out" "looks built for toolchains 'dotnet'"
# The library helpers, directly
[[ "$(PATH="$stub_wslc:$PATH" ci_image_list wslc)" == "code-it-alpine-dotnet-node:latest" ]]
assert "ci_image_list wslc reads repo:tag from JSON" "$?"
[[ "$(STUB_IMAGE_TOOLCHAINS=go,rust PATH="$stub_wslc:$PATH" ci_image_label wslc img:latest code-it.toolchains)" == "go,rust" ]]
assert "ci_image_label wslc reads a label from JSON" "$?"
[[ "$(PATH="$stub_wslc:$PATH" ci_image_label wslc img:latest code-it.locale)" == "en_GB.UTF-8" ]]
assert "ci_image_label wslc reads the label asked for" "$?"
[[ -z "$(PATH="$stub_wslc:$PATH" ci_image_label wslc img:latest code-it.nope)" ]]
assert "ci_image_label wslc gives nothing for a missing label" "$?"
[[ "$(STUB_IMAGE_AGENT_BINARIES=claude=/home/agent1/.local/bin/claude PATH="$stub_wslc:$PATH" ci_image_agent_binary wslc img:latest claude)" == "/home/agent1/.local/bin/claude" ]]
assert "ci_image_agent_binary wslc reads the binaries label" "$?"
PATH="$stub_wslc:$PATH" ci_image_exists wslc img:latest
assert "ci_image_exists wslc: present" "$?"
STUB_WSLC_NO_IMAGE=1 PATH="$stub_wslc:$PATH" ci_image_exists wslc img:latest
[[ "$?" != "0" ]]; assert "ci_image_exists wslc: missing" "$?"
[[ -z "$(STUB_WSLC_NO_IMAGE=1 PATH="$stub_wslc:$PATH" ci_image_toolchain wslc img:latest)" ]]
assert "ci_image_toolchain wslc: a missing image gives nothing" "$?"
# A bare -e NAME gets the host's value from code-it, as for Apple's container
out=$(BAR=host-bar PATH="$stub_wslc:$PATH" "$code_it" -r wslc --work-dir "$script_dir" --save-dir "$save" \
    -e BAR -e UNSET_NAME_FOR_TEST -e FOO=1 2>&1)
assert_contains "wslc: bare -e NAME gets the host's value" "$out" "[-e][BAR=host-bar][-e][FOO=1]"
assert_contains "wslc: printout shows the bare name" "$out" "-e BAR \\"
# code-it-build builds with wslc
out=$(PATH="$stub_wslc:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$script_dir" --runtime wslc 2>&1)
assert_contains "code-it-build --runtime wslc builds with wslc" "$out" "STUB-WSLC-BUILD build --build-arg"
assert_contains "wslc build is labelled" "$out" "--label code-it.toolchains=dotnet"
# The unknown-runtime message names wslc
out=$(PATH="$stub_docker:$PATH" "$code_it" --runtime bogus "${common_args[@]}" 2>&1)
assert_contains "unknown runtime lists wslc" "$out" "'docker', 'container' or 'wslc'"

# ---------------------------------------------------------------------------
echo "25. The default runtime: saved by first-run and code-it-defaults, used by all"
stub_mingw="$tmp/stub-mingw"; mkdir -p "$stub_mingw"
printf '#!/bin/sh\ncase "$1" in -r) echo 3.5.0;; *) echo MINGW64_NT-10.0;; esac\n' > "$stub_mingw/uname"
chmod +x "$stub_mingw/uname"
# Library helpers
[[ "$(PATH="$stub_wslc:$stub_docker:$PATH" ci_runtimes_found)" == "docker wslc" ]]
assert "ci_runtimes_found lists the installed runtimes" "$?"
[[ "$(PATH="$stub_mingw:$PATH" ci_platform_runtime)" == wslc ]]; assert "Windows' own runtime is wslc" "$?"
[[ "$(PATH="$stub_darwin:$PATH" ci_platform_runtime)" == container ]]; assert "macOS's own runtime is container" "$?"
[[ "$(PATH="$cleanbin" ci_platform_runtime)" == docker ]]; assert "Linux's own runtime is docker" "$?"
[[ "$(PATH="$stub_mingw:$stub_wslc:$stub_docker:$PATH" ci_preferred_runtime)" == wslc ]]
assert "on Windows, wslc is preferred when found, over docker" "$?"
[[ "$(PATH="$stub_mingw:$stub_docker:$PATH" ci_preferred_runtime)" == docker ]]
assert "on Windows without wslc, docker is preferred" "$?"
[[ "$(PATH="$stub_wslc:$stub_docker:$PATH" ci_preferred_runtime)" == docker ]]
assert "on Linux, docker is preferred" "$?"
out=$(printf '2\n' | { PATH="$stub_mingw:$stub_docker:$PATH" ci_ask_runtime docker; echo "CHOSEN=$CI_CHOSEN_RUNTIME"; })
assert_contains "ci_ask_runtime marks a found runtime" "$out" "* docker"
assert_contains "ci_ask_runtime offers wslc on Windows, found or not" "$out" "2)   wslc"
assert_contains "ci_ask_runtime offers the current choice" "$out" "[docker]"
assert_contains "ci_ask_runtime picks by number" "$out" "CHOSEN=wslc"
out=$(printf '2\n' | { PATH="$stub_darwin:$stub_container:$PATH" ci_ask_runtime container; echo "CHOSEN=$CI_CHOSEN_RUNTIME"; })
assert_contains "ci_ask_runtime offers Apple's container on macOS" "$out" "2) * container"
assert_contains "ci_ask_runtime picks container on macOS" "$out" "CHOSEN=container"

# Off macOS, `container` is not Apple's: on Windows, WSL installs container.exe as
# another name for wslc. It is never found, offered or used there.
[[ "$(PATH="$stub_mingw:$stub_container:$stub_wslc:$stub_docker:$PATH" ci_runtimes_found)" == "docker wslc" ]]
assert "on Windows, a container on the PATH is not found as Apple's" "$?"
[[ "$(PATH="$stub_container:$stub_docker:$PATH" ci_runtimes_found)" == "docker" ]]
assert "on Linux, a container on the PATH is not found as Apple's" "$?"
[[ "$(PATH="$stub_darwin:$stub_container:$stub_docker:$PATH" ci_runtimes_found)" == "docker container" ]]
assert "on macOS, Apple's container is found" "$?"
out=$(printf '\n' | PATH="$stub_mingw:$stub_container:$stub_wslc:$stub_docker:$PATH" ci_ask_runtime wslc 2>&1)
! printf '%s\n' "$out" | grep -qE '^  [0-9]+\) [* ] container ' && [[ "$out" != *Apple* ]]
assert "on Windows, Apple's container is not offered" "$?"
out=$(printf 'container\n' | { PATH="$stub_mingw:$stub_container:$stub_wslc:$PATH" ci_ask_runtime wslc; echo "rc=$?"; } 2>&1)
assert_contains "on Windows, answering container is refused" "$out" "rc=1"
assert_contains "and the refusal says to use wslc" "$out" "container.exe is another name for WSL's container CLI: use wslc"
out=$(PATH="$stub_mingw:$stub_container:$cleanbin" "$code_it" "${common_args[@]}" 2>&1)
[[ "$?" != 0 && "$out" == *"No container runtime found"* ]]
assert "on Windows, container.exe alone is not detected as a runtime" "$?"
out=$(PATH="$stub_mingw:$stub_container:$stub_wslc:$cleanbin" "$code_it" "${common_args[@]}" 2>&1)
assert_contains "on Windows, wslc is detected beside container.exe" "$out" "Using container runtime: wslc"
out=$(PATH="$stub_mingw:$stub_container:$stub_wslc:$stub_docker:$PATH" "$code_it" --runtime container "${common_args[@]}" 2>&1)
[[ "$?" != 0 ]]; assert "on Windows, --runtime container fails" "$?"
assert_contains "and says to use wslc" "$out" "use wslc"
out=$(PATH="$stub_container:$stub_docker:$PATH" "$code_it" --runtime container "${common_args[@]}" 2>&1)
[[ "$?" != 0 ]]; assert "on Linux, --runtime container fails" "$?"
assert_contains "and says Apple's container is macOS only" "$out" "runs only on macOS"
out=$(printf '\n' | { PATH="$stub_docker:$PATH" ci_ask_runtime docker; echo "CHOSEN=$CI_CHOSEN_RUNTIME"; })
assert_contains "ci_ask_runtime: blank takes the current choice" "$out" "CHOSEN=docker"
printf 'podman\n' | PATH="$stub_docker:$PATH" ci_ask_runtime docker >/dev/null 2>&1
[[ "$?" != 0 ]]; assert "ci_ask_runtime refuses an unknown runtime" "$?"

# code-it uses the saved default; --runtime beats it
rts="$tmp/runtime-save"; mkdir -p "$rts"
printf 'default-runtime=wslc\n' > "$rts/defaults"
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$rts" 2>&1)
assert_contains "code-it says it uses the saved runtime" "$out" "Using saved default runtime: wslc"
assert_contains "code-it uses the saved runtime over detection" "$out" "Using container runtime: wslc"
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$code_it" --runtime docker --dry-run --work-dir "$script_dir" --save-dir "$rts" 2>&1)
assert_contains "--runtime beats the saved runtime" "$out" "Using container runtime: docker"
out=$(PATH="$stub_docker:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$rts" 2>&1)
[[ "$?" != 0 ]]; assert "a saved runtime that is not installed fails" "$?"
assert_contains "and says which" "$out" "'wslc' not found"
# code-it-build and code-it-doctor use it too
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$script_dir" --save-dir "$rts" 2>&1)
assert_contains "code-it-build uses the saved runtime" "$out" "STUB-WSLC-BUILD build"
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$build_it" --toolchain dotnet --dockerfile-dir "$script_dir" --save-dir "$rts" --runtime docker --dry-run 2>&1)
assert_contains "code-it-build --runtime beats the saved runtime" "$out" "docker build"
out=$(PATH="$stub_wslc:$stub_docker:$PATH" "$script_dir/code-it-doctor.sh" --save-dir "$rts" --no-live-test 2>&1)
assert_contains "code-it-doctor uses the saved runtime" "$out" "saved default runtime: wslc"
# An auto-detected runtime is not passed to first-run, which asks; a saved one is
out=$(CODE_IT_FIRST_RUN="$stub_first_run" PATH="$stub_docker:$PATH" "$code_it" --work-dir "$script_dir" --save-dir "$tmp/rt-nosave" 2>&1)
[[ "$out" == *STUB-FIRST-RUN* && "$out" != *"--runtime"* ]]; assert "a detected runtime is first-run's to ask about" "$?"
out=$(CODE_IT_FIRST_RUN="$stub_first_run" PATH="$stub_docker:$PATH" "$code_it" -r docker --work-dir "$script_dir" --save-dir "$tmp/rt-nosave" 2>&1)
assert_contains "an explicit runtime is passed to first-run" "$out" "--runtime docker"

# first-run asks, offering the platform's own, and saves the answer
frh="$tmp/rt-firsthome"; mkdir -p "$frh"
frs="$tmp/rt-first-save1"
out=$(printf '\n' | HOME="$frh" STUB_FIRST_BUILD_MARKER="$tmp/rt-built" PATH="$stub_mingw:$stub_wslc:$stub_docker:$PATH" \
        bash "$first_run" --toolchain node --agents opencode --save-dir "$frs" --code-it-build "$stub_first_build" 2>&1)
assert "first-run with the runtime question exit code" "$?"
assert_contains "first-run asks for the runtime" "$out" "Container runtime (* = found on this machine)"
assert_contains "first-run shows docker found" "$out" "* docker"
assert_contains "first-run shows wslc found" "$out" "* wslc"
assert_contains "first-run offers Windows' own runtime" "$out" "[wslc]"
grep -q '^default-runtime=wslc$' "$frs/defaults"; assert "first-run saves the accepted runtime" "$?"
assert_contains "first-run builds with it" "$out" "--runtime wslc"
assert_contains "first-run gives the build its save dir" "$out" "--save-dir $frs"
frs="$tmp/rt-first-save2"
printf 'docker\n' | HOME="$frh" STUB_FIRST_BUILD_MARKER="$tmp/rt-built" PATH="$stub_mingw:$stub_wslc:$stub_docker:$PATH" \
        bash "$first_run" --toolchain node --agents opencode --save-dir "$frs" --code-it-build "$stub_first_build" >/dev/null 2>&1
grep -q '^default-runtime=docker$' "$frs/defaults"; assert "first-run saves the runtime chosen" "$?"
frs="$tmp/rt-first-save3"
out=$(HOME="$frh" STUB_FIRST_BUILD_MARKER="$tmp/rt-built" PATH="$stub_wslc:$stub_docker:$PATH" \
        bash "$first_run" --yes --toolchain node --agents opencode --save-dir "$frs" --code-it-build "$stub_first_build" 2>&1)
[[ "$out" != *"Container runtime (*"* ]]; assert "first-run --yes does not ask for the runtime" "$?"
grep -q '^default-runtime=docker$' "$frs/defaults"; assert "first-run --yes saves the platform's own runtime" "$?"
frs="$tmp/rt-first-save4"
out=$(HOME="$frh" STUB_FIRST_BUILD_MARKER="$tmp/rt-built" PATH="$stub_wslc:$stub_docker:$PATH" \
        bash "$first_run" --runtime wslc --toolchain node --agents opencode --save-dir "$frs" --code-it-build "$stub_first_build" < /dev/null 2>&1)
[[ "$out" != *"Container runtime (*"* ]]; assert "first-run --runtime does not ask" "$?"
grep -q '^default-runtime=wslc$' "$frs/defaults"; assert "first-run --runtime saves it" "$?"
frs="$tmp/rt-first-save5"
out=$(HOME="$frh" STUB_FIRST_BUILD_MARKER="$tmp/rt-built" PATH="$stub_docker:$PATH" \
        bash "$first_run" --yes --dry-run --toolchain node --agents opencode --save-dir "$frs" --code-it-build "$stub_first_build" 2>&1)
assert_contains "first-run --dry-run says it would save the runtime" "$out" "would set in $frs/defaults: default-runtime=docker"
[[ ! -e "$frs/defaults" ]]; assert "first-run --dry-run saves no runtime" "$?"

# ---------------------------------------------------------------------------
echo "27. Toolchain-free image (code-it-alpine) launches by default"
stub_plain="$tmp/stub-plain"; mkdir -p "$stub_plain"
cat > "$stub_plain/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) echo "code-it-alpine:latest" ;;
    image)  case "$*" in *code-it.toolchains*) echo "" ;; *) exit 0 ;; esac ;;
    *)      echo "stub docker: $*" ;;
esac
EOF
chmod +x "$stub_plain/docker"
plain_save="$tmp/plain-save"; mkdir -p "$plain_save"
out=$(CODE_IT_FIRST_RUN="$stub_first_run" PATH="$stub_plain:$PATH" "$code_it" --dry-run --work-dir "$script_dir" --save-dir "$plain_save" 2>&1)
assert "toolchain-free default image exits 0" "$?"
assert_contains "toolchain-free default image uses code-it-alpine" "$out" "code-it-alpine:latest"
[[ "$out" != *STUB-FIRST-RUN* && "$out" != *"would run"* ]]; assert "toolchain-free default image does not trigger first-run" "$?"

# ---------------------------------------------------------------------------
echo "28. Tagged --image references do not get :latest appended"
[[ "$(ci_image_ref "my-img")" == "my-img:latest" ]]; assert "ci_image_ref appends :latest to untagged image" "$?"
[[ "$(ci_image_ref "my-img:v2")" == "my-img:v2" ]]; assert "ci_image_ref keeps explicit tag" "$?"
[[ "$(ci_image_ref "localhost:5000/my-img")" == "localhost:5000/my-img:latest" ]]; assert "ci_image_ref ignores registry port" "$?"
[[ "$(ci_image_ref "localhost:5000/my-img:v2")" == "localhost:5000/my-img:v2" ]]; assert "ci_image_ref keeps tag with registry port" "$?"
out=$(PATH="$stub_docker:$PATH" "$build_it" --toolchain node --image my-img:v2 --dry-run --dockerfile-dir "$script_dir" 2>&1)
assert_contains "code-it-build preserves explicit tag" "$out" "-t my-img:v2 "
[[ "$out" != *my-img:v2:latest* ]]; assert "code-it-build does not append :latest to tagged image" "$?"
stub_tagged="$tmp/stub-tagged"; mkdir -p "$stub_tagged"
cat > "$stub_tagged/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images) echo "my-img:v2" ;;
    image)  exit 0 ;;
    *)      echo "stub docker: $*" ;;
esac
EOF
chmod +x "$stub_tagged/docker"
out=$(PATH="$stub_tagged:$PATH" "$code_it" --image my-img:v2 "${common_args[@]}" 2>&1)
assert "code-it with tagged --image exits 0" "$?"
assert_contains "code-it runs explicit tag" "$out" "my-img:v2"
[[ "$out" != *my-img:v2:latest* ]]; assert "code-it does not append :latest to tagged image" "$?"

# ---------------------------------------------------------------------------
echo "29. Missing option values report a readable error instead of unbound variable"
for pair in "code-it.sh:--agent" "code-it-build.sh:--toolchain" "code-it-first-run.sh:--save-dir" \
            "code-it-defaults.sh:--model" "code-it-doctor.sh:--image" \
            "code-it-add-agent.sh:--url" "code-it-add-toolchain.sh:--branch"; do
    s="${pair%%:*}"; opt="${pair#*:}"
    out=$("$script_dir/$s" "$opt" 2>&1); rc=$?
    [[ "$rc" -ne 0 && "$out" == *"Option $opt needs a value."* && "$out" != *"unbound variable"* ]]
    assert "$s $opt without a value fails cleanly" "$?"
done

out=$(HOME="$tmp/fr-singular-home" STUB_FIRST_BUILD_MARKER="$tmp/fr-singular-built" PATH="$stub_docker:$PATH" \
      bash "$first_run" --yes --dry-run --toolchain node --agent opencode --save-dir "$tmp/fr-singular-save" --code-it-build "$stub_first_build" 2>&1)
assert "code-it-first-run accepts singular --agent" "$?"
assert_contains "code-it-first-run --agent forwards to code-it-build" "$out" "--agent opencode"

out=$("$script_dir/code-it-add-agent.sh" cursor --agent claude --runtime docker --save-dir "$save" --image my-img --dry-run 2>&1)
assert "code-it-add-agent accepts forwarding options" "$?"
assert_contains "code-it-add-agent forwards --agent" "$out" "--agent claude"
assert_contains "code-it-add-agent forwards --runtime" "$out" "--runtime docker"
assert_contains "code-it-add-agent forwards --save-dir" "$out" "--save-dir $save"
assert_contains "code-it-add-agent forwards --image" "$out" "--image my-img"
out=$("$script_dir/code-it-add-toolchain.sh" java --agent claude --runtime docker --save-dir "$save" --image my-img --dry-run 2>&1)
assert "code-it-add-toolchain accepts forwarding options" "$?"
assert_contains "code-it-add-toolchain forwards --agent" "$out" "--agent claude"
assert_contains "code-it-add-toolchain forwards --image" "$out" "--image my-img"

# ---------------------------------------------------------------------------
echo "30. Optional host git"
nogitbin="$tmp/nogitbin"
mkdir -p "$nogitbin"
for cmd in bash sh sed grep tr uname realpath dirname basename mkdir cat touch echo awk head tail sort cut printf find rm mktemp cp env wc date sleep; do
    src=$(command -v "$cmd" 2>/dev/null) && ln -s "$src" "$nogitbin/$cmd"
done
out=$(GIT_AUTHOR_NAME= GIT_COMMITTER_NAME= GIT_AUTHOR_EMAIL= PATH="$stub_docker:$nogitbin" "$code_it" "${common_args[@]}" 2>&1)
assert "code-it succeeds without git on PATH" "$?"
assert_contains "code-it without git warns about missing git identity" "$out" "Git is not installed on the host"
assert_contains "code-it without git still prints docker run" "$out" "docker run -it --rm"

out=$(GIT_AUTHOR_NAME="Jane Doe" GIT_AUTHOR_EMAIL="jane@example.com" PATH="$stub_docker:$nogitbin" "$code_it" "${common_args[@]}" 2>&1)
assert "code-it succeeds without git when GIT_AUTHOR_* are set" "$?"
assert_contains "code-it without git forwards GIT_AUTHOR_NAME" "$out" 'GIT_AUTHOR_NAME="Agent1 for Jane Doe"'
assert_contains "code-it without git forwards GIT_AUTHOR_EMAIL" "$out" 'GIT_AUTHOR_EMAIL="jane@example.com"'
[[ "$out" != *"Git is not installed"* && "$out" != *"will not be able to commit"* ]]
assert "code-it without git emits no warning when GIT_AUTHOR_* are set" "$?"

out=$(HOME="$tmp/fr-nogit-home" STUB_FIRST_BUILD_MARKER="$tmp/fr-nogit-built" PATH="$stub_docker:$nogitbin" \
      bash "$first_run" --yes --dry-run --toolchain node --agent opencode --save-dir "$tmp/fr-nogit-save" --code-it-build "$stub_first_build" 2>&1)
assert "code-it-first-run succeeds without git on PATH" "$?"

nogit_repo="$tmp/nogit-repo"
mkdir -p "$nogit_repo/.git"
out=$(PATH="$stub_docker:$nogitbin" "$script_dir/code-it-add-agent.sh" cursor --repo "$nogit_repo" --code-it "$code_it" 2>&1)
[[ "$?" -ne 0 ]]; assert "code-it-add-agent requires git on host when creating a branch" "$?"
assert_contains "code-it-add-agent reports missing git cleanly" "$out" "Creating a branch requires Git on the host."

# ---------------------------------------------------------------------------
echo
echo "Results: $pass passed, $fail failed"
[[ "$fail" == "0" ]] || exit 1
