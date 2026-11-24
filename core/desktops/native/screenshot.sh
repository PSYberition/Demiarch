#!/bin/sh
# Drag a rectangle, then save a picture of it in Pictures.
dir=${XDG_PICTURES_DIR:-$HOME/Pictures}
mkdir -p "$dir"
grim -g "$(slurp)" "$dir/screenshot-$(date +%Y%m%d-%H%M%S).png"
