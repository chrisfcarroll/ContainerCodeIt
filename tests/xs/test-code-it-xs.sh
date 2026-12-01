#!/usr/bin/env bash
#
# Tests for XS/code-it.sh.
#
# No container runtime is required: the tests put stub `docker`, `container` and
# `uname` executables on the PATH, and assert on the arguments the stubs receive.
# HOME is a temporary directory, so the default save dir and first run are isolated.
# Run with:
#   ./tests/xs/test-code-it-xs.sh

set -uo pipefail

tests_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
code_it="$(dirname "$(dirname "$tests_dir")")/XS/code-it.sh"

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

assert_not_contains() {
    local desc="$1"; local haystack="$2"; local needle="$3"
    if [[ "$haystack" != *"$needle"* ]]; then
        assert "$desc" 0
    else
        assert "$desc (unexpected: $needle)" 1
    fi
}

# ---------------------------------------------------------------------------
# Stubs. Each runtime prints the arguments it was run with, one [arg] each.
# `image inspect` succeeds unless STUB_NO_IMAGE is set.
# ---------------------------------------------------------------------------
for rt in docker container wslc; do
    mkdir -p "$tmp/stub-$rt"
    cat > "$tmp/stub-$rt/$rt" <<EOF
#!/bin/sh
[ "\$1" = image ] && { [ -n "\${STUB_NO_IMAGE:-}" ] && exit 1; exit 0; }
if [ "\$1" = build ]; then
  context=""
  for arg do context="\$arg"; done
  [ -f "\$context/Dockerfile" ] && echo STUB_HAS_DOCKERFILE
  [ -f "\$context/snippets/ca-certificates.dockerfile" ] && echo STUB_HAS_XS_FILES
  [ -f "\$context/ca-certificates/README.md" ] && echo STUB_HAS_TOP_LEVEL_CA_README
  [ "\$(cd "\$context" && pwd -P)" = "\$context" ] && echo STUB_CONTEXT_PHYSICAL
fi
printf 'STUB-$rt'; printf ' [%s]' "\$@"; echo
EOF
    chmod +x "$tmp/stub-$rt/$rt"
done
mkdir -p "$tmp/stub-darwin"
printf '#!/bin/sh\necho Darwin\n' > "$tmp/stub-darwin/uname"
chmod +x "$tmp/stub-darwin/uname"

home="$tmp/home"
work="$tmp/projects/my-proj"
mkdir -p "$home" "$work"
save="$home/.config/code-it-xs"

# run_xs ARGS...: run code-it.sh with docker stubbed, in the work dir, answering
# "n" to first run, with a known git identity and locale.
run_xs() {
    (cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-docker:$PATH" \
        GIT_AUTHOR_NAME="Ada L" GIT_AUTHOR_EMAIL=ada@example.com LC_ALL="" LANG=en_GB.UTF-8 \
        bash "$code_it" "$@" 2>&1)
}

# ---------------------------------------------------------------------------
echo "Help"
out=$(run_xs --help)
assert_contains "--help prints usage" "$out" "Usage: ./code-it.sh"
assert_contains "--help documents -D:" "$out" "-D:ARG, --D:ARG"
out=$(run_xs --bogus); rc=$?
assert "an unknown option fails" "$([[ $rc -ne 0 ]]; echo $?)"
assert_contains "an unknown option is named" "$out" "Unknown option: --bogus"

# ---------------------------------------------------------------------------
echo "First run"
mkdir -p "$home/.claude" "$home/.config/opencode"
echo secret > "$home/.claude/.credentials.json"
echo '{"a":1}' > "$home/.claude.json"
echo '{}' > "$home/.config/opencode/opencode.json"
out=$(cd "$work" && echo y | HOME="$home" PATH="$tmp/stub-docker:$PATH" bash "$code_it" 2>&1)
assert_contains "y copies ~/.claude" "$out" "copied ~/.claude to $save/.claude"
assert "the copied ~/.claude keeps its files" "$([[ -f "$save/.claude/.credentials.json" ]]; echo $?)"
assert "~/.claude.json is copied as a file" "$([[ "$(cat "$save/.claude.json")" == '{"a":1}' ]]; echo $?)"
assert "~/.config/opencode is copied" "$([[ -f "$save/.config/opencode/opencode.json" ]]; echo $?)"
assert_not_contains "a missing host path is skipped" "$out" "copied ~/.local/share/opencode"
assert_contains "the agent still runs after first run" "$out" "STUB-docker [run]"
out=$(cd "$work" && echo y | HOME="$home" PATH="$tmp/stub-docker:$PATH" bash "$code_it" 2>&1)
assert_not_contains "an existing save dir is not first run" "$out" "copied"
rm -rf "$save"
out=$(run_xs -c)
assert_not_contains "n copies nothing" "$out" "copied"
assert "n still creates the save dir" "$([[ -d "$save" ]]; echo $?)"
assert "n leaves the save dir without host credentials" "$([[ ! -e "$save/.claude/.credentials.json" ]]; echo $?)"
assert "a missing .claude.json is created as a file" "$([[ -f "$save/.claude.json" && "$(cat "$save/.claude.json")" == '{}' ]]; echo $?)"
rm -rf "$save"
out=$(run_xs -d)
assert "--dry-run makes no save dir" "$([[ ! -e "$save" ]]; echo $?)"
assert_not_contains "--dry-run runs nothing" "$out" "STUB-docker"
assert_contains "--dry-run prints the run command" "$out" "docker run -it --rm"
out=$(run_xs)
assert_not_contains "a failing agent waits for Enter by default" "$out" "CODE_IT_NO_WAIT"
out=$(run_xs --no-wait)
assert_contains "--no-wait tells go.sh not to wait for Enter" "$out" "[-e] [CODE_IT_NO_WAIT=1]"

# ---------------------------------------------------------------------------
echo "Agents and their state"
out=$(run_xs)
assert_contains "opencode is the default agent" "$out" "[CODE_AGENT=opencode]"
assert_contains "opencode's config is mounted" "$out" "[$save/.config/opencode:/home/agent1/.config/opencode]"
assert_contains "opencode's data is mounted" "$out" "[$save/.local/share/opencode:/home/agent1/.local/share/opencode]"
assert_not_contains "opencode's state dir is kept container-local" "$out" ".local/state/opencode"
assert_not_contains "opencode does not see claude's state" "$out" ".claude"
out=$(run_xs -c)
assert_contains "-c runs claude" "$out" "[CODE_AGENT=claude]"
assert_contains "claude's dir is mounted" "$out" "[$save/.claude:/home/agent1/.claude]"
assert_contains "claude's json is mounted" "$out" "[$save/.claude.json:/home/agent1/.claude.json]"
assert_not_contains "claude does not see opencode's state" "$out" "opencode:"
out=$(run_xs --agent codex)
assert_contains "--agent codex runs codex" "$out" "[CODE_AGENT=codex]"
assert_contains "codex's state is mounted" "$out" "[$save/.codex:/home/agent1/.codex]"
out=$(run_xs --agent agy)
assert_contains "--agent agy runs agy" "$out" "[CODE_AGENT=agy]"
assert_contains "agy's CLI state is mounted" "$out" "[$save/.gemini/antigravity-cli:/home/agent1/.gemini/antigravity-cli]"
assert_contains "agy's shared harness state is mounted" "$out" "[$save/.gemini/antigravity:/home/agent1/.gemini/antigravity]"
assert_contains "agy's shared config is mounted" "$out" "[$save/.gemini/config:/home/agent1/.gemini/config]"
assert_not_contains "agy does not see other agents' state" "$out" "opencode:"
out=$(run_xs -a antigravity-cli)
assert_contains "-a antigravity-cli runs agy, its command" "$out" "[CODE_AGENT=agy]"
out=$(run_xs --agy)
assert_contains "--agy runs agy" "$out" "[CODE_AGENT=agy]"
assert_contains "--agy mounts agy's CLI state" "$out" "[$save/.gemini/antigravity-cli:/home/agent1/.gemini/antigravity-cli]"
out=$(run_xs --zsh)
assert_contains "--zsh runs zsh" "$out" "[CODE_AGENT=zsh]"
assert_not_contains "--zsh mounts no agent state" "$out" "/home/agent1/"
out=$(run_xs --zsh -c); rc=$?
assert "--zsh combined with -c fails" "$([[ $rc -ne 0 ]]; echo $?)"
out=$(run_xs --zsh --agy); rc=$?
assert "--zsh combined with --agy fails" "$([[ $rc -ne 0 ]]; echo $?)"
out=$(run_xs --zsh "hello"); rc=$?
assert "--zsh with a prompt fails" "$([[ $rc -ne 0 ]]; echo $?)"
out=$(run_xs -a cursor); rc=$?
assert "an unknown agent fails" "$([[ $rc -ne 0 ]]; echo $?)"
assert_contains "an unknown agent says where to add it" "$out" "Unknown agent 'cursor'"

# ---------------------------------------------------------------------------
echo "Pass-through"
out=$(run_xs -c -D:-p --D:8080:3000 -- --model "two words")
assert_contains "-D: and --D: go to the runtime, before the image" "$out" "[-p] [8080:3000] [code-it-xs]"
assert_contains "-- passes the rest to the agent, after the image" "$out" "[code-it-xs] [--model] [two words]"
out=$(run_xs -- -c)
assert_contains "options after -- are the agent's" "$out" "[CODE_AGENT=opencode]"
assert_contains "options after -- are passed on" "$out" "[code-it-xs] [-c]"

# ---------------------------------------------------------------------------
echo "Prompt"
out=$(run_xs "fix the tests" -- --continue)
assert_contains "a prompt opens opencode with --prompt" "$out" "[code-it-xs] [--prompt] [fix the tests] [--continue]"
out=$(run_xs -c "fix the tests" -- --model m)
assert_contains "a prompt goes first to claude as is" "$out" "[code-it-xs] [fix the tests] [--model] [m]"
out=$(run_xs -a agy "fix the tests" -- --mode auto)
assert_contains "a prompt opens agy with -i after agent flags" "$out" "[code-it-xs] [--mode] [auto] [-i] [fix the tests]"
out=$(run_xs --agy "fix the tests" -- --mode auto)
assert_contains "a prompt with --agy opens agy with -i after agent flags" "$out" "[code-it-xs] [--mode] [auto] [-i] [fix the tests]"
out=$(run_xs "fix the tests" -c)
assert_contains "options may follow the prompt" "$out" "[CODE_AGENT=claude]"
out=$(run_xs fix the tests); rc=$?
assert "an unquoted prompt fails" "$([[ $rc -ne 0 ]]; echo $?)"
assert_contains "an unquoted prompt says to quote it" "$out" "quote it"
out=$(run_xs -- some-dir)
assert_contains "an argument after -- is not a prompt" "$out" "[code-it-xs] [some-dir]"

# ---------------------------------------------------------------------------
echo "Work dir"
out=$(run_xs)
assert_contains "the work dir mounts at /work/<parent>/<name>" "$out" "[$work:/work/projects/my-proj]"
assert_contains "go.sh is told the mount path" "$out" "[CODE_IT_WORK_DIR=/work/projects/my-proj]"
mkdir -p "$tmp/a:b/c"
out=$(run_xs -w "$tmp/a:b/c")
assert_contains "a ':' in the mount path becomes '-'" "$out" "[CODE_IT_WORK_DIR=/work/a-b/c]"
out=$(run_xs -w /)
assert_contains "/ mounts at /work" "$out" "[/:/work]"
out=$(run_xs -w /tmp)
assert_contains "a dir under / mounts at /work/<name>" "$out" "[/tmp:/work/tmp]"
out=$(run_xs -w "$tmp/nope"); rc=$?
assert "a missing work dir fails" "$([[ $rc -ne 0 ]]; echo $?)"
out=$(run_xs -s rel-save -d)
assert_contains "a relative save dir is made absolute" "$out" "$work/rel-save/.config/opencode:"

# ---------------------------------------------------------------------------
echo "Locale"
out=$(run_xs)
assert_contains "the host's LANG is used" "$out" "[LANG=en_GB.UTF-8]"
out=$(run_xs -l de-AT)
assert_contains "--locale de-AT becomes de_AT.UTF-8" "$out" "[LANG=de_AT.UTF-8]"
out=$(run_xs -l fr_FR.ISO-8859-1)
assert_contains "--locale always gives UTF-8" "$out" "[LANG=fr_FR.UTF-8]"
out=$(run_xs -l C.UTF-8)
assert_contains "--locale C.UTF-8 is kept" "$out" "[LANG=C.UTF-8]"
out=$(run_xs -l nonsense); rc=$?
assert "an unreadable --locale fails" "$([[ $rc -ne 0 ]]; echo $?)"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-docker:$PATH" LC_ALL=pt_BR.UTF-8 LANG=en_GB.UTF-8 bash "$code_it" 2>&1)
assert_contains "LC_ALL wins over LANG" "$out" "[LANG=pt_BR.UTF-8]"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-docker:$PATH" LC_ALL="" LANG=C bash "$code_it" 2>&1)
assert_contains "a host locale of C gives C.UTF-8" "$out" "[LANG=C.UTF-8]"

# ---------------------------------------------------------------------------
echo "Runtime and image"
out=$(run_xs)
assert_contains "docker is used when present" "$out" "STUB-docker [run] [-it] [--rm]"
assert_not_contains "an existing image is not rebuilt" "$out" "[build]"
out=$(STUB_NO_IMAGE=1 run_xs)
assert_contains "a missing image is built from the staged XS context" "$out" "[build] [-t] [code-it-xs] ["
assert_contains "the staged XS context contains its Dockerfile" "$out" "STUB_HAS_DOCKERFILE"
assert_contains "the staged XS context preserves the XS files" "$out" "STUB_HAS_XS_FILES"
assert_contains "the staged XS context includes the top-level CA folder" "$out" "STUB_HAS_TOP_LEVEL_CA_README"
# Named by its physical path even when TMPDIR runs through a symlink. With
# Apple's container, staged under ~/Library/Caches/code-it rather than TMPDIR
# (/private/var), which loses files in COPY'd dirs before 1.7.1 (#2253).
mkdir -p "$tmp/real-tmp" && ln -sfn "$tmp/real-tmp" "$tmp/link-tmp"
out=$(STUB_NO_IMAGE=1 TMPDIR="$tmp/link-tmp" run_xs)
assert_contains "the staged XS context is named by its physical path" "$out" "STUB_CONTEXT_PHYSICAL"
real_home=$(cd "$home" && pwd -P)
out=$(cd "$work" && echo n | STUB_NO_IMAGE=1 HOME="$home" TMPDIR="$tmp/link-tmp" PATH="$tmp/stub-darwin:$tmp/stub-container:$tmp/stub-docker:$PATH" bash "$code_it" 2>&1)
assert_contains "XS stages Apple container contexts under ~/Library/Caches/code-it" "$out" "[$real_home/Library/Caches/code-it/code-it-xs-build."
assert_contains "the staged XS Apple container context is physical" "$out" "STUB_CONTEXT_PHYSICAL"
out=$(run_xs -b -i my-image)
assert_contains "--build rebuilds, with --image's name" "$out" "[build] [-t] [my-image]"
assert_contains "--image is run" "$out" "[my-image]"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-darwin:$tmp/stub-container:$tmp/stub-docker:$PATH" bash "$code_it" 2>&1)
assert_contains "macOS prefers Apple's container" "$out" "STUB-container [run]"
assert_contains "Apple's container gets 3g of memory" "$out" "[--memory] [3g]"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-darwin:$tmp/stub-container:$tmp/stub-docker:$PATH" bash "$code_it" -r docker 2>&1)
assert_contains "--runtime docker overrides" "$out" "STUB-docker [run]"
assert_not_contains "docker gets no --memory" "$out" "--memory"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-wslc:$tmp/stub-docker:$PATH" bash "$code_it" -r wslc 2>&1)
assert_contains "--runtime wslc uses WSL's container CLI" "$out" "STUB-wslc [run] [-it] [--rm]"
assert_not_contains "wslc gets no --memory" "$out" "--memory"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-wslc:$tmp/stub-docker:$PATH" bash "$code_it" 2>&1)
assert_contains "docker is preferred over wslc" "$out" "STUB-docker [run]"
out=$(run_xs -r podman); rc=$?
assert "an unknown runtime fails" "$([[ $rc -ne 0 ]]; echo $?)"
mkdir -p "$tmp/stub-linux" "$tmp/stub-mingw"
printf '#!/bin/sh\necho Linux\n' > "$tmp/stub-linux/uname"; chmod +x "$tmp/stub-linux/uname"
printf '#!/bin/sh\necho MINGW64_NT-10.0\n' > "$tmp/stub-mingw/uname"; chmod +x "$tmp/stub-mingw/uname"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-linux:$tmp/stub-container:$tmp/stub-docker:$PATH" bash "$code_it" -r container 2>&1); rc=$?
assert "on Linux, -r container fails" "$([[ $rc -ne 0 ]]; echo $?)"
assert_contains "and says container is macOS only" "$out" "macOS only"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-mingw:$tmp/stub-container:$tmp/stub-docker:$PATH" bash "$code_it" -r container 2>&1); rc=$?
assert "on Windows, -r container fails" "$([[ $rc -ne 0 ]]; echo $?)"
assert_contains "and says to use wslc" "$out" "use wslc"

# ---------------------------------------------------------------------------
echo "Git identity"
out=$(run_xs)
assert_contains "the author is the agent on the user's behalf" "$out" "[GIT_AUTHOR_NAME=Agent1 for Ada L]"
assert_contains "the committer is too" "$out" "[GIT_COMMITTER_NAME=Agent1 for Ada L]"
assert_contains "the user's email is used" "$out" "[GIT_AUTHOR_EMAIL=ada@example.com] [-e] [GIT_COMMITTER_NAME=Agent1 for Ada L] [-e] [GIT_COMMITTER_EMAIL=ada@example.com]"
nogit="$tmp/nogitbin"; mkdir -p "$nogit"
for cmd in bash sh uname dirname basename mkdir cp mktemp rm printf tr; do
    src=$(command -v "$cmd" 2>/dev/null) && ln -s "$src" "$nogit/$cmd"
done
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-docker:$nogit" GIT_AUTHOR_NAME="" GIT_AUTHOR_EMAIL="" LANG=en_GB.UTF-8 LC_ALL="" bash "$code_it" 2>&1); rc=$?
assert "missing host git exits 0" "$rc"
assert_not_contains "missing host git emits no command-not-found error" "$out" "command not found"
assert_contains "missing host git still runs container" "$out" "STUB-docker [run]"
out=$(cd "$work" && echo n | HOME="$home" PATH="$tmp/stub-docker:$nogit" GIT_AUTHOR_NAME="Ada L" GIT_AUTHOR_EMAIL="ada@example.com" LANG=en_GB.UTF-8 LC_ALL="" bash "$code_it" 2>&1); rc=$?
assert "missing host git with GIT_AUTHOR_* exits 0" "$rc"
assert_contains "missing host git forwards GIT_AUTHOR_NAME" "$out" "[GIT_AUTHOR_NAME=Agent1 for Ada L]"
assert_contains "missing host git forwards GIT_AUTHOR_EMAIL" "$out" "[GIT_AUTHOR_EMAIL=ada@example.com]"

# ---------------------------------------------------------------------------
echo "Dockerfile"
dockerfile=$(cat "$(dirname "$code_it")/Dockerfile")
assert_contains "the trust-prompt suppression is offered, commented out" "$dockerfile" $'# Suppress Claude\'s "do you trust this folder?" prompt\n#ENV CLAUDE_CODE_SANDBOXED=1'
assert_contains "Claude always skips permissions" "$dockerfile" '[[ $1 == claude ]] && set -- claude --dangerously-skip-permissions "${@:2}"'
assert_contains "OpenCode's TUI auto-approves permissions" "$dockerfile" '[[ $1 == opencode && ( -z $2 || $2 == -* ) ]] && set -- opencode --auto "${@:2}"'
assert_contains "opencode run auto-approves permissions" "$dockerfile" '[[ $1 == opencode && $2 == run ]] && set -- opencode run --auto "${@:3}"'
# Run go.sh's agent lines in zsh, as the container does, and show the command they make
if command -v zsh >/dev/null 2>&1; then
    agent_lines=$(grep -E '^(set -- "\$\{CODE_AGENT|\[\[ \$1 == )' "$(dirname "$code_it")/Dockerfile")
    go_cmd() { CODE_AGENT="$1" zsh -c "$agent_lines"$'\nprint -r -- "[$*]"' go "${@:2}"; }
    assert_contains "go.sh gives bare OpenCode --auto" "$(go_cmd opencode)" "[opencode --auto]"
    assert_contains "go.sh puts --auto before OpenCode's flags" "$(go_cmd opencode --continue)" "[opencode --auto --continue]"
    assert_contains "go.sh gives opencode run --auto" "$(go_cmd opencode run hi)" "[opencode run --auto hi]"
    assert_contains "go.sh gives a prompted OpenCode --auto" "$(go_cmd opencode --prompt hi)" "[opencode --auto --prompt hi]"
    assert_contains "go.sh still skips Claude's permissions" "$(go_cmd claude hi)" "[claude --dangerously-skip-permissions hi]"
    # Run the command go.sh gives tmux, with an agent that fails and one that succeeds
    agent_lines+=$'\n'$(grep -E '^(agent_cmd=|\[\[ -n \$CODE_IT_NO_WAIT)' "$(dirname "$code_it")/Dockerfile")
    tmux_cmd() { CODE_AGENT="$1" zsh -c "$agent_lines"$'\nprint -r -- "$agent_cmd"' go "${@:2}"; }
    failed=$(sh -c "$(tmux_cmd sh -c 'echo agent error; exit 3')" </dev/null 2>&1); rc=$?
    assert_contains "a failing agent's error stays on screen" "$failed" "agent error"
    assert_contains "a failing agent's exit status is shown, waiting for Enter" "$failed" "sh exited with status 3. Press Enter to close."
    assert "a failing agent's exit status is preserved after waiting" "$([[ $rc -eq 3 ]]; echo $?)"
    succeeded=$(sh -c "$(tmux_cmd sh -c 'echo agent done')" </dev/null 2>&1)
    assert_contains "a succeeding agent runs" "$succeeded" "agent done"
    assert_not_contains "a succeeding agent closes without waiting" "$succeeded" "Press Enter"
    assert_contains "go.sh gives tmux the agent command" "$(tmux_cmd opencode)" "opencode --auto || {"
    no_wait=$(CODE_IT_NO_WAIT=1 sh -c "$(CODE_IT_NO_WAIT=1 tmux_cmd sh -c 'echo agent error; exit 3')" </dev/null 2>&1)
    assert_contains "with CODE_IT_NO_WAIT, a failing agent's error is still shown" "$no_wait" "agent error"
    assert_not_contains "with CODE_IT_NO_WAIT, a failing agent closes without waiting" "$no_wait" "Press Enter"
    assert_not_contains "zsh never waits for Enter: it exits with its last command's status" "$(tmux_cmd zsh)" "Press Enter"
fi
assert_contains "OpenCode's libstdc++ is installed" "$dockerfile" "musl-locales libstdc++"
assert_not_contains "libgcc is left to apk" "$dockerfile" "libgcc libstdc++"
assert_contains "the home is handed to agent1 after the toolchain snippets" "$dockerfile" $'here ---\n\n# Toolchain snippets run as root and may create directories under the agent\'s\n# home, so hand the whole home to agent1 before switching to it.\nRUN chown -R agent1:wheel /home/agent1\n\nUSER agent1'

# ---------------------------------------------------------------------------
echo "Snippets"
snippets="$(dirname "$code_it")/snippets"
full_agents="$(dirname "$(dirname "$tests_dir")")/agents"
agy_snippet=$(cat "$snippets/antigravity-cli.dockerfile")
# The same pinned release and checksums as the full version's installer
for line in $(grep -oE '(https://storage\.googleapis\.com/[^"]+|sha=[0-9a-f]{128})' "$full_agents/antigravity-cli/install.dockerfile"); do
    assert_contains "the agy snippet pins the full version's ${line:0:12}…${line: -12}" "$agy_snippet" "$line"
done
assert_contains "the agy snippet verifies its download" "$agy_snippet" 'sha512sum -c -'
assert_contains "the agy snippet installs agy onto the XS PATH" "$agy_snippet" 'mv /tmp/antigravity ~/.local/bin/agy'
assert_not_contains "the agy snippet runs as the Agents section's agent1" "$agy_snippet" 'USER '
assert_contains "the agy snippet says how to skip its permission prompts" "$agy_snippet" '--agent agy -- --dangerously-skip-permissions'
for f in "$snippets"/*.dockerfile; do
    [[ "$f" == */ca-certificates.dockerfile ]] && continue
    grep -q '# last changed [0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}' "$f"
    assert "$(basename "$f") keeps a last-changed date" "$?"
done

echo
echo "Passed: $pass, Failed: $fail"
[[ $fail -eq 0 ]]
