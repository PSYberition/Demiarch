#!/usr/bin/env bash
# Start or toggle the HyprPanel bar on every monitor.
#
#   bar.sh start    start the bar (hidden if ~/.config/hypr/bar.hide exists)
#   bar.sh toggle   hide or show the bar (starts it if needed); Super+B
#   bar.sh show     show the bar on every monitor
#   bar.sh hide     hide the bar on every monitor
#
# Create the empty file ~/.config/hypr/bar.hide to start with the bar hidden.
# Super+B still shows it until you log in again.
set -euo pipefail

hide_file=${XDG_CONFIG_HOME:-$HOME/.config}/hypr/bar.hide
runtime_dir=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}

hyprpanel_running() {
  [[ -S $runtime_dir/astal/hyprpanel.sock || -S $runtime_dir/ags/hyprpanel.sock ]]
}

wait_for_hyprpanel() {
  local i=0
  while (( i < 50 )); do
    if hyprpanel_running && hyprpanel lw >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.1
    i=$((i + 1))
  done
  echo "hyprpanel did not start" >&2
  return 1
}

start_hyprpanel() {
  command -v hyprpanel >/dev/null || { echo "hyprpanel is not installed" >&2; return 1; }
  if hyprpanel_running; then
    return 0
  fi
  hyprpanel >/dev/null 2>&1 &
  disown
  wait_for_hyprpanel
}

# Bar window names (bar-0, bar-1, ...) from HyprPanel, or from Hyprland's monitor IDs.
bar_names() {
  local name line
  if hyprpanel_running; then
    while IFS= read -r name; do
      [[ $name == bar-* ]] && printf '%s\n' "$name"
    done < <(hyprpanel lw 2>/dev/null || true)
  fi
  if command -v hyprctl >/dev/null; then
    while IFS= read -r line; do
      if [[ $line =~ \(ID[[:space:]]+([0-9]+)\) ]]; then
        printf 'bar-%s\n' "${BASH_REMATCH[1]}"
      fi
    done < <(hyprctl monitors 2>/dev/null || true)
  fi
}

unique_bars() {
  local -A seen=()
  local name
  while IFS= read -r name; do
    [[ -n $name && -z ${seen[$name]+x} ]] || continue
    seen[$name]=1
    printf '%s\n' "$name"
  done
}

window_visible() {
  case $(hyprpanel iwv "$1" 2>/dev/null || true) in
    true|True|1) return 0 ;;
    *) return 1 ;;
  esac
}

set_bars() {
  local action=$1 name
  local -a bars=()
  mapfile -t bars < <(bar_names | unique_bars)
  if (( ${#bars[@]} == 0 )); then
    echo "no HyprPanel bars found" >&2
    return 1
  fi
  for name in "${bars[@]}"; do
    case $action in
      toggle) hyprpanel t "$name" >/dev/null ;;
      show) window_visible "$name" || hyprpanel t "$name" >/dev/null ;;
      hide) window_visible "$name" && hyprpanel t "$name" >/dev/null ;;
      *) echo "unknown action: $action" >&2; return 1 ;;
    esac
  done
}

cmd=${1:-toggle}
case $cmd in
  start)
    start_hyprpanel
    if [[ -e $hide_file ]]; then
      # The socket can be up a moment before the bar windows exist.
      i=0
      while (( i < 30 )) && ! bar_names | grep -q '^bar-'; do
        sleep 0.1
        i=$((i + 1))
      done
      set_bars hide
    fi
    ;;
  toggle)
    if hyprpanel_running; then
      set_bars toggle
    else
      start_hyprpanel
    fi
    ;;
  show)
    start_hyprpanel
    set_bars show
    ;;
  hide)
    if hyprpanel_running; then
      set_bars hide
    fi
    ;;
  *)
    echo "Usage: ${0##*/} {start|toggle|show|hide}" >&2
    exit 1
    ;;
esac
