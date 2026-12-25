#!/bin/bash
# The command tmux runs in its first window; bootstrap.sh passes the agent's
# full command line.

tmux set -p @agent 1
"$@"

# tmux wipes the screen on exit, taking the agent's parting --resume line with
# it; bootstrap.sh prints this file afterwards.
tmux capture-pane -p > "$CLAUDESAFE_LAST_SCREEN" 2> /dev/null
