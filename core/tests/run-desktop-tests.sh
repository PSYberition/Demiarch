#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Checks the module-first package helpers, the desktop profiles and the Hyprland hardware layer. No root, no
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

# Both desktops list real modules, and every link points at a file in core/desktops.
profiles_ok() {
  local name module pair
  for name in standard tiling; do
    desktop_profile_ready "$name" >/dev/null || return 1
    for module in $(desktop_profile_modules "$name"); do
      [[ -f $repo/packages/$module.conf ]] || return 1
    done
    for pair in $(desktop_profile_links "$name"); do
      [[ -f $repo/desktops/${pair%%:*} ]] || return 1
    done
  done
  ! desktop_profile_get shared title >/dev/null && ! desktop_profile_ready nosuch >/dev/null
}

# The entry file pulls in every small layer, each of them is linked, and the hardware layer
# is the one generated on the computer. No plugins, and no hyprlang .conf for Hyprland itself
# (Hyprland 0.57 reads only Lua).
layers_ok() {
  local entry=$repo/desktops/shared/hypr/hyprland.lua layer name links
  for layer in hardware visuals input binds mode rules autostart; do
    grep -q "^require(\"$layer\")" "$entry" || return 1
  done
  for name in standard tiling; do
    links=$(desktop_profile_links "$name")
    for layer in hyprland visuals input binds rules autostart; do
      [[ " $links " == *":hypr/$layer.lua "* ]] || return 1
    done
    [[ " $links " == *" $name/mode.lua:hypr/mode.lua "* ]] || return 1
    [[ " $links " != *"hardware.lua"* ]] || return 1
  done
  ! grep -Rqs 'hyprpm\|hl.plugin' "$repo/desktops" && [[ ! -e $repo/desktops/native ]] \
    && ! find "$repo/desktops" -name 'hyprland.conf' | grep -q .
}

# Standard is Windows-like, tiling is berition's layout and keys.
modes_differ() {
  local standard=$repo/desktops/standard/mode.lua tiling=$repo/desktops/tiling/mode.lua
  grep -q 'float = true' "$standard" && grep -q '"ALT + Tab"' "$standard" \
    && grep -q 'window.minimize' "$standard" && grep -q 'layout = "dwindle"' "$standard" \
    && grep -q 'layout = "master"' "$tiling" && grep -q 'orientation = "center"' "$tiling" \
    && grep -q '"SUPER + H"' "$tiling" && grep -q 'suppress_event = "maximize"' "$tiling" \
    && ! grep -q 'suppress_event' "$standard"
}

# Games, Steam, dialogs and Picture-in-Picture have rules both desktops share.
# Kitty is special on the standard desktop: remembered sizes would open it huge.
kitty_does_not_remember_size() {
  local rules=$repo/desktops/shared/hypr/rules.lua
  grep -q 'persistent_size = true' "$repo/desktops/standard/mode.lua" || return 1
  ! grep -q 'persistent_size' "$repo/desktops/tiling/mode.lua" || return 1
  # One shared rule, class exactly kitty, turns remembered sizes off and does not
  # float or size the window, so the tiling desktop still tiles it.
  awk '
    /hl.window_rule\(\{/ { buf = $0; block = 1; next }
    block { buf = buf "\n" $0 }
    block && /\}\)/ {
      if (buf ~ /class = "\^kitty\$"/) {
        found = 1
        if (buf ~ /persistent_size = false/ && buf !~ /float = true/ && buf !~ /size = \{/)
          ok = 1
      }
      block = 0
    }
    END { exit !(found && ok) }
  ' "$rules"
}

rules_cover_everyday_apps() {
  local rules=$repo/desktops/shared/hypr/rules.lua visuals=$repo/desktops/shared/hypr/visuals.lua
  grep -q 'steam_app_' "$rules" && grep -q 'gamescope' "$rules" && grep -q 'immediate = true' "$rules" \
    && grep -q 'idle_inhibit = "fullscreen"' "$rules" && grep -q 'Friends List' "$rules" \
    && grep -q 'modal = true' "$rules" && grep -q 'xdg-desktop-portal-gtk' "$rules" \
    && grep -q 'polkit' "$rules" && grep -q 'Picture-in-Picture' "$rules" \
    && grep -q 'pin = true' "$rules" && grep -q 'force_zero_scaling = true' "$visuals" \
    && grep -q 'allow_tearing = true' "$visuals"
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

# Waybar and swaync replaced the AUR HyprPanel: no desktop module builds anything from the AUR.
waybar_replaces_hyprpanel() {
  local name module
  for name in standard tiling; do
    modules=$(desktop_profile_modules "$name")
    [[ " $modules " == *" waybar "* && " $modules " == *" swaync "* ]] || return 1
    [[ $modules != *hyprpanel* ]] || return 1
    for module in $modules; do
      [[ -z $(module_get "$module" aur) ]] || return 1
    done
  done
  [[ ! -f $repo/packages/hyprpanel.conf ]] || return 1
  [[ $(module_get waybar repo) == *waybar* && $(module_get swaync repo) == swaync ]] || return 1
  [[ $(module_get bluetooth repo) != *blueman* ]] || return 1
  ! grep -Rqs 'hyprpanel\|HyprPanel' "$repo/desktops" "$repo/packages" "$repo/lib/desktop.sh" \
    || return 1
  grep -q 'bar.sh start' "$repo/desktops/shared/hypr/autostart.lua" \
    && grep -q '"swaync"' "$repo/desktops/shared/hypr/autostart.lua" \
    && grep -q '"SUPER + B".*bar.sh toggle' "$repo/desktops/shared/hypr/binds.lua" \
    && grep -q 'pkill -USR1' "$repo/desktops/shared/hypr/bar.sh" \
    && grep -q 'bar.hide' "$repo/desktops/shared/hypr/bar.sh" \
    && [[ -x $repo/desktops/shared/hypr/bar.sh && -x $repo/desktops/shared/hypr/power.sh ]] \
    && grep -q 'Super + B' "$repo/desktops/tiling/cheatsheet.txt"
}

# The bar configs are valid JSON, and the standard one is a Windows-style taskbar.
bars_ok() {
  local file
  for file in standard/waybar.jsonc tiling/waybar.jsonc standard/swaync.json tiling/swaync.json; do
    python3 -m json.tool "$repo/desktops/$file" >/dev/null || return 1
  done
  grep -q '"position": "bottom"' "$repo/desktops/standard/waybar.jsonc" \
    && grep -q '"wlr/taskbar"' "$repo/desktops/standard/waybar.jsonc" \
    && grep -q '"custom/start"' "$repo/desktops/standard/waybar.jsonc" \
    && grep -q '"custom/power"' "$repo/desktops/standard/waybar.jsonc" \
    && grep -q '"hyprland/workspaces"' "$repo/desktops/tiling/waybar.jsonc"
}

# native is the old name of tiling and still works.
native_means_tiling() {
  [[ $(desktop_profile_name native) == tiling ]] \
    && [[ $(desktop_profile_get native title) == "Tiling desktop" ]] \
    && desktop_profile_ready native >/dev/null
}

# A dry run of the hyprland module links every file and writes the hardware layer.
dry_run_links() {
  local out
  out=$(DEMIARCH_DRY_RUN=1 DEMIARCH_USER=$USER HOME=$work/home DEMIARCH_PROFILE=tiling \
    DEMIARCH_SYSROOT=$fixtures/kvm-virtual-machine/root DEMIARCH_VIRT=kvm desktop_apply tiling)
  grep -q 'would link .*/.config/hypr/mode.lua -> .*/desktops/tiling/mode.lua' <<< "$out" \
    && grep -q 'would link .*/.config/waybar/config.jsonc' <<< "$out" \
    && grep -q 'would write the hardware layer to .*/.config/hypr/hardware.lua' <<< "$out"
}

# ly replaced SDDM: the profiles, package module, service and default theme agree.
ly_replaces_sddm() {
  local modules
  modules=$(desktop_profile_modules standard; desktop_profile_modules tiling)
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
  grep -qF 'waylandsessions = /usr/share/wayland-sessions' "$repo/packages/ly/config.ini" || return 1
  # shellcheck disable=SC2016  # a literal $, not an expansion
  ! grep -Eq '\$(PREFIX_DIRECTORY|CONFIG_DIRECTORY|PLATFORM_SHUTDOWN_ARG)' "$repo/packages/ly/config.ini" || return 1
  grep -q 'desktop_ly_setup()' "$repo/lib/desktop.sh" || return 1
  grep -q 'getty@tty2.service' "$repo/lib/desktop.sh" || return 1
  ! grep -Rqs 'sddm' "$repo/packages" "$repo/desktops" || return 1
  ! grep -Rqs 'desktop_sddm' "$repo/lib" || return 1
}

check "module files have a title and a description" module_files_ok
check "steam.conf asks for multilib and detected 32-bit graphics" steam_file_ok
check "steam on the nvidia desktop gets lib32-nvidia-utils" steam_nvidia
check "steam on the amd laptop gets lib32-vulkan-radeon even with LIB32_DRIVERS=no" steam_amd_even_when_lib32_off
check "standard and tiling list real modules and real files" profiles_ok
check "the entry file pulls in every small layer, and each is linked" layers_ok
check "standard floats with Alt+Tab; tiling uses berition's layout and keys" modes_differ
check "rules cover games, Steam, dialogs, Picture-in-Picture and Xwayland" rules_cover_everyday_apps
check "kitty does not remember a huge size on the standard desktop" kitty_does_not_remember_size
check "nvidia hardware layer has the graphics environment and both monitors" machine_nvidia
check "a virtual machine gets software rendering and no nvidia environment" machine_virtual
check "a laptop hardware layer uses the keymap and reverses touchpad scrolling" machine_laptop_touchpad
check "vim is not a module, so install would fall back to pacman" names_dispatch
check "waybar and swaync replace HyprPanel, and no desktop module needs the AUR" waybar_replaces_hyprpanel
check "the bar and notification configs are valid, standard is a taskbar" bars_ok
check "native still works and means tiling" native_means_tiling
check "a dry run links every file and writes the hardware layer" dry_run_links
check "the desktops use ly instead of SDDM" ly_replaces_sddm

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
