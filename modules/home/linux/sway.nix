{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.programs.tltr-userspace.sway;

  pythonEnv = pkgs.python3.withPackages (ps: [ps.i3ipc]);

  chooserPackage =
    if cfg.chooser.package != null
    then cfg.chooser.package
    else if cfg.chooser.backend == "rofi"
    then pkgs.rofi
    else if cfg.chooser.backend == "fuzzel"
    then pkgs.fuzzel
    else null;

  chooserBin =
    if chooserPackage != null
    then lib.getExe chooserPackage
    else "vicinae";

  pointerPackage =
    if !cfg.pointer.enable || cfg.pointer.tool == "none"
    then null
    else if cfg.pointer.package != null
    then cfg.pointer.package
    else if cfg.pointer.tool == "warpd"
    then pkgs.warpd
    else pkgs.wl-kbptr;

  pointerBin =
    if pointerPackage != null
    then lib.getExe pointerPackage
    else null;

  notifySendBin =
    if cfg.notifySendPackage != null
    then lib.getExe cfg.notifySendPackage
    else null;

  pmodConfig = (pkgs.formats.json {}).generate "sway-pmod-config.json" {
    inherit (cfg) timeoutSeconds lanMouseEdges;
    hud.enable = cfg.hud.enable;
    notifySend = notifySendBin;
    terminal = {
      cmd = cfg.terminal.cmd;
      appId = cfg.terminal.appId;
    };
    browser = {
      cmd = cfg.browser.cmd;
      appId = cfg.browser.appId;
    };
    chooser = {
      backend = cfg.chooser.backend;
      bin = chooserBin;
    };
    pointer = {
      enable = cfg.pointer.enable;
      tool = cfg.pointer.tool;
      bin = pointerBin;
    };
    systemBinds = {
      nmcli =
        if cfg.systemBinds.wifi
        then lib.getExe' pkgs.networkmanager "nmcli"
        else null;
      bluetoothctl =
        if cfg.systemBinds.bluetooth
        then lib.getExe' pkgs.bluez "bluetoothctl"
        else null;
      powerprofilesctl =
        if cfg.systemBinds.powerProfile
        then lib.getExe' pkgs.power-profiles-daemon "powerprofilesctl"
        else null;
      gpuSwitchCmd =
        if cfg.systemBinds.gpuSwitch
        then cfg.systemBinds.gpuSwitchCmd
        else null;
    };
  };

  swayPmod = pkgs.writeShellScriptBin "sway-pmod" ''
    exec ${pythonEnv}/bin/python3 ${../../../config/linux/sway/sway-pmod.py} --config ${pmodConfig} "$@"
  '';

  windowModeBinds =
    {
      # Allow re-entering `held` when F16 is tapped/held again during oneshot.
      "--no-repeat ${cfg.windowKey}" = "nop pmod:down:window";
      "--release ${cfg.windowKey}" = "nop pmod:up:window";
      "Escape" = ''mode "default", nop pmod:cancel:window'';

      # Overview (Mission Control equivalent).
      "space" = "nop pmod:run:window:overview";

      # Spatial window cycle within current workspace (wraps).
      "Up" = "nop pmod:run:window:focus-prev-window";
      "Down" = "nop pmod:run:window:focus-next-window";

      # Workspace navigation restricted to current output (wraps).
      "Left" = "nop pmod:run:window:focus-prev-ws";
      "Right" = "nop pmod:run:window:focus-next-ws";

      # Create / destroy workspace.
      "c" = "nop pmod:run:window:ws-create";
      "d" = "nop pmod:run:window:ws-destroy";

      # Throw window to adjacent workspace (no follow vs follow).
      "y" = "nop pmod:run:window:throw-next";
      "l" = "nop pmod:run:window:throw-prev";
      "Tab" = "nop pmod:run:window:throw-next-follow";
      "Shift+Tab" = "nop pmod:run:window:throw-prev-follow";

      # Focus output in direction + warp cursor to center (Colemak n/u/i/,).
      "n" = "nop pmod:run:window:focus-output-west";
      "i" = "nop pmod:run:window:focus-output-east";
      "u" = "nop pmod:run:window:focus-output-north";
      "comma" = "nop pmod:run:window:focus-output-south";

      # Move window to adjacent output (no follow).
      "m" = "nop pmod:run:window:move-output-west";
      "o" = "nop pmod:run:window:move-output-east";

      # PiP (floating + sticky toggle).
      "p" = "nop pmod:run:window:toggle-pip";

      # TR numpad snapping grid (0 center, 1-9 corners/halves/maximize).
      "0" = "nop pmod:run:window:snap-0";
      "1" = "nop pmod:run:window:snap-1";
      "2" = "nop pmod:run:window:snap-2";
      "3" = "nop pmod:run:window:snap-3";
      "4" = "nop pmod:run:window:snap-4";
      "5" = "nop pmod:run:window:snap-5";
      "6" = "nop pmod:run:window:snap-6";
      "7" = "nop pmod:run:window:snap-7";
      "8" = "nop pmod:run:window:snap-8";
      "9" = "nop pmod:run:window:snap-9";

      # Choosers (current workspace / same app / all workspaces).
      "w" = "nop pmod:run:window:choose-space-windows";
      "a" = "nop pmod:run:window:choose-app-windows";
      "s" = "nop pmod:run:window:choose-spaces";
    }
    // lib.optionalAttrs (cfg.pointer.enable && cfg.pointer.tool != "none") {
      "--no-repeat ${cfg.pointerKey}" = ''mode "pointer", nop pmod:down:pointer'';
    };

  pointerModeBinds = {
    "--no-repeat ${cfg.pointerKey}" = "nop pmod:down:pointer";
    "--release ${cfg.pointerKey}" = "nop pmod:up:pointer";
    "Escape" = ''mode "default", nop pmod:cancel:pointer'';
    "--no-repeat ${cfg.windowKey}" = ''mode "window", nop pmod:down:window'';

    "q" = "nop pmod:run:pointer:ptr-normal";
    "s" = "nop pmod:run:pointer:ptr-smart-hint";
    "g" = "nop pmod:run:pointer:ptr-grid";
    "f" = "nop pmod:run:pointer:ptr-hint";
    "p" = "nop pmod:run:pointer:ptr-hint2-click";
  };

  desktop = cfg.desktopBinds;

  rootKeybindings =
    {
      "--no-repeat ${cfg.windowKey}" = ''mode "window", nop pmod:down:window'';

      # Hyper launchers (Hyper+space/a/n are reserved for Vicinae; Hyper+p is macOS-only).
      "${cfg.hyperMod}+w" = "nop pmod:run:window:hyper-browser";
      "${cfg.hyperMod}+Return" = "nop pmod:run:window:hyper-terminal";
    }
    // lib.optionalAttrs (cfg.pointer.enable && cfg.pointer.tool != "none") {
      "--no-repeat ${cfg.pointerKey}" = ''mode "pointer", nop pmod:down:pointer'';
    }
    // lib.optionalAttrs cfg.systemBinds.wifi {
      "${cfg.hyperMod}+i" = "nop pmod:run:window:hyper-wifi";
    }
    // lib.optionalAttrs cfg.systemBinds.bluetooth {
      "${cfg.hyperMod}+b" = "nop pmod:run:window:hyper-bluetooth";
    }
    // lib.optionalAttrs cfg.systemBinds.powerProfile {
      "${cfg.hyperMod}+e" = "nop pmod:run:window:hyper-power-profile";
    }
    // lib.optionalAttrs (cfg.systemBinds.gpuSwitch && cfg.systemBinds.gpuSwitchCmd != null) {
      "${cfg.hyperMod}+m" = "nop pmod:run:window:hyper-gpu";
    }
    # Migrated desktop & hardware binds (each omitted when null).
    // lib.optionalAttrs (desktop.easyfocusCmd != null) {
      "${cfg.modifier}+a" = "exec ${desktop.easyfocusCmd}";
    }
    // lib.optionalAttrs (desktop.quakeTermCmd != null) {
      "${cfg.modifier}+grave" = "exec ${desktop.quakeTermCmd}";
    }
    // lib.optionalAttrs (desktop.clipboardCmd != null) {
      "${cfg.modifier}+v" = "exec ${desktop.clipboardCmd}";
    }
    // lib.optionalAttrs (desktop.lockCmd != null) {
      "${cfg.modifier}+Shift+x" = "exec ${desktop.lockCmd}";
    }
    // lib.optionalAttrs (desktop.screenshotRegionCmd != null) {
      "Print" = "exec ${desktop.screenshotRegionCmd}";
    }
    // lib.optionalAttrs (desktop.screenshotFullCmd != null) {
      "Shift+Print" = "exec ${desktop.screenshotFullCmd}";
    }
    // lib.optionalAttrs (desktop.playerctl != null) {
      "XF86AudioPlay" = "exec ${lib.getExe desktop.playerctl} play-pause";
      "XF86AudioNext" = "exec ${lib.getExe desktop.playerctl} next";
      "XF86AudioPrev" = "exec ${lib.getExe desktop.playerctl} previous";
      "XF86AudioStop" = "exec ${lib.getExe desktop.playerctl} stop";
    }
    // lib.optionalAttrs (desktop.osdClient != null) {
      "XF86AudioRaiseVolume" = "exec ${desktop.osdClient} --output-volume raise";
      "XF86AudioLowerVolume" = "exec ${desktop.osdClient} --output-volume lower";
      "XF86AudioMute" = "exec ${desktop.osdClient} --output-volume mute-toggle";
      "XF86AudioMicMute" = "exec ${desktop.osdClient} --input-volume mute-toggle";
      "XF86MonBrightnessUp" = "exec ${desktop.osdClient} --brightness raise";
      "XF86MonBrightnessDown" = "exec ${desktop.osdClient} --brightness lower";
    };
in {
  options.programs.tltr-userspace.sway = {
    enable = lib.mkEnableOption "TLTR-userspace Sway window, pointer, and desktop bindings";

    modifier = lib.mkOption {
      type = lib.types.str;
      default = "Mod4";
      description = "Primary Sway modifier used for migrated desktop binds.";
    };

    windowKey = lib.mkOption {
      type = lib.types.str;
      default = "F16";
      description = "Keysym for the Window pseudo-modifier (hold or tap-oneshot).";
    };

    pointerKey = lib.mkOption {
      type = lib.types.str;
      default = "F17";
      description = "Keysym for the Pointer pseudo-modifier (hold or tap-oneshot).";
    };

    hyperMod = lib.mkOption {
      type = lib.types.str;
      default = "Mod4+Mod1+Control+Shift";
      description = "Sway modifier chord matching Kanata's Hyper key.";
    };

    timeoutSeconds = lib.mkOption {
      type = lib.types.number;
      default = 3;
      description = "One-shot pseudo-modifier auto-exit timeout in seconds.";
    };

    lanMouseEdges = lib.mkOption {
      type = lib.types.listOf (lib.types.enum ["west" "east" "north" "south"]);
      default = [];
      description = ''
        Optional desk directions ("west", "east", "north", "south") where a
        lan-mouse peer sits beyond the outer Sway output edge. When F16 output
        focus stays on the same output, sway-pmod exits its mode and warps the
        cursor onto the 1px outer layer-shell barrier strip to hand focus to
        lan-mouse.
      '';
    };

    hud.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Show a replaceable notification pill while a pseudo-modifier mode is active.";
    };

    notifySendPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = pkgs.libnotify;
      description = "Package providing notify-send for HUD and error notices (null disables).";
    };

    terminal = {
      cmd = lib.mkOption {
        type = lib.types.str;
        default = "wezterm";
        description = "Command launched by Hyper+Return when no matching terminal exists.";
      };
      appId = lib.mkOption {
        type = lib.types.str;
        default = "org.wezfurlong.wezterm";
        description = "Wayland app_id or X11 class matched by Hyper+Return.";
      };
    };

    browser = {
      cmd = lib.mkOption {
        type = lib.types.str;
        default = "firefox";
        description = "Command launched by Hyper+w when no matching browser exists.";
      };
      appId = lib.mkOption {
        type = lib.types.str;
        default = "firefox";
        description = "Wayland app_id or X11 class matched by Hyper+w.";
      };
    };

    chooser = {
      backend = lib.mkOption {
        type = lib.types.enum ["rofi" "fuzzel" "vicinae"];
        default = "rofi";
        description = "Dmenu backend for window/workspace pickers (only rofi supports Ctrl+R rename).";
      };
      package = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "Override package for the chooser backend.";
      };
    };

    pointer = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Enable F17 pointer pseudo-modifier bindings.";
      };
      tool = lib.mkOption {
        type = lib.types.enum ["warpd" "wl-kbptr" "none"];
        default = "warpd";
        description = "Wayland pointer tool launched by F17 mode.";
      };
      package = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "Override package for the selected pointer tool.";
      };
    };

    systemBinds = {
      wifi = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Bind Hyper+i to toggle Wi-Fi via nmcli.";
      };
      bluetooth = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Bind Hyper+b to toggle Bluetooth via bluetoothctl.";
      };
      powerProfile = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Bind Hyper+e to toggle power-saver/balanced via powerprofilesctl.";
      };
      gpuSwitch = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Bind Hyper+m to run gpuSwitchCmd.";
      };
      gpuSwitchCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Host-specific GPU switching command for Hyper+m.";
      };
    };

    desktopBinds = {
      easyfocusCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command for Mod+a (e.g. sway-easyfocus).";
      };
      quakeTermCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command for Mod+grave quake terminal toggle.";
      };
      clipboardCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command for Mod+v clipboard history picker.";
      };
      lockCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command for Mod+Shift+x screen lock.";
      };
      screenshotRegionCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command for Print region screenshot.";
      };
      screenshotFullCmd = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Command for Shift+Print full screenshot.";
      };
      playerctl = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        description = "Package providing playerctl for XF86Audio media keys.";
      };
      osdClient = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Path to swayosd-client for volume/mic/brightness keys.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages =
      [swayPmod]
      ++ lib.optional (chooserPackage != null) chooserPackage
      ++ lib.optional (pointerPackage != null) pointerPackage
      ++ lib.optional (cfg.notifySendPackage != null) cfg.notifySendPackage;

    systemd.user.services.sway-pmod = {
      Unit = {
        Description = "TLTR-userspace Sway pseudo-modifier daemon";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target"];
      };
      Service = {
        ExecStart = lib.getExe swayPmod;
        Restart = "on-failure";
        RestartSec = 1;
      };
      Install = {
        WantedBy = ["sway-session.target"];
      };
    };

    wayland.windowManager.sway.config = {
      modes =
        {
          window = lib.mkOptionDefault windowModeBinds;
        }
        // lib.optionalAttrs (cfg.pointer.enable && cfg.pointer.tool != "none") {
          pointer = lib.mkOptionDefault pointerModeBinds;
        };

      keybindings = lib.mkOptionDefault rootKeybindings;
    };
  };
}
