# Security Policy

## Scope

This repo contains cross-platform Home Manager and `nix-win` modules alongside Lua (Hammerspoon), Python (Sway IPC), and AutoHotkey v2 (Windows) automation configs. It has no servers, no network services, and no credentials. The attack surface is limited to:

- **Automation scripts** executed with user desktop/accessibility/IPC permissions (Hammerspoon on macOS, `sway-pmod.py` on Linux, AutoHotkey v2 on Windows)
- **Nix derivations** that install files into the user's home directory

## Reporting a Vulnerability

If you find a security issue (e.g. a script snippet that could be abused by a malicious config consumer, or a module option that expands to unsafe shell/PowerShell code):

1. Open a **GitHub issue** with the label `security`.
2. Include a description, reproduction steps, and impact assessment.

## What to Report

| In scope | Out of scope |
|----------|--------------|
| Unsafe shell/PowerShell expansion in Nix module options | Issues in upstream Hammerspoon, Sway, AutoHotkey, Komorebi, or nixpkgs |
| Scripts that leak data or escalate privileges when sourced | General OS accessibility/input permission concerns |
| Module options that write world-readable sensitive files | Feature requests |


## Supported Versions

Only the latest commit on `main` is supported.
