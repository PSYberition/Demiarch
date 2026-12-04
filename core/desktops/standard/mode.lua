-- Standard desktop: Windows-style. Windows open floating and centred, Alt+Tab switches,
-- the taskbar along the bottom shows open windows, and the mouse moves and resizes them.

local home = os.getenv("HOME") or ""

hl.config({
  general = { layout = "dwindle" },
  dwindle = { preserve_split = true },
  -- New windows get the focus, like on Windows.
  misc = { focus_on_activate = true },
})

-- Every window floats, centred, at a comfortable size it remembers per app. Dialogs,
-- games, Steam, kitty and Picture-in-Picture get their own rules in rules.lua, which wins.
hl.window_rule({ name = "standard-float", match = { class = ".*" }, float = true, center = true })
hl.window_rule({
  name = "standard-size",
  match = { class = ".*", modal = false, xwayland = false },
  size = { "monitor_w*0.62", "monitor_h*0.68" },
  persistent_size = true,
})

-- Familiar keys
hl.bind("ALT + Tab", function()
  hl.dispatch(hl.dsp.window.cycle_next())
  hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top" }))
end)
hl.bind("ALT + SHIFT + Tab", function()
  hl.dispatch(hl.dsp.window.cycle_next({ next = false }))
  hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top" }))
end)
hl.bind("SUPER + R", hl.dsp.exec_cmd("wofi --show drun"))
hl.bind("SUPER + E", hl.dsp.exec_cmd("thunar"))
hl.bind("SUPER + L", hl.dsp.exec_cmd("hyprlock"))
hl.bind("SUPER + D", hl.dsp.workspace.toggle_special("minimized"))
hl.bind("SUPER + up", hl.dsp.window.fullscreen({ action = "toggle", mode = "maximized" }))
hl.bind("SUPER + V", hl.dsp.window.float({ action = "toggle" }))
hl.bind("ALT + mouse:272", hl.dsp.window.drag(), { mouse = true })

-- Minimize: Super+Down, or the taskbar. A minimized window waits on a hidden workspace and
-- comes back where you are when you click it in the taskbar.
local function minimize(w)
  if w ~= nil then
    hl.dispatch(hl.dsp.window.move({ window = w, workspace = "special:minimized", follow = false }))
  end
end
local function restore(w)
  if w == nil or w.workspace == nil or w.workspace.name ~= "special:minimized" then return end
  local target = w.monitor and w.monitor.active_workspace
  if target == nil then return end
  hl.dispatch(hl.dsp.window.move({ window = w, workspace = target.id, follow = true }))
  hl.dispatch(hl.dsp.focus({ window = w }))
end
hl.bind("SUPER + down", function() minimize(hl.get_active_window()) end)
hl.on("window.minimize", function(w, minimized)
  if minimized then minimize(w) else restore(w) end
end)
hl.on("window.active", restore)

hl.on("hyprland.start", function()
  hl.exec_cmd([[sh -c 'sleep 2; notify-send Demiarch "Click Apps or press Super+Space to open programs. Super+/ lists the keys."']])
end)
