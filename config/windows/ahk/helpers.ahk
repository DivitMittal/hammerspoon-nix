; Shared helpers for TLTR-userspace AHK v2 scripts:
; async CLI execution, stdout JSON capture, minimal JSON parser, monitor geometry,
; cursor warping, window snapping, and optional VirtualDesktopAccessor.dll bindings.
#Requires AutoHotkey v2.0

; Expand %VAR% references in paths from Nix config.
TLTR_ExpandEnv(path) {
    if (path == "") {
        return ""
    }
    size := DllCall("ExpandEnvironmentStrings", "str", path, "ptr", 0, "uint", 0, "uint")
    if (size == 0) {
        return path
    }
    buf := Buffer(size * 2)
    DllCall("ExpandEnvironmentStrings", "str", path, "ptr", buf, "uint", size, "uint")
    return StrGet(buf)
}

TLTR_QuoteArg(val) {
    return '"' . StrReplace(String(val), '"', '\"') . '"'
}

TLTR_RunAsync(cmdLine) {
    if (cmdLine == "") {
        return
    }
    try {
        Run(cmdLine, , "Hide")
    } catch as err {
        TLTR_Notify("Command failed: " . err.Message)
    }
}

; Execute a CLI query outside the keyboard hook and capture stdout to a temp file.
TLTR_RunCapture(cmdLine) {
    tmp := A_Temp . "\tltr-" . A_TickCount . "-" . Random(1000, 9999) . ".out"
    full := A_ComSpec . ' /d /s /c "' . cmdLine . ' > ' . TLTR_QuoteArg(tmp) . ' 2>NUL"'
    try {
        RunWait(full, , "Hide")
        if (FileExist(tmp)) {
            out := FileRead(tmp, "UTF-8")
            FileDelete(tmp)
            return out
        }
    } catch {
        if (FileExist(tmp)) {
            try FileDelete(tmp)
        }
    }
    return ""
}

TLTR_Notify(msg, durationMs := 1800) {
    ToolTip(msg, , , 18)
    SetTimer(() => ToolTip(, , , 18), -durationMs)
}

; ── Minimal pure-AHK v2 JSON parser (returns Map/Array/String/Number/Bool/"") ──
class _JsonParser {
    __New(text) {
        this.text := text
        this.len := StrLen(text)
        this.pos := 1
    }

    Parse() {
        this._SkipWs()
        if (this.pos > this.len) {
            return ""
        }
        return this._ParseValue()
    }

    _SkipWs() {
        while (this.pos <= this.len) {
            ch := SubStr(this.text, this.pos, 1)
            if (ch == " " || ch == "`t" || ch == "`r" || ch == "`n") {
                this.pos += 1
            } else {
                break
            }
        }
    }

    _ParseValue() {
        this._SkipWs()
        ch := SubStr(this.text, this.pos, 1)
        if (ch == "{") {
            return this._ParseObject()
        }
        if (ch == "[") {
            return this._ParseArray()
        }
        if (ch == '"') {
            return this._ParseString()
        }
        if (SubStr(this.text, this.pos, 4) == "true") {
            this.pos += 4
            return true
        }
        if (SubStr(this.text, this.pos, 5) == "false") {
            this.pos += 5
            return false
        }
        if (SubStr(this.text, this.pos, 4) == "null") {
            this.pos += 4
            return ""
        }
        return this._ParseNumber()
    }

    _ParseObject() {
        obj := Map()
        this.pos += 1
        this._SkipWs()
        if (SubStr(this.text, this.pos, 1) == "}") {
            this.pos += 1
            return obj
        }
        while (this.pos <= this.len) {
            this._SkipWs()
            key := this._ParseString()
            this._SkipWs()
            this.pos += 1 ; ':'
            obj[key] := this._ParseValue()
            this._SkipWs()
            ch := SubStr(this.text, this.pos, 1)
            this.pos += 1
            if (ch == "}") {
                break
            }
        }
        return obj
    }

    _ParseArray() {
        arr := []
        this.pos += 1
        this._SkipWs()
        if (SubStr(this.text, this.pos, 1) == "]") {
            this.pos += 1
            return arr
        }
        while (this.pos <= this.len) {
            arr.Push(this._ParseValue())
            this._SkipWs()
            ch := SubStr(this.text, this.pos, 1)
            this.pos += 1
            if (ch == "]") {
                break
            }
        }
        return arr
    }

    _ParseString() {
        this.pos += 1 ; opening '"'
        out := ""
        while (this.pos <= this.len) {
            ch := SubStr(this.text, this.pos, 1)
            this.pos += 1
            if (ch == '"') {
                return out
            }
            if (ch == "\") {
                esc := SubStr(this.text, this.pos, 1)
                this.pos += 1
                switch esc {
                    case '"': out .= '"'
                    case "\": out .= "\"
                    case "/": out .= "/"
                    case "b": out .= "`b"
                    case "f": out .= "`f"
                    case "n": out .= "`n"
                    case "r": out .= "`r"
                    case "t": out .= "`t"
                    case "u":
                        hex := SubStr(this.text, this.pos, 4)
                        this.pos += 4
                        out .= Chr(Integer("0x" . hex))
                    default: out .= esc
                }
            } else {
                out .= ch
            }
        }
        return out
    }

    _ParseNumber() {
        start := this.pos
        while (this.pos <= this.len) {
            ch := SubStr(this.text, this.pos, 1)
            if (InStr("-+.0123456789eE", ch)) {
                this.pos += 1
            } else {
                break
            }
        }
        raw := SubStr(this.text, start, this.pos - start)
        return Number(raw)
    }
}

TLTR_JsonParse(text) {
    if (Trim(text) == "") {
        return ""
    }
    try {
        return _JsonParser(text).Parse()
    } catch {
        return ""
    }
}

TLTR_MapGet(m, key, default := "") {
    return (IsObject(m) && m is Map && m.Has(key)) ? m[key] : default
}

; ── Monitor geometry & cursor warping ─────────────────────────────────────────
TLTR_GetMonitors() {
    mons := []
    count := MonitorGetCount()
    Loop count {
        i := A_Index
        MonitorGet(i, &l, &t, &r, &b)
        MonitorGetWorkArea(i, &wl, &wt, &wr, &wb)
        mons.Push(Map(
            "index", i,
            "left", l, "top", t, "right", r, "bottom", b,
            "w", r - l, "h", b - t,
            "cx", l + (r - l) / 2, "cy", t + (b - t) / 2,
            "wl", wl, "wt", wt, "wr", wr, "wb", wb,
            "ww", wr - wl, "wh", wb - wt
        ))
    }
    return mons
}

TLTR_MonitorForWindow(hwnd) {
    try {
        WinGetPos(&wx, &wy, &ww, &wh, hwnd)
        cx := wx + ww / 2
        cy := wy + wh / 2
    } catch {
        return TLTR_MonitorForCursor()
    }
    for m in TLTR_GetMonitors() {
        if (cx >= m["left"] && cx < m["right"] && cy >= m["top"] && cy < m["bottom"]) {
            return m
        }
    }
    return TLTR_GetMonitors()[1]
}

TLTR_MonitorForCursor() {
    MouseGetPos(&mx, &my)
    for m in TLTR_GetMonitors() {
        if (mx >= m["left"] && mx < m["right"] && my >= m["top"] && my < m["bottom"]) {
            return m
        }
    }
    return TLTR_GetMonitors()[1]
}

TLTR_FindMonitorInDirection(cur, dir) {
    best := ""
    bestDist := 1e18
    for m in TLTR_GetMonitors() {
        if (m["index"] == cur["index"]) {
            continue
        }
        dx := m["cx"] - cur["cx"]
        dy := m["cy"] - cur["cy"]
        ok := false
        switch dir {
            case "west": ok := (dx < -10)
            case "east": ok := (dx > 10)
            case "north": ok := (dy < -10)
            case "south": ok := (dy > 10)
        }
        if (!ok) {
            continue
        }
        dist := (dx * dx) + (dy * dy)
        if (dist < bestDist) {
            bestDist := dist
            best := m
        }
    }
    return best
}

TLTR_WarpCursorToMonitor(mon) {
    DllCall("SetCursorPos", "int", Round(mon["cx"]), "int", Round(mon["cy"]))
}

TLTR_SendRelativeMouseMove(dx, dy) {
    cbSize := (A_PtrSize == 8) ? 40 : 28
    off := A_PtrSize
    buf := Buffer(cbSize, 0)
    NumPut("uint", 0, buf, 0)               ; INPUT_MOUSE
    NumPut("int", Round(dx), buf, off)      ; mi.dx
    NumPut("int", Round(dy), buf, off + 4)  ; mi.dy
    NumPut("uint", 0x0001, buf, off + 12)   ; MOUSEEVENTF_MOVE
    DllCall("SendInput", "uint", 1, "ptr", buf, "int", cbSize, "uint")
}

; Push the cursor across an outer monitor edge via SendInput(MOUSEEVENTF_MOVE)
; so lan-mouse's WH_MOUSE_LL hook observes an in-bounds -> out-of-bounds crossing.
TLTR_PushToLanMouseEdge(mon, dir) {
    switch dir {
        case "west":
            ex := mon["left"] + 2
            ey := Round(mon["cy"])
            seedDx := -1, seedDy := 0
            pushDx := -12, pushDy := 0
        case "east":
            ex := mon["right"] - 3
            ey := Round(mon["cy"])
            seedDx := 1, seedDy := 0
            pushDx := 12, pushDy := 0
        case "north":
            ex := Round(mon["cx"])
            ey := mon["top"] + 2
            seedDx := 0, seedDy := -1
            pushDx := 0, pushDy := -12
        case "south":
            ex := Round(mon["cx"])
            ey := mon["bottom"] - 3
            seedDx := 0, seedDy := 1
            pushDx := 0, pushDy := 12
        default:
            return
    }
    DllCall("SetCursorPos", "int", ex, "int", ey)
    ; Seed lan-mouse's WH_MOUSE_LL PREV_POS inside display bounds before crossing.
    TLTR_SendRelativeMouseMove(seedDx, seedDy)
    TLTR_SendRelativeMouseMove(pushDx, pushDy)
}

TLTR_ActivateTopWindowOnMonitor(mon) {
    for hwnd in WinGetList() {
        if (!TLTR_IsSelectableWindow(hwnd)) {
            continue
        }
        wmon := TLTR_MonitorForWindow(hwnd)
        if (wmon["index"] == mon["index"]) {
            try WinActivate(hwnd)
            return true
        }
    }
    return false
}

; ── Selectable windows & spatial sort (x -> y -> hwnd) ────────────────────────
TLTR_IsSelectableWindow(hwnd) {
    try {
        title := WinGetTitle(hwnd)
        if (title == "") {
            return false
        }
        cls := WinGetClass(hwnd)
        if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd") {
            return false
        }
        style := WinGetStyle(hwnd)
        if !(style & 0x10000000) { ; WS_VISIBLE
            return false
        }
        exStyle := WinGetExStyle(hwnd)
        if (exStyle & 0x80) { ; WS_EX_TOOLWINDOW
            return false
        }
        if (WinGetMinMax(hwnd) == -1) {
            return false
        }
        return true
    } catch {
        return false
    }
}

TLTR_SortSpatial(items) {
    n := items.Length
    if (n <= 1) {
        return items
    }
    Loop n - 1 {
        i := A_Index
        j := i + 1
        while (j <= n) {
            a := items[i]
            b := items[j]
            swap := false
            if (a["x"] != b["x"]) {
                swap := a["x"] > b["x"]
            } else if (a["y"] != b["y"]) {
                swap := a["y"] > b["y"]
            } else {
                swap := a["hwnd"] > b["hwnd"]
            }
            if (swap) {
                items[i] := b
                items[j] := a
            }
            j += 1
        }
    }
    return items
}

TLTR_GetSortedVisibleWindows() {
    items := []
    active := WinExist("A")
    for hwnd in WinGetList() {
        if (!TLTR_IsSelectableWindow(hwnd)) {
            continue
        }
        try {
            WinGetPos(&wx, &wy, &ww, &wh, hwnd)
            proc := WinGetProcessName(hwnd)
            title := WinGetTitle(hwnd)
            items.Push(Map(
                "hwnd", hwnd,
                "x", wx, "y", wy, "w", ww, "h", wh,
                "app", proc,
                "title", title,
                "focused", (hwnd == active)
            ))
        }
    }
    return TLTR_SortSpatial(items)
}

TLTR_SnapActiveWindow(fx, fy, fw, fh) {
    hwnd := WinExist("A")
    if (!hwnd) {
        return
    }
    mon := TLTR_MonitorForWindow(hwnd)
    if (WinGetMinMax(hwnd) == 1) {
        WinRestore(hwnd)
    }
    x := Round(mon["wl"] + mon["ww"] * fx)
    y := Round(mon["wt"] + mon["wh"] * fy)
    w := Round(mon["ww"] * fw)
    h := Round(mon["wh"] * fh)
    WinMove(x, y, w, h, hwnd)
}

TLTR_MoveActiveWindowToMonitor(dir) {
    hwnd := WinExist("A")
    if (!hwnd) {
        return
    }
    cur := TLTR_MonitorForWindow(hwnd)
    tgt := TLTR_FindMonitorInDirection(cur, dir)
    if (!IsObject(tgt)) {
        return
    }
    wasMax := (WinGetMinMax(hwnd) == 1)
    if (wasMax) {
        WinRestore(hwnd)
    }
    WinGetPos(&wx, &wy, &ww, &wh, hwnd)
    relX := (wx - cur["wl"]) / Max(1, cur["ww"])
    relY := (wy - cur["wt"]) / Max(1, cur["wh"])
    relW := ww / Max(1, cur["ww"])
    relH := wh / Max(1, cur["wh"])
    nx := Round(tgt["wl"] + tgt["ww"] * relX)
    ny := Round(tgt["wt"] + tgt["wh"] * relY)
    nw := Round(tgt["ww"] * Min(1.0, relW))
    nh := Round(tgt["wh"] * Min(1.0, relH))
    WinMove(nx, ny, nw, nh, hwnd)
    if (wasMax) {
        WinMaximize(hwnd)
    }
}

; ── Optional VirtualDesktopAccessor.dll wrapper (for standalone backend) ──────
class VDA {
    static _hModule := 0
    static _dllPath := ""

    static Available() {
        if (this._hModule) {
            return true
        }
        path := TLTR_ExpandEnv(TLTR_CONFIG["virtualDesktopDll"])
        if (path == "" || !FileExist(path)) {
            return false
        }
        this._hModule := DllCall("LoadLibrary", "str", path, "ptr")
        this._dllPath := path
        return this._hModule != 0
    }

    static _Proc(name) {
        return DllCall("GetProcAddress", "ptr", this._hModule, "astr", name, "ptr")
    }

    static GetCurrentDesktopNumber() {
        return this.Available() ? DllCall(this._Proc("GetCurrentDesktopNumber"), "int") : -1
    }

    static GetDesktopCount() {
        return this.Available() ? DllCall(this._Proc("GetDesktopCount"), "int") : 0
    }

    static GoToDesktopNumber(n) {
        if (this.Available()) {
            DllCall(this._Proc("GoToDesktopNumber"), "int", n)
        }
    }

    static MoveWindowToDesktopNumber(hwnd, n) {
        if (this.Available()) {
            DllCall(this._Proc("MoveWindowToDesktopNumber"), "ptr", hwnd, "int", n)
        }
    }

    static TogglePinWindow(hwnd) {
        if (!this.Available()) {
            return
        }
        isPinned := DllCall(this._Proc("IsPinnedWindow"), "ptr", hwnd, "int")
        if (isPinned) {
            DllCall(this._Proc("UnPinWindow"), "ptr", hwnd)
        } else {
            DllCall(this._Proc("PinWindow"), "ptr", hwnd)
        }
    }

    static GetDesktopName(n) {
        if (!this.Available()) {
            return "Desktop " . (n + 1)
        }
        proc := this._Proc("GetDesktopName")
        if (!proc) {
            return "Desktop " . (n + 1)
        }
        buf := Buffer(512, 0)
        DllCall(proc, "int", n, "ptr", buf, "ptr", buf.Size)
        name := StrGet(buf, "UTF-8")
        return name != "" ? name : "Desktop " . (n + 1)
    }

    static SetDesktopName(n, name) {
        if (!this.Available()) {
            return false
        }
        proc := this._Proc("SetDesktopName")
        if (!proc) {
            return false
        }
        return DllCall(proc, "int", n, "astr", name, "int") != 0
    }
}
