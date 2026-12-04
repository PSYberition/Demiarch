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
# is the one generated on the computer. No hyprlang .conf for Hyprland itself (Hyprland 0.57
# reads only Lua).
layers_ok() {
  local entry=$repo/desktops/shared/hypr/hyprland.lua layer name links
  for layer in hardware visuals input binds mode rules plugins autostart; do
    grep -q "^require(\"$layer\")" "$entry" || return 1
  done
  for name in standard tiling; do
    links=$(desktop_profile_links "$name")
    for layer in hyprland visuals input binds rules plugins autostart; do
      [[ " $links " == *":hypr/$layer.lua "* ]] || return 1
    done
    [[ " $links " == *" $name/mode.lua:hypr/mode.lua "* ]] || return 1
    [[ " $links " != *"hardware.lua"* ]] || return 1
  done
  [[ ! -e $repo/desktops/native ]] \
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

# Waybar and swaync replaced the AUR HyprPanel. A desktop module may use the AUR only for
# packages on the vetted list.
waybar_replaces_hyprpanel() {
  local name module pkg
  for name in standard tiling; do
    modules=$(desktop_profile_modules "$name")
    [[ " $modules " == *" waybar "* && " $modules " == *" swaync "* ]] || return 1
    [[ $modules != *hyprpanel* ]] || return 1
    for module in $modules; do
      for pkg in $(module_get "$module" aur); do
        aur_vetted_maintainer "$pkg" >/dev/null || return 1
      done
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
  grep -q '^border_fg = 0x00b9a8f7$' "$repo/packages/ly/config.ini" || return 1
  grep -q '^fg = 0x00e4e1e9$' "$repo/packages/ly/config.ini" || return 1
  grep -q '^colormix_col1 = 0x00141218$' "$repo/packages/ly/config.ini" || return 1
  grep -qF 'waylandsessions = /usr/share/wayland-sessions' "$repo/packages/ly/config.ini" || return 1
  # shellcheck disable=SC2016  # a literal $, not an expansion
  ! grep -Eq '\$(PREFIX_DIRECTORY|CONFIG_DIRECTORY|PLATFORM_SHUTDOWN_ARG)' "$repo/packages/ly/config.ini" || return 1
  grep -q 'desktop_ly_setup()' "$repo/lib/desktop.sh" || return 1
  grep -q 'getty@tty2.service' "$repo/lib/desktop.sh" || return 1
  ! grep -Rqs 'sddm' "$repo/packages" "$repo/desktops" || return 1
  ! grep -Rqs 'desktop_sddm' "$repo/lib" || return 1
}

# Brave Origin replaced Firefox as the browser both desktops ship, from the vetted AUR package.
brave_is_the_browser() {
  local name modules
  for name in standard tiling; do
    modules=" $(desktop_profile_modules "$name") "
    [[ $modules == *" brave-origin "* && $modules != *" firefox "* ]] || return 1
  done
  [[ $(module_get brave-origin aur) == brave-origin-bin ]] || return 1
  [[ $(aur_vetted_maintainer brave-origin-bin) == brave ]] || return 1
  [[ $(module_get brave-origin setup) == browser_brave_origin_setup ]] || return 1
  grep -q '"SUPER + W", hl.dsp.exec_cmd("brave-origin' "$repo/desktops/shared/hypr/binds.lua" || return 1
  ! grep -q 'firefox' "$repo/desktops/shared/hypr/binds.lua" || return 1
  # Nothing in the browser setup leans on sudo rules.
  ! grep -Rqs 'NOPASSWD\|sudoers' "$repo/lib" "$repo/packages" "$repo/desktops" || return 1
  ! grep -q '^[^#]*sudo' "$repo/desktops/shared/hypr/wallpaper.sh"
}

# The color helper takes six hex digits from the account's file and writes root's policy.
browser_color_helper() {
  local root=$work/color home=$work/color-home helper=$repo/packages/browser/demiarch-browser-color out
  mkdir -p "$home/.local/state/demiarch" "$root"
  printf '#A1B2C3\n' > "$home/.local/state/demiarch/brave-color"
  DEMIARCH_DESTDIR=$root bash -c "getent() { printf '%s:x:1:1::%s:/bin/bash\n' x '$home'; }; export -f getent; source '$helper'" _ "$USER" || return 1
  out=$(cat "$root/etc/brave/policies/managed/color.json")
  [[ $out == '{"BrowserThemeColor": "#a1b2c3", "BrowserColorScheme": "device"}' ]] || return 1
  [[ $(stat -c %a "$root/etc/brave/policies/managed" "$root/etc/brave/policies/managed/color.json" | tr '\n' ' ') == "755 644 " ]] || return 1
  # Anything else is refused and the policy stays as it was.
  printf '"}, "Evil": "x\n' > "$home/.local/state/demiarch/brave-color"
  ! DEMIARCH_DESTDIR=$root bash -c "getent() { printf '%s:x:1:1::%s:/bin/bash\n' x '$home'; }; export -f getent; source '$helper'" _ "$USER" 2>/dev/null || return 1
  [[ $(cat "$root/etc/brave/policies/managed/color.json") == "$out" ]] || return 1
  # A world-writable policy folder (berition's 777) is put back to 0755.
  chmod 777 "$root/etc/brave" "$root/etc/brave/policies/managed"
  printf 'ffffff' > "$home/.local/state/demiarch/brave-color"
  DEMIARCH_DESTDIR=$root bash -c "getent() { printf '%s:x:1:1::%s:/bin/bash\n' x '$home'; }; export -f getent; source '$helper'" _ "$USER" || return 1
  [[ $(stat -c %a "$root/etc/brave" "$root/etc/brave/policies/managed" | tr '\n' ' ') == "755 755 " ]]
}

# matugen colors both desktops: the module links the config and every template, and the
# programs read what it writes.
wallpaper_colors() {
  local name links t
  for name in standard tiling; do
    [[ " $(desktop_profile_modules "$name") " == *" matugen "* ]] || return 1
    links=$(desktop_profile_links "$name")
    [[ $links == *"shared/hypr/wallpaper.sh:hypr/wallpaper.sh"* ]] || return 1
    [[ $links == *"shared/wallpapers/demiarch-default.png:hypr/wallpapers/demiarch-default.png"* ]] || return 1
  done
  [[ $(module_get matugen repo) == *matugen* && $(module_get matugen repo) == *swaybg* ]] || return 1
  links=$(module_get matugen links)
  for t in "$repo"/desktops/shared/matugen/templates/*; do
    [[ $links == *"templates/${t##*/}:~/.config/matugen/templates/${t##*/}"* ]] || return 1
    grep -q "templates/${t##*/}'" "$repo/desktops/shared/matugen/config.toml" || return 1
  done
  grep -q 'pcall(dofile, matugen)' "$repo/desktops/shared/hypr/visuals.lua" || return 1
  grep -q 'm_primary or' "$repo/desktops/shared/hypr/visuals.lua" || return 1
  for t in waybar swaync wofi; do
    grep -q '@import "colors.css"' "$repo/desktops/shared/$t/style.css" || return 1
    [[ -f $repo/desktops/shared/$t/colors.css ]] || return 1
  done
  grep -q 'wallpaper.sh start' "$repo/desktops/shared/hypr/autostart.lua" \
    && grep -q '"SUPER + ALT + B".*wallpaper.sh next' "$repo/desktops/shared/hypr/binds.lua" \
    && grep -q 'source-color-index 0' "$repo/desktops/shared/hypr/wallpaper.sh" \
    && grep -q '"SUPER + ALT + C".*wallpaper.sh screen' "$repo/desktops/shared/hypr/binds.lua" \
    && grep -q 'hypr/wallpapers/demiarch-default.png' "$repo/desktops/shared/hypr/wallpaper.sh" \
    && head -c 8 "$repo/desktops/shared/wallpapers/demiarch-default.png" | od -An -tx1 | grep -q '89 50 4e 47' \
    && [[ -s $repo/desktops/shared/wallpapers/demiarch-default.svg ]] \
    && grep -q 'brave-color' "$repo/desktops/shared/matugen/config.toml" \
    && [[ -x $repo/desktops/shared/hypr/wallpaper.sh ]]
}

# PSY's plugins on both desktops, hyprbars only on standard, and every plugin setting is
# guarded so a machine without them still loads its config.
plugins_ok() {
  local name script=$repo/desktops/shared/hypr/plugins.sh lua=$repo/desktops/shared/hypr/plugins.lua
  for name in standard tiling; do
    [[ " $(desktop_profile_modules "$name") " == *" hyprland-plugins "* ]] || return 1
  done
  [[ $(module_get hyprland-plugins repo) == *hyprpm* ]] || return 1
  grep -q 'both=(borders-plus-plus hyprfocus dynamic-cursors)' "$script" || return 1
  grep -q 'hyprland-plugins https://github.com/hyprwm/hyprland-plugins' "$script" || return 1
  grep -q 'VirtCode/hypr-dynamic-cursors' "$script" || return 1
  grep -q 'standard ]]; then' "$script" && grep -q 'hyprpm disable hyprbars' "$script" || return 1
  grep -q 'loaded("plugin.dynamic_cursors.enabled")' "$lua" && grep -q 'loaded("plugin.hyprfocus.enable")' "$lua" || return 1
  grep -q 'hl.get_config("plugin.hyprbars.bar_height") ~= nil' "$repo/desktops/standard/mode.lua" || return 1
  ! grep -q 'hyprbars' "$repo/desktops/tiling/mode.lua" || return 1
  ! grep -q 'plugin.hyprbars' "$lua" || return 1
  grep -q 'plugins.sh login' "$repo/desktops/shared/hypr/autostart.lua" || return 1
  # No passwordless sudo, ever: hyprpm asks for the account's own password.
  ! grep -q 'NOPASSWD\|sudoers' "$script" "$repo/lib/desktop.sh" || return 1
  [[ -x $script ]]
}


# The screensaver comes first, then the lock, then the screen goes off; one lock path only.
idle_order() {
  local name idle=$repo/desktops/shared/hypr/hypridle.conf
  for name in standard tiling; do
    [[ " $(desktop_profile_modules "$name") " == *" screensaver "* ]] || return 1
  done
  [[ $(module_get screensaver aur) == python-terminaltexteffects ]] || return 1
  grep -q '^python-terminaltexteffects ' "$repo/packages/aur-vetted.list" || return 1
  [[ -x $repo/desktops/shared/hypr/screensaver.sh && -s $repo/desktops/shared/hypr/screensaver.txt ]] || return 1
  [[ $(module_get screensaver links) == *screensaver-small.txt* ]] || return 1
  (( $(LC_ALL=C.UTF-8 wc -L < "$repo/desktops/shared/hypr/screensaver.txt") <= 90 )) || return 1
  [[ $(grep -oE '^ *timeout = [0-9]+' "$idle" | awk '{printf "%s ", $3}') == "300 600 660 900 " ]] || return 1
  grep -q 'screensaver.sh start' "$idle" && grep -q 'inhibit_sleep = 3' "$idle" \
    && grep -q 'after_sleep_cmd = .*hl.dsp.dpms' "$idle" || return 1
  ! grep -q 'exec_cmd("hyprlock")' "$repo"/desktops/*/mode.lua || return 1
  grep -q 'allow_session_lock_restore = true' "$repo/desktops/shared/hypr/visuals.lua" \
    && grep -q 'demiarch-screensaver' "$repo/desktops/shared/hypr/rules.lua"
}

# Kernel messages stay off the console (they printed over the ly login).
quiet_console() {
  local dest
  dest=$(mktemp -d)
  (as_root() { "$@"; }; DEMIARCH_DESTDIR=$dest desktop_quiet_console >/dev/null 2>&1) || true
  grep -qx 'kernel.printk = 3 3 3 3' "$dest/etc/sysctl.d/20-demiarch-quiet-printk.conf"
  local rc=$?
  chmod -R u+w "$dest" 2>/dev/null; rm -rf "$dest" 2>/dev/null

  return "$rc"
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
check "waybar and swaync replace HyprPanel, and desktop modules use only vetted AUR packages" waybar_replaces_hyprpanel
check "the bar and notification configs are valid, standard is a taskbar" bars_ok
check "native still works and means tiling" native_means_tiling
check "a dry run links every file and writes the hardware layer" dry_run_links
check "the desktops use ly instead of SDDM" ly_replaces_sddm
check "Brave Origin is the browser, from the vetted AUR package, with no sudo rules" brave_is_the_browser
check "the browser color helper accepts only a color and fixes loose policy folders" browser_color_helper
check "screensaver, then lock, then screen off; one lock path" idle_order
check "kernel messages stay off the login console" quiet_console
check "matugen colors both desktops from the wallpaper, the default one, or the screen" wallpaper_colors
check "both desktops get PSY's plugins, standard adds title bars, all guarded" plugins_ok

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
