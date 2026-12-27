; Hyper (Shift+Ctrl+Alt+Win) bindings mirroring hammerspoon-nix/myCfg/binds.lua.
;
; Reserved by Vicinae (DO NOT clobber):
;   Hyper+Space : Vicinae toggle (common/shared/vicinae.nix)
;   Hyper+n     : Vicinae notes  (common/shared/vicinae.nix)
;   Hyper+a     : Vicinae audio  (home/gui/vicinae/setup.nix)
#Requires AutoHotkey v2.0

TLTR_LaunchOrFocus(target, fallback := "") {
    exePath := TLTR_ExpandEnv(target)
    if (exePath == "") {
        return
    }
    SplitPath(exePath, &exeName)
    if (exeName != "" && WinExist("ahk_exe " . exeName)) {
        try WinActivate("ahk_exe " . exeName)
        return
    }
    if (InStr(exePath, "\") && !FileExist(exePath) && fallback != "") {
        TLTR_LaunchOrFocus(fallback)
        return
    }
    TLTR_RunAsync(TLTR_QuoteArg(exePath))
}

TLTR_RegisterHyperBinds() {
    hyper := TLTR_CONFIG["hyperMod"]
    HotIf()

    ; App launchers
    Hotkey(hyper . "w", (*) => TLTR_LaunchOrFocus(TLTR_CONFIG["browserExe"]))
    Hotkey(hyper . "Enter", (*) => TLTR_LaunchOrFocus(TLTR_CONFIG["terminalExe"], TLTR_CONFIG["terminalFallbackExe"]))

    ; Optional system toggles (disabled by default)
    if (TLTR_CONFIG["systemTogglesEnabled"]) {
        ; Wi-Fi radio toggle via PowerShell (netsh / WinRT Radio API)
        Hotkey(hyper . "i", (*) => TLTR_RunAsync('pwsh -NoProfile -WindowStyle Hidden -Command "$ErrorActionPreference=`'Stop`'; $r = Get-NetAdapter -Physical | Where-Object { $_.MediaType -match `'802.11`' } | Select-Object -First 1; if ($r) { if ($r.Status -eq `'Up`') { Disable-NetAdapter -Name $r.Name -Confirm:$false } else { Enable-NetAdapter -Name $r.Name -Confirm:$false } }"'))
        ; Bluetooth radio toggle via WinRT Radio API
        Hotkey(hyper . "b", (*) => TLTR_RunAsync('pwsh -NoProfile -WindowStyle Hidden -Command "$ErrorActionPreference=`'Stop`'; [Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime] | Out-Null; $t = [Windows.Devices.Radios.Radio]::GetRadiosAsync().GetAwaiter().GetResult() | Where-Object Kind -eq `'Bluetooth`'; if ($t) { $s = if ($t.State -eq `'On`') { `'Off`' } else { `'On`' }; $t.SetStateAsync($s).GetAwaiter().GetResult() | Out-Null }"'))
        ; Power scheme toggle (Balanced <-> Power Saver)
        Hotkey(hyper . "e", (*) => TLTR_RunAsync('pwsh -NoProfile -WindowStyle Hidden -Command "$cur = powercfg /getactivescheme; if ($cur -match `'a1841308-3541-4fab-bc81-f71556f20b4a`') { powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e } else { powercfg /setactive a1841308-3541-4fab-bc81-f71556f20b4a }"'))
        ; Hyper+m (macOS pmset gpuswitch) has no generic Windows equivalent.
    }
}

TLTR_RegisterHyperBinds()
