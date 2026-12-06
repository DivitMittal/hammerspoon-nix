-- Quake-style dropdown for WezTerm: a single global hotkey toggles a WezTerm
-- window living in a dedicated "quake" workspace. term-nixCfg's
-- emulators/wezterm/quakeTerm.lua tags that workspace's window with a stable
-- OS title ("wezterm-quake") via format-window-title, since macOS has no
-- window-class concept to match on the way X11/Wayland do.
--
-- Hide/show uses per-window minimize/unminimize rather than
-- app:hide()/unhide(), so other WezTerm windows the user has open aren't
-- affected by the toggle.
local application = require "hs.application"

local QUAKE_TITLE = "wezterm-quake"
local QUAKE_HEIGHT_FRACTION = 0.45
local weztermBin = resolvebin "wezterm"

local function findQuakeWindow()
  local apps = table.pack(application.find "wezterm")
  for _, app in ipairs(apps) do
    local win = app:findWindow(QUAKE_TITLE)
    if win then
      return win
    end
  end
  return nil
end

local function positionQuakeWindow(win)
  local screenFrame = win:screen():frame()
  win:setFrame(hs.geometry.rect(screenFrame.x, screenFrame.y, screenFrame.w, screenFrame.h * QUAKE_HEIGHT_FRACTION))
end

local function showQuakeWindow(win)
  if win:isMinimized() then
    win:unminimize()
  end
  positionQuakeWindow(win)
  win:focus()
end

local function spawnQuakeWindow()
  local command = string.format(
    "%s start --domain local-mux --attach --workspace quake --class wezterm-quake >/dev/null 2>&1 &",
    weztermBin
  )
  hs.execute(command)

  hs.timer.waitUntil(findQuakeWindow, function()
    local win = findQuakeWindow()
    if win then
      showQuakeWindow(win)
    end
  end, 0.1)
end

local function toggleQuakeTerm()
  local win = findQuakeWindow()
  if not win then
    spawnQuakeWindow()
    return
  end

  if win:isMinimized() then
    showQuakeWindow(win)
  else
    win:minimize()
  end
end

Bind({ "alt" }, "`", nil, toggleQuakeTerm)
