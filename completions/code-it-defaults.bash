# Bash completion for code-it-defaults.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it-defaults.bash

_code_it_defaults_root=$(cd "${BASH_SOURCE[0]%/*}/.." 2>/dev/null && pwd)
_code_it_defaults_opts='--agent -a --model --toolchain -t --trust-work-dir --runtime -r --show --refresh-models
    --save-dir -s --dry-run -d --help -h'

_code_it_defaults_defs() {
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

_code_it_defaults() {
    local cur prev
    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    case "$prev" in
        --save-dir|-s)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --agent|-a)
            COMPREPLY=( $(compgen -W "$(_code_it_defaults_defs "$_code_it_defaults_root/agents" AGENT_ALIASES) none" -- "$cur") ); return ;;
        --model)
            COMPREPLY=( $(compgen -W "$(_code_it_defaults_defs "$_code_it_defaults_root/agents" AGENT_ALIASES | sed 's/$/=/')" -- "$cur") ); return ;;
        --toolchain|-t)
            COMPREPLY=( $(compgen -W "$(_code_it_defaults_defs "$_code_it_defaults_root/toolchains" TOOLCHAIN_ALIASES) none" -- "$cur") ); return ;;
        --trust-work-dir)
            COMPREPLY=( $(compgen -W "yes no" -- "$cur") ); return ;;
        --runtime|-r)
            COMPREPLY=( $(compgen -W "docker container wslc none" -- "$cur") ); return ;;
    esac

    COMPREPLY=( $(compgen -W "$_code_it_defaults_opts" -- "$cur") )
}

complete -F _code_it_defaults code-it-defaults.sh
