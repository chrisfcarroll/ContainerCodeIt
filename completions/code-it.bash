# Bash completion for code-it.sh, claude-it.sh and opencode-it.sh.
#
# Install by sourcing it, e.g. from ~/.bashrc:
#     source /path/to/ContainerCodeIt/completions/code-it.bash
#
# Completes the launcher's own options, and, after `--`, the flags of whichever
# coding agent the command line selects: claude-it.sh (or -c) completes Claude Code
# flags, opencode-it.sh (or -o, the default) completes OpenCode flags.
#     https://code.claude.com/docs/en/cli-reference
#     https://opencode.ai/v2/docs/cli/

_code_it_opts='--agent -a --list-agents --list-toolchains --opencode -o --claude -c --agy --no-agent --zsh --prompt -p --headless --no-wait
    --work-dir -w --save-dir -s --image -i
    --runtime -r --locale -l --trust-work-dir --no-trust-work-dir --agent-name --toolchain -t --stack
    --package-caches --env -e --env-file --run-arg --docker-arg --dry-run -d --help -h --'

# The flags people reach for most, not the full list; add your own favourites here.
_code_it_claude_opts='--print -p --continue -c --resume -r --fork-session --model
    --fallback-model --effort --agent --permission-mode --dangerously-skip-permissions
    --allowed-tools --disallowed-tools --add-dir --append-system-prompt --settings
    --mcp-config --output-format --max-turns --max-budget-usd --verbose --debug --ide'
_code_it_claude_models='opus sonnet haiku claude-opus-5 claude-sonnet-5 claude-haiku-4-5'
_code_it_claude_permission_modes='default acceptEdits plan auto dontAsk bypassPermissions manual'

# OpenCode: the flags people reach for most
_code_it_opencode_opts='run --standalone --server --model --agent --prompt
    --continue -c --session --format --file --help'

# OpenAI Codex: the flags people reach for most
_code_it_codex_opts='exec resume login logout review mcp -m --model -s --sandbox
    -a --ask-for-approval -p --profile -c --config -C --cd --worktree --search
    --add-dir -i --image --oss'
_code_it_codex_models='gpt-6.1-sol gpt-6-sol gpt-6-luna gpt-6-astra o4-mini'
_code_it_codex_sandboxes='read-only workspace-write danger-full-access'
_code_it_codex_approvals='on-request never'

# Google Antigravity CLI (agy): the flags people reach for most
_code_it_antigravity_opts='-i --prompt-interactive -p --print --prompt --model
    --mode --effort --agent --continue -c --conversation --resume -r --add-dir
    --sandbox --dangerously-skip-permissions --output-format --input-format
    --disable-slash-commands --print-timeout --settings'
_code_it_antigravity_modes='default accept-edits auto plan'
_code_it_antigravity_efforts='low medium high xhigh max'
_code_it_antigravity_formats='text json stream-json'

_code_it_root=$(cd "${BASH_SOURCE[0]%/*}/.." 2>/dev/null && pwd)

_code_it_defs() {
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

_code_it_images() {
    if [[ "$(uname -s)" == Darwin ]] && command -v container >/dev/null 2>&1; then
        container image ls 2>/dev/null | awk 'NF >= 2 && tolower($1) != "name" { print $1 }'
    elif command -v docker >/dev/null 2>&1; then
        docker images --format '{{.Repository}}' 2>/dev/null
    elif command -v wslc >/dev/null 2>&1; then
        wslc image list --format json 2>/dev/null | sed -nE 's/.*"Repository"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p'
    fi
}

_code_it() {
    local cur prev agent seen_dashdash=0 i

    cur=${COMP_WORDS[COMP_CWORD]}
    prev=${COMP_WORDS[COMP_CWORD-1]}

    # Which agent's flags to offer: the alias script chooses it, a later -c/-o wins
    case "${COMP_WORDS[0]}" in
        *claude-it*) agent=claude ;;
        *)           agent=opencode ;;
    esac
    for (( i = 1; i < COMP_CWORD; i++ )); do
        case "${COMP_WORDS[i]}" in
            --claude|-c)   agent=claude ;;
            --opencode|-o) agent=opencode ;;
            --agy)         agent=antigravity-cli ;;
            --agent|-a)    agent=${COMP_WORDS[i+1]} ;;
            --)            seen_dashdash=1 ;;
        esac
    done
    # The agents' aliases, as their configs' AGENT_ALIASES declare them
    case "$agent" in
        agy) agent=antigravity-cli ;;
        oc)  agent=opencode ;;
    esac

    if (( seen_dashdash )); then
        if [[ "$agent" == claude ]]; then
            case "$prev" in
                --model|--fallback-model)
                    COMPREPLY=( $(compgen -W "$_code_it_claude_models" -- "$cur") ); return ;;
                --permission-mode)
                    COMPREPLY=( $(compgen -W "$_code_it_claude_permission_modes" -- "$cur") ); return ;;
                --effort)
                    COMPREPLY=( $(compgen -W "low medium high xhigh max" -- "$cur") ); return ;;
                --output-format)
                    COMPREPLY=( $(compgen -W "text json stream-json" -- "$cur") ); return ;;
                --add-dir|--settings|--mcp-config)
                    COMPREPLY=( $(compgen -f -- "$cur") ); return ;;
            esac
            COMPREPLY=( $(compgen -W "$_code_it_claude_opts" -- "$cur") )
        elif [[ "$agent" == opencode ]]; then
            case "$prev" in
                --format) COMPREPLY=( $(compgen -W "text json" -- "$cur") ); return ;;
                --file) COMPREPLY=( $(compgen -f -- "$cur") ); return ;;
            esac
            COMPREPLY=( $(compgen -W "$_code_it_opencode_opts" -- "$cur") )
        elif [[ "$agent" == codex ]]; then
            case "$prev" in
                -m|--model)   COMPREPLY=( $(compgen -W "$_code_it_codex_models" -- "$cur") ); return ;;
                -s|--sandbox) COMPREPLY=( $(compgen -W "$_code_it_codex_sandboxes" -- "$cur") ); return ;;
                -a|--ask-for-approval) COMPREPLY=( $(compgen -W "$_code_it_codex_approvals" -- "$cur") ); return ;;
                -c|--config)  return ;; # free text key=value: leave it to the user
            esac
            COMPREPLY=( $(compgen -W "$_code_it_codex_opts" -- "$cur") )
        elif [[ "$agent" == antigravity-cli ]]; then
            case "$prev" in
                --mode)          COMPREPLY=( $(compgen -W "$_code_it_antigravity_modes" -- "$cur") ); return ;;
                --effort)        COMPREPLY=( $(compgen -W "$_code_it_antigravity_efforts" -- "$cur") ); return ;;
                --output-format) COMPREPLY=( $(compgen -W "$_code_it_antigravity_formats" -- "$cur") ); return ;;
                --add-dir|--settings|--log-file) COMPREPLY=( $(compgen -f -- "$cur") ); return ;;
            esac
            COMPREPLY=( $(compgen -W "$_code_it_antigravity_opts" -- "$cur") )
        fi
        return
    fi

    case "$prev" in
        --work-dir|-w|--save-dir|-s)
            COMPREPLY=( $(compgen -d -- "$cur") ); return ;;
        --runtime|-r)
            COMPREPLY=( $(compgen -W "docker container wslc" -- "$cur") ); return ;;
        --env|-e)
            COMPREPLY=( $(compgen -e -- "$cur") ); return ;;
        --env-file)
            COMPREPLY=( $(compgen -f -- "$cur") ); return ;;
        --image|-i)
            COMPREPLY=( $(compgen -W "$(_code_it_images)" -- "$cur") ); return ;;
        --agent-name)
            COMPREPLY=( $(compgen -W "Agent1" -- "$cur") ); return ;;
        --locale|-l)
            COMPREPLY=( $(compgen -W "like-host C.UTF-8" -- "$cur") ); return ;;
        --agent|-a)
            COMPREPLY=( $(compgen -W "$(_code_it_defs "$_code_it_root/agents" AGENT_ALIASES)" -- "$cur") ); return ;;
        --toolchain|-t|--stack)
            COMPREPLY=( $(compgen -W "$(_code_it_defs "$_code_it_root/toolchains" TOOLCHAIN_ALIASES)" -- "$cur") ); return ;;
        --package-caches)
            COMPREPLY=( $(compgen -W "$(_code_it_defs "$_code_it_root/package-caches")" -- "$cur") ); return ;;
        --prompt|-p|--run-arg|--docker-arg)
            # free text: leave it to the user
            return ;;
    esac

    COMPREPLY=( $(compgen -W "$_code_it_opts" -- "$cur") )
}

complete -F _code_it code-it.sh claude-it.sh opencode-it.sh
