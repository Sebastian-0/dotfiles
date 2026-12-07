#!/bin/sh

sleep 0.5

# Icon is based on this site:
# - https://thenounproject.com/icon/geometry-1484969/

screenshot="/tmp/screen.png"
icon="$HOME/.config/i3/lock_icon.png"

scrot "$screenshot"

convert "$screenshot" -filter Gaussian -thumbnail 20% -sample 500% "$screenshot"
convert "$screenshot" "$icon" -gravity center -composite "$screenshot"

# BLANK='#00000000'
# CLEAR='#ffffff22'
# DEFAULT='#00897bE6'
# TEXT='#00897bE6'
# WRONG='#880000bb'
# VERIFYING='#00564dE6'

theme_base='#1E1E2E'
theme_text='#CDD6F4'
theme_red='#F38BA8'
theme_blue='#89B4FA'
colors="${XDG_CONFIG_HOME:-$HOME/.config}/theme/colors.sh"
if [ -f "$colors" ]; then
    . "$colors"
fi

DARK="${theme_base}E6"
BLANK='#00000000'
TEXT="${theme_text}E6"
WRONG="${theme_red}E6"
VERIFYING="${theme_blue}E6"

i3lock \
    --verif-text="" \
    --wrong-text="" \
    --noinput-text="" \
    --time-str="%H:%M" \
    --date-str="" \
    \
    --time-pos="ix:iy-r-20" \
    --ind-pos="x+w/2:y+h/2-13" \
    \
    --time-font="Fira Code Nerd Font SemBd" \
    --time-size=64 \
    --timeoutline-color=$DARK \
    --timeoutline-width=2 \
    \
    --ring-width=4 \
    --radius=105 \
    \
    --insidever-color=$BLANK \
    --ringver-color=$VERIFYING \
    \
    --insidewrong-color=$BLANK \
    --ringwrong-color=$WRONG \
    \
    --inside-color=$BLANK \
    --ring-color=$BLANK \
    --line-color=$BLANK \
    --separator-color=$BLANK \
    \
    --verif-color=$TEXT \
    --wrong-color=$TEXT \
    --time-color=$TEXT \
    --date-color=$TEXT \
    --layout-color=$TEXT \
    --keyhl-color=$DARK \
    --bshl-color=$WRONG \
    \
    --screen 1 \
    --clock \
    --indicator \
    -i "$screenshot" \
    $@

rm "$screenshot"
