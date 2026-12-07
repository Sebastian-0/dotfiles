#!/bin/bash
set -euo pipefail

. utils.sh

./install_font.sh
./install_theme.sh

echo "This script installs i3, assuming you are running Ubuntu or Manjaro!"
echo ""
if [ -t 0 ]; then read -rp "Press enter to start..."; fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Installing packages..."
if is_ubuntu; then
    sudo apt-get install -y --no-install-recommends i3 feh xss-lock wmctrl scrot picom dunst rofi pulseaudio-utils playerctl brightnessctl polybar stalonetray flameshot imagemagick yad libsass1 python3-virtualenv

    echo "Building i3lock color..."
    if ! which i3lock >&/dev/null; then
        sudo apt-get install -y --no-install-recommends autoconf gcc make pkg-config libpam0g-dev libcairo2-dev libfontconfig1-dev libxcb-composite0-dev libev-dev libx11-xcb-dev libxcb-xkb-dev libxcb-xinerama0-dev libxcb-randr0-dev libxcb-image0-dev libxcb-util-dev libxcb-xrm-dev libxkbcommon-dev libxkbcommon-x11-dev libjpeg-dev libgif-dev

        git clone https://github.com/Raymo111/i3lock-color.git "$tmp/i3lock-color"
        (cd "$tmp/i3lock-color" && ./install-i3lock-color.sh)
    else
        echo "... skipping!"
    fi

    echo "Building clipmenu..."
    if ! which clipmenu >&/dev/null; then
        sudo apt-get install -y --no-install-recommends xsel libxcomposite-dev

        git clone https://github.com/cdown/clipnotify.git "$tmp/clipnotify"
        (cd "$tmp/clipnotify" && sudo make install)

        git clone https://github.com/cdown/clipmenu.git "$tmp/clipmenu"
        (cd "$tmp/clipmenu" && sudo make install)
    else
        echo "... skipping!"
    fi
elif is_arch; then
    # Manjaro (libsass is needed by GTK theming tool)
    sudo pacman -S --needed --noconfirm i3-wm feh wmctrl picom yay dunst rofi clipmenu playerctl brightnessctl polybar stalonetray scrot xss-lock flameshot imagemagick yad libsass python-virtualenv
    sudo yay -S --noconfirm --ask 4 --useask --answerclean All --answerdiff None i3lock-color
else
    echo "Unsupported OS!"
    exit 1
fi

echo "Add sudo privileges to brightnessctl..."
sudo chmod +s "$(which brightnessctl)"

echo "Launch clipmenud service..."
if [ ! -f ~/.config/environment.d/clipmenud.conf ]; then
    mkdir -p ~/.config/environment.d/
    ln -s "$PWD/i3/clipmenu/clipmenud.conf" ~/.config/environment.d/clipmenud.conf
    systemctl enable --user clipmenud.service
    systemctl start --user clipmenud.service
else
    echo "... skipping!"
fi

echo "Install rofi themes..."
if [ ! -f ~/.config/rofi/colors/catppuccin.rasi ]; then
    git clone --depth=1 https://github.com/adi1090x/rofi.git "$tmp/rofi"
    (cd "$tmp/rofi" && ./setup.sh)
    sed -i "s/theme='style-1'/theme='style-3'/g" ~/.config/rofi/powermenu/type-1/powermenu.sh
    sed -i "s|\si3lock|$HOME/.config/i3/scripts/lock.sh|g" ~/.config/rofi/powermenu/type-1/powermenu.sh
else
    echo "... skipping!"
fi
sed -i 's|@import .*|@import "~/.config/theme/rofi.rasi"|g' ~/.config/rofi/launchers/type-4/shared/colors.rasi
sed -i 's|@import .*|@import "~/.config/theme/rofi.rasi"|g' ~/.config/rofi/powermenu/type-1/shared/colors.rasi

echo "Install GTK themes..."
for flavor in mocha latte; do
    if ! compgen -G ~/.local/share/themes/catppuccin-"$flavor"-*/gtk* >&/dev/null; then
        (
            if [ ! -d "$tmp/gtk" ]; then
                git clone --recurse-submodules https://github.com/catppuccin/gtk "$tmp/gtk"
            fi
            cd "$tmp/gtk"
            python3 -m venv venv
            . venv/bin/activate
            pip install -r requirements.txt
            python3 install.py "$flavor" blue
        )
    else
        echo "... skipping $flavor!"
    fi
done

echo "Configure i3..."
symlink_config i3

echo "Configure polybar..."
symlink_config polybar
