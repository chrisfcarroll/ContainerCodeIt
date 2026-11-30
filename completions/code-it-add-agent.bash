# Bash completion for code-it-add-agent.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it-add-agent.bash

_code_it_add_agent_opts='--url --agent -a --runtime -r --save-dir -s --image -i --repo --code-it --branch --dry-run -d --help -h'

_code_it_add_agent() {
    local cur prev
    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    case "$prev" in
        --repo|--code-it)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --url|--branch)
            return ;;   # free text
    esac

    COMPREPLY=( $(compgen -W "$_code_it_add_agent_opts" -- "$cur") )
}

complete -F _code_it_add_agent code-it-add-agent.sh
