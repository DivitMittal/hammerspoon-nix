_: {
  flake.homeManagerModules = rec {
    ## Backwards-compatible default: macOS Hammerspoon module only.
    ## (Do NOT import-tree ./home unconditionally: targets.darwin.defaults
    ## fails evaluation on Linux even inside lib.mkIf false.)
    default = darwin;

    ## macOS (Hammerspoon + yabai/Spaces)
    darwin = import ./home/darwin/hammerspoon.nix;
    hammerspoon = darwin;

    ## Linux (Sway + sway-pmod)
    linux = import ./home/linux/sway.nix;
    sway = linux;
  };

  ## nix-win (github:jacobbrugh/nix-win) module: deploys AHK v2 + Komorebi
  ## userspace bindings to Windows. Evaluated on Linux (WSL or any Linux host).
  flake.winModules = rec {
    tltr-userspace = import ./win/tltr-userspace.nix;
    default = tltr-userspace;
  };

  ## Exposed default config paths so consumers avoid hardcoding internal layouts.
  flake.configs = {
    hammerspoon = ../config/darwin/hammerspoon;
  };
}
