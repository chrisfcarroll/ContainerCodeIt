# Bash completion for code-it-first-run.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it-first-run.bash

_code_it_first_run_root=$(cd "${BASH_SOURCE[0]%/*}/.." 2>/dev/null && pwd)
_code_it_first_run_opts='--save-dir -s --work-dir -w --toolchain -t --agent --agents -a
    --image -i --dockerfile-dir --runtime -r --code-it-build --yes -y --dry-run -d --help -h'

_code_it_first_run_defs() {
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

_code_it_first_run() {
    local cur prev
    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    case "$prev" in
        --save-dir|-s|--work-dir|-w|--dockerfile-dir)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --code-it-build)
            COMPREPLY=( $(compgen -f -- "$cur") ); return ;;
        --runtime|-r)
            COMPREPLY=( $(compgen -W "docker container wslc" -- "$cur") ); return ;;
        --toolchain|-t)
            COMPREPLY=( $(compgen -W "$(_code_it_first_run_defs "$_code_it_first_run_root/toolchains" TOOLCHAIN_ALIASES)" -- "$cur") ); return ;;
        --agent|--agents|-a)
            COMPREPLY=( $(compgen -W "$(_code_it_first_run_defs "$_code_it_first_run_root/agents" AGENT_ALIASES)" -- "$cur") ); return ;;
    esac

    COMPREPLY=( $(compgen -W "$_code_it_first_run_opts" -- "$cur") )
}

complete -F _code_it_first_run code-it-first-run.sh
