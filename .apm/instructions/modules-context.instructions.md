---
description: Home Manager and nix-win modules for TLTR-userspace — options, structure, and platform splits
applyTo: "modules/**"
---

## Module Overview

- `modules/home/darwin/hammerspoon.nix` — Home Manager module (`programs.hammerspoon`) for Hammerspoon on macOS.
- `modules/home/linux/sway.nix` — Home Manager module (`programs.tltr-userspace.sway`) for Sway + `sway-pmod.py` on Linux.
- `modules/win/tltr-userspace.nix` — `nix-win` module (`programs.tltr-userspace`) for AutoHotkey v2 + Komorebi on Windows.
- `modules/default.nix` — Exports `homeManagerModules.{default,darwin,hammerspoon,linux,sway}`, `winModules.{default,tltr-userspace}`, and `configs.hammerspoon`. Keep Darwin and Linux modules strictly split (never `import-tree` `targets.darwin.defaults` onto Linux).

## Declared Options (`programs.hammerspoon`)

| Option | Type | Purpose |
|--------|------|---------|
| `programs.hammerspoon.package` | nullOr package | Any Hammerspoon derivation to install |
| `programs.hammerspoon.configPath` | nullOr path | Path to the Lua config directory (e.g. `config/darwin/hammerspoon/`) |
| `programs.hammerspoon.spoons` | attrsOf path | Spoon extensions to install alongside the config |

## What the Module Does

- Maps `configPath` into `xdg.configFile` so home-manager symlinks it into place.
- Writes macOS `defaults` to point Hammerspoon at the configured config path.
- Installs any listed `spoons` via additional `xdg.configFile` entries.

## Usage Modes

The module supports three activation modes — all are valid:

1. **Package only** — install Hammerspoon without managing config.
2. **Config only** — manage config/spoons without controlling the package (useful when Hammerspoon is installed via another channel).
3. **Both** — install the package and wire up the config, optionally with spoons.

## Conventions

- Keep option declarations clearly separated from the `config` block.
- Guard config/spoon wiring behind `mkIf` conditions so unused modes stay inert.
- Do not hardcode paths — derive them from `configPath` so the module stays reusable.
- Format with `nix fmt` (alejandra) before committing any changes here.
