#!/bin/sh
# Drag a rectangle, then save a picture of it in Pictures and copy it to the clipboard.
# Press Escape while dragging to cancel.
dir=${XDG_PICTURES_DIR:-$HOME/Pictures}
mkdir -p "$dir"
area=$(slurp) || exit 0
file="$dir/screenshot-$(date +%Y%m%d-%H%M%S).png"
grim -g "$area" "$file" || exit 1
wl-copy --type image/png < "$file" 2>/dev/null || true
notify-send -i "$file" "Screenshot saved" "${file##*/} is in Pictures and on the clipboard" 2>/dev/null || true
