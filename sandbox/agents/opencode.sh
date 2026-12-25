#!/bin/bash
# Agent profile for opencode. Sourced like claude.sh; see there.

AGENT_LAUNCHER=opensafe
AGENT_STATE_VOLUME=opencode-data
# Holds the login and the session database.
AGENT_STATE_DIR=.local/share/opencode
AGENT_CONFIG_DIR=.config/opencode
AGENT_HOST_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
# Not service.json: it holds the host service's password.
AGENT_CONFIG_ITEMS=(opencode.json opencode.jsonc AGENTS.md rules.md cli.json skills agents commands plugins)
AGENT_ENV=()

# OpenCode Zen (model API, login, updates) is all on opencode.ai; the model
# catalog comes from models.dev.
AGENT_DOMAINS=(
    "opencode.ai"
    "models.dev"
    "registry.npmjs.org"
)
AGENT_CHECK_URL="https://opencode.ai"

agent_host_mounts() {
    :
}

# opencode has no auto mode; /etc/opencode/opencode.json allows every action.
agent_command() {
    if [ "${SANDBOX_ALLOW_BYPASS:-0}" = "1" ]; then
        log_info "--allow-bypass -- opencode already runs with every permission allowed"
    fi
    AGENT_CMD=(opencode "$@")
}

agent_is_noninteractive() {
    [ "${1:-}" = "run" ]
}
