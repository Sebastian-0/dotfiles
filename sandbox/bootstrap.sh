#!/bin/bash
# Container entrypoint. Runs as `node`.
#   1. Apply the firewall (via passwordless sudo), unless --allow-full-internet.
#   2. Link host ~/.claude items from /workspace/claude-host/ into
#      /home/node/.claude/ so Claude Code picks up the host's
#      skills/settings/CLAUDE.md.
#   3. Hand off to `claude` in tmux (or a shell if SANDBOX_SHELL=1).
set -euo pipefail

LOG_PREFIX=sandbox
. /usr/local/lib/log.sh

CLAUDE_HOST=/workspace/claude-host
CLAUDE_DIR="$HOME/.claude"
# The project is mounted at its host path, which launch.sh also makes the
# working directory (-w); remember it before the steps below move around.
PROJECT="$PWD"

# The firewall is what stops a prompt-injected agent from reaching anything but
# the allowlist, so skipping it has to be asked for.
if [ "${SANDBOX_ALLOW_FULL_INTERNET:-0}" = "1" ]; then
    log_info "--allow-full-internet -- skipping the firewall, all egress is open"
else
    log_info "applying firewall..."
    FIREWALL_ARGS=()
    if [ "${SANDBOX_STRICT:-0}" = "1" ]; then
        FIREWALL_ARGS+=(--strict)
    fi
    sudo /usr/local/bin/init-firewall.sh "${FIREWALL_ARGS[@]}"
fi

mkdir -p "$CLAUDE_DIR"

# Link host-authored config from the read-only claude-host mount. `ln -sfn`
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

link_if_present "$CLAUDE_HOST/settings.json" "$CLAUDE_DIR/settings.json"
link_if_present "$CLAUDE_HOST/CLAUDE.md" "$CLAUDE_DIR/CLAUDE.md"
link_if_present "$CLAUDE_HOST/statusline-command.sh" "$CLAUDE_DIR/statusline-command.sh"
link_if_present "$CLAUDE_HOST/skills" "$CLAUDE_DIR/skills"
link_if_present "$CLAUDE_HOST/plugins" "$CLAUDE_DIR/plugins"
link_if_present "$CLAUDE_HOST/agents" "$CLAUDE_DIR/agents"
link_if_present "$CLAUDE_HOST/commands" "$CLAUDE_DIR/commands"
link_if_present "$CLAUDE_HOST/hooks" "$CLAUDE_DIR/hooks"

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

# Auto mode by default, so a destructive call still surfaces instead of running
# silently. --allow-dangerously-skip-permissions makes bypass available to
# switch to mid-session without enabling it up front.
PERMISSION_ARGS=(--permission-mode auto)
if [ "${SANDBOX_ALLOW_BYPASS:-0}" = "1" ]; then
    log_info "--allow-bypass -- starting with all permission checks off"
    PERMISSION_ARGS=(--allow-dangerously-skip-permissions --dangerously-skip-permissions)
fi

CLAUDE_ARGS=(
    "${PERMISSION_ARGS[@]}"
    --append-system-prompt "You are running in a sandboxed VM. You are running Ubuntu. Install missing software!"
    "$@"
)

# --print output is meant for a pipe or a script; tmux would swallow it.
USE_TMUX=1
[ -t 0 ] && [ -t 1 ] || USE_TMUX=0
for arg in "$@"; do
    case "$arg" in
        -p | --print) USE_TMUX=0 ;;
    esac
done
if [ "$USE_TMUX" = "0" ]; then
    exec claude "${CLAUDE_ARGS[@]}"
fi

# Claude runs in the first tmux window; C-Space c opens a shell next to it.
export CLAUDESAFE_LAST_SCREEN=/tmp/claudesafe-last-screen
status=0
tmux -f /etc/claudesafe/tmux.conf new-session -s "$(basename "$PROJECT")" \
    /usr/local/bin/run-claude.sh "${CLAUDE_ARGS[@]}" || status=$?
if [ -s "$CLAUDESAFE_LAST_SCREEN" ]; then
    cat "$CLAUDESAFE_LAST_SCREEN"
fi
exit "$status"
