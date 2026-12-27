; Zero-gap PseudoModifier engine for AutoHotkey v2.
;
; Uses dynamic Hotkey() registrations gated by HotIf() against each modal's
; state instead of stopping/starting an InputHook between held and oneshot:
;   - Zero hook teardown gap on held -> oneshot transition.
;   - Exact modifier matching (e.g., Tab vs +Tab) with no wildcard clobbering.
;   - Bound keys swallow both keyDown and keyUp; unbound keys pass through.
;   - Escape cancels immediately; 3000ms timer cancels oneshot mode.
;   - Actions dispatch asynchronously via SetTimer(fn, -1) after leaving oneshot.
#Requires AutoHotkey v2.0

global TLTR_PseudoModifiers := []

class PseudoModifier {
    __New(triggerKey, label, timeoutMs := 3000, hudStyle := "gui") {
        global TLTR_PseudoModifiers
        this.triggerKey := triggerKey
        this.label := label
        this.timeoutMs := timeoutMs
        this.hudStyle := hudStyle
        this.state := ""
        this.actionRan := false
        this._triggerDown := false
        this._hudGui := ""
        this._timeoutFn := ObjBindMethod(this, "Exit")

        TLTR_PseudoModifiers.Push(this)

        ; Global trigger (not gated by HotIf) so tapping/holding again during
        ; oneshot cleanly re-enters held mode without dropping events.
        HotIf()
        Hotkey("*" . triggerKey, ObjBindMethod(this, "_OnTriggerDown"))
        Hotkey("*" . triggerKey . " up", ObjBindMethod(this, "_OnTriggerUp"))

        ; Escape cancels while active.
        this.Bind("", "Escape", ObjBindMethod(this, "Exit"), true)
    }

    IsActive(*) {
        return this.state != ""
    }

    EnterHeld() {
        global TLTR_PseudoModifiers
        for pm in TLTR_PseudoModifiers {
            if (pm != this && pm.IsActive()) {
                pm.Exit()
            }
        }
        this.state := "held"
        this.actionRan := false
        SetTimer(this._timeoutFn, 0)
        this._ShowHud()
    }

    EnterOneshot() {
        this.state := "oneshot"
        this.actionRan := false
        this._ShowHud()
        SetTimer(this._timeoutFn, -this.timeoutMs)
    }

    Exit() {
        if (this.state == "") {
            return
        }
        SetTimer(this._timeoutFn, 0)
        this.state := ""
        this.actionRan := false
        this._HideHud()
    }

    Bind(mods, key, fn, isCancel := false) {
        HotIf(ObjBindMethod(this, "IsActive"))
        spec := mods . key
        if (isCancel) {
            Hotkey(spec, (*) => fn.Call())
        } else {
            Hotkey(spec, ObjBindMethod(this, "_OnAction", fn))
        }
        ; Swallow matching key-up events while active so apps never see orphaned ups.
        Hotkey(spec . " up", (*) => "")
        HotIf()
    }

    _OnTriggerDown(*) {
        ; Ignore auto-repeat while physically held so actionRan is not reset mid-hold.
        if (this._triggerDown) {
            return
        }
        this._triggerDown := true
        this.EnterHeld()
    }

    _OnTriggerUp(*) {
        this._triggerDown := false
        if (this.state != "held") {
            return
        }
        if (this.actionRan) {
            this.Exit()
        } else {
            this.EnterOneshot()
        }
    }

    _OnAction(fn, *) {
        this.actionRan := true
        if (this.state == "oneshot") {
            this.Exit()
        }
        ; Dispatch outside the keyboard hook callback to prevent stalls/re-entrancy.
        SetTimer(fn, -1)
    }

    _ShowHud() {
        if (this.hudStyle == "none") {
            return
        }
        MonitorGetWorkArea(MonitorGetPrimary(), &mLeft, &mTop, &mRight, &mBottom)
        if (this.hudStyle == "tooltip") {
            ToolTip(this.label, mRight - 140, mBottom - 60, 19)
            return
        }
        if (IsObject(this._hudGui)) {
            return
        }
        width := Max(110, (StrLen(this.label) * 11) + 32)
        height := 44
        margin := 20
        x := mRight - width - margin
        y := mBottom - height - margin

        g := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x20 -DPIScale", "TLTR_HUD")
        g.BackColor := "111111"
        g.MarginX := 0
        g.MarginY := 0
        g.SetFont("s12 Bold cFFFFFF", "CaskaydiaCove Nerd Font Mono")
        g.AddText("x0 y0 w" . width . " h" . height . " Center +0x200", this.label)
        g.Show("x" . x . " y" . y . " w" . width . " h" . height . " NoActivate")
        WinSetTransparent(210, g.Hwnd)
        try {
            DllCall("dwmapi\DwmSetWindowAttribute", "ptr", g.Hwnd, "int", 33, "int*", 2, "int", 4)
        }
        this._hudGui := g
    }

    _HideHud() {
        if (this.hudStyle == "tooltip") {
            ToolTip(, , , 19)
            return
        }
        if (IsObject(this._hudGui)) {
            try {
                this._hudGui.Destroy()
            }
            this._hudGui := ""
        }
    }
}
