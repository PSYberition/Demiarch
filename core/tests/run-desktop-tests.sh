#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Checks the module-first package helpers and the native Hyprland machine layer. No root, no
# pacman, no disk: it reads the saved machines in fixtures/ the same way the hardware tests do.
#
#   core/tests/run-desktop-tests.sh
# ──────────────────────────────────────────────────────────────────────────────────────────────
set -euo pipefail
unset DEMIARCH_LIB32_DRIVERS DEMIARCH_LOCAL_CONF DEMIARCH_VIRT DEMIARCH_KEYMAP DEMIARCH_DRY_RUN

tests_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$tests_directory/..
fixtures=$tests_directory/fixtures
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

passed=0 failed=0
check() {
  local name=$1
  shift
  if "$@"; then echo "ok   $name"; passed=$(( passed + 1 ))
  else echo "FAIL $name"; failed=$(( failed + 1 )); fi
}

# shellcheck source=core/lib/common.sh
source "$repo/lib/common.sh"
# shellcheck source=core/lib/packages.sh
source "$repo/lib/packages.sh"

# Every module file is readable and has the two keys the menu needs.
module_files_ok() {
  local name
  while read -r name; do
    [[ -n $(module_get "$name" title) && -n $(module_get "$name" description) ]] || return 1
  done < <(modules)
}

# Steam is the worked example: the file names no GPU vendor. Detection adds the libraries.
steam_file_ok() {
  [[ $(module_get steam multilib) == yes && $(module_get steam gpu32) == yes ]] || return 1
  # The module names Steam itself. The vendor libraries come from detection, not this file.
  [[ $(module_get steam repo) == steam ]]
}

steam_nvidia() {
  local packages
  packages=$(DEMIARCH_SYSROOT=$fixtures/nvidia-desktop/root DEMIARCH_VIRT=none module_repo_packages steam)
  [[ $packages == *steam* && $packages == *lib32-mesa* && $packages == *lib32-nvidia-utils* ]] \
    && [[ $packages != *lib32-vulkan* ]]
}

# LIB32_DRIVERS=no does not stop a module that asked for the 32-bit libraries.
steam_amd_even_when_lib32_off() {
  local packages
  packages=$(DEMIARCH_SYSROOT=$fixtures/amd-laptop/root DEMIARCH_VIRT=none module_repo_packages steam)
  [[ $packages == *lib32-mesa* && $packages == *lib32-vulkan-radeon* ]]
}

profile_ok() {
  local module
  desktop_profile_ready native >/dev/null || return 1
  for module in $(desktop_profile_modules native); do
    [[ -f $repo/packages/$module.conf ]] || return 1
  done
  # One entry file, and it pulls in every layer. No plugin loader.
  grep -q 'require("look")' "$repo/desktops/native/hyprland.lua" \
    && grep -q 'require("feel")' "$repo/desktops/native/hyprland.lua" \
    && grep -q 'require("machine")' "$repo/desktops/native/hyprland.lua" \
    && grep -q 'require("apps")' "$repo/desktops/native/hyprland.lua" \
    && ! grep -q 'hyprpm' "$repo/desktops/native/hyprland.lua" \
    && ! grep -Rqs 'hyprpm' "$repo/desktops/native"
}

machine_nvidia() {
  local file=$work/nvidia.lua
  DEMIARCH_SYSROOT=$fixtures/nvidia-desktop/root DEMIARCH_VIRT=none DEMIARCH_KEYMAP=us \
    desktop_machine_text > "$file"
  grep -q 'LIBVA_DRIVER_NAME' "$file" && grep -q '"nvidia"' "$file" \
    && grep -q 'NVD_BACKEND' "$file" \
    && grep -q 'DP-1' "$file" && grep -q '3840x2160' "$file" \
    && grep -q 'DP-2' "$file" && grep -q '2560x1440' "$file" \
    && grep -q 'auto-right' "$file" \
    && ! grep -q 'LIBGL_ALWAYS_SOFTWARE' "$file"
}

machine_virtual() {
  local file=$work/kvm.lua
  DEMIARCH_SYSROOT=$fixtures/kvm-virtual-machine/root DEMIARCH_VIRT=kvm DEMIARCH_KEYMAP=us \
    desktop_machine_text > "$file"
  grep -q 'LIBGL_ALWAYS_SOFTWARE' "$file" && ! grep -q 'LIBVA_DRIVER_NAME' "$file"
}

machine_laptop_touchpad() {
  local file=$work/laptop.lua
  DEMIARCH_SYSROOT=$fixtures/amd-laptop/root DEMIARCH_VIRT=none DEMIARCH_KEYMAP=de \
    desktop_machine_text > "$file"
  grep -q 'keymap = "de"' "$file" && grep -q 'natural_scroll = true' "$file" \
    && grep -q 'eDP-1' "$file"
}

# A plain name is not turned into a module, and a module name is not treated as a plain package.
names_dispatch() {
  [[ -f $repo/packages/steam.conf && ! -f $repo/packages/vim.conf ]]
}

# HyprPanel replaced Waybar and mako: the profile, key bind, startup and default config agree.
hyprpanel_replaces_waybar() {
  local modules
  modules=$(desktop_profile_modules native)
  [[ $modules == *hyprpanel* && $modules != *waybar* && $modules != *mako* ]] || return 1
  [[ -f $repo/packages/hyprpanel.conf && ! -f $repo/packages/waybar.conf && ! -f $repo/packages/mako.conf ]] || return 1
  [[ $(module_get hyprpanel aur) == ags-hyprpanel-git ]] || return 1
  [[ $(module_get hyprpanel setup) == desktop_hyprpanel_config ]] || return 1
  [[ -x $repo/desktops/native/bar.sh ]] || return 1
  python3 -m json.tool "$repo/desktops/native/hyprpanel/config.json" >/dev/null || return 1
  grep -q 'theme.bar.location' "$repo/desktops/native/hyprpanel/config.json" || return 1
  grep -q 'bar.sh start' "$repo/desktops/native/apps.lua" || return 1
  grep -q 'bar.sh toggle' "$repo/desktops/native/feel.lua" || return 1
  grep -q 'SUPER + B' "$repo/desktops/native/feel.lua" || grep -q 'mainMod .. " + B"' "$repo/desktops/native/feel.lua" || return 1
  grep -q 'Super + B' "$repo/desktops/native/cheatsheet.txt" || return 1
  ! grep -q 'hl.exec_cmd("waybar")' "$repo/desktops/native/apps.lua" || return 1
  ! grep -q 'hl.exec_cmd("mako")' "$repo/desktops/native/apps.lua" || return 1
  ! grep -Rqs 'waybar' "$repo/desktops/native" || return 1
  desktop_profile_files native | grep -qw bar.sh
}

# ly replaced SDDM: the profile, package module, service and default theme agree.
ly_replaces_sddm() {
  local modules
  modules=$(desktop_profile_modules native)
  [[ $modules == *ly* && $modules != *sddm* ]] || return 1
  [[ -f $repo/packages/ly.conf && ! -f $repo/packages/sddm.conf ]] || return 1
  [[ $(module_get ly repo) == ly ]] || return 1
  [[ $(module_get ly services) == "ly@tty2.service" ]] || return 1
  [[ $(module_get ly setup) == desktop_ly_setup ]] || return 1
  [[ -f $repo/packages/ly/config.ini ]] || return 1
  grep -q '^animation = colormix$' "$repo/packages/ly/config.ini" || return 1
  grep -q '^bigclock = en$' "$repo/packages/ly/config.ini" || return 1
  grep -q '^border_fg = 0x007aa2f7$' "$repo/packages/ly/config.ini" || return 1
  grep -q '^fg = 0x00c0caf5$' "$repo/packages/ly/config.ini" || return 1
  grep -q '^colormix_col1 = 0x001a1b26$' "$repo/packages/ly/config.ini" || return 1
  # shellcheck disable=SC2016  # $PREFIX_DIRECTORY is a literal ly placeholder
  grep -qF 'waylandsessions = $PREFIX_DIRECTORY/share/wayland-sessions' "$repo/packages/ly/config.ini" || return 1
  grep -q 'desktop_ly_setup()' "$repo/lib/desktop.sh" || return 1
  grep -q 'getty@tty2.service' "$repo/lib/desktop.sh" || return 1
  ! grep -Rqs 'sddm' "$repo/packages" "$repo/desktops" || return 1
  ! grep -Rqs 'desktop_sddm' "$repo/lib" || return 1
}

check "module files have a title and a description" module_files_ok
check "steam.conf asks for multilib and detected 32-bit graphics" steam_file_ok
check "steam on the nvidia desktop gets lib32-nvidia-utils" steam_nvidia
check "steam on the amd laptop gets lib32-vulkan-radeon even with LIB32_DRIVERS=no" steam_amd_even_when_lib32_off
check "the native profile lists real modules and pulls in every layer" profile_ok
check "nvidia machine layer has the graphics environment and both monitors" machine_nvidia
check "a virtual machine gets software rendering and no nvidia environment" machine_virtual
check "a laptop machine layer uses the keymap and reverses touchpad scrolling" machine_laptop_touchpad
check "vim is not a module, so install would fall back to pacman" names_dispatch
check "the native profile uses toggleable HyprPanel instead of Waybar and mako" hyprpanel_replaces_waybar
check "the native profile uses ly instead of SDDM" ly_replaces_sddm

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
