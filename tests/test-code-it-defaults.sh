#!/usr/bin/env bash
#
# Tests for code-it-defaults.sh, and for how code-it.sh uses what it saves.
#
# No container runtime is required: the launcher tests place stub `docker` and
# `uname` executables on the PATH and run code-it with --dry-run, asserting on the
# printed run command. The defaults tests run with a PATH that has no jq and no
# curl, so the no-jq line editing and the refresh-missing-tools paths are covered
# hermetically even where they are installed. Run with:
#   ./tests/test-code-it-defaults.sh

set -uo pipefail

tests_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
script_dir=$(dirname "$tests_dir")
defaults="$script_dir/code-it-defaults.sh"
code_it="$script_dir/code-it.sh"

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

# A PATH with the tools the scripts need but no jq and no curl, so the no-jq JSON
# editing and the --refresh-models without-them paths test hermetically even on
# machines that have them. Also keep host coding agents off clean_path and HOME
# isolated so host installations do not change interactive defaults.
cleanbin="$tmp/cleanbin"
mkdir -p "$cleanbin"
for cmd in bash sh sed grep tr uname dirname basename mkdir cat head sort mv cp chmod git touch wc tail awk date find rm; do
    src=$(command -v "$cmd" 2>/dev/null) && ln -s "$src" "$cleanbin/$cmd"
done
case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) clean_path="$cleanbin:$PATH" ;;
    *)                    clean_path="$cleanbin" ;;
esac
clean_home="$tmp/clean-home"
mkdir -p "$clean_home"

pwsh_bin=""
for candidate in pwsh "$HOME/.local/bin/pwsh" "$HOME/.dotnet/tools/pwsh"; do
    if command -v "$candidate" &>/dev/null && "$candidate" -NoProfile -Command 'exit 0' &>/dev/null; then
        pwsh_bin="$candidate"
        break
    fi
done
valid_json() {
    if [[ -n "$pwsh_bin" ]]; then
        "$pwsh_bin" -NoProfile -Command "try { Get-Content '$1' -Raw | ConvertFrom-Json | Out-Null; exit 0 } catch { exit 1 }"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$1"
    elif command -v jq >/dev/null 2>&1; then
        jq empty "$1"
    else
        return 2
    fi
}

# Stub docker, as tests/test-code-it.sh does, for the launcher tests
stub_docker="$tmp/stub-docker"
mkdir -p "$stub_docker"
cat > "$stub_docker/docker" <<'EOF'
#!/bin/sh
case "$1" in
    images)
        [ -n "${STUB_IMAGES_FAIL-}" ] && exit 1
        echo "code-it-alpine-dotnet-node:latest"
        if [ -n "${STUB_IMAGES_EXTRA-}" ]; then echo "$STUB_IMAGES_EXTRA"; fi
        ;;
    image)  case "$*" in *code-it.agent-binaries*) echo "${STUB_IMAGE_AGENT_BINARIES-}" ;; *code-it.agents*) echo "${STUB_IMAGE_AGENTS-}" ;; *) echo "${STUB_IMAGE_TOOLCHAINS-dotnet,node}" ;; esac ;;
    run)    echo "STUB-DOCKER-RUN $*" ;;
    *)      echo "stub docker: $*" ;;
esac
EOF
chmod +x "$stub_docker/docker"

launched() { PATH="$stub_docker:$PATH" "$code_it" --dry-run --work-dir "$script_dir" "$@"; }

# ---------------------------------------------------------------------------
echo "1. Syntax checks (bash -n)"
for f in code-it-defaults.sh tests/test-code-it-defaults.sh completions/code-it-defaults.bash; do
    bash -n "$script_dir/$f"
    assert "bash -n $f" "$?"
done
if command -v zsh &>/dev/null; then
    zsh -n "$script_dir/completions/_code-it-defaults"
    assert "zsh -n completions/_code-it-defaults" "$?"
fi

# ---------------------------------------------------------------------------
echo "2. --help exits 0 and prints usage"
out=$(PATH="$cleanbin:$PATH" "$defaults" --help)
assert "--help exit code" "$?"
assert_contains "--help shows usage" "$out" "Usage:"
assert_contains "--help documents --agent" "$out" "--agent, -a NAME"
assert_contains "--help documents --model AGENT=MODEL" "$out" "--model AGENT=MODEL"
assert_contains "--help documents --toolchain" "$out" "--toolchain, -t LIST"
assert_contains "--help documents --show" "$out" "--show"
assert_contains "--help documents --refresh-models" "$out" "--refresh-models"
# A refresh on its own asks nothing (--dry-run, so nothing is fetched)
refresh_out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$tmp/save-refresh-alone" --refresh-models --dry-run 2>&1)
assert "--refresh-models --dry-run exit code" "$?"
assert_contains "--refresh-models --dry-run says what it would fetch" "$refresh_out" "would fetch"
[[ "$refresh_out" != *"Choose "* ]]; assert "--refresh-models --dry-run on its own asks nothing" "$?"
assert_contains "--help documents --dry-run" "$out" "--dry-run, -d"

# ---------------------------------------------------------------------------
echo "3. --show with no defaults"
save_a="$tmp/show-a"; mkdir -p "$save_a"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save_a" --show); assert "--show exit code" "$?"
assert_contains "--show says none saved yet" "$out" "No defaults saved yet"

# ---------------------------------------------------------------------------
echo "4. --agent sets the default agent; unknown agents fail"
save="$tmp/save"; mkdir -p "$save"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save" --agent claude 2>&1); assert "--agent exit code" "$?"
assert_contains "--agent reports it" "$out" "Default agent: claude"
grep -q '^default-agent=claude$' "$save/defaults"; assert "defaults file records the agent" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" --agent nope >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "unknown agent fails" "$?"
[[ ! "$save/defaults" == *default-agent=nope* ]]; assert "unknown agent saves nothing" "$?"

# ---------------------------------------------------------------------------
echo "5. --toolchain sets the canonical default; unknown toolchains fail"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save" -t node,bun 2>&1); assert "--toolchain exit code" "$?"
grep -q '^default-toolchain=node,bun$' "$save/defaults"; assert "defaults file records the toolchain" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" -t pv-node >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "unknown toolchain fails" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" -t ts-node >/dev/null 2>&1
grep -q '^default-toolchain=node$' "$save/defaults"; assert "alias resolves to the canonical name" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" -t '' >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "empty toolchain fails" "$?"

# ---------------------------------------------------------------------------
echo "6. --model writes each agent's own config under the save dir"
save="$tmp/save"; mkdir -p "$save"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save" --model 'claude=opus' --model 'opencode=zhipuai/glm-4.6' 2>&1)
assert "--model exit code" "$?"
grep -q '^model.claude=opus$' "$save/defaults"; assert "defaults records claude's model" "$?"
grep -q '^model.opencode=zhipuai/glm-4.6$' "$save/defaults"; assert "defaults records opencode's model" "$?"
grep -q '"model": "opus"' "$save/.claude/settings.json"; assert "claude settings get the model key" "$?"
oc_config="$save/opencode-v2/.config/opencode/opencode.json"
grep -q '"model": "zhipuai/glm-4.6"' "$oc_config"
assert "opencode config, under its save subdir, gets the model key" "$?"
valid_json "$oc_config"; rc=$?
if [[ "$rc" == "2" ]]; then
    echo "  skip: edited opencode config is valid JSON (no pwsh, python3 or jq)"
else
    assert "edited opencode config is valid JSON" "$rc"
fi

# Records survive a round-trip into an existing, other-keyed config
mkdir -p "$(dirname "$oc_config")" "$save/.claude"
cp "$script_dir/agents/opencode/default-config/.config/opencode/opencode.json" "$oc_config"
cp "$script_dir/agents/claude/default-config/.claude/settings.json" "$save/.claude/settings.json"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" --model 'opencode=openai/gpt-5' --model 'claude=claude-opus-4-5' >/dev/null 2>&1
assert "model round-trip exit code" "$?"
grep -q '"\$schema": "https://opencode.ai/config.json"' "$oc_config" && grep -q '"permissions"' "$oc_config"
assert "other opencode config keys survive" "$?"
grep -q '"model": "openai/gpt-5"' "$oc_config"; assert "opencode model set in existing config" "$?"
grep -q '"defaultMode": "bypassPermissions"' "$save/.claude/settings.json"; assert "other claude settings keys survive" "$?"
grep -q '"model": "claude-opus-4-5"' "$save/.claude/settings.json"; assert "claude model set in existing settings" "$?"
valid_json "$save/.claude/settings.json"; rc=$?
if [[ "$rc" == "2" ]]; then
    echo "  skip: edited claude settings are valid JSON (no pwsh, python3 or jq)"
else
    assert "edited claude settings are valid JSON" "$rc"
fi

# --show lists them
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save" --show)
assert_contains "--show lists the agent" "$out" "default agent:"
assert_contains "--show lists the toolchain" "$out" "default toolchain:"
assert_contains "--show lists a model" "$out" "model for claude:"

# The bundled catalog exists and is parseable
catalog=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save" --show; true)
grep -qv '^#' "$script_dir/lib/models.txt"; assert "lib/models.txt has models" "$?"
awk '/^[^#]/ && NF && $0 !~ /^[a-z0-9][a-z0-9.-]*\/[a-z0-9][a-z0-9.-]*$/ { bad=1 } END { exit bad }' "$script_dir/lib/models.txt"
assert "lib/models.txt entries are provider/model" "$?"
grep -q '^opencode-go/' "$script_dir/lib/models.txt"
assert "lib/models.txt says which models opencode-go serves" "$?"

# ---------------------------------------------------------------------------
echo "7. --model AGENT= clears the model; bad specs fail"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" --model 'claude=' >/dev/null 2>&1
assert "clearing a model exits 0" "$?"
grep -q '"model"' "$save/.claude/settings.json"
[[ "$?" != "0" ]]; assert "cleared model removed from claude settings" "$?"
grep -q '^model.claude=' "$save/defaults"
[[ "$?" != "0" ]]; assert "cleared model removed from the defaults file" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" --model 'opencode' >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--model without AGENT= fails" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$save" --model 'nope=x' >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--model of an unknown agent fails" "$?"

# ---------------------------------------------------------------------------
echo "8. --dry-run writes nothing"
save_d="$tmp/save-dry"; mkdir -p "$save_d"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$save_d" --dry-run --agent claude -t node,bun --model 'opencode=x/y' 2>&1)
assert "dry-run exit code" "$?"
assert_contains "dry-run says what it would set" "$out" "would set"
[[ -z "$(find "$save_d" -type f)" ]]; assert "dry-run wrote no files" "$?"

# ---------------------------------------------------------------------------
echo "9. Interactive: picks by number, blanks keep, none clears"
save_i="$tmp/save-int"; mkdir -p "$save_i"
# Agents are listed alphabetically: antigravity-cli, claude, codex, opencode; model
# questions follow that list (codex has none, so it is skipped). The toolchains are
# listed as code-it-build lists them: bun, dotnet, node, powershell, python
out=$(printf '2\n\n\n\nnode,python\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$save_i" 2>&1)
assert "interactive exit code" "$?"
grep -q '^default-agent=claude$' "$save_i/defaults"; assert "agent answered by number is claude" "$?"
grep -q '^default-toolchain=node,python$' "$save_i/defaults"; assert "toolchain answered by name" "$?"
[[ ! -e "$save_i/.claude/settings.json" ]]; assert "blank model answer keeps (creates nothing)" "$?"
out=$(printf 'opencode\n\n\nmy-favourite-model\nnode\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$save_i" 2>&1)
assert "second interactive run exit code" "$?"
grep -q '^default-agent=opencode$' "$save_i/defaults"; assert "agent answered as a name" "$?"
grep -q '^model.opencode=my-favourite-model$' "$save_i/defaults"; assert "a free-text model is accepted" "$?"
grep -q '^model.claude=' "$save_i/defaults"
[[ "$?" != "0" ]]; assert "kept model is not overwritten" "$?"
# The opencode list prefers opencode-go's models; Claude Code's keeps
# Anthropic's bare names, which is all it takes
printf '%s\n' "$out" | grep -qE '^  [0-9]+\) opencode-go/glm-5\.3$'
assert "the opencode picker offers opencode-go's models under opencode-go" "$?"
printf '%s\n' "$out" | grep -qE '^  [0-9]+\) zai/glm-5\.3$'
[[ "$?" != "0" ]]; assert "a model opencode-go serves is not also offered under its other provider" "$?"
printf '%s\n' "$out" | grep -qE '^  [0-9]+\) zai/glm-5\.3-flashx$'
assert "a model opencode-go does not serve keeps its provider" "$?"
printf '%s\n' "$out" | grep -qE '^  [0-9]+\) claude-sonnet-5-5$'
assert "claude's list keeps Anthropic's models without the prefix" "$?"
# Antigravity CLI saves its model by label: its picker offers its own list, from
# agents/antigravity-cli/models.txt, and nothing from the provider/model catalog
agy_out=$(printf '%s\n' "$out" | sed -n '/^Default model for antigravity-cli/,/^Choose model for antigravity-cli/p')
printf '%s\n' "$agy_out" | grep -qE '^  [0-9]+\) Gemini 4 Neon \(Medium\)$'
assert "the antigravity-cli picker offers agy's own model labels" "$?"
printf '%s\n' "$agy_out" | grep -qE '^  [0-9]+\) [^ ]+/[^ ]+$'
[[ "$?" != "0" ]]; assert "the antigravity-cli picker offers no provider/model ids" "$?"
save_agy="$tmp/save-agy"; mkdir -p "$save_agy"
printf '\n2\n\n\nnode\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$save_agy" >/dev/null 2>&1
grep -q '"model": "Gemini 4 Neon (Medium)"' "$save_agy/.gemini/antigravity-cli/settings.json"
assert "an antigravity-cli model picked by number is saved by its label in its settings" "$?"
grep -q '^model.antigravity-cli=Gemini 4 Neon (Medium)$' "$save_agy/defaults"
assert "the antigravity-cli label is recorded in the defaults" "$?"
# The agents' aliases name them here too, and their own names are saved
save_alias="$tmp/save-alias"; mkdir -p "$save_alias"
PATH="$cleanbin:$PATH" "$defaults" -s "$save_alias" --agent agy --model 'oc=x/y' >/dev/null 2>&1
assert "--agent and --model take the agents' aliases" "$?"
grep -q '^default-agent=antigravity-cli$' "$save_alias/defaults"; assert "--agent agy saves antigravity-cli" "$?"
grep -q '^model.opencode=x/y$' "$save_alias/defaults"; assert "--model oc= sets opencode's model" "$?"
# The prompts' brackets hold only the default; 'none' is offered on the line above,
# a model's default is none until one is chosen, and each says where to edit it
save_ui="$tmp/save-ui"; mkdir -p "$save_ui"
home_claude="$tmp/home-claude"; mkdir -p "$home_claude/.claude"
out=$(printf '\n\nsonnet\n\nnode\n' | HOME="$home_claude" PATH="$clean_path" "$defaults" -s "$save_ui" 2>&1)
assert_contains "the agent prompt's brackets hold only its default" "$out" "Choose default agent [claude]: "
assert_contains "the agent prompt offers 'none' on the line above" "$out" "'none' for no default agent."
assert_contains "a model not yet chosen defaults to none" "$out" "Choose model for claude [none]: "
assert_contains "the model prompt offers 'none' on the line above" "$out" "'none' for no default model for claude."
assert_contains "each model question says where to edit it" "$out" "Edit the model for claude in $save_ui/.claude/settings.json."
assert_contains "the edit line names the agent's own subdir" "$out" "Edit the model for opencode in $save_ui/opencode-v2/.config/opencode/opencode.json."
[[ "$out" != *", or none]"* && "$out" != *"'none' clears]"* ]]
assert "no prompt lists none inside its brackets" "$?"
out=$(printf '\n\n\n\nnode\n' | HOME="$home_claude" PATH="$clean_path" "$defaults" -s "$save_ui" 2>&1)
assert_contains "a chosen model is the default" "$out" "Choose model for claude [sonnet]: "
out=$(printf '9\n\nsonnet\nnone\nnone\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$save_i" 2>&1)
assert "third interactive run exit code" "$?"
grep -q '^default-agent=opencode$' "$save_i/defaults"; assert "out-of-range number keeps the saved agent" "$?"
grep -q '^model.claude=sonnet$' "$save_i/defaults"; assert "claude model set by number from its list" "$?"
grep -q '^model.opencode=' "$save_i/defaults"
[[ "$?" != "0" ]]; assert "'none' clears a model" "$?"
[[ -z "$(cat "$save_i/opencode-v2/.config/opencode/opencode.json" 2>/dev/null | grep '"model"')" ]]
assert "'none' clears the model from the agent's config" "$?"
grep -q '^default-toolchain=' "$save_i/defaults"
[[ "$?" != "0" ]]; assert "'none' clears the toolchain" "$?"
out=$(printf 'none\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$save_i" --yes 2>&1)
PATH="$cleanbin:$PATH" "$defaults" -s "$save_i" --show >/dev/null 2>&1
PATH="$cleanbin:$PATH" "$defaults" -s "$save_i" --refresh-models >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--refresh-models without curl and jq fails" "$?"
[[ ! -e "$save_i/model-catalog.txt" ]]; assert "failed refresh writes no cache" "$?"

# ---------------------------------------------------------------------------
echo "10. --refresh-models with stub curl and jq writes the catalog cache, which the picker then uses"
save_r="$tmp/save-refresh"; mkdir -p "$save_r"
stubbin="$tmp/stubbin"; mkdir -p "$stubbin"
cat > "$stubbin/curl" <<'EOF'
#!/bin/sh
echo '{"prov1":{"models":{"m-one":{},"m-two":{}}},"prov2":{"models":{"m-three":{}}},"prov3":{}}'
EOF
cat > "$stubbin/jq" <<'EOF'
#!/bin/sh
cat > /dev/null
printf 'prov1/m-two\nprov1/m-one\nprov2/m-three\nopencode-go/m-three\n'
EOF
chmod +x "$stubbin/curl" "$stubbin/jq"
out=$(PATH="$stubbin:$cleanbin:$PATH" "$defaults" -s "$save_r" --refresh-models 2>&1)
assert "--refresh-models exit code" "$?"
assert_contains "--refresh-models reports it" "$out" "Refreshed"
[[ "$out" != *"Choose "* ]]; assert "--refresh-models on its own asks nothing" "$?"
grep -q '^prov1/m-one$' "$save_r/model-catalog.txt"; assert "cache has the fetched models, sorted" "$?"
grep -qv '^#' "$save_r/model-catalog.txt"; assert "cache has more than the header" "$?"
out=$(printf '1\n99\n\n\nnode\n' | PATH="$stubbin:$cleanbin:$PATH" "$defaults" -s "$save_r" 2>&1)
assert_contains "the interactive picker offers the fetched catalog" "$out" "prov1/m-one"
# opencode-go's models from a refreshed catalog are offered in its own name, once
assert_contains "the refreshed catalog's opencode-go models are offered" "$out" "opencode-go/m-three"
printf '%s\n' "$out" | grep -qE '^  [0-9]+\) prov2/m-three$'
[[ "$?" != "0" ]]; assert "the fetched model opencode-go serves is not offered under its other provider" "$?"
n=$(printf '%s\n' "$out" | grep -cE '^  [0-9]+\) opencode-go/m-three$')
[[ "$n" == "1" ]]; assert "the mapped model appears once, in opencode's picker only" "$?"
grep -q '^model.claude=' "$save_r/defaults"
[[ "$?" != "0" ]]; assert "picker out-of-range number is refused" "$?"

# A catalog file without a trailing newline keeps its last model entry
printf 'prov1/m-first\nprov1/m-last-no-newline' > "$save_r/model-catalog.txt"
out=$(printf '\n\n\n\n\n' | HOME="$clean_home" PATH="$clean_path" "$defaults" -s "$save_r" 2>&1)
assert_contains "catalog without trailing newline keeps its last entry" "$out" "prov1/m-last-no-newline"

# ---------------------------------------------------------------------------
echo "11. code-it uses the saved defaults; its own options win"
d="$tmp/launcher"; mkdir -p "$d"
printf 'default-agent=claude\ndefault-toolchain=node\nmodel.opencode=y/z\n' > "$d/defaults"
npm_cache="$tmp/npm-cache"; mkdir -p "$npm_cache"

out=$(NPM_CONFIG_CACHE="$npm_cache" launched --save-dir "$d" 2>&1)
assert_contains "launches the saved agent" "$out" 'CODE_AGENT="claude"'
assert_contains "says the toolchain came from defaults" "$out" "Using saved default toolchain: node"
assert_contains "uses an image named for the default toolchain" "$out" "'code-it-alpine-node' does not exist; using 'code-it-alpine-dotnet-node'"
assert_contains "node default mounts the available npm cache read-only" "$out" "$npm_cache:/home/agent1/.npm-host:ro"

out=$(launched --save-dir "$d" -o 2>&1)
assert_contains "--opencode beats the saved agent" "$out" 'CODE_AGENT="opencode"'

out=$(launched --save-dir "$d" -c 2>&1)
assert_contains "--claude launches claude" "$out" 'CODE_AGENT="claude"'

out=$(launched --save-dir "$d" --agy 2>&1)
assert_contains "--agy beats the saved agent" "$out" 'CODE_AGENT="antigravity-cli"'

out=$(launched --save-dir "$d" --toolchain dotnet 2>&1)
[[ "$out" != *"saved default toolchain"* ]]; assert "--toolchain beats the saved default" "$?"
assert_contains "--toolchain derives the image" "$out" "code-it-alpine-dotnet"

out=$(STUB_IMAGES_EXTRA="code-it-alpine-custom:latest" launched --save-dir "$d" --image code-it-alpine-custom 2>&1)
[[ "$out" != *"saved default toolchain"* ]]; assert "--image beats the saved default" "$?"
assert_contains "the named image is used as-is" "$out" "code-it-alpine-custom:latest"

# A remembered image does not override the default toolchain (Spec 09's heuristic)
printf '20260101 code-it-alpine-dotnet-node\n' > "$d/image-history"
out=$(launched --save-dir "$d" 2>&1)
assert_contains "the saved default beats the remembered-image heuristic" "$out" "Using saved default toolchain: node"

# Unknown saved agents error like unknown --agent
printf 'default-agent=ghost\n' > "$d/defaults"
out=$(launched --save-dir "$d" 2>&1)
assert_contains "unknown saved agent warns" "$out" "Unknown agent 'ghost'"

# Without a relevant default, everything is as before
rm -f "$d/defaults"
out=$(launched --save-dir "$d" 2>&1)
assert_contains "no defaults: opencode" "$out" 'CODE_AGENT="opencode"'
[[ "$out" != *"saved default toolchain"* ]]; assert "no defaults: no toolchain note" "$?"

# code-it --help documents where defaults fit
out=$(PATH="$stub_docker:$PATH" "$code_it" --help)
assert_contains "code-it --help mentions code-it-defaults" "$out" "code-it-defaults"

# ---------------------------------------------------------------------------
echo
echo "12. A save dir that does not exist yet; --show names the model files; the agent switch says so"

# Saving must create the save dir: on a machine code-it has not run on yet, it is absent
fresh="$tmp/save-created-by-defaults"
out=$(PATH="$cleanbin:$PATH" "$defaults" --save-dir "$fresh" --agent opencode --toolchain node 2>&1)
rc=$?
assert "parameterised run into a missing save dir exits 0" "$rc"
[[ -f "$fresh/defaults" ]]; assert "defaults file written" "$?"
assert_contains "it says the agent was set" "$out" "Default agent: opencode"

# --show names where each agent's model was set
show_d="$tmp/show-d"
mkdir -p "$show_d/opencode-v2/.config/opencode"
printf '%s\n' "default-agent=opencode" "model.opencode=anthropic/claude-sonnet-4-5" > "$show_d/defaults"
printf '{\n  "model": "anthropic/claude-sonnet-4-5"\n}\n' > "$show_d/opencode-v2/.config/opencode/opencode.json"
out=$(PATH="$cleanbin:$PATH" "$defaults" --save-dir "$show_d" --show)
printf '%s\n' "$out" | grep -q 'model for opencode:.*anthropic/claude-sonnet-4-5'
assert "--show shows the model" "$?"
assert_contains "--show names the model file" "$out" "(set in $show_d/opencode-v2/.config/opencode/opencode.json)"

# Switching the default agent interactively explains that the agent's own state,
# and login, come with it
note_d="$tmp/note-d"
out=$(printf 'opencode\nnone\nnone\nnone\n' | PATH="$cleanbin:$PATH" "$defaults" --save-dir "$note_d" 2>&1)
rc=$?
assert "interactive switch exits 0" "$rc"
assert_contains "the switch explains each agent's own state and login" "$out" "log in again"
[[ -f "$note_d/defaults" ]] && grep -q '^default-agent=opencode$' "$note_d/defaults"
assert "the switched agent is saved" "$?"

# Plain code-it says when the saved agent is what it launches
agent_d="$tmp/agent-d"
mkdir -p "$agent_d"
printf 'default-agent=claude\n' > "$agent_d/defaults"
out=$(launched --save-dir "$agent_d" 2>&1)
assert_contains "code-it says which saved agent it launches" "$out" "Using saved default agent: claude"
rm -f "$agent_d/defaults"
out=$(launched --save-dir "$agent_d" 2>&1)
[[ "$out" != *"saved default agent"* ]]; assert "no default agent: no agent note" "$?"

# ---------------------------------------------------------------------------
echo
echo "13. --trust-work-dir saves yes or no; code-it passes the agent's AGENT_TRUST_ENV"
trust_d="$tmp/trust-d"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$trust_d" --trust-work-dir yes 2>&1)
assert "--trust-work-dir yes exits 0" "$?"
grep -q '^trust-work-dir=yes$' "$trust_d/defaults"; assert "defaults file records trust-work-dir=yes" "$?"
out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$trust_d" --show)
printf '%s\n' "$out" | grep -q 'trust work dir:.*yes'; assert "--show shows trust work dir" "$?"
PATH="$cleanbin:$PATH" "$defaults" -s "$trust_d" --trust-work-dir maybe >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--trust-work-dir maybe fails" "$?"
grep -q '^trust-work-dir=yes$' "$trust_d/defaults"; assert "a bad answer keeps what is saved" "$?"
out=$(PATH="$stub_docker:$PATH" "$code_it" --help)
assert_contains "code-it --help documents --trust-work-dir" "$out" "--trust-work-dir"
out=$(PATH="$cleanbin:$PATH" "$defaults" --help)
assert_contains "--help documents --trust-work-dir" "$out" "--trust-work-dir yes|no"

out=$(launched --save-dir "$trust_d" -c 2>&1)
assert_contains "the saved default says so" "$out" "Using saved default: trust the work dir"
assert_contains "the saved default sets claude's trust variable" "$out" "-e CLAUDE_CODE_SANDBOXED=1"
out=$(launched --save-dir "$trust_d" -c --no-trust-work-dir 2>&1)
[[ "$out" != *CLAUDE_CODE_SANDBOXED* ]]; assert "--no-trust-work-dir beats the saved default" "$?"
out=$(launched --save-dir "$trust_d" -o 2>&1)
[[ "$out" != *CLAUDE_CODE_SANDBOXED* ]]; assert "an agent with no AGENT_TRUST_ENV gets nothing" "$?"
out=$(launched --save-dir "$trust_d" --no-agent 2>&1)
[[ "$out" != *CLAUDE_CODE_SANDBOXED* ]]; assert "--no-agent gets nothing" "$?"

out=$(PATH="$cleanbin:$PATH" "$defaults" -s "$trust_d" --trust-work-dir no 2>&1)
assert "--trust-work-dir no exits 0" "$?"
grep -q '^trust-work-dir=' "$trust_d/defaults"
[[ "$?" != "0" ]]; assert "no removes the saved default" "$?"
out=$(launched --save-dir "$trust_d" -c 2>&1)
[[ "$out" != *CLAUDE_CODE_SANDBOXED* ]]; assert "by default claude is not told to trust" "$?"
out=$(launched --save-dir "$trust_d" -c --trust-work-dir 2>&1)
assert_contains "--trust-work-dir sets claude's trust variable" "$out" "-e CLAUDE_CODE_SANDBOXED=1"

# Interactive: the last question; blank keeps, yes saves. Answers: agent,
# antigravity-cli's model, claude's model, opencode's model, toolchain, trust
printf '\n\n\n\n\nyes\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$trust_d" >/dev/null 2>&1
grep -q '^trust-work-dir=yes$' "$trust_d/defaults"; assert "interactive yes saves trust-work-dir" "$?"
printf '\n\n\n\n\n\n' | PATH="$cleanbin:$PATH" "$defaults" -s "$trust_d" >/dev/null 2>&1
grep -q '^trust-work-dir=yes$' "$trust_d/defaults"; assert "interactive blank keeps trust-work-dir" "$?"

# ---------------------------------------------------------------------------
echo "Default runtime: --runtime, --show, the interactive question"
stub_wslc="$tmp/stub-wslc"; mkdir -p "$stub_wslc"
printf '#!/bin/sh\necho "stub wslc: $*"\n' > "$stub_wslc/wslc"; chmod +x "$stub_wslc/wslc"
rt_d="$tmp/rt-defaults"
out=$(PATH="$stub_wslc:$cleanbin" "$defaults" -s "$rt_d" --runtime wslc 2>&1)
assert "--runtime wslc exits 0" "$?"
grep -q '^default-runtime=wslc$' "$rt_d/defaults"; assert "--runtime wslc saves default-runtime" "$?"
[[ "$out" != *"not found"* ]]; assert "an installed runtime saves without a warning" "$?"
out=$(PATH="$cleanbin" "$defaults" -s "$rt_d" --show)
printf '%s\n' "$out" | grep -q 'default runtime:.*wslc'; assert "--show shows the default runtime" "$?"
out=$(PATH="$cleanbin" "$defaults" -s "$rt_d" -r docker 2>&1)
assert "-r docker exits 0 though docker is not installed" "$?"
assert_contains "a runtime not installed is saved with a warning" "$out" "'docker' is not found"
grep -q '^default-runtime=docker$' "$rt_d/defaults"; assert "-r docker replaces the saved runtime" "$?"
PATH="$cleanbin" "$defaults" -s "$rt_d" --runtime podman >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "--runtime podman fails" "$?"
grep -q '^default-runtime=docker$' "$rt_d/defaults"; assert "an unknown runtime keeps what is saved" "$?"
out=$(PATH="$cleanbin" "$defaults" -s "$rt_d" --runtime wslc --dry-run 2>&1)
assert_contains "--runtime --dry-run says what it would set" "$out" "would set in $rt_d/defaults: default-runtime=wslc"
grep -q '^default-runtime=docker$' "$rt_d/defaults"; assert "--runtime --dry-run changes nothing" "$?"
# Apple's container only on macOS: on Windows, container.exe is wslc
stub_mingw="$tmp/stub-mingw"; mkdir -p "$stub_mingw"
printf '#!/bin/sh\necho MINGW64_NT-10.0\n' > "$stub_mingw/uname"; chmod +x "$stub_mingw/uname"
printf '#!/bin/sh\necho "stub container: $*"\n' > "$stub_wslc/container"; chmod +x "$stub_wslc/container"
out=$(PATH="$stub_mingw:$stub_wslc:$cleanbin" "$defaults" -s "$rt_d" --runtime container 2>&1)
[[ "$?" != "0" ]]; assert "on Windows, --runtime container fails" "$?"
assert_contains "and says to use wslc" "$out" "use wslc"
grep -q '^default-runtime=docker$' "$rt_d/defaults"; assert "and keeps what is saved" "$?"
PATH="$cleanbin" "$defaults" -s "$rt_d" --runtime container >/dev/null 2>&1
[[ "$?" != "0" ]]; assert "on Linux, --runtime container fails" "$?"
rm -f "$stub_wslc/container"
PATH="$cleanbin" "$defaults" -s "$rt_d" --runtime none >/dev/null 2>&1
grep -q '^default-runtime=' "$rt_d/defaults"
[[ "$?" != "0" ]]; assert "--runtime none clears it" "$?"
out=$(PATH="$cleanbin" "$defaults" --help)
assert_contains "--help documents --runtime" "$out" "--runtime, -r NAME"

# Interactive: the last question; blank keeps, a number or name saves. Answers:
# agent, antigravity-cli's model, claude's model, opencode's model, toolchain,
# trust, runtime
printf '\n\n\n\n\n\nwslc\n' | PATH="$stub_wslc:$cleanbin" "$defaults" -s "$rt_d" >"$tmp/rt-out" 2>&1
grep -q '^default-runtime=wslc$' "$rt_d/defaults"; assert "interactive wslc saves wslc" "$?"
assert_contains "interactive marks the runtimes found" "$(cat "$tmp/rt-out")" "* wslc"
printf '\n\n\n\n\n\n\n' | PATH="$stub_wslc:$cleanbin" "$defaults" -s "$rt_d" >/dev/null 2>&1
grep -q '^default-runtime=wslc$' "$rt_d/defaults"; assert "interactive blank keeps the runtime" "$?"
printf '\n\n\n\n\n\nnone\n' | PATH="$stub_wslc:$cleanbin" "$defaults" -s "$rt_d" >/dev/null 2>&1
grep -q '^default-runtime=' "$rt_d/defaults"
[[ "$?" != "0" ]]; assert "interactive none clears the runtime" "$?"

# ---------------------------------------------------------------------------
echo "No-jq JSON editing: updating existing key, empty pretty object, escaping"
nojq_d="$tmp/nojq-json"
mkdir -p "$nojq_d/.claude"
printf '{\n  "theme": "dark",\n  "model": "old-model"\n}\n' > "$nojq_d/.claude/settings.json"
out=$(PATH="$clean_path" "$defaults" -s "$nojq_d" --model 'claude=new-model' 2>&1)
assert "updating existing key without jq exits 0" "$?"
[[ "$(grep -c '"model"' "$nojq_d/.claude/settings.json")" == "1" ]]; assert "updating existing key does not duplicate the key" "$?"
grep -q '"model": "new-model"' "$nojq_d/.claude/settings.json"; assert "existing key gets new value" "$?"
grep -q '"theme": "dark"' "$nojq_d/.claude/settings.json"; assert "other keys survive update" "$?"
valid_json "$nojq_d/.claude/settings.json"
[[ "$?" != "1" ]]; assert "updated existing-key JSON is valid" "$?"

printf '{\n}\n' > "$nojq_d/.claude/settings.json"
out=$(PATH="$clean_path" "$defaults" -s "$nojq_d" --model 'claude=opus' 2>&1)
assert "inserting into empty pretty object without jq exits 0" "$?"
valid_json "$nojq_d/.claude/settings.json"
[[ "$?" != "1" ]]; assert "empty pretty object stays valid JSON (no trailing comma)" "$?"

printf '{\n}\n' > "$nojq_d/.claude/settings.json"
out=$(PATH="$clean_path" "$defaults" -s "$nojq_d" --model 'claude=a"b\c' 2>&1)
assert "setting model with quote and backslash without jq exits 0" "$?"
valid_json "$nojq_d/.claude/settings.json"
[[ "$?" != "1" ]]; assert "escaped model produces valid JSON" "$?"

out=$(PATH="$clean_path" "$defaults" -s "$nojq_d" --toolchain node 2>&1)
grep -q '^default-toolchain=node$' "$nojq_d/defaults"; assert "--toolchain saves default-toolchain before clear" "$?"
out=$(PATH="$clean_path" "$defaults" -s "$nojq_d" --toolchain none 2>&1)
assert "--toolchain none exits 0" "$?"
grep -q '^default-toolchain=' "$nojq_d/defaults"
[[ "$?" != "0" ]]; assert "--toolchain none clears default-toolchain" "$?"

# ---------------------------------------------------------------------------
echo
echo "Results: $pass passed, $fail failed"
[[ "$fail" == "0" ]] || exit 1
