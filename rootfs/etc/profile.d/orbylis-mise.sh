# Orbylis Desktop: forward missing developer commands to mise (interactive bash/zsh only).
# `npm`, `python`, `dotnet`, ... are not installed on the immutable host. If the shell finds no such command, run it
# through mise: install the tool on first use and keep it as the user's default, unless the project's
# mise.toml/.tool-versions/global.json names a version.
# Real installed tools always win: the handler only runs when the command was not found.
# Disable with ORBYLIS_NO_MISE_FALLBACK=1. The command list is /usr/share/orbylis/mise-tools.list.
[ -n "${BASH_VERSION:-}${ZSH_VERSION:-}" ] || return 0
case $- in *i*) ;; *) return 0 ;; esac
command -v mise >/dev/null 2>&1 || return 0

_orbylis_mise_tool_for() {
    awk -v c="$1" '$1 !~ /^#/ && $1 == c { print $2; exit }' /usr/share/orbylis/mise-tools.list 2>/dev/null
}

# A coding agent: "command agent-id mise-tool" in /usr/share/orbylis/agent-commands.list
_orbylis_agent_for() {
    awk -v c="$1" '$1 !~ /^#/ && $1 == c { print $2, $3; exit }' /usr/share/orbylis/agent-commands.list 2>/dev/null
}

_orbylis_mise_forward() {
    local cmd=$1 tool agent
    shift
    # A coding agent is offered, not installed on the spot: it asks, installs, signs in, and then runs. With AI turned
    # off (or no orbylis-agent) it says nothing about AI and the command is simply not found.
    agent=$(_orbylis_agent_for "$cmd")
    if [ -n "$agent" ] && [ -z "${ORBYLIS_NO_MISE_FALLBACK:-}" ] && command -v orbylis-agent >/dev/null 2>&1; then
        orbylis-agent --offer --agent "${agent% *}"
        case $? in
            0) mise x "${agent#* }" -- "$cmd" "$@"; return ;;
            127) ;;
            *) return 127 ;;
        esac
        printf '%s: command not found\n' "$cmd" >&2
        return 127
    fi
    tool=$(_orbylis_mise_tool_for "$cmd")
    if [ -z "$tool" ] || [ -n "${ORBYLIS_NO_MISE_FALLBACK:-}" ]; then
        printf '%s: command not found\n' "$cmd" >&2
        return 127
    fi
    # mise installs the Azure CLI from PyPI with uv, which it does not fetch by itself. A uv shim with no version set
    # is on PATH but does not run.
    if [ "$tool" = azure-cli ] && ! { command -v uv && uv --version; } >/dev/null 2>&1; then
        mise use --global uv@latest >&2 || return
    fi
    # With no version named anywhere, make it the default: otherwise the shim mise leaves behind fails next time
    if [ -z "$(mise current "$tool" 2>/dev/null)" ]; then
        mise use --global "$tool@latest" >&2 || return
    fi
    mise x "$tool" -- "$cmd" "$@"
}

# `mup` updates every mise tool to the newest release right away, without the delay mise gives new releases (as in
# Omarchy). Software's automatic updates keep that delay.
alias mup='MISE_MINIMUM_RELEASE_AGE=0 mise up'

if [ -n "${BASH_VERSION:-}" ]; then
    command_not_found_handle() { _orbylis_mise_forward "$@"; }
    eval "$(mise activate bash)"
elif [ -n "${ZSH_VERSION:-}" ]; then
    command_not_found_handler() { _orbylis_mise_forward "$@"; }
    eval "$(mise activate zsh)"
fi
