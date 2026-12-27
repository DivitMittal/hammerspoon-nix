; F17 Pointer pseudo-modifier mirroring hammerspoon-nix/myCfg/pointer.lua.
; warpd has no native Windows Scoop package, so this module stays disabled
; unless programs.tltr-userspace.pointer.enable = true and commands are supplied.
#Requires AutoHotkey v2.0

if (TLTR_CONFIG["pointerEnabled"]) {
    global PointerPM := PseudoModifier(
        TLTR_CONFIG["pointerKey"],
        "Pointer",
        TLTR_CONFIG["timeoutMs"],
        TLTR_CONFIG["hudStyle"]
    )
    cmds := TLTR_CONFIG["pointerCmds"]
    for key in ["q", "s", "g", "f", "p"] {
        cmd := TLTR_MapGet(cmds, key, "")
        if (cmd != "") {
            PointerPM.Bind("", key, TLTR_RunAsync.Bind(TLTR_ExpandEnv(cmd)))
        }
    }
}
