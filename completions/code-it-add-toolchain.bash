# Bash completion for code-it-add-toolchain.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it-add-toolchain.bash

_code_it_add_toolchain_root=$(cd "${BASH_SOURCE[0]%/*}/.." 2>/dev/null && pwd)
_code_it_add_toolchain_opts='--url --agent -a --runtime -r --save-dir -s --image -i --repo --code-it --branch --dry-run -d --help -h'

_code_it_add_toolchain() {
    local cur prev
    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    case "$prev" in
        --repo|--save-dir|-s)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --code-it)
            COMPREPLY=( $(compgen -f -- "$cur") ); return ;;
        --runtime|-r)
            COMPREPLY=( $(compgen -W "docker container wslc" -- "$cur") ); return ;;
        --agent|-a)
            COMPREPLY=( $(compgen -W "$(ls "$_code_it_add_toolchain_root/agents" 2>/dev/null)" -- "$cur") ); return ;;
        --url|--branch|--image|-i)
            return ;;   # free text
    esac

    COMPREPLY=( $(compgen -W "$_code_it_add_toolchain_opts" -- "$cur") )
}

complete -F _code_it_add_toolchain code-it-add-toolchain.sh
