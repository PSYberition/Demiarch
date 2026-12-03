# shellcheck shell=bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Desktop profiles. Source from packages.sh (which install.sh and demiarch install both load):
#   source "$DEMIARCH_ROOT/lib/desktop.sh"
#
# A desktop profile is a folder in core/desktops/<name>/ with a profile.conf. Its links put
# small Hyprland Lua layers (most of them in core/desktops/shared/), a Waybar and a swaync
# config into ~/.config. The hardware layer (~/.config/hypr/hardware.lua) is generated here
# from detected hardware and is not part of the repo.
#
#   standard  Windows-style: floating windows, Alt+Tab, a taskbar along the bottom (default)
#   tiling    PSY's keyboard-driven tiling Hyprland, with a top bar Super+B hides
#   none      no desktop at all (handled by the installer; there is no folder)
#
# "native", the name of the old tiling profile, still works and means tiling.
# ──────────────────────────────────────────────────────────────────────────────────────────────

# shellcheck source=core/lib/hardware.sh
source "$DEMIARCH_ROOT/lib/hardware.sh"

# hardware_ensure: fill HW_* for the machine we are standing on. Safe to call again.
hardware_ensure() {
  hardware_detect
  hardware_choose_gpu_packages
}

# config_user: the account whose home receives config. DEMIARCH_USER wins, then the
# account running this, then the account that used sudo.
config_user() {
  if [[ -n ${DEMIARCH_USER:-} ]]; then printf '%s' "$DEMIARCH_USER"; return 0; fi
  if [[ $EUID -ne 0 ]]; then printf '%s' "${USER:-}"; return 0; fi
  if [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]]; then printf '%s' "$SUDO_USER"; return 0; fi
  die "set DEMIARCH_USER to the account that should receive the desktop config"
}

# config_home: that account's home directory.
config_home() {
  local user=${1:-} home
  if [[ -z $user ]]; then user=$(config_user); fi
  if [[ $user == "${USER:-}" && $EUID -ne 0 && -n ${HOME:-} ]]; then printf '%s' "$HOME"; return 0; fi
  home=$(getent passwd "$user" | cut -d: -f6)
  [[ -n $home ]] || die "there is no account named $user"
  printf '%s' "$home"
}

# ensure_user_dir DIR: create DIR, and when this runs as root hand the new directories
# under the account's home back to that account.
ensure_user_dir() {
  local dir=$1 user home group current
  install -d "$dir"
  [[ $EUID -eq 0 ]] || return 0
  user=$(config_user)
  home=$(config_home "$user")
  [[ $dir == "$home"/* ]] || return 0
  group=$(id -gn "$user")
  current=$dir
  while [[ $current == "$home"/* ]]; do
    chown "$user:$group" "$current"
    current=$(dirname "$current")
  done
}

# conf_get FILE KEY: the value of one KEY="value" line. Empty when the key is absent.
# Read as text, not sourced, so a module file cannot change the installer's variables.
conf_get() {
  local file=$1 key=$2 line value
  [[ -f $file ]] || return 1
  # -m 1 stops after one match. A pipe to head would be a SIGPIPE under pipefail, and the
  # value would come back empty.
  line=$(grep -m 1 -E "^${key}=" "$file" || true)
  value=${line#*=}
  if [[ $value == \"*\" ]]; then value=${value#\"}; value=${value%\"}; fi
  printf '%s' "$value"
}

# desktop_profile_name NAME: the current name of a profile. native was the tiling desktop.
desktop_profile_name() {
  case $1 in
    native) printf 'tiling' ;;
    *)      printf '%s' "$1" ;;
  esac
}

# desktop_profile_get NAME KEY: one value from a profile.conf.
desktop_profile_get() {
  local name
  name=$(desktop_profile_name "$1")
  local file=$DEMIARCH_ROOT/desktops/$name/profile.conf
  [[ $name =~ ^[a-z][a-z0-9-]*$ && $name != shared && -f $file ]] || return 1
  conf_get "$file" "$2"
}

desktop_profile_modules() { desktop_profile_get "$1" modules; }
desktop_profile_links() { desktop_profile_get "$1" links; }

# desktop_profile_ready NAME: fail, and say why, when the profile or one of its files is missing.
desktop_profile_ready() {
  local name=$1 module pair
  desktop_profile_get "$name" title >/dev/null || { echo "there is no desktop profile called $name"; return 1; }
  for module in $(desktop_profile_modules "$name"); do
    [[ -f $DEMIARCH_ROOT/packages/$module.conf ]] || { echo "the $name profile lists a missing module: $module"; return 1; }
  done
  for pair in $(desktop_profile_links "$name"); do
    [[ $pair == *:* && -f $DEMIARCH_ROOT/desktops/${pair%%:*} ]] \
      || { echo "the $name profile is missing ${pair%%:*}"; return 1; }
  done
}

# lua_quote TEXT: a double-quoted Lua string.
lua_quote() {
  local text=$1
  text=${text//\\/\\\\}
  text=${text//\"/\\\"}
  text=${text//$'\n'/}
  printf '"%s"' "$text"
}

# desktop_machine_text: print the generated Hyprland machine layer.
desktop_machine_text() {
  local keymap natural index name mode position pair key value number=0
  hardware_ensure
  keymap=${DEMIARCH_KEYMAP:-}
  if [[ -z $keymap && -f /etc/vconsole.conf ]]; then
    keymap=$(sed -n 's/^KEYMAP=//p' /etc/vconsole.conf | head -n1)
  fi
  keymap=${keymap:-us}
  natural=false
  [[ $HW_CHASSIS == laptop && $HW_TOUCHPAD == yes ]] && natural=true

  cat <<'EOF'
-- Hardware: generated by Demiarch from this computer.
-- Monitors and graphics settings for this machine live here.
-- The other files are the shared desktop. Delete this file and run
-- "demiarch install hyprland" again to generate it once more.
EOF

  # Cursor size is the visuals layer. Graphics environment variables are this machine.
  if [[ -n $HW_HYPRLAND_ENV ]]; then
    echo
    echo "-- This computer's graphics. Set only when that GPU drives the screens."
    for pair in $HW_HYPRLAND_ENV; do
      key=${pair%%=*}
      value=${pair#*=}
      printf 'hl.env(%s, %s)\n' "$(lua_quote "$key")" "$(lua_quote "$value")"
    done
    if [[ $HW_HYPRLAND_ENV == *LIBVA_DRIVER_NAME=nvidia* ]]; then
      echo 'hl.env("NVD_BACKEND", "direct")'
    fi
  fi

  # A virtual machine has no real GPU. Software rendering gets Hyprland onto the screen.
  if [[ $HW_VIRTUALIZATION != none ]]; then
    echo
    echo "-- Virtual machine: draw with the software renderer."
    echo 'hl.env("LIBGL_ALWAYS_SOFTWARE", "1")'
    echo 'hl.env("WLR_NO_HARDWARE_CURSORS", "1")'
  fi

  echo
  echo "-- Monitors connected when this was generated."
  if (( HW_MONITOR_COUNT == 0 )); then
    cat <<'EOF'
hl.monitor({
  output = "",
  mode = "preferred",
  position = "auto",
  scale = "auto",
})
EOF
  fi
  for index in "${!HW_MONITOR[@]}"; do
    number=$(( number + 1 ))
    # MONITOR_n is "connector mode place". The mode is WIDTHxHEIGHT, or unknown.
    read -r name mode _ <<< "${HW_MONITOR[index]}"
    if [[ $mode =~ ^[0-9]+x[0-9]+$ ]]; then
      mode=$(lua_quote "$mode")
    else
      mode='"preferred"'
    fi
    if (( number == 1 )); then position='"0x0"'; else position='"auto-right"'; fi
    cat <<EOF
hl.monitor({
  output = $(lua_quote "$name"),
  mode = $mode,
  position = $position,
  scale = "auto",
})
EOF
  done

  # Returned to the input layer (the keymap, and whether touchpad scrolling is reversed).
  # It has to come last: a return ends the file.
  cat <<EOF

return {
  keymap = $(lua_quote "$keymap"),
  natural_scroll = $natural,
}
EOF
}

# desktop_write_machine: write the hardware layer, ~/.config/hypr/hardware.lua. Leave an
# existing file alone unless DEMIARCH_REGENERATE_MACHINE=1, so a later install does not wipe
# an edit.
desktop_write_machine() {
  local home file user group
  home=$(config_home)
  file=$home/.config/hypr/hardware.lua
  if [[ -e $file && -z ${DEMIARCH_REGENERATE_MACHINE:-} ]]; then
    printf 'hardware layer already exists, leaving %s\n' "$file"
    return 0
  fi
  if [[ -n ${DEMIARCH_DRY_RUN:-} ]]; then
    printf 'would write the hardware layer to %s\n' "$file"
    return 0
  fi
  ensure_user_dir "$home/.config/hypr"
  desktop_machine_text > "$file"
  if [[ $EUID -eq 0 ]]; then
    user=$(config_user)
    group=$(id -gn "$user")
    chown "$user:$group" "$file"
  fi
  printf 'wrote the hardware layer to %s\n' "$file"
}

# desktop_link_profile NAME: symlink the profile's files into ~/.config. Each link is
# "file in core/desktops:path under ~/.config".
desktop_link_profile() {
  local name=$1 home source dest pair user group
  home=$(config_home)
  if [[ $EUID -eq 0 ]]; then user=$(config_user); group=$(id -gn "$user"); fi
  for pair in $(desktop_profile_links "$name"); do
    source=$DEMIARCH_ROOT/desktops/${pair%%:*}
    dest=$home/.config/${pair#*:}
    [[ -f $source ]] || die "the $name profile is missing ${pair%%:*}"
    if [[ -n ${DEMIARCH_DRY_RUN:-} ]]; then
      printf 'would link %s -> %s\n' "$dest" "$source"
      continue
    fi
    ensure_user_dir "$(dirname "$dest")"
    ln -sfn "$source" "$dest"
    if [[ $EUID -eq 0 ]]; then chown -h "$user:$group" "$dest"; fi
  done
}

# desktop_apply NAME: put a profile in place for the account, including the hardware layer.
desktop_apply() {
  local name=$1
  desktop_profile_get "$name" title >/dev/null || die "there is no desktop profile called $name"
  desktop_link_profile "$name"
  desktop_write_machine
}

# desktop_nvidia_modeset: NVIDIA needs modeset or Hyprland has no display. The open driver
# package usually ships this itself; write it if nothing has.
desktop_nvidia_modeset() {
  local file=/etc/modprobe.d/nvidia-demiarch.conf
  hardware_ensure
  [[ -n $HW_NVIDIA_DRIVER ]] || return 0
  if grep -Rqs 'nvidia_drm.*modeset=1' /etc/modprobe.d /usr/lib/modprobe.d 2>/dev/null; then
    return 0
  fi
  if [[ -n ${DEMIARCH_DRY_RUN:-} ]]; then
    echo "would set nvidia_drm modeset=1"
    return 0
  fi
  if [[ $EUID -ne 0 ]]; then
    sudo tee "$file" >/dev/null <<'EOF'
options nvidia_drm modeset=1
EOF
  else
    printf 'options nvidia_drm modeset=1\n' > "$file"
  fi
  echo "set nvidia_drm modeset=1 so the NVIDIA driver can run Hyprland"
}

# desktop_session_env: variables the Hyprland process itself needs, before it starts.
# hl.env inside the config is too late for the renderer. The login screen runs a small
# wrapper that reads this file, then starts Hyprland.
desktop_session_env() {
  hardware_ensure
  local pair key value
  if [[ -n ${DEMIARCH_DRY_RUN:-} ]]; then
    echo "would write /etc/demiarch/session.env for the Hyprland session"
    return 0
  fi
  install -d /etc/demiarch
  {
    echo '# Generated by Demiarch. Read by the Hyprland session before it starts.'
    if [[ $HW_VIRTUALIZATION != none ]]; then
      echo 'LIBGL_ALWAYS_SOFTWARE=1'
      echo 'WLR_NO_HARDWARE_CURSORS=1'
    fi
    for pair in $HW_HYPRLAND_ENV; do
      printf '%s\n' "$pair"
    done
    if [[ $HW_HYPRLAND_ENV == *LIBVA_DRIVER_NAME=nvidia* ]]; then
      echo 'NVD_BACKEND=direct'
    fi
  } > /etc/demiarch/session.env
  install -d /usr/local/bin /usr/share/wayland-sessions
  cat > /usr/local/bin/demiarch-session <<'EOF'
#!/bin/bash
# Start Hyprland with the graphics settings detected for this computer.
set -a
# shellcheck disable=SC1091
[[ -f /etc/demiarch/session.env ]] && source /etc/demiarch/session.env
set +a
if [[ -x /usr/bin/start-hyprland ]]; then exec /usr/bin/start-hyprland
else exec /usr/bin/Hyprland
fi
EOF
  chmod 755 /usr/local/bin/demiarch-session
  cat > /usr/share/wayland-sessions/demiarch-hyprland.desktop <<'EOF'
[Desktop Entry]
Name=Hyprland
Comment=Demiarch desktop
Exec=/usr/local/bin/demiarch-session
Type=Application
DesktopNames=Hyprland
EOF
}

# desktop_install_hyprland: what the hyprland module runs after its packages are in place.
# Without DEMIARCH_PROFILE it puts the standard desktop in place.
desktop_install_hyprland() {
  local profile
  profile=$(desktop_profile_name "${DEMIARCH_PROFILE:-standard}")
  [[ $profile == none ]] && return 0
  desktop_apply "$profile"
  desktop_nvidia_modeset
  desktop_session_env
}

# desktop_ly_setup: a TUI login that offers the Hyprland session.
# Arch's ly package ships ly@.service. Upstream and the ArchWiki enable it on tty2 and
# disable getty@tty2.service, because both would otherwise own that TTY. Sessions in
# /usr/share/wayland-sessions (including demiarch-hyprland.desktop) are picked up automatically.
desktop_ly_setup() {
  local file=/etc/ly/config.ini
  local src=$DEMIARCH_ROOT/packages/ly/config.ini
  [[ -f $src ]] || die "missing the default ly config: $src"
  if [[ -n ${DEMIARCH_DRY_RUN:-} ]]; then
    echo "would write $file (Tokyo Night colormix login)"
    echo "would disable getty@tty2.service"
    return 0
  fi
  # ly@tty2.service already Conflicts= with getty on the same TTY; disabling getty avoids a race.
  # Disable a leftover sddm unit if an older install still has it, so only ly greets.
  if [[ $EUID -eq 0 ]]; then
    install -d /etc/ly
    install -m 644 "$src" "$file"
    systemctl disable getty@tty2.service || true
    if [[ -e /usr/lib/systemd/system/sddm.service ]]; then
      systemctl disable sddm.service || true
    fi
  else
    sudo install -d /etc/ly
    sudo install -m 644 "$src" "$file"
    sudo systemctl disable getty@tty2.service || true
    if [[ -e /usr/lib/systemd/system/sddm.service ]]; then
      sudo systemctl disable sddm.service || true
    fi
  fi
}

# desktop_user_dirs: the usual folders (Documents, Downloads, Pictures), as that account.
desktop_user_dirs() {
  local user home
  [[ -n ${DEMIARCH_DRY_RUN:-} ]] && { echo "would create the default home folders"; return 0; }
  command -v xdg-user-dirs-update >/dev/null || return 0
  user=$(config_user)
  home=$(config_home "$user")
  if [[ $EUID -eq 0 ]]; then
    sudo -u "$user" env HOME="$home" xdg-user-dirs-update || warn "could not create the default home folders"
  else
    xdg-user-dirs-update || warn "could not create the default home folders"
  fi
}
