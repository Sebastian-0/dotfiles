#!/bin/bash
set -euo pipefail

root="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
config="$HOME/.config"
out="$config/theme"

list() {
    local current=""
    local file
    local name
    if [ -f "$out/current" ]; then
        current="$(cat "$out/current")"
    fi
    for file in "$root"/palettes/*.conf; do
        name="$(basename "$file" .conf)"
        if [ "$name" = "$current" ]; then
            echo "* $name"
        else
            echo "  $name"
        fi
    done
}

render() {
    local palette="$1"
    local tmp="$2"
    local template
    local missing

    if grep -nvE '^(#.*|[a-z0-9_]+ *= *[A-Za-z0-9#_+.-]+ *|)$' "$palette" >&2; then
        echo "The lines above in $palette are not of the form 'key = value'!" >&2
        return 1
    fi
    sed -nE 's/^([a-z0-9_]+) *= *([^ ]+) *$/s|\\{\\{\1\\}\\}|\2|g/p' "$palette" > "$tmp/substitutions.sed"

    mkdir "$tmp/out"
    for template in "$root"/templates/*; do
        sed -E -f "$tmp/substitutions.sed" "$template" > "$tmp/out/$(basename "$template")"
    done

    missing="$(grep -ohE '\{\{[a-z0-9_]+\}\}' "$tmp"/out/* | sort -u | tr '\n' ' ' || true)"
    if [ -n "$missing" ]; then
        echo "$palette does not define: $missing" >&2
        return 1
    fi
}

reload() {
    local sock
    local btop="$config/btop/btop.conf"
    local wallpaper="$config/i3/wallpaper/random.sh"

    . "$out/colors.sh"

    pkill -USR1 -x kitty || true

    # Must be restart: reload does not relaunch polybar
    i3-msg -q restart > /dev/null 2>&1 || true
    if pkill -f "$wallpaper"; then
        # random.sh refuses to start while the old instance is still exiting
        while pgrep -f "$wallpaper" > /dev/null; do
            sleep 0.1
        done
        setsid "$wallpaper" > /dev/null 2>&1 &
    elif [ -f ~/.fehbg ]; then
        sh ~/.fehbg || true
    fi

    for sock in "${XDG_RUNTIME_DIR:-/tmp}"/nvim.*.0; do
        if [ -S "$sock" ]; then
            timeout 2 nvim --server "$sock" --remote-send '<Cmd>ThemeReload<CR>' > /dev/null 2>&1 || true
        fi
    done

    if [ -f "$btop" ]; then
        sed -i "s|^color_theme = .*|color_theme = \"$config/btop/themes/catppuccin_$theme_flavor.theme\"|" "$btop"
    fi
}

if [ $# -eq 0 ]; then
    list
    exit 0
fi
if [ $# -ne 1 ] || [ ! -f "$root/palettes/$1.conf" ]; then
    echo "Usage: theme [name]" >&2
    echo "Available themes:" >&2
    list >&2
    exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

render "$root/palettes/$1.conf" "$tmp"
mkdir -p "$out"
mv "$tmp"/out/* "$out/"
echo "$1" > "$out/current"

reload
