-- Apps: what starts with the session, and a few window rules.
-- No Hyprland plugins. A plugin has to match the exact Hyprland version, and a mismatch
-- leaves the session unable to start.

hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("GDK_BACKEND", "wayland,x11")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("XDG_MENU_PREFIX", "gnome-")

hl.on("hyprland.start", function ()
  -- Sound. The sockets are also enabled for the account; starting them here covers the
  -- first login, before that enablement has been picked up.
  hl.exec_cmd("systemctl --user start pipewire.socket pipewire-pulse.socket wireplumber.service")
  -- HyprPanel is the bar and the notification daemon. Super+B hides or shows it.
  -- nm-applet and blueman-applet stay installed but are not started; HyprPanel
  -- already has network and Bluetooth menus, and a second tray icon is just noise.
  hl.exec_cmd(home .. "/.config/hypr/bar.sh start")
  hl.exec_cmd("hypridle")
  hl.exec_cmd("hyprpolkitagent")
  hl.exec_cmd([[sh -c 'sleep 1; notify-send Demiarch "Super+R opens apps. Super+B hides the bar. Super+F1 shows the keys."']])
end)

hl.window_rule({
  name = "suppress-maximize-events",
  match = { class = ".*" },
  suppress_event = "maximize",
})

hl.window_rule({
  name = "fix-xwayland-drags",
  match = {
    class = "^$",
    title = "^$",
    xwayland = true,
    float = true,
    fullscreen = false,
    pin = false,
  },
  no_focus = true,
})

-- The key list opened with Super+F1.
hl.window_rule({
  name = "float-key-list",
  match = { class = "demiarch-keys" },
  float = true,
})
