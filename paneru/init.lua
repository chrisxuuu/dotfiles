-- Paneru config — migrated from aerospace (previously paneru.toml; see git history).
-- Location: $XDG_CONFIG_HOME/paneru/init.lua (the launchd service sets
-- XDG_CONFIG_HOME=~/.config). While this file exists, any paneru.toml is ignored.
--
-- Paneru is a scrolling/strip WM (Niri-like). Windows live on an infinite
-- horizontal strip per macOS space; opening a new window does NOT resize others.
-- Use native macOS spaces (ctrl+1..N or Mission Control) for workspace-like switching.

local padding = { top = 0, bottom = 0, left = 0, right = 0 }

paneru.setup {
  options = {
    focus_follows_mouse = true,
    mouse_follows_focus = true,
    animation_speed = 12.0,   -- floats need a decimal point in Lua config
    auto_center = false,
    preset_column_widths = { 0.25, 0.33, 0.5, 0.66, 0.75 },
    window_resize_cycle = true,
    -- Override the detected menubar height. Sketchybar (20px) overlays the
    -- native 24px menubar, so reserve only the sketchybar height.
    menubar_height = 20,
  },

  padding = padding,

  swipe = {
    sensitivity = 0.35,
    deceleration = 10.0,
    continuous = true,
    scroll = { modifier = "alt" },
    gesture = { fingers_count = 3 },
  },

  decorations = {
    inactive = { dim = { opacity = 0.0, opacity_night = 0.0 } },
  },
}

-- --- Fixed-step resize ---------------------------------------------------
-- Paneru's built-in window_grow/window_shrink jump between preset widths (and
-- wrap with window_resize_cycle). These step the focused column by a fixed
-- fraction of the screen width instead, like aerospace's `resize smart`.
-- Growing stops at MAX_RATIO and shrinking at MIN_RATIO; pressing again at a
-- limit does nothing (no wrap-around, no re-layout).
local RESIZE_STEP = 0.05
local MIN_RATIO, MAX_RATIO = 0.1, 1.0
local EPS = 1e-6

-- Last ratio we requested per window. Rapid presses can read a frame that is
-- still mid-resize or several presses stale (which made the width bounce);
-- while the request is in flight, step from it instead of the live frame.
local requested = {}

local function resize_by(steps)
  return function(ws)
    local id = ws:focused()
    if not id then return end
    local win, display = ws:window(id), ws:display_of(id)
    if not (win and win.frame and display) or win.floating or not win.managed then
      return
    end
    -- Same basis paneru uses for width ratios: the display minus side padding.
    local usable = display.width - padding.left - padding.right
    if usable <= 0 then return end

    local live = win.frame.width / usable
    local current = live
    local last = requested[id]
    -- Forget a request once it has landed or after ~2s, so widths set some
    -- other way (alt-r, mouse) are picked up from the live frame.
    if last and (os.time() - last.at > 2 or math.abs(live - last.ratio) < 0.01) then
      last = nil
    end
    if last then
      -- The frame is "in flight" if it sits anywhere between where our last
      -- request started and its target (plus a step of slack for app
      -- snapping). Otherwise something else resized it: start from the frame.
      local lo = math.min(last.from, last.ratio) - RESIZE_STEP
      local hi = math.max(last.from, last.ratio) + RESIZE_STEP
      if live > lo and live < hi then
        -- Step from whichever is further along in the direction of travel:
        -- the request when the frame lags behind it, the live width when the
        -- app refused the request (e.g. it has a minimum width).
        current = steps > 0 and math.max(live, last.ratio) or math.min(live, last.ratio)
      end
    end

    -- Snap onto the step grid (tolerating pixel rounding) and move one step,
    -- so e.g. 0.33 grows to 0.35 and shrinks to 0.30.
    local units = current / RESIZE_STEP
    local k = steps > 0 and math.floor(units + 0.1) + steps
                        or  math.ceil(units - 0.1) + steps
    local ratio = math.max(MIN_RATIO, math.min(MAX_RATIO, k * RESIZE_STEP))

    -- At (or beyond) the limit in the direction of travel: do nothing.
    if (steps > 0 and ratio <= current + EPS) or (steps < 0 and ratio >= current - EPS) then
      return
    end
    -- Chain "from" across rapid presses so a frame that lags several
    -- requests behind still counts as in flight.
    local from = live
    if current ~= live and last then from = last.from end
    requested[id] = { ratio = ratio, from = from, at = os.time() }
    return ws:width(id, ratio)
  end
end

-- --- Keybindings ---------------------------------------------------------
-- Aerospace used `alt` as the primary modifier; keeping the same to preserve
-- muscle memory. Handlers are command strings (same syntax as
-- `paneru send-cmd`) or Lua functions.
local bindings = {
  -- Focus — arrow keys (matches aerospace setup) + hjkl as a second binding.
  { "window focus west",  { "alt - leftarrow",  "alt - h" } },
  { "window focus south", { "alt - downarrow",  "alt - j" } },
  { "window focus north", { "alt - uparrow",    "alt - k" } },
  { "window focus east",  { "alt - rightarrow", "alt - l" } },

  -- Jump to first/last window on the strip.
  { "window focus first", "alt - a" },
  { "window focus last",  "alt - e" },

  -- Swap / move windows.
  { "window swap west",  { "alt + shift - leftarrow",  "alt + shift - h" } },
  { "window swap south", { "alt + shift - downarrow",  "alt + shift - j" } },
  { "window swap north", { "alt + shift - uparrow",    "alt + shift - k" } },
  { "window swap east",  { "alt + shift - rightarrow", "alt + shift - l" } },
  { "window swap first", "alt + shift - a" },
  { "window swap last",  "alt + shift - e" },

  -- Resize. alt -/= and alt+shift -/= step by RESIZE_STEP, stopping at
  -- MIN/MAX_RATIO (aerospace-style); alt-r cycles preset widths.
  { resize_by(-1),         { "alt + shift - minus", "alt - minus" } },
  { resize_by(1),          { "alt + shift - equal", "alt - equal" } },
  { "window resize",       "alt - r" },
  { "window fullwidth",    "alt - f" },
  { "window center",       "alt - c" },

  -- Stacks (columns of vertically-stacked windows in the strip).
  { "window stack",    "alt - s" },
  { "window unstack",  "alt + shift - s" },
  { "window equalize", "alt - 0" },

  -- Floating toggle (closest analogue to aerospace's `layout floating tiling`).
  { "window manage", "alt - t" },

  -- Snap an off-screen / overflowing window back into view.
  { "window snap", "alt - v" },

  -- Virtual workspaces (rows of windows stacked within a single macOS space).
  { "window virtual north",     { "alt + ctrl - uparrow",   "alt + ctrl - k" } },
  { "window virtual south",     { "alt + ctrl - downarrow", "alt + ctrl - j" } },
  { "window virtualmove north", { "alt + ctrl + shift - uparrow",   "alt + ctrl + shift - k" } },
  { "window virtualmove south", { "alt + ctrl + shift - downarrow", "alt + ctrl + shift - j" } },

  -- Multi-display.
  { "window nextdisplay",     "alt + shift - tab" },
  { "window nextdisplaysend", "alt + ctrl - tab" },
  { "mouse nextdisplay",      "alt - tab" },

  -- Quit (matches aerospace service-mode quit feel: ctrl+alt+q).
  { "quit", "ctrl + alt - q" },
}

for _, b in ipairs(bindings) do
  local handler, chords = b[1], b[2]
  if type(chords) == "string" then chords = { chords } end
  for _, chord in ipairs(chords) do
    paneru.bind(chord, handler)
  end
end
