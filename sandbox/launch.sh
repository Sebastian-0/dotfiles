#!/bin/bash
# `claudesafe` / `opensafe` -- launch Claude Code or opencode in the sandbox.
#
# The name it is invoked by picks the agent; both take the same flags.
#
# Bind-mounts the current directory ($PWD) at the same path inside the
# container, so paths and project memories match the host. Claude runs in
# auto mode, so it still classifies each tool call; opencode has no such mode
# and is allowed everything. The firewall + named state volume + container
# isolation bound the blast radius. Files the agent creates/edits land
# directly in $PWD on the host.
#
# Per-project customization:
#   .claudesafe/Dockerfile        # built first; becomes the BASE for the claudesafe layer
#   .claudesafe/base-image.sh     # prints a base image name on stdout (last line wins);
#                                 # use when the image is built externally or has a dynamic tag
#   .claudesafe/mounts            # extra -v lines, host:container[:options]
# Dockerfile and base-image.sh are mutually exclusive; base-image.sh wins if both exist.
#
# Usage:
#   claudesafe [<claude args>]       # unrecognized args go to the agent
#   opensafe [<opencode args>]       # the same, running opencode
#   claudesafe --shell               # drop to bash inside the container
#   claudesafe --fresh               # use a per-session agent state volume
#   claudesafe --rebuild             # force rebuild of the image
#   claudesafe --no-build            # run the last built image, skipping all builds
#   claudesafe --ssh-unlock          # create/unlock the optional sandbox SSH key, then exit
#   claudesafe --strict              # block everything but the agent's own endpoints
#   claudesafe --allow-docker        # expose the host Docker socket (DANGEROUS)
#   claudesafe --allow-bypass        # run Claude with all permission checks off (opencode always is)
#   claudesafe --allow-full-internet # skip the firewall entirely (DANGEROUS)
#   claudesafe --help                # print this header
set -euo pipefail

# Resolve the sandbox dir from the script's own path (works regardless of
# $PWD, which is important since this is symlinked onto $PATH).
SCRIPT="$(readlink -f "$0")"
SANDBOX_DIR="$(dirname "$SCRIPT")"

case "$(basename "$0")" in
    opensafe) AGENT=opencode ;;
    *) AGENT=claude ;;
esac
. "$SANDBOX_DIR/agents/$AGENT.sh"

LOG_PREFIX="$AGENT_LAUNCHER"
. "$SANDBOX_DIR/log.sh"

HOST_UID="$(id -u)"
HOST_GID="$(id -g)"
SANDBOX_USER="ubuntu"
CONTAINER_HOME="/home/$SANDBOX_USER"
VOLUME_BASE="$AGENT_STATE_VOLUME"
GH_VOLUME_BASE="claude-gh"

SHELL_MODE=0
FRESH=0
REBUILD=0
NO_BUILD=0
SSH_UNLOCK=0
STRICT=0
ALLOW_DOCKER=0
ALLOW_BYPASS=0
ALLOW_FULL_INTERNET=0
CLAUDE_ARGS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --shell) SHELL_MODE=1 ;;
        --fresh) FRESH=1 ;;
        --rebuild) REBUILD=1 ;;
        --no-build) NO_BUILD=1 ;;
        --ssh-unlock) SSH_UNLOCK=1 ;;
        --strict) STRICT=1 ;;
        --allow-docker) ALLOW_DOCKER=1 ;;
        --allow-bypass) ALLOW_BYPASS=1 ;;
        --allow-full-internet) ALLOW_FULL_INTERNET=1 ;;
        # Caught here so a typo reports this instead of reaching the agent,
        # which rejects it with an unrelated error.
        --allow-*)
            log_error "unknown capability flag: $1"
            exit 1
            ;;
        --)
            shift
            CLAUDE_ARGS+=("$@")
            break
            ;;
        -h | --help)
            # Stops at the first line of code, so added usage lines need no
            # line-number bump here.
            awk 'NR > 2 && !/^#/ { exit } NR > 2' "$SCRIPT"
            exit 0
            ;;
        *) CLAUDE_ARGS+=("$1") ;;
    esac
    shift
done

if [ "$STRICT" = "1" ] && [ "$ALLOW_FULL_INTERNET" = "1" ]; then
    log_error "--strict and --allow-full-internet contradict each other"
    exit 1
fi
if [ "$STRICT" = "1" ] && [ "$ALLOW_DOCKER" = "1" ]; then
    log_warn "--allow-docker can reach the host daemon and undo --strict"
fi

# --- Optional SSH key, created and unlocked only by --ssh-unlock ----------
# A sandbox-only key (separate from your personal one), passphrase-encrypted on
# the host and held in a dedicated, isolated agent. Only the agent socket is
# forwarded in -- key material never enters the container, so Claude can sign
# while unlocked but cannot exfiltrate it. Auto-expires after
# CLAUDESAFE_SSH_EXPIRY seconds (default 10h).
CLAUDE_SSH_KEY="$HOME/.ssh/claudesafe_ed25519"
CLAUDE_SSH_ENV="$HOME/.ssh/claudesafe-agent-env"
CLAUDE_SSH_EXPIRY="${CLAUDESAFE_SSH_EXPIRY:-36000}"

# Point SSH_AUTH_SOCK at the dedicated agent and return ssh-add -l's status:
# 0 = key loaded, 1 = agent up but no key, 2 = no agent. Never prompts.
sandbox_agent_status() {
    # Talk ONLY to the dedicated agent -- the ambient $SSH_AUTH_SOCK may point
    # at your personal agent and would leak that key.
    unset SSH_AUTH_SOCK SSH_AGENT_PID
    if [ -f "$CLAUDE_SSH_ENV" ]; then
        . "$CLAUDE_SSH_ENV" > /dev/null 2>&1 || true
    fi
    ssh-add -l > /dev/null 2>&1
}

# Ensure the key exists and is loaded in the dedicated agent (generating and
# unlocking interactively as needed). On success leaves SSH_AUTH_SOCK pointing
# at that agent; returns non-zero if the key isn't available.
unlock_sandbox_ssh() {
    # Generate on first use (prompts for a passphrase).
    if [ ! -f "$CLAUDE_SSH_KEY" ]; then
        log_info "no sandbox SSH key found -- generating $CLAUDE_SSH_KEY"
        log_info "set a passphrase to encrypt it at rest:"
        if ssh-keygen -t ed25519 -C "claudesafe-sandbox" -f "$CLAUDE_SSH_KEY"; then
            log_info "----------------------------------------------------------"
            log_info "Register this public key on GitHub (Settings > SSH keys):"
            cat "$CLAUDE_SSH_KEY.pub"
            log_info "----------------------------------------------------------"
        else
            log_info "key generation skipped"
        fi
    fi

    local rc=0
    sandbox_agent_status || rc=$?
    if [ "$rc" = "2" ]; then
        log_info "starting dedicated ssh-agent for the sandbox key..."
        ssh-agent -s > "$CLAUDE_SSH_ENV"
        chmod 600 "$CLAUDE_SSH_ENV"
        . "$CLAUDE_SSH_ENV" > /dev/null
        rc=1
    fi
    if [ "$rc" = "1" ] && [ -f "$CLAUDE_SSH_KEY" ]; then
        log_info "unlocking sandbox SSH key (auto-expires after ${CLAUDE_SSH_EXPIRY}s)..."
        ssh-add -t "$CLAUDE_SSH_EXPIRY" "$CLAUDE_SSH_KEY" || true
    fi

    # Success = the key is now loaded.
    ssh-add -l > /dev/null 2>&1 && [ -n "${SSH_AUTH_SOCK:-}" ] && [ -S "${SSH_AUTH_SOCK:-}" ]
}

# --ssh-unlock: also re-arms an already-running session (same agent socket).
if [ "$SSH_UNLOCK" = "1" ]; then
    if unlock_sandbox_ssh; then
        log_info "sandbox SSH key is unlocked and ready"
        exit 0
    fi
    log_error "failed to unlock the sandbox SSH key"
    exit 1
fi

WORKSPACE_SRC="$PWD"
OVERLAY_DIR="$WORKSPACE_SRC/.claudesafe"
USER_DOCKERFILE="$OVERLAY_DIR/Dockerfile"
BASE_SCRIPT="$OVERLAY_DIR/base-image.sh"
PROJ_HASH="$(echo -n "$WORKSPACE_SRC" | sha1sum | head -c 12)"

NO_CACHE=""
if [ "$REBUILD" = "1" ]; then
    NO_CACHE="--no-cache"
fi

export DOCKER_BUILDKIT=1

# Step 1: resolve the BASE image. Three sources, in priority order:
#   - .claudesafe/base-image.sh: last line of stdout is the image name. Lets
#     the project compute a dynamic tag (e.g. read a hash from a generated
#     file) or trigger an external build (e.g. `just ci::build-image`).
#   - .claudesafe/Dockerfile: built locally; the resulting image is the base.
#   - neither: default to ubuntu:24.04.
# The claudesafe layer (sandbox/Dockerfile) is then built on top of BASE.
if [ "$NO_BUILD" = "1" ]; then
    BASE=""
elif [ -f "$BASE_SCRIPT" ]; then
    log_info "resolving base image via $BASE_SCRIPT..."
    BASE_OUTPUT="$(cd "$WORKSPACE_SRC" && bash "$BASE_SCRIPT")"
    BASE="$(printf '%s\n' "$BASE_OUTPUT" | awk 'NF{line=$0} END{print line}')"
    if [ -z "$BASE" ]; then
        log_error "base-image.sh produced no output"
        exit 1
    fi
    log_info "base image: $BASE"
elif [ -f "$USER_DOCKERFILE" ]; then
    BASE="claude-sandbox-userbase:${PROJ_HASH}-uid${HOST_UID}"
    log_info "building user base $BASE from $USER_DOCKERFILE..."
    docker build $NO_CACHE \
        -f "$USER_DOCKERFILE" \
        -t "$BASE" \
        "$WORKSPACE_SRC"
else
    BASE="ubuntu:24.04"
fi

# Step 2: build the claudesafe layer (sandbox/Dockerfile) on top of BASE.
# Tagged per-project + per-UID so different projects don't collide and hosts
# with different user IDs share nothing.
if [ -f "$USER_DOCKERFILE" ] || [ -f "$BASE_SCRIPT" ]; then
    RUN_IMAGE="claude-sandbox:${PROJ_HASH}-uid${HOST_UID}"
else
    RUN_IMAGE="claude-sandbox:default-uid${HOST_UID}"
fi
if [ "$NO_BUILD" = "1" ]; then
    if ! docker image inspect "$RUN_IMAGE" > /dev/null 2>&1; then
        log_error "--no-build: image $RUN_IMAGE does not exist yet"
        exit 1
    fi
    log_info "--no-build: running existing image $RUN_IMAGE"
else
    log_info "building claudesafe layer $RUN_IMAGE on top of $BASE..."
    docker build $NO_CACHE \
        --build-arg "BASE=$BASE" \
        --build-arg "HOST_UID=$HOST_UID" \
        --build-arg "HOST_GID=$HOST_GID" \
        --build-arg "SANDBOX_USER=$SANDBOX_USER" \
        -t "$RUN_IMAGE" \
        "$SANDBOX_DIR"
fi

# The project is mounted at its host path; these would cover the
# container's own mounts.
case "$WORKSPACE_SRC" in
    /workspace | /workspace/* | "$CONTAINER_HOME" | "$CONTAINER_HOME"/*)
        log_error "can't mount $WORKSPACE_SRC at its host path -- it would shadow part of the container"
        exit 1
        ;;
esac
log_info "mounting $WORKSPACE_SRC at the same path (changes hit the real folder)"

# Named volumes for the agent's state and ~/.config/gh. --fresh gives a unique volume
# per session so state doesn't persist or collide with parallel containers.
# The gh volume is kept separate from the agent's so wiping one doesn't lose
# the other (auth tokens vs. session/cache state have independent lifecycles).
if [ "$FRESH" = "1" ]; then
    STAMP="$(date +%s)-$$"
    VOLUME="${VOLUME_BASE}-${STAMP}"
    GH_VOLUME="${GH_VOLUME_BASE}-${STAMP}"
    log_info "fresh mode -- using ephemeral volumes $VOLUME, $GH_VOLUME"
else
    VOLUME="$VOLUME_BASE"
    GH_VOLUME="$GH_VOLUME_BASE"
fi

DOCKER_ARGS=(
    --rm -it
    --init
    --cap-add=NET_ADMIN
    --cap-add=NET_RAW
    -v "$WORKSPACE_SRC:$WORKSPACE_SRC"
    -w "$WORKSPACE_SRC"
    -v "$VOLUME:$CONTAINER_HOME/$AGENT_STATE_DIR"
    -v "$GH_VOLUME:$CONTAINER_HOME/.config/gh"
    -v "$SANDBOX_DIR/allowlist.txt:/etc/allowlist.txt:ro"
    -e "TERM=${TERM:-xterm-256color}"
    -e "SANDBOX_AGENT=$AGENT"
    -e "SANDBOX_ALLOW_BYPASS=$ALLOW_BYPASS"
    -e "SANDBOX_ALLOW_FULL_INTERNET=$ALLOW_FULL_INTERNET"
    -e "SANDBOX_STRICT=$STRICT"
)

if [ "$STRICT" = "1" ]; then
    log_info "--strict -- egress limited to $AGENT's own endpoints"
fi

# Unfiltered egress gives a prompt injection somewhere to send the repo.
if [ "$ALLOW_FULL_INTERNET" = "1" ]; then
    log_warn "--allow-full-internet -- no egress filtering this run"
fi

# Reaching the host Docker daemon is equivalent to root on the host: anything
# inside can start a privileged container that mounts /.
DOCKER_SOCKET="/var/run/docker.sock"
if [ "$ALLOW_DOCKER" = "1" ]; then
    if [ ! -S "$DOCKER_SOCKET" ]; then
        log_error "--allow-docker given but $DOCKER_SOCKET is not a socket"
        exit 1
    fi
    log_warn "--allow-docker -- exposing $DOCKER_SOCKET (equivalent to host root)"
    DOCKER_ARGS+=(
        -v "$DOCKER_SOCKET:$DOCKER_SOCKET"
        --group-add "$(stat -c %g "$DOCKER_SOCKET")"
    )
fi

# Most hosts leave TZ unset and take the zone from the /etc/localtime link.
HOST_TZ="${TZ:-}"
if [ -z "$HOST_TZ" ]; then
    HOST_TZ="$(readlink /etc/localtime 2> /dev/null || true)"
    case "$HOST_TZ" in
        *zoneinfo/*) HOST_TZ="${HOST_TZ#*zoneinfo/}" ;;
        *) HOST_TZ="" ;;
    esac
fi
if [ -n "$HOST_TZ" ]; then
    DOCKER_ARGS+=(-e "TZ=$HOST_TZ")
fi

# Forward the host's GLOBAL git identity (not the effective config, which a
# repo-local [user] could shadow) so bootstrap.sh can mirror it in-container.
HOST_GIT_NAME="$(git config --global user.name 2>/dev/null || true)"
HOST_GIT_EMAIL="$(git config --global user.email 2>/dev/null || true)"
if [ -n "$HOST_GIT_NAME" ]; then
    DOCKER_ARGS+=(-e "CLAUDESAFE_GIT_USER_NAME=$HOST_GIT_NAME")
fi
if [ -n "$HOST_GIT_EMAIL" ]; then
    DOCKER_ARGS+=(-e "CLAUDESAFE_GIT_USER_EMAIL=$HOST_GIT_EMAIL")
fi

# A driver upgraded without a reboot leaves nvidia-smi failing, and without
# nvidia-container-toolkit --gpus would fail the whole docker run.
if ! command -v nvidia-smi > /dev/null; then
    log_info "no nvidia-smi -- starting without GPU access"
elif ! nvidia-smi -L > /dev/null 2>&1; then
    log_info "nvidia-smi present but failing (driver upgraded without a reboot?) -- starting without GPU access"
elif ! command -v nvidia-container-runtime-hook > /dev/null && ! command -v nvidia-container-toolkit > /dev/null; then
    log_info "nvidia-container-toolkit missing -- starting without GPU access"
else
    log_info "nvidia-smi works -- enabling --gpus all"
    DOCKER_ARGS+=(--gpus all)
fi

# Mount main git folder if we are in a worktree. Like the project, it is
# mounted at its host path so the worktree's .git link resolves.
if git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    GIT_COMMON_DIR="$(readlink -f "$(git rev-parse --git-common-dir)")"
    case "$GIT_COMMON_DIR" in
        "$WORKSPACE_SRC" | "$WORKSPACE_SRC"/*) ;;
        *)
            log_info "git worktree detected -- mounting shared git dir $GIT_COMMON_DIR"
            DOCKER_ARGS+=(-v "$GIT_COMMON_DIR:$GIT_COMMON_DIR")
            ;;
    esac
fi

if declare -F agent_host_mounts > /dev/null; then
    agent_host_mounts
fi

# Mount individual host config items read-only into /workspace/agent-host/.
# bootstrap.sh links these into the agent's config dir.
# Docker follows host-side symlinks at mount time, so ~/.claude/skills (a
# symlink to the dotfiles ai_shared/skills) resolves to the real directory.
for item in "${AGENT_CONFIG_ITEMS[@]}"; do
    src="$AGENT_HOST_CONFIG/$item"
    if [ -e "$src" ]; then
        DOCKER_ARGS+=(-v "$src:/workspace/agent-host/$item:ro")
    fi
done

# Project-level extra mounts: $PWD/.claudesafe/mounts, one host:container[:opts]
# per line. Lines starting with '#' are comments. ~ and $VARS are expanded.
MOUNTS_FILE="$OVERLAY_DIR/mounts"
if [ -f "$MOUNTS_FILE" ]; then
    while IFS= read -r raw || [ -n "$raw" ]; do
        line="${raw%%#*}"
        line="$(printf '%s' "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        [ -z "$line" ] && continue
        # eval to expand ~ and $VARS; the file is user-controlled local config.
        expanded="$(eval printf '%s' "\"$line\"")"
        log_info "extra mount: $expanded"
        DOCKER_ARGS+=(-v "$expanded")
    done < "$MOUNTS_FILE"
fi

# The SSH key is never unlocked here; a running agent is forwarded even while
# locked, so `claudesafe --ssh-unlock` can enable it mid-session.
if [ "$STRICT" = "1" ]; then
    log_info "strict mode -- no ssh-agent forwarded (outbound SSH is blocked)"
else
    AGENT_RC=0
    sandbox_agent_status || AGENT_RC=$?
    if [ "$AGENT_RC" = "2" ]; then
        log_info "no sandbox ssh-agent running -- git-over-SSH off (claudesafe --ssh-unlock to enable)"
    else
        log_info "forwarding sandbox ssh-agent ($SSH_AUTH_SOCK)"
        DOCKER_ARGS+=(
            -v "$SSH_AUTH_SOCK:/ssh-agent.sock"
            -e "SSH_AUTH_SOCK=/ssh-agent.sock"
        )
    fi
fi

# Credentials live in the agent's state volume (written by logging in inside
# the container) and are shared across all containers using that volume.
# We deliberately do NOT bind-mount the host's credentials (e.g.
# ~/.claude/.credentials.json) so the host token stays out of the container's
# reach.
#
# Same pattern for GitHub: the claude-gh volume holds ~/.config/gh (written by
# `gh auth login` inside the container). The host's gh config is never
# exposed; the sandbox's gh token is its own identity, revocable separately.

for name in "${AGENT_ENV[@]}"; do
    if [ -n "${!name:-}" ]; then
        DOCKER_ARGS+=(-e "$name=${!name}")
    fi
done

if [ "$SHELL_MODE" = "1" ]; then
    DOCKER_ARGS+=(-e "SANDBOX_SHELL=1")
fi

# Image paste: the container's xclip asks this server for clipboard images.
# Mounted as a directory since the socket may appear after the container starts.
if ! command -v python3 > /dev/null; then
    log_info "no python3 on the host -- image paste off"
elif ! { [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-paste > /dev/null; } \
    && ! { [ -n "${DISPLAY:-}" ] && command -v xclip > /dev/null; }; then
    log_info "no display with xclip or wl-paste -- image paste off"
elif ! CLIPBOARD_DIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/claudesafe-clipboard.XXXXXX")"; then
    log_warn "could not create the clipboard socket folder -- image paste off"
else
    python3 "$SANDBOX_DIR/clipboard-server.py" "$CLIPBOARD_DIR" > /dev/null 2>&1 &
    DOCKER_ARGS+=(-v "$CLIPBOARD_DIR:/run/claudesafe-clipboard:ro")
fi

log_info "starting container ($RUN_IMAGE)..."
exec docker run "${DOCKER_ARGS[@]}" "$RUN_IMAGE" \
    /usr/local/bin/bootstrap.sh "${CLAUDE_ARGS[@]}"
