; F16 Window pseudo-modifier bindings.
; Backends: "komorebi" (default), "standalone", "glazewm".
; Mirrors hammerspoon-nix/myCfg/WindowManager/{init,yabai,window}.lua.
#Requires AutoHotkey v2.0

global WindowPM := PseudoModifier(
    TLTR_CONFIG["windowKey"],
    "Window",
    TLTR_CONFIG["timeoutMs"],
    TLTR_CONFIG["hudStyle"]
)

global TLTR_Backend := TLTR_CONFIG["backend"]
global TLTR_Komorebic := TLTR_ExpandEnv(TLTR_CONFIG["komorebicExe"])
global TLTR_GlazeWm := TLTR_ExpandEnv(TLTR_CONFIG["glazewmExe"])

TLTR_KomorebiCmd(args) {
    TLTR_RunAsync(TLTR_QuoteArg(TLTR_Komorebic) . " " . args)
}

TLTR_GlazeCmd(args) {
    TLTR_RunAsync(TLTR_QuoteArg(TLTR_GlazeWm) . " command " . args)
}

; Space overview (Mission Control equivalent).
WindowPM.Bind("", "Space", (*) => Send("#{Tab}"))

; ── Cycle visible windows spatially (up = prev, down = next, wrap) ────────────
TLTR_CycleWindow(offset) {
    wins := TLTR_GetSortedVisibleWindows()
    if (wins.Length == 0) {
        return
    }
    focusedIdx := 1
    for i, w in wins {
        if (w["focused"]) {
            focusedIdx := i
            break
        }
    }
    targetIdx := Mod(focusedIdx - 1 + offset + wins.Length, wins.Length) + 1
    try WinActivate(wins[targetIdx]["hwnd"])
}
WindowPM.Bind("", "Up", (*) => TLTR_CycleWindow(-1))
WindowPM.Bind("", "Down", (*) => TLTR_CycleWindow(1))

; ── Switch spaces on current display (left = prev, right = next, wrap) ────────
TLTR_FocusAdjacentSpace(offset) {
    switch TLTR_Backend {
        case "komorebi":
            TLTR_KomorebiCmd("cycle-workspace " . (offset > 0 ? "next" : "previous"))
        case "glazewm":
            TLTR_GlazeCmd("focus " . (offset > 0 ? "--next-workspace" : "--prev-workspace"))
        default:
            if (VDA.Available()) {
                count := VDA.GetDesktopCount()
                cur := VDA.GetCurrentDesktopNumber()
                if (count > 0 && cur >= 0) {
                    VDA.GoToDesktopNumber(Mod(cur + offset + count, count))
                    return
                }
            }
            Send(offset > 0 ? "^#{Right}" : "^#{Left}")
    }
}
WindowPM.Bind("", "Left", (*) => TLTR_FocusAdjacentSpace(-1))
WindowPM.Bind("", "Right", (*) => TLTR_FocusAdjacentSpace(1))

; ── Create / destroy space (c / d) ────────────────────────────────────────────
TLTR_SpaceExist(action) {
    switch TLTR_Backend {
        case "komorebi":
            if (action == "create") {
                TLTR_KomorebiCmd("new-workspace")
            } else {
                TLTR_Notify("Komorebi has no direct destroy-workspace command")
            }
        case "glazewm":
            TLTR_Notify("GlazeWM manages workspaces dynamically")
        default:
            Send(action == "create" ? "^#d" : "^#{F4}")
    }
}
WindowPM.Bind("", "c", (*) => TLTR_SpaceExist("create"))
WindowPM.Bind("", "d", (*) => TLTR_SpaceExist("destroy"))

; ── Throw window to adjacent space (y/l no-follow, tab/shift+tab follow) ──────
TLTR_ThrowWindowToAdjacentSpace(offset, follow) {
    switch TLTR_Backend {
        case "komorebi":
            verb := follow ? "cycle-move-to-workspace" : "cycle-send-to-workspace"
            TLTR_KomorebiCmd(verb . " " . (offset > 0 ? "next" : "previous"))
        case "glazewm":
            dir := offset > 0 ? "--next-workspace" : "--prev-workspace"
            TLTR_GlazeCmd("move " . dir)
            if (follow) {
                TLTR_GlazeCmd("focus " . dir)
            }
        default:
            if (!VDA.Available()) {
                TLTR_Notify("Set programs.tltr-userspace.virtualDesktopDll for standalone throw")
                return
            }
            hwnd := WinExist("A")
            count := VDA.GetDesktopCount()
            cur := VDA.GetCurrentDesktopNumber()
            if (!hwnd || count <= 0 || cur < 0) {
                return
            }
            target := Mod(cur + offset + count, count)
            VDA.MoveWindowToDesktopNumber(hwnd, target)
            if (follow) {
                VDA.GoToDesktopNumber(target)
                try WinActivate(hwnd)
            }
    }
}
WindowPM.Bind("", "y", (*) => TLTR_ThrowWindowToAdjacentSpace(1, false))
WindowPM.Bind("", "l", (*) => TLTR_ThrowWindowToAdjacentSpace(-1, false))
WindowPM.Bind("", "Tab", (*) => TLTR_ThrowWindowToAdjacentSpace(1, true))
WindowPM.Bind("+", "Tab", (*) => TLTR_ThrowWindowToAdjacentSpace(-1, true))

; ── Focus display in direction + warp cursor to center (n/i/u/,) ──────────────
TLTR_FocusDisplay(dir) {
    cur := TLTR_MonitorForCursor()
    tgt := TLTR_FindMonitorInDirection(cur, dir)
    if (!IsObject(tgt)) {
        edges := TLTR_MapGet(TLTR_CONFIG, "lanMouseEdges", "")
        if (TLTR_MapGet(edges, dir, false)) {
            for pm in TLTR_PseudoModifiers {
                pm.Exit()
            }
            TLTR_PushToLanMouseEdge(cur, dir)
        }
        return
    }
    switch TLTR_Backend {
        case "komorebi":
            ; komorebic monitor indices are 0-based; keep cursor warp synchronized with MonitorGet.
            TLTR_KomorebiCmd("focus-monitor " . (tgt["index"] - 1))
        case "glazewm":
            gdir := (dir == "west") ? "left" : (dir == "east") ? "right" : (dir == "north") ? "up" : "down"
            TLTR_GlazeCmd("focus --direction " . gdir)
    }
    TLTR_WarpCursorToMonitor(tgt)
    if (TLTR_Backend == "standalone") {
        TLTR_ActivateTopWindowOnMonitor(tgt)
    }
}
WindowPM.Bind("", "n", (*) => TLTR_FocusDisplay("west"))
WindowPM.Bind("", "i", (*) => TLTR_FocusDisplay("east"))
WindowPM.Bind("", "u", (*) => TLTR_FocusDisplay("north"))
WindowPM.Bind("", ",", (*) => TLTR_FocusDisplay("south"))

; ── Move focused window to display west/east (m / o) ──────────────────────────
TLTR_MoveWindowDisplay(dir) {
    switch TLTR_Backend {
        case "komorebi":
            TLTR_KomorebiCmd("cycle-send-to-monitor " . (dir == "west" ? "previous" : "next"))
        case "glazewm":
            TLTR_GlazeCmd("move --direction " . (dir == "west" ? "left" : "right"))
        default:
            TLTR_MoveActiveWindowToMonitor(dir)
    }
}
WindowPM.Bind("", "m", (*) => TLTR_MoveWindowDisplay("west"))
WindowPM.Bind("", "o", (*) => TLTR_MoveWindowDisplay("east"))

; ── Sticky / always-on-top / PiP toggle (p) ───────────────────────────────────
TLTR_TogglePiP() {
    hwnd := WinExist("A")
    if (!hwnd) {
        return
    }
    if (TLTR_Backend == "komorebi") {
        TLTR_KomorebiCmd("toggle-float")
    } else if (TLTR_Backend == "glazewm") {
        TLTR_GlazeCmd("toggle-floating")
    }
    WinSetAlwaysOnTop(-1, hwnd)
    if (VDA.Available()) {
        VDA.TogglePinWindow(hwnd)
    }
}
WindowPM.Bind("", "p", (*) => TLTR_TogglePiP())

; ── 0-9 window snapping (TR numpad layout matching window.lua) ────────────────
TLTR_SnapEnsureFloat() {
    if (TLTR_Backend == "komorebi") {
        TLTR_KomorebiCmd("toggle-float")
        Sleep(40)
    } else if (TLTR_Backend == "glazewm") {
        TLTR_GlazeCmd("toggle-floating")
        Sleep(40)
    }
}

TLTR_CenterWindow() {
    hwnd := WinExist("A")
    if (!hwnd) {
        return
    }
    TLTR_SnapEnsureFloat()
    mon := TLTR_MonitorForWindow(hwnd)
    if (WinGetMinMax(hwnd) == 1) {
        WinRestore(hwnd)
    }
    WinGetPos(, , &ww, &wh, hwnd)
    x := Round(mon["wl"] + (mon["ww"] - ww) / 2)
    y := Round(mon["wt"] + (mon["wh"] - wh) / 2)
    WinMove(x, y, , , hwnd)
}

TLTR_MaximizeWindow() {
    if (TLTR_Backend == "komorebi") {
        TLTR_KomorebiCmd("toggle-monocle")
        return
    }
    if (TLTR_Backend == "glazewm") {
        TLTR_GlazeCmd("toggle-fullscreen")
        return
    }
    hwnd := WinExist("A")
    if (hwnd) {
        WinMaximize(hwnd)
    }
}

TLTR_GridSnap(fx, fy, fw, fh) {
    TLTR_SnapEnsureFloat()
    TLTR_SnapActiveWindow(fx, fy, fw, fh)
}

WindowPM.Bind("", "0", (*) => TLTR_CenterWindow())
WindowPM.Bind("", "1", (*) => TLTR_GridSnap(0.0, 0.5, 0.5, 0.5))
WindowPM.Bind("", "2", (*) => TLTR_GridSnap(0.0, 0.5, 1.0, 0.5))
WindowPM.Bind("", "3", (*) => TLTR_GridSnap(0.5, 0.5, 0.5, 0.5))
WindowPM.Bind("", "4", (*) => TLTR_GridSnap(0.0, 0.0, 0.5, 1.0))
WindowPM.Bind("", "5", (*) => TLTR_MaximizeWindow())
WindowPM.Bind("", "6", (*) => TLTR_GridSnap(0.5, 0.0, 0.5, 1.0))
WindowPM.Bind("", "7", (*) => TLTR_GridSnap(0.0, 0.0, 0.5, 0.5))
WindowPM.Bind("", "8", (*) => TLTR_GridSnap(0.0, 0.0, 1.0, 0.5))
WindowPM.Bind("", "9", (*) => TLTR_GridSnap(0.5, 0.0, 0.5, 0.5))

; ── Choosers (w = current space, a = same app, s = all spaces) ────────────────
WindowPM.Bind("", "w", (*) => TLTR_ShowCurrentSpaceChooser())
WindowPM.Bind("", "a", (*) => TLTR_ShowSameAppChooser())
WindowPM.Bind("", "s", (*) => TLTR_ShowSpaceChooser())
