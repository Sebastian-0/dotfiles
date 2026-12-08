#!/bin/bash
set -euo pipefail

echo "Install theme switcher..."
mkdir -p ~/.local/bin
ln -fs "$PWD/theme/theme.sh" ~/.local/bin/theme

current=mocha
if [ -f ~/.config/theme/current ]; then
    current="$(cat ~/.config/theme/current)"
fi
theme/theme.sh "$current"
