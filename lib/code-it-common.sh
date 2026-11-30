#!/usr/bin/env bash
#
# Shared helpers for code-it.sh and code-it-build.sh. Source this file; it defines
# functions and constants only, and runs nothing on its own.
#
#   ci_comma_list_add LIST ITEM                       append ITEM to a space list
#   ci_path_component NAME                            -> NAME as a mount path component
#   ci_work_mount_path WORKDIR                        -> /work/<parent>/<name> mount path
#   ci_list_definitions DIR                           one definition name per line
#   ci_print_agents AGENTS_DIR                         the agents, one per line, with short flags
#   ci_toolchain_alias DIR NAME                       canonical name for an alias
#   ci_resolve_toolchain RAW DIR                      -> space-separated canonical list
#   ci_known_toolchain LABEL DIR                      -> the known chains only, space-separated
#   ci_resolve_package_caches RAW TOOLCHAINS TC_DIR PC_DIR -> space-separated list
#   ci_default_image_name TOOLCHAINS                 -> code-it-alpine-<chains>
#   ci_run_default_image RUNTIME SAVE_DIR TC_DIR      -> the image code-it runs by default
#   ci_has LIST ITEM                                  return 0 if ITEM is in LIST
#   ci_agent_state_mkdir_paths AGENTS_DIR AGENTS      home paths to pre-create for mounts
#   ci_detect_runtime REQUESTED                       -> docker|container|wslc, or return 1
#   ci_platform_runtimes                              -> the runtimes this platform can have
#   ci_runtime_unavailable NAME                       why NAME cannot run here, else return 1
#   ci_runtimes_found                                 -> the installed runtimes, space-separated
#   ci_platform_runtime                               -> this platform's own runtime
#   ci_preferred_runtime                              -> the platform's own if found, else detected
#   ci_ask_runtime CURRENT                            ask which runtime; sets CI_CHOSEN_RUNTIME
#   ci_join COMMA LIST                                space list -> comma list
#   ci_resolve_locale RAW                             -> e.g. en_GB.UTF-8, or return 1
#   ci_read_run_args FILE                             -> the file's run args, one per line
#   ci_valid_env_spec SPEC                            return 0 if SPEC is NAME[=VALUE]
#   ci_json_set_path FILE KEY.PATH VALUE              set a nested key in a JSON file
#   ci_agent_set_permissions AGENTS_DIR NAME DIR [DRY] set AGENT_PERMISSIONS under DIR
#   ci_self_pid                                       -> this shell's pid (Windows pid on Windows)
#   ci_pid_alive PID                                  return 0 if process PID is running
#   ci_claim_slot LOCK_DIR PID TAKE                   -> lowest free slot number, locked if TAKE=true
#   ci_make_build_context RUNTIME [PREFIX]            -> physical path of a new build-context dir
#
# Toolchains, package caches and agents are data: each is a directory with a config
# and an install.dockerfile. Known names come from the directory listing, aliases and
# host detection from each config. Spec 13.
#
# There is no default toolchain: an empty toolchain RAW resolves to an empty list.
# An empty package-cache RAW means the caches the toolchains imply. An unknown name
# prints a warning to stderr and returns 1, so the caller can exit.

CI_DEFAULT_AGENTS="opencode claude"
# --locale's default: match the host. C.UTF-8 when the host's locale cannot be told.
CI_LOCALE_LIKE_HOST="like-host"
CI_FALLBACK_LOCALE="C.UTF-8"

ci_comma_list_add() {
    case " $1 " in
        *" $2 "*) printf '%s' "$1" ;;
        *)        printf '%s' "${1:+$1 }$2" ;;
    esac
}

# ci_need_arg OPT ARGC: exit 1 with a readable message if OPT has no following value
# (avoids bash's set -u "$2: unbound variable" while still allowing an explicit "").
ci_need_arg() {
    if (( $2 < 2 )); then
        echo "Option $1 needs a value." >&2
        exit 1
    fi
}

# ci_list_definitions DIR: print one definition name per line (DIR/<name>/config)
ci_list_definitions() {
    local d
    for d in "$1"/*/; do
        [[ -f "$d/config" ]] || continue
        basename "$d"
    done
}

# ci_definition_alias DIR NAME KEY: canonical definition name for NAME, resolving
# the space-separated aliases declared as KEY in each DIR/<name>/config. Unknown
# names pass through.
ci_definition_alias() {
    local dir="$1" name="$2" key="$3" d a
    [[ -f "$dir/$name/config" ]] && { printf '%s' "$name"; return 0; }
    for d in "$dir"/*/; do
        [[ -f "$d/config" ]] || continue
        a=$(ci_agent_config "$dir" "$(basename "$d")" "$key") || a=""
        case " $a " in
            *" $name "*) basename "$d"; return 0 ;;
        esac
    done
    printf '%s' "$name"
}

# ci_toolchain_alias DIR NAME: canonical toolchain name for NAME, resolving the
# aliases declared in each toolchains/<name>/config. Unknown names pass through.
# uv is Python's package manager here, so its definition aliases it to python.
ci_toolchain_alias() { ci_definition_alias "$1" "$2" TOOLCHAIN_ALIASES; }

# ci_agent_alias DIR NAME: canonical agent name for NAME, resolving the aliases
# declared in each agents/<name>/config, as agy for antigravity-cli. Unknown names
# pass through.
ci_agent_alias() { ci_definition_alias "$1" "$2" AGENT_ALIASES; }

# ci_has LIST ITEM: true if the space-separated LIST contains ITEM
ci_has() {
    case " $1 " in *" $2 "*) return 0 ;; *) return 1 ;; esac
}

# ci_join COMMA LIST: turn a space-separated list into a comma-separated one
ci_join() {
    printf '%s' "$2" | tr ' ' "${1:- }"
}

# ci_path_component NAME: a host directory's NAME as one component of a container
# mount path. Only ':' is replaced (by '-'), because docker's and the Apple container
# CLI's -v syntax reads a ':' on either side as a separator.
ci_path_component() {
    printf '%s' "${1//:/-}"
}

# ci_work_mount_path WORKDIR: the container path the host work directory (absolute)
# is mounted at, /work/<parent>/<name>, so directory names keep working for agents'
# per-directory memory instead of every project living at a fixed /work. WORKDIR
# whose parent is / has no parent name to keep, so it is mounted at /work/<name>;
# /, which has no name either, is mounted at /work itself. Spec 18.
ci_work_mount_path() {
    local workdir="$1" parent name
    workdir=${workdir%/}
    if [[ -z "$workdir" || "$workdir" == "/" ]]; then
        printf '%s' "/work"
        return 0
    fi
    name=$(ci_path_component "$(basename "$workdir")")
    parent=$(dirname "$workdir")
    if [[ "$parent" == "/" ]]; then
        printf '/work/%s' "$name"
    else
        printf '/work/%s/%s' "$(ci_path_component "$(basename "$parent")")" "$name"
    fi
}

ci_resolve_toolchain() {
    local raw="$1" dir="$2" out="" t resolved
    local -a requested=()
    [[ -n "$raw" ]] && IFS=',' read -r -a requested <<< "$raw"
    for t in ${requested[@]+"${requested[@]}"}; do
        [[ -n "$t" ]] || continue
        resolved=$(ci_toolchain_alias "$dir" "$t")
        if [[ -f "$dir/$resolved/config" ]]; then
            out=$(ci_comma_list_add "$out" "$resolved")
        else
            echo "Warning: Unknown toolchain '$t'. Known: $(ci_list_definitions "$dir" | tr '\n' ' ')" >&2
            return 1
        fi
    done
    printf '%s' "$out"
}

# ci_known_toolchain LIST DIR: the comma-separated LIST, read from an image label, as
# a space-separated canonical list of the toolchains this checkout knows (in DIR). Unlike
# ci_resolve_toolchain, unknown names are dropped, not errors: the image may have been
# built by another version or branch of code-it.
ci_known_toolchain() {
    local dir="$2" out="" t
    local -a requested=()
    [[ -n "$1" ]] && IFS=',' read -r -a requested <<< "$1"
    for t in ${requested[@]+"${requested[@]}"}; do
        [[ -n "$t" ]] || continue
        t=$(ci_toolchain_alias "$dir" "$t")
        [[ -f "$dir/$t/config" ]] && out=$(ci_comma_list_add "$out" "$t")
    done
    printf '%s' "$out"
}

ci_resolve_package_caches() {
    local raw="$1" toolchain="$2" tc_dir="$3" pc_dir="$4" out="" p implied t
    local -a requested
    if [[ -n "$raw" ]]; then
        IFS=',' read -r -a requested <<< "$raw"
    else
        requested=()
        for t in $toolchain; do
            implied=$(ci_agent_config "$tc_dir" "$t" TOOLCHAIN_PACKAGE_CACHE) || implied=""
            [[ -n "$implied" ]] && requested+=("$implied")
        done
    fi
    for p in ${requested[@]+"${requested[@]}"}; do
        [[ -n "$p" ]] || continue
        if [[ -f "$pc_dir/$p/config" ]]; then
            out=$(ci_comma_list_add "$out" "$p")
        else
            echo "Warning: Unknown package repo '$p'. Known: $(ci_list_definitions "$pc_dir" | tr '\n' ' ')" >&2
            return 1
        fi
    done
    printf '%s' "$out"
}

# ci_default_image_name TOOLCHAINS: e.g. code-it-alpine-dotnet or code-it-alpine-node-bun.
# With no toolchains, the plain code-it-alpine (no trailing separator).
ci_default_image_name() {
    local slug
    slug=$(ci_join - "$1")
    if [[ -n "$slug" ]]; then printf 'code-it-alpine-%s' "$slug"; else printf 'code-it-alpine'; fi
}

# ci_image_ref IMAGE: IMAGE with :latest appended only when it has no tag already
# (ignoring a port ':' before the last '/').
ci_image_ref() {
    local last="${1##*/}"
    if [[ "$last" == *:* ]]; then printf '%s' "$1"; else printf '%s:latest' "$1"; fi
}

# ci_toolchain_include IMAGE_CHAINS_COMMA REQUESTED_SPACE: true if every requested
# toolchain is present in the image's comma-separated chain list.
ci_toolchain_include() {
    local image_chains="${1//,/ }" req
    for req in $2; do
        ci_has "$image_chains" "$req" || return 1
    done
    return 0
}

# ci_image_label RUNTIME IMAGE LABEL: echo IMAGE's LABEL, or the runtime's own (error)
# output, or nothing. wslc's image inspect has no Go templates, only JSON
# ([{"Config":{"Labels":{...}}}]); code-it's label values never contain a '"', so the
# value is read from the JSON with sed rather than needing jq.
ci_image_label() {
    local runtime="$1" image="$2" label="$3" key
    case "$runtime" in
        docker|container)
            "$runtime" image inspect --format "{{ index .Config.Labels \"$label\" }}" "$image" 2>/dev/null || true ;;
        wslc)
            key="${label//./\\.}"
            wslc image inspect "$image" 2>/dev/null \
                | sed -nE "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"([^\"]*)\".*/\\1/p" | head -n 1 || true ;;
    esac
}

# ci_image_toolchain RUNTIME IMAGE: echo the comma-separated toolchains recorded on
# IMAGE (its code-it.toolchains label, or the code-it-alpine-<chains> name), or
# nothing if it cannot be told.
ci_image_toolchain() {
    local runtime="$1" image="$2" chains=""
    chains=$(ci_image_label "$runtime" "$image" code-it.toolchains)
    # A runtime that does not know the format prints its own error text to stdout; keep
    # only a plausible comma-separated toolchain list.
    case "$chains" in
        *[!a-z0-9+,-]*|"") chains="" ;;
    esac
    if [[ -z "$chains" && "$image" == code-it-alpine-* ]]; then
        chains="${image#code-it-alpine-}"
        chains="${chains%%:*}"
        chains="${chains//-/,}"
    fi
    printf '%s' "$chains"
}

# ci_image_agents RUNTIME IMAGE AGENTS_DIR: echo the comma-separated agents recorded on
# IMAGE (its code-it.agents label), or nothing if it cannot be told. Only names of
# known agents count, so an unlabelled image or a runtime's own error text gives nothing.
ci_image_agents() {
    local runtime="$1" image="$2" agents_dir="$3" raw="" a agents=""
    raw=$(ci_image_label "$runtime" "$image" code-it.agents)
    case "$raw" in
        *[!a-z0-9,-]*|"") return 0 ;;
    esac
    for a in ${raw//,/ }; do
        ci_agent_exists "$agents_dir" "$a" || return 0
        agents=$(ci_comma_list_add "$agents" "$a")
    done
    ci_join , "$agents"
}

# ci_image_agent_binary RUNTIME IMAGE AGENT: echo the binary path IMAGE's
# code-it.agent-binaries label (name=binary,...) records for AGENT, or nothing if the
# label does not list AGENT. Returns 1 if the image has no such label (built before it
# existed) or the runtime's own error text came back instead.
ci_image_agent_binary() {
    local runtime="$1" image="$2" agent="$3" raw="" entry
    raw=$(ci_image_label "$runtime" "$image" code-it.agent-binaries)
    [[ "$raw" =~ ^[a-z0-9-]+=/[^,=[:space:]]+(,[a-z0-9-]+=/[^,=[:space:]]+)*$ ]] || return 1
    for entry in ${raw//,/ }; do
        if [[ "${entry%%=*}" == "$agent" ]]; then
            printf '%s' "${entry#*=}"
            return 0
        fi
    done
}

# ci_image_list RUNTIME: existing image "repo:tag" names, most-recently built first.
ci_image_list() {
    local runtime="$1"
    if [[ "$runtime" == "docker" ]]; then
        docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null || true
    elif [[ "$runtime" == "wslc" ]]; then
        ci_wslc_image_list 2>/dev/null || true
    else
        # Apple container's ls is newest first; NAME and TAG are the first two columns.
        # Skip a header row if there is one.
        container image ls 2>/dev/null | awk 'NF >= 2 && tolower($1) != "name" { print $1":"$2 }' || true
    fi
}

# ci_wslc_image_list: wslc's images as "repo:tag" lines, failing if wslc does. Its
# table can shrink columns to fit the console, so read its JSON lines instead, one
# compact {"Repository":"...","Tag":"...",...} object per image.
ci_wslc_image_list() {
    local out
    out=$(wslc image list --format json) || return 1
    printf '%s\n' "$out" | sed -nE 's/.*"Repository"[[:space:]]*:[[:space:]]*"([^"]*)".*"Tag"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1:\2/p'
}

# ci_container_image_list: Apple container's image list, failing if container does.
# When its system service is not running (container reports an XPC connection
# error), start it with container system start, once, and try again.
ci_container_image_list() {
    local out
    if out=$(container image ls 2>/dev/null); then
        printf '%s\n' "$out"
        return 0
    fi
    echo "    The container system service is not running; starting it with: container system start" >&2
    container system start >&2 || return 1
    container image ls
}

# ci_find_superset_image RUNTIME REQUESTED_SPACE: echo the repo name of the
# most-recently built image whose recorded toolchains contain every requested chain,
# or nothing. Only images whose label (or name) can be read are considered.
ci_find_superset_image() {
    local runtime="$1" requested="$2" image image_chains
    while IFS= read -r image; do
        [[ -n "$image" ]] || continue
        [[ "$image" == *:* ]] || image="$image:latest"
        image_chains=$(ci_image_toolchain "$runtime" "$image")
        [[ -n "$image_chains" ]] || continue
        if ci_toolchain_include "$image_chains" "$requested"; then
            printf '%s' "${image%%:*}"
            return 0
        fi
    done < <(ci_image_list "$runtime")
    return 1
}

# ci_image_exists RUNTIME IMAGE: true if the runtime has the image.
ci_image_exists() {
    local runtime="$1" image="$2"
    case "$runtime" in
        docker)    docker image inspect "$image" >/dev/null 2>&1 ;;
        container) container image inspect "$image" >/dev/null 2>&1 ;;
        wslc)      wslc image inspect "$image" >/dev/null 2>&1 ;;
        *)         return 1 ;;
    esac
}

# ci_history_choose_image RUNTIME FILE TOOLCHAINS_DIR: echo the most-recently remembered image that
# still exists and whose toolchains cover >=70% of weighted usage, or nothing.
# Weights run from 1 (oldest remembered) to 15 (most recent). Only the toolchains
# known in TOOLCHAINS_DIR count. Spec 09.
ci_history_choose_image() {
    local runtime="$1" file="$2" tc_dir="$3" l image i j w cov
    [[ -f "$file" ]] || return 1
    local -a lines=() chains=()
    while IFS= read -r l; do
        [[ -n "$l" ]] && lines+=("$l")
    done < "$file"
    local n=${#lines[@]}
    (( n > 0 )) || return 1
    for ((i=0; i<n; i++)); do
        image="${lines[i]#* }"
        chains+=("$(ci_image_toolchain "$runtime" "$image")")
    done
    local total=0
    for ((i=0; i<n; i++)); do
        total=$(( total + 15 - n + 1 + i ))
    done
    (( total > 0 )) || return 1
    # Weight per known chain, in directory order (no associative arrays in macOS's
    # bash 3.2)
    local -a known=($(ci_list_definitions "$tc_dir")) weights=()
    local k
    for ((k=0; k<${#known[@]}; k++)); do weights[k]=0; done
    for ((i=0; i<n; i++)); do
        w=$(( 15 - n + 1 + i ))
        for ((k=0; k<${#known[@]}; k++)); do
            if ci_has "${chains[i]//,/ }" "${known[k]}"; then weights[k]=$(( weights[k] + w )); fi
        done
    done
    # Newest first: the first image whose chains cover >=70% of the weight wins.
    for ((j=n-1; j>=0; j--)); do
        cov=0
        for ((k=0; k<${#known[@]}; k++)); do
            if ci_has "${chains[j]//,/ }" "${known[k]}"; then cov=$(( cov + weights[k] )); fi
        done
        if (( cov * 10 >= total * 7 )); then
            image="${lines[j]#* }"
            if ci_image_exists "$runtime" "$image"; then
                printf '%s' "$image"
                return 0
            fi
        fi
    done
    return 1
}

# ci_history_record FILE IMAGE: append "yyyymmdd IMAGE", keeping the newest 15 lines.
ci_history_record() {
    local file="$1" image="$2"
    [[ -n "$image" ]] || return 0
    mkdir -p "$(dirname "$file")"
    printf '%s %s\n' "$(date +%Y%m%d)" "$image" >> "$file"
    if [[ "$(wc -l < "$file")" -gt 15 ]]; then
        tail -n 15 "$file" > "$file.tmp" && mv "$file.tmp" "$file"
    fi
}

# ci_choose_default_image RUNTIME HISTORY_FILE: echo the repo name of the default
# existing code-it image: the most recently used remembered one that still exists,
# else the most recently built. Nothing if there is no code-it image at all.
ci_choose_default_image() {
    local runtime="$1" file="$2" line image e i seen
    local -a existing=()
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        image="${line%%:*}"
        case "$image" in code-it-*) ;; *) continue ;; esac
        seen=false
        for e in ${existing[@]+"${existing[@]}"}; do
            [[ "$e" == "$image" ]] && { seen=true; break; }
        done
        [[ "$seen" == false ]] && existing+=("$image")
    done < <(ci_image_list "$runtime")
    (( ${#existing[@]} > 0 )) || return 1

    if [[ -f "$file" ]]; then
        local -a hist=()
        while IFS= read -r line; do
            [[ -n "$line" ]] && hist+=("${line#* }")
        done < "$file"
        for ((i=${#hist[@]}-1; i>=0; i--)); do
            image="${hist[i]}"
            for e in "${existing[@]}"; do
                if [[ "$e" == "$image" ]]; then
                    printf '%s' "$image"
                    return 0
                fi
            done
        done
    fi
    printf '%s' "${existing[0]}"
    return 0
}

# ci_run_default_image RUNTIME SAVE_DIR TOOLCHAINS_DIR: echo the repo name of the image
# code-it runs given neither --toolchain nor --image, or nothing if there is none
# yet: that of the saved default toolchain (or the newest image containing it),
# else the remembered image (Spec 09), else the most recent code-it image (Spec 10).
ci_run_default_image() {
    local runtime="$1" save_dir="$2" tc_dir="$3" saved chains image=""
    saved=$(ci_config_value "$save_dir/defaults" default-toolchain) || saved=""
    if [[ -n "$saved" ]]; then
        chains=$(ci_resolve_toolchain "$saved" "$tc_dir" 2>/dev/null) || chains=""
        [[ -n "$chains" ]] || return 0
        image=$(ci_default_image_name "$chains")
        ci_image_exists "$runtime" "$image:latest" \
            || image=$(ci_find_superset_image "$runtime" "$chains") || image=""
        printf '%s' "$image"
        return 0
    fi
    image=$(ci_history_choose_image "$runtime" "$save_dir/image-history" "$tc_dir") || image=""
    [[ -n "$image" ]] || image=$(ci_choose_default_image "$runtime" "$save_dir/image-history") || image=""
    printf '%s' "$image"
}

# ci_config_value FILE KEY: the (unquoted) value of KEY in a KEY=value FILE, or
# return 1. Keys are uppercase (agent configs) or dotted (defaults), one per line;
# CRLF endings and quoted values are tolerated.
ci_config_value() {
    local file="$1" line
    [[ -f "$file" ]] || return 1
    line=$(grep -m1 "^$2=" "$file" 2>/dev/null) || return 1
    [[ -n "$line" ]] || return 1
    line=${line#*=}
    line=${line%$'\r'}
    case "$line" in
        \'*\') line=${line#\'}; line=${line%\'} ;;
        \"*\") line=${line#\"}; line=${line%\"} ;;
    esac
    printf '%s' "$line"
}

# ci_agent_config AGENTS_DIR NAME KEY: the (unquoted) value of KEY in an agent's
# config, or return 1.
ci_agent_config() { ci_config_value "$1/$2/config" "$3"; }

# ci_json_set_path FILE KEY.PATH VALUE: set the dotted KEY.PATH of the JSON object in
# FILE to VALUE (true or false as a JSON boolean, otherwise a string), creating FILE
# and any missing objects on the way, and keeping the rest. Editing an existing FILE
# needs jq or python3; without them, or if FILE is not a JSON object, it warns and
# returns 1.
ci_json_set_path() {
    local file="$1" path="$2" value="$3" json tmp k open="" close=""
    case "$value" in
        true|false) json=$value ;;
        *) value=${value//\\/\\\\}; json="\"${value//\"/\\\"}\"" ;;
    esac
    if [[ ! -s "$file" ]]; then
        mkdir -p "$(dirname "$file")"
        for k in ${path//./ }; do open+="{\"$k\": "; close+="}"; done
        printf '%s%s%s\n' "$open" "$json" "$close" > "$file"
        return 0
    fi
    tmp="$file.code-it-tmp"
    if command -v jq >/dev/null 2>&1; then
        if jq --arg p "$path" --argjson v "$json" 'setpath($p | split("."); $v)' "$file" > "$tmp" 2>/dev/null; then
            mv "$tmp" "$file"; return 0
        fi
    elif command -v python3 >/dev/null 2>&1; then
        if python3 - "$file" "$path" "$json" > "$tmp" 2>/dev/null <<'EOF'
import json, sys
with open(sys.argv[1]) as f:
    obj = json.load(f)
keys, node = sys.argv[2].split("."), obj
for k in keys[:-1]:
    if not isinstance(node.get(k), dict):
        node[k] = {}
    node = node[k]
node[keys[-1]] = json.loads(sys.argv[3])
print(json.dumps(obj, indent=2))
EOF
        then
            mv "$tmp" "$file"; return 0
        fi
    fi
    rm -f "$tmp"
    echo "Warning: Cannot edit $file (it needs jq or python3, and a JSON object)." >&2
    echo "    Set $path to $json in it by hand." >&2
    return 1
}

# ci_agent_set_permissions AGENTS_DIR NAME AGENT_SAVE_DIR [DRY_RUN]: apply the agent's
# AGENT_PERMISSIONS to its configuration under AGENT_SAVE_DIR, so it works free of
# permissions interruption in the container. With DRY_RUN=true, only say what it
# would set. Returns 1 if any setting could not be made.
ci_agent_set_permissions() {
    local spec entry file setting rc=0
    spec=$(ci_agent_config "$1" "$2" AGENT_PERMISSIONS) || return 0
    for entry in $spec; do
        file="$3/${entry%%:*}"; setting=${entry#*:}
        if [[ "${4:-false}" == true ]]; then
            echo "      would set ${setting%%=*} to ${setting#*=} in $file"
        elif ci_json_set_path "$file" "${setting%%=*}" "${setting#*=}"; then
            echo "      set ${setting%%=*} to ${setting#*=} in $file"
        else
            rc=1
        fi
    done
    return $rc
}

# ci_read_run_args FILE: the extra container run arguments in FILE, one per line, as
# devcontainer.json's runArgs: one argument per line, so nothing is word-split and
# values need no quoting. Surrounding whitespace is trimmed; blank lines and lines
# starting with # are skipped. A missing FILE gives nothing.
ci_read_run_args() {
    [[ -f "$1" ]] || return 0
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
        line=${line%$'\r'}
        line=${line#"${line%%[![:space:]]*}"}
        line=${line%"${line##*[![:space:]]}"}
        [[ -z "$line" || "$line" == \#* ]] && continue
        printf '%s\n' "$line"
    done < "$1"
}

# ci_valid_env_spec SPEC: true if SPEC is NAME or NAME=VALUE, NAME being a valid
# environment variable name.
ci_valid_env_spec() { [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*(=.*)?$ ]]; }

# ci_self_pid: this shell's process id, as ci_pid_alive and PowerShell's Get-Process
# see it. Git Bash and Cygwin number their own processes, so use the Windows pid there.
ci_self_pid() {
    if [[ -r /proc/$$/winpid ]]; then cat "/proc/$$/winpid"; else printf '%s' "$$"; fi
}

# ci_pid_alive PID: true if process PID is running
ci_pid_alive() {
    [[ "$1" =~ ^[0-9]+$ ]] || return 1
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*) tasklist //FI "PID eq $1" //NH 2>/dev/null | grep -q " $1 " ;;
        *)                    kill -0 "$1" 2>/dev/null ;;
    esac
}

# ci_claim_slot LOCK_DIR PID TAKE: print the lowest slot number N whose lock,
# LOCK_DIR/N.lock, is absent or stale (its process has exited). With TAKE=true, also
# take it: remove a stale lock and create N.lock holding PID, atomically, so two runs
# starting together never get the same slot. Return 1 if no slot could be had.
ci_claim_slot() {
    local dir="$1" pid="$2" take="$3" n lock held
    [[ "$take" == true ]] && { mkdir -p "$dir" || return 1; }
    for ((n = 1; n < 100; n++)); do
        lock="$dir/$n.lock"
        if [[ -e "$lock" ]]; then
            held=$(head -n 1 "$lock" 2>/dev/null | tr -d '[:space:]')
            # An empty lock is one being written right now: treat it as held
            [[ -z "$held" ]] || ci_pid_alive "$held" && continue
            [[ "$take" == true ]] && rm -f "$lock"
        fi
        if [[ "$take" != true ]]; then printf '%s' "$n"; return 0; fi
        if ( set -o noclobber; printf '%s\n' "$pid" > "$lock" ) 2>/dev/null; then
            printf '%s' "$n"; return 0
        fi
    done
    return 1
}

# ci_agent_exists AGENTS_DIR NAME
ci_agent_exists() { [[ -f "$1/$2/config" ]]; }

# ci_list_agents AGENTS_DIR: print one agent name per line
ci_list_agents() {
    local d
    for d in "$1"/*/; do
        [[ -f "$d/config" ]] || continue
        basename "$d"
    done
}

# ci_print_agents AGENTS_DIR: the available agents, one per line, with their short
# flags and aliases: --list-agents and the unknown-agent error print the same list
# (Spec 18)
ci_print_agents() {
    local name short aliases line
    while IFS= read -r name; do
        short=$(ci_agent_config "$1" "$name" AGENT_SHORT) || short=""
        aliases=$(ci_agent_config "$1" "$name" AGENT_ALIASES) || aliases=""
        line=$(printf '  %-16s' "$name")
        [[ -n "$short" ]] && line="$line -$short"
        [[ -n "$aliases" ]] && line="$line (aliases: ${aliases// /, })"
        printf '%s\n' "${line%"${line##*[! ]}"}"
    done < <(ci_list_agents "$1")
}

# ci_resolve_agents RAW AGENTS_DIR: canonical space-separated agent list, or return 1.
# An empty RAW means the default agents.
ci_resolve_agents() {
    local raw="$1" agents_dir="$2" out="" a
    local -a requested
    if [[ -n "$raw" ]]; then
        IFS=',' read -r -a requested <<< "$raw"
    else
        read -r -a requested <<< "$CI_DEFAULT_AGENTS"
    fi
    for a in ${requested[@]+"${requested[@]}"}; do
        a=$(ci_agent_alias "$agents_dir" "$a")
        if [[ -z "$a" ]]; then
            continue
        elif ci_agent_exists "$agents_dir" "$a"; then
            out=$(ci_comma_list_add "$out" "$a")
        else
            echo "Warning: Unknown agent '$a'. Known agents: $(ci_list_agents "$agents_dir" | tr '\n' ' ')" >&2
            return 1
        fi
    done
    printf '%s' "$out"
}

# ci_agent_state_mkdir_paths AGENTS_DIR AGENTS: print, space-separated, the home
# paths (relative to ~) that the selected agents' state needs to exist, so the
# launcher's bind mounts get an agent1-owned parent inside the image. A state dir
# is used as is; for a state file, its parent directory is used instead.
ci_agent_state_mkdir_paths() {
    local agents_dir="$1" agents="$2" out="" a key state p
    local -a paths
    for a in $agents; do
        for key in AGENT_STATE_DIRS AGENT_STATE_FILES; do
            state=$(ci_agent_config "$agents_dir" "$a" "$key") || state=""
            IFS=':' read -r -a paths <<< "$state"
            for p in ${paths[@]+"${paths[@]}"}; do
                [[ -n "$p" ]] || continue
                if [[ "$key" == AGENT_STATE_FILES ]]; then
                    # A file in the home's root needs no directory created for it.
                    [[ "$p" == */* ]] || continue
                    p="${p%/*}"
                fi
                ci_has "$out" "$p" || out="${out:+$out }$p"
            done
        done
    done
    printf '%s' "$out"
}

# ci_strip_dockerfile_comments: read a Dockerfile on stdin, write it on stdout with
# Dockerfile-level comment and blank lines removed. Heredoc bodies (RUN cat <<'EOF'
# ... EOF) are preserved verbatim. Apple's container builder sends the Dockerfile in
# a gRPC header and fails above ~16 KB (apple/container#735), so a buildable
# Dockerfile is kept small.
ci_strip_dockerfile_comments() {
    local line heredoc=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ -n "$heredoc" ]]; then
            printf '%s\n' "$line"
            [[ "$line" == "$heredoc" ]] && heredoc=""
            continue
        fi
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ "$line" =~ ^[[:space:]]*$ ]] && continue
        if [[ "$line" =~ \<\<-?([A-Za-z_][A-Za-z0-9_]*) ]]; then
            heredoc="${BASH_REMATCH[1]}"
        elif [[ "$line" =~ \<\<-?[\"\']([A-Za-z_][A-Za-z0-9_]*)[\"\'] ]]; then
            heredoc="${BASH_REMATCH[1]}"
        fi
        printf '%s\n' "$line"
    done
}

# ci_toolchain_commands DIR NAME: the host commands that reveal NAME is installed,
# one per line, from the toolchain's config (TOOLCHAIN_DETECT, colon-separated).
ci_toolchain_commands() {
    local cmds
    cmds=$(ci_agent_config "$1" "$2" TOOLCHAIN_DETECT) || cmds=""
    [[ -n "$cmds" ]] || return 0
    printf '%s\n' "$cmds" | tr ':' '\n'
}

# ci_toolchain_detected DIR NAME: true if any of the toolchain's host commands works.
ci_toolchain_detected() {
    local cmd
    while IFS= read -r cmd; do
        [[ -n "$cmd" ]] || continue
        # shellcheck disable=SC2086
        if $cmd >/dev/null 2>&1; then
            return 0
        fi
    done < <(ci_toolchain_commands "$1" "$2")
    return 1
}

# ci_agent_detected AGENTS_DIR NAME: true if the agent's host command is on PATH, or
# any of its host state paths (HOME/<state path>) exists.
ci_agent_detected() {
    local agents_dir="$1" name="$2" cmd p
    cmd=$(ci_agent_config "$agents_dir" "$name" AGENT_COMMAND)
    if [[ -n "$cmd" ]] && command -v "$cmd" >/dev/null 2>&1; then
        return 0
    fi
    local dirs files
    dirs=$(ci_agent_config "$agents_dir" "$name" AGENT_STATE_DIRS)
    files=$(ci_agent_config "$agents_dir" "$name" AGENT_STATE_FILES)
    local IFS=':'
    for p in $dirs $files; do
        [[ -n "$p" && -e "$HOME/$p" ]] && return 0
    done
    return 1
}

# ci_add_via_code_it NAME BRANCH REPO CODE_IT DRY_RUN PROMPT [CODE_IT_ARGS...]: the
# plumbing shared by code-it-add-agent, code-it-add-toolchain and code-it-doctor.
# With DRY_RUN=true it prints the prompt and command and returns 0. Otherwise it
# refuses a dirty repo or an existing branch, creates BRANCH, runs CODE_IT headless
# with PROMPT (and any extra CODE_IT_ARGS), prints the branch and a diff summary,
# and returns code-it's exit code. If code-it fails having changed nothing, BRANCH
# is deleted and the starting branch checked out again, so a retry can run.
ci_add_via_code_it() {
    local name="$1" branch="$2" repo="$3" code_it="$4" dry_run="$5" prompt="$6"
    shift 6
    local extra_args=("$@")
    local cmd=("$code_it" --headless --work-dir "$repo" ${extra_args[@]+"${extra_args[@]}"} --prompt "$prompt")

    if [[ "$dry_run" == true ]]; then
        echo "Prompt:"
        printf '%s\n' "$prompt"
        echo
        echo "Command:"
        printf '%q ' "${cmd[@]}"
        printf '\n'
        return 0
    fi

    if ! command -v git &>/dev/null; then
        echo "Warning: Git command not found. Creating a branch requires Git on the host." >&2
        return 1
    fi

    # Refuse a dirty tree, so checking out a new branch cannot lose work.
    if [[ -n "$(git -C "$repo" status --porcelain)" ]]; then
        echo "Warning: '$repo' has uncommitted changes. Commit or stash them first." >&2
        return 1
    fi
    if git -C "$repo" rev-parse --verify --quiet "$branch" >/dev/null; then
        echo "Warning: branch '$branch' already exists in '$repo'." >&2
        echo "Delete it with: git -C '$repo' branch -D '$branch', or choose another with --branch." >&2
        return 1
    fi

    local base_rev start_ref rc=0
    base_rev=$(git -C "$repo" rev-parse HEAD)
    # The branch to return to if the run makes no changes, or the commit if detached
    start_ref=$(git -C "$repo" symbolic-ref --quiet --short HEAD) || start_ref="$base_rev"
    echo "    Creating branch $branch in $repo"
    git -C "$repo" checkout -b "$branch" || return 1

    echo "    Running: $code_it --headless --work-dir $repo${extra_args:+ ${extra_args[*]}}"
    echo "    (Running headless; output will appear once the agent finishes...)"
    "${cmd[@]}" || rc=$?

    echo
    echo "    Branch: $branch"
    echo "    Changes:"
    git -C "$repo" log --oneline "$base_rev..HEAD" 2>/dev/null | sed 's/^/      /' || true
    git -C "$repo" diff --stat "$base_rev..HEAD" 2>/dev/null | sed 's/^/      /' || true

    if [[ "$rc" != "0" ]]; then
        echo "Warning: code-it exited $rc (the agent may have refused, or failed)." >&2
        # A run that failed without committing or changing anything (a refusal, or a
        # runtime that was not running) leaves an empty branch that would block a
        # retry, so remove it and go back to where we started.
        if [[ "$(git -C "$repo" rev-parse HEAD)" == "$base_rev" && -z "$(git -C "$repo" status --porcelain)" ]] \
            && git -C "$repo" checkout -q "$start_ref" \
            && git -C "$repo" branch -q -D "$branch"; then
            echo "    No changes were made, so branch $branch was removed and $start_ref checked out again."
        fi
    fi
    return "$rc"
}

# ci_normalise_locale RAW: a POSIX locale name for the container, always UTF-8, from
# a POSIX (en_GB.UTF-8, sr_RS@latin), Windows (en-GB, sr-Latn-RS, zh-Hans-CN) or macOS
# (en_GB@rg=gbzzzz, zh-Hans_CN) spelling. C and POSIX become C.UTF-8. Return 1 if RAW
# does not start with a 2- or 3-letter language code. A script subtag is dropped,
# except Latn, which becomes the @latin modifier; numeric regions (es-419) are dropped.
ci_normalise_locale() {
    local raw="$1" modifier="" lang="" region="" part
    raw=${raw%$'\r'}
    case "$raw" in
        C|POSIX|C.*|POSIX.*) printf '%s' "$CI_FALLBACK_LOCALE"; return 0 ;;
    esac
    if [[ "$raw" == *@* ]]; then
        modifier=${raw#*@}
        raw=${raw%%@*}
        # macOS's @rg=... and @currency=... keywords, and @euro, mean nothing to a UTF-8 locale
        [[ "$modifier" =~ ^[A-Za-z]+$ && "$modifier" != euro ]] || modifier=""
    fi
    raw=${raw%%.*}
    local -a parts
    IFS='-_' read -r -a parts <<< "$raw"
    lang=${parts[0]:-}
    [[ "$lang" =~ ^[A-Za-z]{2,3}$ ]] || return 1
    lang=$(printf '%s' "$lang" | tr '[:upper:]' '[:lower:]')
    for part in "${parts[@]:1}"; do
        if [[ "$part" =~ ^[A-Za-z]{4}$ ]]; then
            [[ "$part" =~ ^[Ll][Aa][Tt][Nn]$ && -z "$modifier" ]] && modifier="latin"
        elif [[ -z "$region" && "$part" =~ ^[A-Za-z]{2}$ ]]; then
            region=$(printf '%s' "$part" | tr '[:lower:]' '[:upper:]')
        fi
    done
    printf '%s%s.UTF-8%s' "$lang" "${region:+_$region}" "${modifier:+@$modifier}"
}

# ci_windows_locale: the Windows user's locale name (e.g. en-GB) from the registry, or
# nothing. Works from Git Bash, MSYS2, Cygwin and WSL, wherever reg.exe is on the PATH.
# MSYS would otherwise rewrite the /v switch as a path.
ci_windows_locale() {
    command -v reg.exe >/dev/null 2>&1 || return 0
    MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' \
        reg.exe query 'HKCU\Control Panel\International' /v LocaleName 2>/dev/null \
        | tr -d '\r' | awk '$1 == "LocaleName" { print $NF; exit }'
}

# ci_host_locale: the host's locale, as the host spells it, or nothing. LC_ALL, then
# LANG, unless they are just C or POSIX, which say nothing about the user; then the
# OS's own setting: macOS's AppleLocale, or the Windows user locale (from Windows
# bashes and from WSL, whose distro LANG is often only C.UTF-8).
ci_host_locale() {
    local v
    for v in "${LC_ALL:-}" "${LANG:-}"; do
        case "$v" in ""|C|POSIX|C.*|POSIX.*) ;; *) printf '%s' "$v"; return 0 ;; esac
    done
    case "$(uname -s)" in
        Darwin)
            defaults read -g AppleLocale 2>/dev/null || true
            ;;
        MINGW*|MSYS*|CYGWIN*)
            ci_windows_locale
            ;;
        Linux)
            case "$(uname -r)" in *[Mm]icrosoft*) ci_windows_locale ;; esac
            ;;
    esac
}

# ci_host_is_windows: true on Windows, from Git Bash, MSYS2, Cygwin or WSL.
ci_host_is_windows() {
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*) return 0 ;;
        Linux) case "$(uname -r)" in *[Mm]icrosoft*) return 0 ;; esac ;;
    esac
    return 1
}

# ci_resolve_locale RAW: the container locale for --locale RAW. Empty or like-host
# means the host's locale, falling back to C.UTF-8 if it cannot be told or read.
# Anything else must be a locale name; an unreadable one warns and returns 1.
ci_resolve_locale() {
    local raw="$1" host
    if [[ -z "$raw" || "$raw" == "$CI_LOCALE_LIKE_HOST" ]]; then
        host=$(ci_host_locale)
        ci_normalise_locale "$host" 2>/dev/null || printf '%s' "$CI_FALLBACK_LOCALE"
        return 0
    fi
    if ! ci_normalise_locale "$raw"; then
        echo "Warning: Unknown locale '$raw'. Use a name like en_GB.UTF-8 or en-GB, C.UTF-8, or $CI_LOCALE_LIKE_HOST." >&2
        return 1
    fi
}

# ci_platform_runtimes: the runtimes this platform can have, installed or not, in the
# order docker, container, wslc. Apple's container only on macOS: WSL installs its
# own container CLI on Windows as both wslc.exe and container.exe, and that is wslc,
# not Apple's. wslc on Windows, and wherever it is found.
ci_platform_runtimes() {
    local list="docker"
    case "$(uname -s)" in
        Darwin)               list+=" container" ;;
        MINGW*|MSYS*|CYGWIN*) list+=" wslc" ;;
        *)                    command -v wslc &>/dev/null && list+=" wslc" ;;
    esac
    printf '%s' "$list"
}

# ci_runtime_unavailable NAME: echo why runtime NAME cannot run on this platform, or
# return 1 if it can. Only Apple's container is tied to one platform.
ci_runtime_unavailable() {
    [[ "$1" == container ]] || return 1
    case "$(uname -s)" in
        Darwin) return 1 ;;
        MINGW*|MSYS*|CYGWIN*)
            printf '%s' "'container' is Apple's container CLI, which runs only on macOS. On Windows, container.exe is another name for WSL's container CLI: use wslc." ;;
        *)  printf '%s' "'container' is Apple's container CLI, which runs only on macOS." ;;
    esac
}

# ci_runtimes_found: the platform's runtimes that are on the PATH, space-separated.
ci_runtimes_found() {
    local r found=""
    for r in $(ci_platform_runtimes); do
        command -v "$r" &>/dev/null && found=$(ci_comma_list_add "$found" "$r")
    done
    printf '%s' "$found"
}

# ci_platform_runtime: the platform's own runtime, installed or not: Apple's
# container on macOS, wslc on Windows (Git Bash, MSYS2, Cygwin), docker elsewhere,
# WSL's Linux among them.
ci_platform_runtime() {
    case "$(uname -s)" in
        Darwin)               printf 'container' ;;
        MINGW*|MSYS*|CYGWIN*) printf 'wslc' ;;
        *)                    printf 'docker' ;;
    esac
}

# ci_preferred_runtime: the platform's own runtime if it is installed, else the one
# ci_detect_runtime would pick, else nothing. First-run's suggested default.
ci_preferred_runtime() {
    local own found
    own=$(ci_platform_runtime)
    found=$(ci_runtimes_found)
    if ci_has "$found" "$own"; then
        printf '%s' "$own"
    elif [[ -n "$found" ]]; then
        ci_detect_runtime "" 2>/dev/null || true
    fi
}

# ci_ask_runtime CURRENT: list the platform's runtimes, those found marked *, and read a choice
# by number or name from stdin. A blank answer takes CURRENT. Sets CI_CHOSEN_RUNTIME
# to the choice, or to nothing for `none` or when CURRENT is empty and the answer
# blank; returns 1, with a warning, for an answer that names no runtime.
CI_CHOSEN_RUNTIME=""
ci_ask_runtime() {
    local current="$1" found runtimes r i=0 mark answer reason
    found=$(ci_runtimes_found)
    runtimes=$(ci_platform_runtimes)
    CI_CHOSEN_RUNTIME=""
    echo "Container runtime (* = found on this machine):"
    for r in $runtimes; do
        i=$((i+1))
        mark=" "
        ci_has "$found" "$r" && mark="*"
        case "$r" in
            docker)    printf '  %d) %s %-10s %s\n' "$i" "$mark" "$r" "Docker" ;;
            container) printf '  %d) %s %-10s %s\n' "$i" "$mark" "$r" "Apple containers (macOS)" ;;
            wslc)      printf '  %d) %s %-10s %s\n' "$i" "$mark" "$r" "WSL's own container CLI (also installed as container.exe)" ;;
        esac
    done
    printf 'Runtime, by number or name [%s]: ' "${current:-none}"
    read -r answer || answer=""
    answer="${answer// /}"
    case "$answer" in
        "")   CI_CHOSEN_RUNTIME="$current"; return 0 ;;
        none) return 0 ;;
    esac
    if reason=$(ci_runtime_unavailable "$answer"); then
        echo "Warning: $reason" >&2
        return 1
    fi
    i=0
    for r in $runtimes; do
        i=$((i+1))
        if [[ "$answer" == "$i" || "$answer" == "$r" ]]; then
            CI_CHOSEN_RUNTIME="$r"
            ci_has "$found" "$r" || echo "Warning: '$r' is not found on this machine yet; install it before running code-it." >&2
            return 0
        fi
    done
    echo "Warning: Unknown runtime '$answer'. Valid values here are: $runtimes." >&2
    return 1
}

# ci_detect_runtime REQUESTED: echo the runtime to use, warning and returning 1 if
# none is found. On macOS prefer the Apple container CLI, then docker. Elsewhere
# prefer docker, then WSL's own container CLI (wslc, Windows only); never `container`,
# which off macOS is not Apple's (on Windows it is wslc again).
ci_detect_runtime() {
    local runtime="$1" platform reason
    platform=$(uname -s)
    case "$runtime" in
        "")
            if [[ "$platform" == "Darwin" ]] && command -v container &>/dev/null; then
                runtime="container"
            elif command -v docker &>/dev/null; then
                runtime="docker"
            elif command -v wslc &>/dev/null; then
                runtime="wslc"
            else
                echo "Warning: No container runtime found." >&2
                case "$platform" in
                    Darwin)
                        echo "On macOS, the best options are:" >&2
                        echo "  - Apple container CLI (native, lightweight):" >&2
                        echo "      https://github.com/apple/container/blob/main/docs/tutorials/start-here.md" >&2
                        echo "  - Docker Desktop: https://docs.docker.com/desktop/setup/install/mac-install/" >&2
                        ;;
                    Linux)
                        echo "On Linux, the best option is Docker Engine:" >&2
                        echo "      https://docs.docker.com/engine/install/" >&2
                        echo "  e.g. Debian/Ubuntu: sudo apt-get install docker.io" >&2
                        echo "       Alpine:        doas apk add docker" >&2
                        echo "       Fedora:        sudo dnf install docker" >&2
                        ;;
                    MINGW*|MSYS*|CYGWIN*)
                        echo "On Windows, the best options are:" >&2
                        echo "  - Docker Desktop with WSL2:" >&2
                        echo "      https://docs.docker.com/desktop/setup/install/windows-install/" >&2
                        echo "  - WSL's own container CLI, wslc (WSL 2.9.3 or later: wsl --update):" >&2
                        echo "      https://learn.microsoft.com/windows/wsl/tutorials/wsl-containers" >&2
                        ;;
                    *)
                        echo "On $platform, try Docker: https://docs.docker.com/engine/install/" >&2
                        ;;
                esac
                return 1
            fi
            ;;
        docker|container|wslc)
            if reason=$(ci_runtime_unavailable "$runtime"); then
                echo "Warning: $reason" >&2
                return 1
            fi
            if ! command -v "$runtime" &>/dev/null; then
                echo "Warning: Requested runtime '$runtime' not found. Please install it and ensure it is in your PATH." >&2
                return 1
            fi
            ;;
        *)
            echo "Warning: Unknown runtime '$runtime'. Valid values are 'docker', 'container' or 'wslc'." >&2
            return 1
            ;;
    esac
    printf '%s' "$runtime"
}

# ci_make_build_context RUNTIME [PREFIX]: create and print the physical path of a
# temporary build-context directory.
# Apple's container builder before 1.7.1 (apple/container#2253) runs Foundation's
# URL.standardizedFileURL on the context root, which strips /private back off
# /private/var and /private/tmp; Globber then drops every file inside a COPY'd
# directory even when the path was resolved with pwd -P. Stage outside /private
# under ~/Library/Caches/code-it when building with Apple's container, and still
# resolve any symlinks on the path with pwd -P.
ci_make_build_context() {
    local runtime="$1" prefix="${2:-code-it-build}" base dir
    if [[ "$runtime" == container && -n "${HOME:-}" ]]; then
        base="$HOME/Library/Caches/code-it"
        mkdir -p "$base"
    else
        base="${TMPDIR:-/tmp}"
        base="${base%/}"
    fi
    dir=$(mktemp -d "$base/$prefix.XXXXXX")
    (cd "$dir" && pwd -P)
}
