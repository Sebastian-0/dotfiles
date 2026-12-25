#!/bin/bash
# Agent profile for Claude Code. Sourced by launch.sh on the host, and by
# bootstrap.sh and init-firewall.sh in the container, so host-only values like
# AGENT_HOST_CONFIG are unused there.

AGENT_LAUNCHER=claudesafe
AGENT_STATE_VOLUME=claude-home
# Relative to the container user's home; the state volume is mounted here and
# the host config items are linked into it.
AGENT_STATE_DIR=.claude
AGENT_CONFIG_DIR=.claude
AGENT_HOST_CONFIG="$HOME/.claude"
AGENT_CONFIG_ITEMS=(settings.json CLAUDE.md statusline-command.sh skills plugins agents commands hooks)
# Passed through from the host when set (overrides OAuth).
AGENT_ENV=(ANTHROPIC_API_KEY)

# What Claude Code itself talks to: API, OAuth login, telemetry, the registry
# it updates from. The only domains --strict allows.
AGENT_DOMAINS=(
    "api.anthropic.com"
    "console.anthropic.com"
    "claude.ai"
    "statsig.anthropic.com"
    "statsig.com"
    "sentry.io"
    "registry.npmjs.org"
)
# Must be reachable once the firewall is up, or the agent can't work.
AGENT_CHECK_URL="https://api.anthropic.com"

# Claude's memory and sessions for this project, shared with the host. Created
# first, or docker creates it as root.
agent_host_mounts() {
    local slug host_dir
    slug="${WORKSPACE_SRC//[^A-Za-z0-9]/-}"
    host_dir="$AGENT_HOST_CONFIG/projects/$slug"
    mkdir -p "$host_dir"
    DOCKER_ARGS+=(-v "$host_dir:$CONTAINER_HOME/.claude/projects/$slug")
}

# Auto mode by default, so a destructive call still surfaces instead of running
# silently. --allow-dangerously-skip-permissions makes bypass available to
# switch to mid-session without enabling it up front.
agent_command() {
    local permission_args=(--permission-mode auto)
    if [ "${SANDBOX_ALLOW_BYPASS:-0}" = "1" ]; then
        log_info "--allow-bypass -- starting with all permission checks off"
        permission_args=(--allow-dangerously-skip-permissions --dangerously-skip-permissions)
    fi
    AGENT_CMD=(
        claude "${permission_args[@]}"
        --append-system-prompt "$(cat /etc/claudesafe/sandbox-prompt.md)"
        "$@"
    )
}

agent_is_noninteractive() {
    local arg
    for arg in "$@"; do
        case "$arg" in
            -p | --print) return 0 ;;
        esac
    done
    return 1
}
