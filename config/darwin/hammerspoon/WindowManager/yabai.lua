local function resolveBin(bin)
  if resolvebin then
    return resolvebin(bin)
  end

  local output, _, _, _ = hs.execute(string.format("which %s", bin), true)
  return string.gsub(output, "%s+", "")
end

local yabaiBin = resolveBin "yabai"
local Yabai = {}

local function shellQuote(value)
  return string.format("'%s'", tostring(value):gsub("'", "'\\''"))
end

-- yabai's client resolves its socket from $USER, but Hammerspoon's GUI-agent
-- environment doesn't export it. Resolve it once and prefix every command, so
-- they keep running through a plain (fast) shell instead of a login shell.
local userName = os.getenv "USER"
if not userName or userName == "" then
  userName = string.gsub(hs.execute("id -un", true), "%s+", "")
end
local yabaiCmd = string.format("USER=%s %s", shellQuote(userName), yabaiBin)

function Yabai.action(args)
  local command = string.format("%s -m %s", yabaiCmd, args)
  print(string.format("yabai: %s", command))
  hs.execute(command)
end

function Yabai.query(args)
  local command = string.format("%s -m query --%s", yabaiCmd, args)
  print(string.format("yabai: %s", command))
  return hs.execute(command)
end

function Yabai.queryJson(args, errorMessage)
  -- Assign to a local first: hs.execute returns (output, status, type, rc),
  -- and passing Yabai.query directly as the last call argument would expand
  -- all four into hs.json.decode, whose extra `status` arg makes it throw.
  local output = Yabai.query(args)
  local ok, value = pcall(hs.json.decode, output)

  if not ok or type(value) ~= "table" then
    hs.alert.show(errorMessage)
    return nil
  end

  return value
end

function Yabai.focusWindow(windowId)
  Yabai.action(string.format("window --focus %s", windowId))
end

function Yabai.focusSpace(spaceIndex)
  Yabai.action(string.format("space --focus %s", spaceIndex))
end

function Yabai.renameSpace(spaceIndex, label)
  Yabai.action(string.format("space %s --label %s", spaceIndex, shellQuote(label)))
end

-- Visible, selectable windows on the current space, sorted into a stable
-- left-to-right, top-to-bottom order (x → y → id). Pure Lua: one yabai
-- query, no jq subprocess and no shell-quoting hazards.
local function sortedVisibleWindows()
  local windows = Yabai.queryJson("windows --space", "Could not read yabai windows")
  if not windows then
    return nil
  end

  local visible = {}
  for _, win in ipairs(windows) do
    if win["is-visible"] == true and win.role ~= "AXUnknown" then
      visible[#visible + 1] = win
    end
  end

  table.sort(visible, function(a, b)
    if a.frame.x ~= b.frame.x then
      return a.frame.x < b.frame.x
    end
    if a.frame.y ~= b.frame.y then
      return a.frame.y < b.frame.y
    end
    return a.id < b.id
  end)

  return visible
end

-- Focus windows linearly (BSP & floating) — up = prev, down = next, both wrap.
local focusOffset = { up = -1, down = 1 }
for key, offset in pairs(focusOffset) do
  windowBind(key, nil, function()
    local windows = sortedVisibleWindows()
    if not windows or #windows == 0 then
      return
    end

    local focusedIndex
    for index, win in ipairs(windows) do
      if win["has-focus"] then
        focusedIndex = index
        break
      end
    end
    if not focusedIndex then
      return
    end

    -- 1-based modular neighbour; wraps at both ends like the old jq filter.
    local target = (focusedIndex - 1 + offset) % #windows + 1
    Yabai.focusWindow(windows[target].id)
  end)
end

-- Mission-control index of the space `offset` steps from the focused one,
-- restricted to (and wrapping within) the current display. nil if unknown.
local function adjacentSpaceOnDisplay(offset)
  local spaces = Yabai.queryJson("spaces --display", "Could not read yabai spaces")
  if not spaces or #spaces == 0 then
    return nil
  end

  table.sort(spaces, function(a, b)
    return a.index < b.index
  end)

  local focusedIndex
  for i, space in ipairs(spaces) do
    if space["has-focus"] then
      focusedIndex = i
      break
    end
  end
  if not focusedIndex then
    return nil
  end

  return spaces[(focusedIndex - 1 + offset) % #spaces + 1].index
end

-- Focus the next/previous space within the current display (wraps).
local spaceFocus = { right = 1, left = -1 }
for key, offset in pairs(spaceFocus) do
  windowBind(key, nil, function()
    local index = adjacentSpaceOnDisplay(offset)
    if index then
      Yabai.focusSpace(index)
    end
  end)
end

-- Create or destroy spaces
local refreshSpaceman = function()
  hs.eventtap.keyStroke({ "ctrl" }, "escape", 0.2)
end
local exist = { c = "create", d = "destroy" }
for key, action in pairs(exist) do
  windowBind(key, nil, function()
    Yabai.action(string.format("space --%s", action))
    refreshSpaceman()
  end)
end

-- Throw the focused window to the next/previous space within the current
-- display; optionally follow it by focusing that space and keeping focus on
-- the moved window (yabai does not follow by default).
local function throwWindowToAdjacentSpace(offset, follow)
  local index = adjacentSpaceOnDisplay(offset)
  if not index then
    return
  end

  local winId
  if follow then
    local focused = Yabai.queryJson("windows --window", "Could not read focused window")
    winId = focused and focused.id or nil
  end

  Yabai.action(string.format("window --space %s", index))
  if follow then
    Yabai.focusSpace(index)
    if winId then
      Yabai.focusWindow(winId)
    end
  end
end

windowBind("y", nil, function()
  throwWindowToAdjacentSpace(1, false)
end)

windowBind("l", nil, function()
  throwWindowToAdjacentSpace(-1, false)
end)

windowBind("tab", nil, function()
  throwWindowToAdjacentSpace(1, true)
end)

windowBind("tab", { "shift" }, function()
  throwWindowToAdjacentSpace(-1, true)
end)

-- Optional lan-mouse peer edges ("west"|"east"|"north"|"south").
-- Loaded from global TLTR_LAN_MOUSE_EDGES or Nix-generated lan_mouse_edges.lua;
-- remains empty (no-op) when running standalone.
local function loadLanMouseEdges()
  local raw = TLTR_LAN_MOUSE_EDGES
  if type(raw) ~= "table" then
    local ok, mod = pcall(require, "lan_mouse_edges")
    if ok and type(mod) == "table" then
      raw = mod
    end
  end

  local edges = {}
  if type(raw) ~= "table" then
    return edges
  end

  for k, v in pairs(raw) do
    if type(k) == "number" and type(v) == "string" then
      edges[v] = true
    elseif type(k) == "string" and v then
      edges[k] = true
    end
  end
  return edges
end

local lanMouseEdges = loadLanMouseEdges()

local function pushToLanMouseEdge(dir)
  if WindowModifier then
    WindowModifier:exit()
  end
  if PointerModifier then
    PointerModifier:exit()
  end

  local screens = hs.screen.allScreens()
  if not screens or #screens == 0 then
    return
  end

  local xmin, xmax, ymin, ymax = math.huge, -math.huge, math.huge, -math.huge
  for _, s in ipairs(screens) do
    local f = s:fullFrame()
    if f.x < xmin then
      xmin = f.x
    end
    if f.x + f.w > xmax then
      xmax = f.x + f.w
    end
    if f.y < ymin then
      ymin = f.y
    end
    if f.y + f.h > ymax then
      ymax = f.y + f.h
    end
  end

  local cur = hs.mouse.absolutePosition() or { x = (xmin + xmax) / 2, y = (ymin + ymax) / 2 }
  local pt, dx, dy
  if dir == "west" then
    pt, dx, dy = { x = xmin, y = cur.y }, -4, 0
  elseif dir == "east" then
    pt, dx, dy = { x = xmax, y = cur.y }, 4, 0
  elseif dir == "north" then
    pt, dx, dy = { x = cur.x, y = ymin }, 0, -4
  elseif dir == "south" then
    pt, dx, dy = { x = cur.x, y = ymax }, 0, 4
  else
    return
  end

  local eventtap = require "hs.eventtap"
  local ev = eventtap.event.newMouseEvent(eventtap.event.types.mouseMoved, pt)
  ev:setProperty(eventtap.event.properties.mouseEventDeltaX, dx)
  ev:setProperty(eventtap.event.properties.mouseEventDeltaY, dy)
  ev:post()
end

-- Focus the display in a given direction and warp the cursor to its center.
-- If no local display exists in `dir` and `dir` is configured in lanMouseEdges,
-- exit active pseudo-modifiers and cross the outer edge into lan-mouse.
local function focusDisplayInDirection(dir)
  local output, status = Yabai.query(string.format("displays --display %s", dir))
  if not status then
    if lanMouseEdges[dir] then
      pushToLanMouseEdge(dir)
    end
    return
  end

  local ok, target = pcall(hs.json.decode, output)
  if not ok or type(target) ~= "table" or not target.index then
    if lanMouseEdges[dir] then
      pushToLanMouseEdge(dir)
    end
    return
  end

  Yabai.action(string.format("display --focus %s", target.index))
  if target.frame then
    hs.mouse.absolutePosition {
      x = target.frame.x + target.frame.w / 2,
      y = target.frame.y + target.frame.h / 2,
    }
  end
end

local focusDisplay = { n = "west", i = "east", u = "north", [","] = "south" }
for key, dir in pairs(focusDisplay) do
  windowBind(key, nil, function()
    focusDisplayInDirection(dir)
  end)
end

-- Move the focused window to the display in a given direction.
local moveDisplay = { m = "west", o = "east" }
for key, dir in pairs(moveDisplay) do
  windowBind(key, nil, function()
    Yabai.action(string.format("window --display %s", dir))
  end)
end

-- PiP
windowBind("p", nil, function()
  Yabai.action "window --toggle sticky --toggle topmost --toggle pip"
end)

return Yabai
