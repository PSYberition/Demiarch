#!/usr/bin/env bash
# The power menu: the bar's ⏻ button and Super+Escape.
set -euo pipefail

choice=$(printf '%s\n' "Lock" "Log out" "Restart" "Shut down" "Sleep" \
  | wofi --dmenu --prompt "Power" --width 280 --height 260 --cache-file /dev/null) || exit 0

case $choice in
  "Lock")      loginctl lock-session ;;
  "Log out")   hyprctl dispatch 'hl.dsp.exit()' ;;
  "Restart")   systemctl reboot ;;
  "Shut down") systemctl poweroff ;;
  "Sleep")     systemctl suspend ;;
esac
