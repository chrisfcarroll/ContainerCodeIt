# Bash completion for code-it-add-toolchain.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it-add-toolchain.bash

_code_it_add_toolchain_opts='--url --agent -a --runtime -r --save-dir -s --image -i --repo --code-it --branch --dry-run -d --help -h'

_code_it_add_toolchain() {
    local cur prev
    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    case "$prev" in
        --repo|--code-it)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --url|--branch)
            return ;;   # free text
    esac

    COMPREPLY=( $(compgen -W "$_code_it_add_toolchain_opts" -- "$cur") )
}

complete -F _code_it_add_toolchain code-it-add-toolchain.sh
