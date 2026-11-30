# Bash completion for code-it-build.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it-build.bash

_code_it_build_root=$(cd "${BASH_SOURCE[0]%/*}/.." 2>/dev/null && pwd)
_code_it_build_opts='--toolchain -t --stack --package-caches --agent --agents -a --list-agents --list-toolchains --list-package-caches
    --rebuild --locale -l --image -i --dockerfile-dir --runtime -r --save-dir -s --dry-run -d
    --yes -y --interactive --help -h'

_code_it_build_defs() {
    local dir="$1" key="${2:-}" d line
    for d in "$dir"/*/; do
        [[ -f "$d/config" ]] || continue
        basename "$d"
        if [[ -n "$key" ]]; then
            line=$(grep -m1 "^$key=" "$d/config" 2>/dev/null || true)
            line=${line#*=}; line=${line%$'\r'}; line=${line#\'}; line=${line%\'}; line=${line#\"}; line=${line%\"}
            [[ -n "$line" ]] && printf '%s\n' $line
        fi
    done
}

_code_it_build_images() {
    if [[ "$(uname -s)" == Darwin ]] && command -v container >/dev/null 2>&1; then
        container image ls 2>/dev/null | awk 'NF >= 2 && tolower($1) != "name" { print $1 }'
    elif command -v docker >/dev/null 2>&1; then
        docker images --format '{{.Repository}}' 2>/dev/null
    elif command -v wslc >/dev/null 2>&1; then
        wslc image list --format json 2>/dev/null | sed -nE 's/.*"Repository"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p'
    fi
}

_code_it_build() {
    local cur prev
    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    case "$prev" in
        --dockerfile-dir|--save-dir|-s)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --runtime|-r)
            COMPREPLY=( $(compgen -W "docker container wslc" -- "$cur") ); return ;;
        --image|-i)
            COMPREPLY=( $(compgen -W "$(_code_it_build_images)" -- "$cur") ); return ;;
        --toolchain|-t|--stack)
            COMPREPLY=( $(compgen -W "$(_code_it_build_defs "$_code_it_build_root/toolchains" TOOLCHAIN_ALIASES)" -- "$cur") ); return ;;
        --package-caches)
            COMPREPLY=( $(compgen -W "$(_code_it_build_defs "$_code_it_build_root/package-caches")" -- "$cur") ); return ;;
        --locale|-l)
            COMPREPLY=( $(compgen -W "like-host C.UTF-8" -- "$cur") ); return ;;
        --agent|--agents|-a)
            COMPREPLY=( $(compgen -W "$(_code_it_build_defs "$_code_it_build_root/agents" AGENT_ALIASES)" -- "$cur") ); return ;;
    esac

    COMPREPLY=( $(compgen -W "$_code_it_build_opts" -- "$cur") )
}

complete -F _code_it_build code-it-build.sh
