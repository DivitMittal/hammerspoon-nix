; Filterable AHK v2 Gui ListView choosers mirroring hammerspoon-nix/myCfg/WindowManager/chooser.lua.
;   F16+w: windows on current space/desktop (spatial order)
;   F16+a: all windows of the focused app across spaces/displays
;   F16+s: all spaces/workspaces ordered by display (Ctrl+R to rename when supported)
#Requires AutoHotkey v2.0

global TLTR_ChooserState := Map("gui", "", "lv", "", "items", [], "filtered", [], "onPick", "", "onRename", "")

TLTR_ChooserIsActive(*) {
    return IsObject(TLTR_ChooserState["gui"]) && IsObject(TLTR_ChooserState["onRename"]) && WinActive(TLTR_ChooserState["gui"].Hwnd)
}

TLTR_ChooserRenameSelected(*) {
    onRename := TLTR_ChooserState["onRename"]
    lv := TLTR_ChooserState["lv"]
    if (!IsObject(onRename) || !IsObject(lv)) {
        return
    }
    row := lv.GetNext(0, "Focused")
    if (row <= 0 || row > TLTR_ChooserState["filtered"].Length) {
        return
    }
    chosen := TLTR_ChooserState["filtered"][row]
    TLTR_CloseChooser()
    onRename.Call(chosen)
}

HotIf(TLTR_ChooserIsActive)
Hotkey("^r", TLTR_ChooserRenameSelected)
HotIf()

TLTR_CloseChooser(*) {
    if (IsObject(TLTR_ChooserState["gui"])) {
        try TLTR_ChooserState["gui"].Destroy()
        TLTR_ChooserState["gui"] := ""
        TLTR_ChooserState["lv"] := ""
    }
}

TLTR_OpenChooser(title, items, onPick, onRename := "") {
    TLTR_CloseChooser()
    if (items.Length == 0) {
        TLTR_Notify("No items")
        return
    }

    g := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", title)
    g.SetFont("s10", "CaskaydiaCove Nerd Font Mono")
    search := g.AddEdit("w620")
    lv := g.AddListView("w620 r10 -Multi", ["Item", "Details"])
    lv.ModifyCol(1, 260)
    lv.ModifyCol(2, 340)

    TLTR_ChooserState["gui"] := g
    TLTR_ChooserState["lv"] := lv
    TLTR_ChooserState["items"] := items
    TLTR_ChooserState["filtered"] := items.Clone()
    TLTR_ChooserState["onPick"] := onPick
    TLTR_ChooserState["onRename"] := onRename

    populate(query) {
        lv.Delete()
        filtered := []
        q := StrLower(Trim(query))
        for item in items {
            if (q == "" || InStr(StrLower(item["text"]), q) || InStr(StrLower(item["subText"]), q)) {
                filtered.Push(item)
                lv.Add(, item["text"], item["subText"])
            }
        }
        TLTR_ChooserState["filtered"] := filtered
        if (filtered.Length > 0) {
            lv.Modify(1, "Select Focus")
        }
    }

    pickSelected(*) {
        row := lv.GetNext(0, "Focused")
        if (row <= 0 || row > TLTR_ChooserState["filtered"].Length) {
            return
        }
        chosen := TLTR_ChooserState["filtered"][row]
        TLTR_CloseChooser()
        onPick.Call(chosen)
    }

    search.OnEvent("Change", (*) => populate(search.Value))
    lv.OnEvent("DoubleClick", pickSelected)
    g.OnEvent("Escape", TLTR_CloseChooser)
    g.OnEvent("Close", TLTR_CloseChooser)

    btnOk := g.AddButton("Default w0 h0 x0 y0", "OK")
    btnOk.OnEvent("Click", pickSelected)

    populate("")
    g.Show("AutoSize Center")
    search.Focus()
}

TLTR_FocusWindowItem(item) {
    hwnd := TLTR_MapGet(item, "hwnd", 0)
    if (hwnd) {
        try WinActivate(hwnd)
    }
}

TLTR_ShowCurrentSpaceChooser() {
    wins := TLTR_GetSortedVisibleWindows()
    items := []
    for w in wins {
        mark := w["focused"] ? "● " : ""
        items.Push(Map(
            "text", mark . w["app"],
            "subText", w["title"],
            "hwnd", w["hwnd"]
        ))
    }
    TLTR_OpenChooser("Choose window on this space", items, TLTR_FocusWindowItem)
}

TLTR_ShowSameAppChooser() {
    active := WinExist("A")
    if (!active) {
        return
    }
    try {
        targetApp := WinGetProcessName(active)
    } catch {
        return
    }
    items := []
    for w in TLTR_GetSortedVisibleWindows() {
        if (StrLower(w["app"]) != StrLower(targetApp)) {
            continue
        }
        mark := w["focused"] ? "● " : ""
        mon := TLTR_MonitorForWindow(w["hwnd"])
        items.Push(Map(
            "text", mark . w["title"],
            "subText", "display " . mon["index"],
            "hwnd", w["hwnd"]
        ))
    }
    TLTR_OpenChooser("Choose " . targetApp . " window", items, TLTR_FocusWindowItem)
}

TLTR_ShowSpaceChooser() {
    backend := TLTR_CONFIG["backend"]
    if (backend == "komorebi") {
        raw := TLTR_RunCapture(TLTR_QuoteArg(TLTR_ExpandEnv(TLTR_CONFIG["komorebicExe"])) . " state")
        data := TLTR_JsonParse(raw)
        items := []
        if (IsObject(data) && data is Map) {
            monitorsObj := TLTR_MapGet(data, "monitors", "")
            monitors := TLTR_MapGet(monitorsObj, "elements", [])
            focusedMonIdx := TLTR_MapGet(monitorsObj, "focused", -1)
            for mi, mon in monitors {
                mIdx := mi - 1
                wsObj := TLTR_MapGet(mon, "workspaces", "")
                workspaces := TLTR_MapGet(wsObj, "elements", [])
                focusedWsIdx := TLTR_MapGet(wsObj, "focused", -1)
                for wi, ws in workspaces {
                    wIdx := wi - 1
                    name := TLTR_MapGet(ws, "name", "")
                    if (name == "") {
                        name := "Workspace " . wi
                    }
                    mark := (mIdx == focusedMonIdx && wIdx == focusedWsIdx) ? "● " : ""
                    containersObj := TLTR_MapGet(ws, "containers", "")
                    containers := TLTR_MapGet(containersObj, "elements", [])
                    items.Push(Map(
                        "text", mark . name,
                        "subText", "display " . mi . " · index " . wi . " · " . containers.Length . " windows",
                        "monitorIdx", mIdx,
                        "workspaceIdx", wIdx
                    ))
                }
            }
        }
        if (items.Length == 0) {
            TLTR_Notify("Could not read komorebic state")
            return
        }
        pickKomorebi(chosen) {
            k := TLTR_QuoteArg(TLTR_ExpandEnv(TLTR_CONFIG["komorebicExe"]))
            TLTR_RunAsync(k . " focus-monitor-workspace " . chosen["monitorIdx"] . " " . chosen["workspaceIdx"])
        }
        TLTR_OpenChooser("Choose workspace", items, pickKomorebi)
        return
    }

    if (backend == "glazewm") {
        raw := TLTR_RunCapture(TLTR_QuoteArg(TLTR_ExpandEnv(TLTR_CONFIG["glazewmExe"])) . " query workspaces")
        data := TLTR_JsonParse(raw)
        items := []
        if (IsObject(data) && data is Map) {
            inner := TLTR_MapGet(data, "data", "")
            workspaces := TLTR_MapGet(inner, "workspaces", [])
            for ws in workspaces {
                name := TLTR_MapGet(ws, "name", "?")
                mark := TLTR_MapGet(ws, "hasFocus", false) ? "● " : ""
                items.Push(Map(
                    "text", mark . name,
                    "subText", "glazewm workspace",
                    "name", name
                ))
            }
        }
        if (items.Length == 0) {
            TLTR_Notify("Could not read glazewm workspaces")
            return
        }
        pickGlaze(chosen) {
            g := TLTR_QuoteArg(TLTR_ExpandEnv(TLTR_CONFIG["glazewmExe"]))
            TLTR_RunAsync(g . " command focus --workspace " . TLTR_QuoteArg(chosen["name"]))
        }
        TLTR_OpenChooser("Choose workspace", items, pickGlaze)
        return
    }

    ; Standalone backend: VirtualDesktopAccessor.dll if available, else Task View.
    if (!VDA.Available()) {
        Send("#{Tab}")
        return
    }
    count := VDA.GetDesktopCount()
    cur := VDA.GetCurrentDesktopNumber()
    items := []
    Loop count {
        idx := A_Index - 1
        mark := (idx == cur) ? "● " : ""
        items.Push(Map(
            "text", mark . VDA.GetDesktopName(idx),
            "subText", "desktop " . A_Index,
            "desktopIdx", idx
        ))
    }
    pickDesktop(chosen) {
        VDA.GoToDesktopNumber(chosen["desktopIdx"])
    }
    renameDesktop(chosen) {
        res := InputBox("New name for desktop " . (chosen["desktopIdx"] + 1), "Rename Desktop", "w300 h120", VDA.GetDesktopName(chosen["desktopIdx"]))
        if (res.Result == "OK" && Trim(res.Value) != "") {
            VDA.SetDesktopName(chosen["desktopIdx"], Trim(res.Value))
        }
        TLTR_ShowSpaceChooser()
    }
    TLTR_OpenChooser("Choose space (Ctrl+R to rename)", items, pickDesktop, renameDesktop)
}
