#!/bin/bash
# Container entrypoint. Runs as `node`.
#   1. Apply the firewall (via passwordless sudo), unless --allow-full-internet.
#   2. Link host config items from /workspace/agent-host/ into the agent's
#      config dir (e.g. ~/.claude/) so it picks up the host's
#      skills/settings/CLAUDE.md.
#   3. Hand off to the agent in tmux (or a shell if SANDBOX_SHELL=1).
set -euo pipefail

LOG_PREFIX=sandbox
. /usr/local/lib/log.sh

AGENT="${SANDBOX_AGENT:-claude}"
. "/usr/local/lib/sandbox-agents/$AGENT.sh"

AGENT_HOST=/workspace/agent-host
CONFIG_DIR="$HOME/$AGENT_CONFIG_DIR"
# The project is mounted at its host path, which launch.sh also makes the
# working directory (-w); remember it before the steps below move around.
PROJECT="$PWD"

# The firewall is what stops a prompt-injected agent from reaching anything but
# the allowlist, so skipping it has to be asked for.
if [ "${SANDBOX_ALLOW_FULL_INTERNET:-0}" = "1" ]; then
    log_info "--allow-full-internet -- skipping the firewall, all egress is open"
else
    log_info "applying firewall..."
    FIREWALL_ARGS=("$AGENT")
    if [ "${SANDBOX_STRICT:-0}" = "1" ]; then
        FIREWALL_ARGS+=(--strict)
    fi
    sudo /usr/local/bin/init-firewall.sh "${FIREWALL_ARGS[@]}"
fi

mkdir -p "$CONFIG_DIR"

# Link host-authored config from the read-only agent-host mount. `ln -sfn`
# replaces any existing symlink so re-runs stay in sync with the host, but
# doesn't clobber real files the user may have placed in the named volume.
link_if_present() {
    local src="$1" dest="$2"
    # -e follows symlinks, so we use the combination: link only when the
    # source exists, and the destination either doesn't exist or is itself
    # a symlink (safe to replace). A real file/dir in the named volume is
    # left alone so the user can pin a custom version.
    if [ ! -e "$src" ]; then return; fi
    if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
        ln -sfn "$src" "$dest"
    elif [ -L "$dest" ]; then
        ln -sfn "$src" "$dest"
    fi
}

for item in "${AGENT_CONFIG_ITEMS[@]}"; do
    link_if_present "$AGENT_HOST/$item" "$CONFIG_DIR/$item"
done

# Mirror the host's global git identity (forwarded by launch.sh). Written
# global, so a repo-local [user] still overrides it -- same as on the host.
if [ -n "${CLAUDESAFE_GIT_USER_NAME:-}" ]; then
    git config --global user.name "$CLAUDESAFE_GIT_USER_NAME"
fi
if [ -n "${CLAUDESAFE_GIT_USER_EMAIL:-}" ]; then
    git config --global user.email "$CLAUDESAFE_GIT_USER_EMAIL"
fi

# GitHub goes over the sandbox's own gh token; strict mode blocks GitHub.
if [ "${SANDBOX_STRICT:-0}" != "1" ] && ! gh auth token > /dev/null 2>&1; then
    log_info "no GitHub token in the sandbox -- log in with gh (stored in the claude-gh volume)"
    gh auth login --hostname github.com --git-protocol https --web \
        || log_warn "gh login failed -- continuing without GitHub access"
fi

# Only this container's global config is changed: .git/config keeps the ssh
# URL, so the host still uses ssh for the same checkout.
if gh auth token > /dev/null 2>&1; then
    git config --global --unset-all url.https://github.com/.insteadOf || true
    git config --global --add url.https://github.com/.insteadOf git@github.com:
    git config --global --add url.https://github.com/.insteadOf ssh://git@github.com/
    git config --global --unset-all credential.https://github.com.helper || true
    git config --global --add credential.https://github.com.helper '!gh auth git-credential'
fi

# SSH auth comes from the host's forwarded agent (launch.sh); no key lives here.
# Pre-trust GitHub's host key so git-over-SSH doesn't prompt (TOFU).
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
KNOWN_HOSTS="$HOME/.ssh/known_hosts"
if ! grep -q "github.com" "$KNOWN_HOSTS" 2> /dev/null; then
    ssh-keyscan -t ed25519,rsa github.com >> "$KNOWN_HOSTS" 2> /dev/null || true
fi

cd "$PROJECT"

if [ "${SANDBOX_SHELL:-0}" = "1" ]; then
    exec bash
fi

agent_command "$@"

# Non-interactive output is meant for a pipe or a script; tmux would swallow it.
if ! [ -t 0 ] || ! [ -t 1 ] || agent_is_noninteractive "$@"; then
    exec "${AGENT_CMD[@]}"
fi

# The agent runs in the first tmux window; C-Space c opens a shell next to it.
export CLAUDESAFE_LAST_SCREEN=/tmp/claudesafe-last-screen
export CLAUDESAFE_LAUNCHER="$AGENT_LAUNCHER"
status=0
tmux -f /etc/claudesafe/tmux.conf new-session -s "$(basename "$PROJECT")" \
    /usr/local/bin/run-agent.sh "${AGENT_CMD[@]}" || status=$?
if [ -s "$CLAUDESAFE_LAST_SCREEN" ]; then
    cat "$CLAUDESAFE_LAST_SCREEN"
fi
exit "$status"
