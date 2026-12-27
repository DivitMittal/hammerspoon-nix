<h1 align='center'>TLTR-userspace</h1>
<div align='center'>
    <p></p>
    <div align='center'>
        <a href='https://github.com/DivitMittal/TLTR-userspace'>
            <img src='https://img.shields.io/github/repo-size/DivitMittal/TLTR-userspace?&style=for-the-badge&logo=github'>
        </a>
        <a href='https://github.com/DivitMittal/TLTR-userspace/blob/main/LICENSE'>
            <img src='https://img.shields.io/static/v1.svg?style=for-the-badge&label=License&message=HONCL--1.0&logo=unlicense'/>
        </a>
    </div>
    <br>
</div>

---

<div align='center'>
    <a href="https://github.com/DivitMittal/TLTR-userspace/actions/workflows/flake-check.yml">
        <img src="https://github.com/DivitMittal/TLTR-userspace/actions/workflows/flake-check.yml/badge.svg" alt="nix-flake-check"/>
    </a>
    <a href="https://github.com/DivitMittal/TLTR-userspace/actions/workflows/flake-lock-update.yml">
        <img src="https://github.com/DivitMittal/TLTR-userspace/actions/workflows/flake-lock-update.yml/badge.svg" alt="Update flake.lock"/>
    </a>
</div>

---

Cross-platform userspace companion for [TLTR](https://github.com/DivitMittal/TLTR) and [infra-nixCfg](https://github.com/DivitMittal/infra-nixCfg): window management, `F16`/`F17`/`Hyper` pseudo-modifiers, and pointer modes across:

- **macOS** — Home Manager module (`programs.hammerspoon`) + pure Lua config for [Hammerspoon](https://github.com/Hammerspoon/hammerspoon/) and yabai/Spaces (`config/darwin/hammerspoon/`)
- **Linux (Sway)** — Home Manager module (`programs.tltr-userspace.sway`) + `sway-pmod.py` IPC daemon (`config/linux/sway/`)
- **Windows** — [`nix-win`](https://github.com/jacobbrugh/nix-win) module (`programs.tltr-userspace`) + AutoHotkey v2 scripts defaulting to Komorebi (`config/windows/ahk/`)

## Layout

```text
modules/
  default.nix                  # flake.homeManagerModules & flake.winModules
  home/darwin/hammerspoon.nix  # programs.hammerspoon (macOS)
  home/linux/sway.nix          # programs.tltr-userspace.sway (Linux)
  win/tltr-userspace.nix       # programs.tltr-userspace (Windows / nix-win)
config/
  darwin/hammerspoon/          # Hammerspoon Lua config (formerly myCfg/)
  linux/sway/                  # sway-pmod.py IPC daemon
  windows/ahk/                 # AutoHotkey v2 pseudo-modifier & WM scripts
```

## Flake Inputs & Outputs

```nix
{
  inputs = {
    TLTR-userspace.url = "github:DivitMittal/TLTR-userspace";
  };
}
```

| Output | Target | Notes |
| --- | --- | --- |
| `homeManagerModules.darwin` (alias `hammerspoon`, `default`) | macOS | `programs.hammerspoon` (`targets.darwin.defaults` — Darwin only) |
| `homeManagerModules.sway` (alias `linux`) | Linux | `programs.tltr-userspace.sway` |
| `winModules.tltr-userspace` (alias `default`) | Windows (`nix-win`) | `programs.tltr-userspace` (Komorebi default, standalone/GlazeWM optional) |
| `configs.hammerspoon` | macOS | Path to `config/darwin/hammerspoon` |

## Usage

### macOS (Home Manager — `programs.hammerspoon`)

```nix
{ pkgs, inputs, ... }: {
  imports = [
    inputs.TLTR-userspace.homeManagerModules.darwin
  ];

  programs.hammerspoon = {
    enable = true;
    package = pkgs.brewCasks.hammerspoon;
    configPath = inputs.TLTR-userspace.configs.hammerspoon;
    spoons = {
      # "MySpoon" = ./path/to/MySpoon.spoon;
    };
  };
}
```

Options: `enable` (bool), `package` (nullOr package), `configPath` (nullOr path), `spoons` (attrsOf path).

### Linux / Sway (Home Manager — `programs.tltr-userspace.sway`)

```nix
{ inputs, ... }: {
  imports = [
    inputs.TLTR-userspace.homeManagerModules.sway
  ];

  programs.tltr-userspace.sway.enable = true;
}
```

### Windows (`nix-win` — `programs.tltr-userspace`)

```nix
{ inputs, ... }: {
  imports = [
    inputs.TLTR-userspace.winModules.default
  ];

  programs.tltr-userspace.enable = true;
}
```

## Related Repositories

- [DivitMittal/TLTR](https://github.com/DivitMittal/TLTR): 38-key multi-layer keyboard layout (Kanata / QMK) emitting `F16`/`F17`/`Hyper`
- [DivitMittal/infra-nixCfg](https://github.com/DivitMittal/infra-nixCfg): Main multi-platform Nix configurations repository

## For AI Agents

Context files (`AGENTS.md`, `CLAUDE.md`) are generated — not committed. Run `apm compile` before exploring the repo to get directory-level guidance.
