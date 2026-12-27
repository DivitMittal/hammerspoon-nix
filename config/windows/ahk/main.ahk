; TLTR-userspace — Windows entry point (AutoHotkey v2).
; Mirrors hammerspoon-nix (main 69ded79) with Komorebi default + standalone/GlazeWM support.
#Requires AutoHotkey v2.0
#SingleInstance Force

SendMode "Input"
SetWorkingDir A_ScriptDir
CoordMode "Mouse", "Screen"
CoordMode "ToolTip", "Screen"
SetTitleMatchMode 2

#Include "generated-config.ahk"
#Include "helpers.ahk"
#Include "pseudoModifier.ahk"
#Include "chooser.ahk"
#Include "windowManager.ahk"
#Include "binds.ahk"
#Include "pointer.ahk"
#Include "extra.ahk"
