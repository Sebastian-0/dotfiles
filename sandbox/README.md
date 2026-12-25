# `claudesafe` -- sandboxed Claude Code (and opencode)

Run Claude Code in a Docker container so it can install packages, run scripts,
and edit files freely -- without the host being at risk. The session starts in
auto mode, so genuinely risky calls still surface; pass `--allow-bypass` to skip
permission checks entirely.

`opensafe` runs [opencode](#opencode-opensafe) in the same sandbox instead.

## What it does

- Builds a layered image on top of `ubuntu:24.04` (or a custom base image
  you supply via `.claudesafe/`, see below) with Claude Code (via NodeSource
  apt), git, Python, and `iptables`/`ipset` for network filtering. The runtime
  user is `ubuntu` (UID 1000), remapped at build time to your host UID/GID so
  bind-mounts stay readable on both sides.
- Applies a default-deny firewall at container start, allowlisting only the
  domains in `allowlist.txt` (plus a hardcoded baseline: `api.anthropic.com`,
  npm, GitHub's published IP ranges, etc.) -- unless `--allow-full-internet`.
  `--strict` goes the other way and cuts egress down to Claude Code's own
  endpoints, see [Strict mode](#strict-mode).
- **Bind-mounts `$PWD` at the same path inside the container** -- Claude's
  edits land directly in the current folder on the host, and paths (so also
  project memories) match the host's. No worktree, no copy. Works
  whether or not the folder is a git repo. If you want a throwaway copy,
  make one yourself (`cp -r`, `git worktree`, etc.) and `cd` there first.
- Mounts individual items from your host `~/.claude/` (settings.json,
  CLAUDE.md, statusline-command.sh, skills, plugins, agents, commands)
  read-only at `/workspace/agent-host/` and symlinks them into the
  container's `~/.claude/` so behavior matches your host Claude.
- Mounts `~/.claude/projects/<project>` read-write, so Claude's memory and
  sessions for the current folder are shared with the host.
- Uses a named volume (`claude-home`) for history/cache/sessions **and**
  credentials. The host's `~/.claude/.credentials.json` is never mounted --
  log in once with `claude login` inside the container and the token persists
  in the volume, shared across every container using it. `--fresh` gives an
  ephemeral volume (and a fresh login).
- Uses a separate named volume (`claude-gh`) for `~/.config/gh`, so a
  one-time `gh auth login` inside the sandbox persists across runs. Kept
  separate from `claude-home` so the two auth domains have independent
  lifecycles. The host's `~/.config/gh` is never mounted; the sandbox holds
  its own gh token, revocable separately. `--fresh` also resets this volume.
- Sends GitHub git traffic (even `git@github.com:` remotes) over https with
  that gh token, prompting for `gh auth login` at startup when there is none.
  See [GitHub over the token](#github-over-the-token).
- Optionally, for SSH, forwards a **dedicated** ssh-agent from the host that
  holds a sandbox-only key (passphrase-encrypted, separate from your personal
  key, isolated from your normal agent). It only exists once you run
  `claudesafe --ssh-unlock`. Only the agent socket enters the container, never
  the key material. See [SSH access](#ssh-access) below.

## Per-project customization

Drop a `.claudesafe/` folder in your project root. The sandbox is built in two
layers: **(1)** your base image, **(2)** the claudesafe layer
(`sandbox/Dockerfile`) that adds node + claude-code + the firewall on top and
remaps the `ubuntu` user to your host UID/GID. You supply layer 1; claudesafe
always owns layer 2. The base is assumed to be Debian/Ubuntu-derived with a
`ubuntu` user.

Three ways to supply the base:

- **Nothing** -- defaults to `ubuntu:24.04`.

- **`.claudesafe/Dockerfile`** -- a plain Dockerfile claudesafe builds and
  uses as the base. Just `FROM` whatever you want and install your tools; no
  `ARG BASE`, no sudoers, no firewall, no remap. Claudesafe adds those.

  ```dockerfile
  FROM ubuntu:24.04
  ARG ZIG_VERSION=0.16.0

  RUN apt-get update \
      && apt-get install -y --no-install-recommends curl xz-utils \
      && rm -rf /var/lib/apt/lists/*

  USER ubuntu
  RUN curl -fsSL https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz \
        | tar -xJ -C $HOME
  ENV PATH="/home/ubuntu/zig-x86_64-linux-${ZIG_VERSION}:${PATH}"
  ```

- **`.claudesafe/base-image.sh`** -- a script that prints the base image name
  on stdout. The last non-empty line of stdout is taken as the image name; any
  other output (progress logs, etc.) is ignored. Use this when the image has
  a dynamic tag or is produced by an external build:

  ```bash
  #!/bin/bash
  set -euo pipefail
  just ci::build-image >&2
  cat .cache/intui-build-image.txt
  ```

  The script runs with `cwd` set to the project root, so relative paths and
  project commands (like `just ...`) just work. If both `Dockerfile` and
  `base-image.sh` exist, `base-image.sh` wins.

- **`.claudesafe/mounts`** -- one extra `-v` per line, comments with `#`.
  `~` and `$VARS` are expanded.

  ```
  # build cache outside the project
  ~/.cache/ccache:/home/ubuntu/.cache/ccache
  $HOME/models:/models:ro
  ```

## Install

```bash
./install.sh            # symlinks launch.sh to ~/.local/bin/{claudesafe,opensafe}
```

This also installs bash completion for the flags (as
`~/.local/share/bash-completion/completions/{claudesafe,opensafe}`); it scrapes them from
`launch.sh`'s usage header, so new flags complete on their own.

Open a new shell (or `source ~/.bashrc`). The first `claudesafe` invocation
triggers the image build (a few minutes; cached afterwards).

## Usage

```bash
claudesafe                           # interactive Claude in $PWD
claudesafe --shell                   # drop to bash inside the container
claudesafe --fresh                   # ephemeral ~/.claude volume
claudesafe --rebuild                 # rebuild the image
claudesafe --no-build                # run the last built image, skip all builds
claudesafe --strict                  # only Claude Code's own endpoints reach out
claudesafe --allow-docker            # expose the host Docker socket (DANGEROUS)
claudesafe --allow-bypass            # skip all permission checks
claudesafe --allow-full-internet     # skip the firewall (DANGEROUS)
claudesafe -p "do the thing"         # unrecognized args go to `claude`
opensafe                             # interactive opencode, same flags
```

Claude runs in tmux with the prefix `C-Space`: `C-Space c` opens a shell in
the same container, behind the same firewall. The orange status bar tells it
apart from intui-sandbox's (blue) and a host tmux. The container ends when every
window is closed; detaching is unbound. `-p`/`--print` and runs without a
terminal skip tmux.

Ctrl+V pastes a clipboard image as in a host session. The container's `xclip`
is a stand-in that asks a small server launch.sh runs on the host
(`clipboard-server.py`, needs `python3` and `xclip` or `wl-paste`), which only
ever hands out image types, never clipboard text.

Warnings and errors are tagged `[WARNING]`/`[ERROR]` and colored when the output
is a terminal; set `NO_COLOR` to suppress the color.

## Opting into extra capabilities

`--allow-*` flags relax the sandbox for a single run; nothing is persisted, so
the next `claudesafe` is back to the defaults.

- `--allow-docker` -- bind-mounts `/var/run/docker.sock`. Talking to the host
  Docker daemon is equivalent to being root on the host (the container can
  start a privileged container that mounts `/`), so use it only for tasks that
  genuinely have to drive Docker, and only when you trust the session.
- `--strict` -- the one flag that *tightens* things: only Claude Code's own
  endpoints stay reachable. See [Strict mode](#strict-mode).
- `--allow-full-internet` -- skips `init-firewall.sh`, leaving egress
  unfiltered. The allowlist is the main thing standing between a prompt
  injection (or a compromised dependency) and your repo leaving the machine, so
  prefer adding the domain you need to `allowlist.txt`; reach for this only when
  you don't know the domains up front, e.g. a dependency install that fans out
  across mirrors.
- `--allow-bypass` -- starts Claude with `--dangerously-skip-permissions`
  instead of auto mode. Nothing is classified and nothing is asked, which is
  what you want for a long unattended run -- including `-p "..."`, where
  there is nobody around to answer a permission prompt. Without it, bypass is
  still available to switch into mid-session with shift+tab.

## Strict mode

`claudesafe --strict` is the opposite of `--allow-full-internet`: egress is cut
down to the endpoints Claude Code itself uses, and nothing else. For a session
where Claude reads a repo full of untrusted content, it removes essentially
every route the repo could take out of the machine.

What stays reachable:

- `api.anthropic.com` (the model), `console.anthropic.com` and `claude.ai`
  (the OAuth login flow), `statsig.*` and `sentry.io` (feature flags and error
  reporting), `registry.npmjs.org` (Claude Code's own updates).
- DNS, but only to the resolvers in the container's `/etc/resolv.conf` --
  queries to an arbitrary server are themselves a way to send data out.

What is dropped compared to a normal run:

- Everything in `allowlist.txt` -- the file is ignored, not merged.
- GitHub's IP ranges, so `git`/`gh` over HTTPS cannot reach github.com.
- Outbound SSH (port 22), so `git push`/`git pull` over SSH are out too. The
  sandbox ssh-agent isn't forwarded at all in this mode, so there's no
  passphrase prompt either.
- The host/bridge network, so services on the host and in sibling containers
  are unreachable.
- IPv6, which the normal ruleset doesn't filter at all.

The trade-off is that package installs, `apt`, anything git-remote, and
Claude's own `WebFetch` stop working -- do that work in a normal run, then
re-enter with `--strict` for the part where Claude chews on untrusted input.

`--strict` and `--allow-full-internet` are mutually exclusive; `--allow-docker`
is allowed but warned about, since the host daemon can undo the whole thing.

## opencode (`opensafe`)

`opensafe` is `launch.sh` under another name: same image (it has both agents),
same flags, firewall, gh volume and SSH key. What differs:

- Config: items from `~/.config/opencode/` (`opencode.json(c)`, `AGENTS.md`,
  `rules.md`, `cli.json`, `skills`, `agents`, `commands`, `plugins`) are
  mounted read-only and linked into the container's `~/.config/opencode/`.
  `service.json` is not: it holds the host service's password.
- State: the `opencode-data` volume at `~/.local/share/opencode` holds the
  login and the session database. Log in to OpenCode Zen with `/connect` on
  first run. Sessions are not shared with the host: its database holds every
  project's sessions and its login, and the host service keeps it open. To
  move one session in, export it into the project folder and import it in the
  container (the reverse works the same way); delete the file afterwards, it
  holds the whole conversation:

  ```bash
  opencode session export ses_xxxx > session.json   # on the host, in $PWD
  opensafe --shell
  opencode session import session.json              # in the container
  ```
- Permissions: opencode has no auto mode, so the image's
  `/etc/opencode/opencode.json` allows every action. It loads after your own
  config, so its rule wins; `--allow-bypass` changes nothing.
- Firewall baseline and `--strict`: `opencode.ai` (Zen, login, updates),
  `models.dev` (model catalog), `registry.npmjs.org`.
- Non-interactive: `opensafe run "..."` skips tmux.

## Customizing the allowlist

Edit `allowlist.txt`. One domain per line. No rebuild needed -- the file is
mounted fresh each run.

If you need broader access for a specific session only, drop additional
domains into `allowlist.txt` and run `claudesafe`; revert the file after. To
turn filtering off altogether for one run, use `--allow-full-internet`; to
ignore the file and allow only Claude Code's endpoints, use `--strict`.

## What's NOT exposed to the container

- `~/.claude/history.jsonl` (conversation PII)
- `~/.claude/projects/` other than the current project's own folder, and
  `sessions/`, `cache/`, `backups/`, `file-history/`
- `~/.config/gh` (the sandbox uses its own `gh` identity in `claude-gh`)
- `~/.ssh` and your personal SSH key (the sandbox uses its own dedicated key;
  only that key's agent socket is forwarded in, never any key material)
- Anything outside `$PWD` and the read-only agent-host mounts
- The Docker socket (no docker-in-docker) unless `--allow-docker` is passed
- Clipboard text. Clipboard *images* are readable, see Usage

Note: `$PWD` is mounted **read-write**. Claude can create, modify, and delete
files in the current folder. Everything outside it is unreachable.

## Authentication

The host's Anthropic token is never exposed to the container. On first run
(or after `--fresh`), Claude will prompt you to log in; the credentials land
in the `claude-home` named volume at `/home/node/.claude/.credentials.json`
and are reused by every subsequent container sharing that volume.

If you'd rather pass an API key instead, export `ANTHROPIC_API_KEY` on the
host before running `claudesafe` -- it's forwarded into the container and
overrides the OAuth flow.

For GitHub access, `bootstrap.sh` runs `gh auth login` at startup whenever
the sandbox has no token (skipped under `--strict`). The token lands in the `claude-gh` named volume and is reused by every container that
shares it. The host's `~/.config/gh` is never mounted, so the sandbox token
is a distinct identity -- scope it down or revoke it independently of your
host token from GitHub's settings page.

## GitHub over the token

Once the sandbox has a gh token, `bootstrap.sh` rewrites `git@github.com:`
and `ssh://git@github.com/` to `https://github.com/` in the container's
global git config, with `gh auth git-credential` as the credential helper.
`.git/config` keeps the ssh URL, so the host keeps using ssh for the same
checkout. If the startup login fails or is cancelled, the session still
starts, just without GitHub access.

## SSH access

SSH is optional: GitHub doesn't need it. It is for other hosts reached over
ssh, and nothing about it happens unless you run `claudesafe --ssh-unlock`.
The sandbox authenticates over SSH with a **dedicated key** that lives on the
host, separate from your personal key. The key material never enters the
container -- `launch.sh` loads it into its own ssh-agent on the host and
forwards only the agent *socket* in (`SSH_AUTH_SOCK -> /ssh-agent.sock`). The
container can ask the agent to sign while the key is unlocked, but cannot read
the key itself.

**First `--ssh-unlock`.** `launch.sh` generates `~/.ssh/claudesafe_ed25519`
on the host and prompts for a passphrase (the key is encrypted at rest), then prints the
public key:

```
[claudesafe] Register this public key on GitHub (Settings > SSH keys):
ssh-ed25519 AAAA... claudesafe-sandbox
```

Copy it into GitHub (Settings > SSH and GPG keys). Add it as a **signing key**
too if you want the sandbox's commits to show as verified. It's a distinct,
independently-revocable identity -- it can't authenticate or sign as *you*.

**Unlocking.** `claudesafe --ssh-unlock` starts a dedicated ssh-agent (kept
separate from your personal agent, so the personal key is never reachable)
and adds the key to it, prompting for the passphrase. The key is added with a
timeout (`CLAUDESAFE_SSH_EXPIRY`, default 10h) and auto-expires like the
personal-key workflow. A launch never prompts: it forwards the agent if one is
running, locked or not, and starts without SSH otherwise.

**Re-unlocking after the timeout.** Unlocking is always host-side -- the
container only has the forwarded socket, never the key or passphrase. Run
`claudesafe --ssh-unlock` from another host terminal: it re-adds the key to the
same persistent agent, and because a running container forwards that same
socket, SSH works again immediately. A session started while no agent was
running has no socket, so it needs a restart to get SSH.

Under `--strict` none of this applies: outbound SSH is blocked, so the agent
socket isn't forwarded.

The firewall already allows outbound port 22, and `bootstrap.sh` pre-trusts
GitHub's host key, so SSH to GitHub works with no prompts when there is no gh
token. To rotate the key, delete `~/.ssh/claudesafe_ed25519*` on the host (the
next `--ssh-unlock` regenerates it; re-register on GitHub).

Why a dedicated key + agent rather than the simpler alternatives? Forwarding
your *personal* agent would expose your real identity (it signs your commits
and authenticates everywhere your key is trusted). Storing a dedicated key
*inside* the container would leave it plaintext, never-expiring, and
exfiltratable. This approach is the union of the good properties: separate
revocable identity, encrypted at rest, time-boxed, and key material kept out
of the container.
