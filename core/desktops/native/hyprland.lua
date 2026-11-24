-- Native Hyprland. This is the one file the session loads.
-- Each line pulls in one layer. To try a different layer later, change that line.
-- The machine layer is generated on this computer; it is not part of the shared files.

local home = os.getenv("HOME") or ""
package.path = home .. "/.config/hypr/?.lua;" .. package.path

require("look")
require("feel")
require("machine")
require("apps")
