#!/usr/bin/env python3
"""TLTR-userspace Sway pseudo-modifier daemon.

Implements tap-oneshot + hold-multi-action semantics matching hammerspoon-nix's
pseudoModifier.lua using Sway named modes, `nop pmod:...` IPC sentinel bindings,
and i3ipc events — requiring no root privileges and no /dev/input access.
"""

from __future__ import annotations

import argparse
import json
import queue
import re
import signal
import subprocess
import sys
import threading
import time
from typing import Any

import i3ipc

PMOD_RE = re.compile(r"pmod:(down|up|cancel|run):(window|pointer)(?::([\w-]+))?")
HUD_SYNC_TAG = "x-canonical-private-synchronous:tltr-userspace-pmod"

MODE_LABELS = {
    "window": "Window",
    "pointer": "Pointer",
}

# (x_frac, y_frac, w_frac, h_frac) matching TR numpad in tltr.kbd / window.lua.
SNAP_GRID: dict[str, tuple[float, float, float, float]] = {
    "snap-1": (0.0, 0.5, 0.5, 0.5),  # bottom-left
    "snap-2": (0.0, 0.5, 1.0, 0.5),  # bottom half
    "snap-3": (0.5, 0.5, 0.5, 0.5),  # bottom-right
    "snap-4": (0.0, 0.0, 0.5, 1.0),  # left half
    "snap-5": (0.0, 0.0, 1.0, 1.0),  # maximize (preserves bar)
    "snap-6": (0.5, 0.0, 0.5, 1.0),  # right half
    "snap-7": (0.0, 0.0, 0.5, 0.5),  # top-left
    "snap-8": (0.0, 0.0, 1.0, 0.5),  # top half
    "snap-9": (0.5, 0.0, 0.5, 0.5),  # top-right
}

OUTPUT_DIR_MAP: dict[str, tuple[str, str]] = {
    "focus-output-west": ("west", "left"),
    "focus-output-east": ("east", "right"),
    "focus-output-north": ("north", "up"),
    "focus-output-south": ("south", "down"),
}


def sway_quote(value: str) -> str:
    """Escape a string for inclusion inside double quotes in a Sway command."""
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def is_leaf_window(con: i3ipc.Con) -> bool:
    """Return True if container is a real selectable leaf window."""
    if con.type not in ("con", "floating_con"):
        return False
    if con.nodes or con.floating_nodes:
        return False
    return bool(con.app_id or con.window_class or con.name is not None)


def spatial_key(con: i3ipc.Con) -> tuple[int, int, int]:
    """Stable left-to-right, top-to-bottom sort key matching chooser.lua."""
    rect = con.rect
    return (int(rect.x), int(rect.y), int(con.id))


def window_app(con: i3ipc.Con) -> str:
    """Return Wayland app_id or XWayland class for a container."""
    return con.app_id or con.window_class or "?"


def window_title(con: i3ipc.Con) -> str:
    """Return window title or fallback label."""
    return con.name if con.name else "(untitled)"


def spawn_detached(argv: list[str]) -> None:
    """Launch an external process detached from this daemon."""
    subprocess.Popen(
        argv,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def spawn_shell_detached(cmd: str) -> None:
    """Launch a configured shell command string detached from this daemon."""
    spawn_detached(["sh", "-c", cmd])


class PseudoModifierDaemon:
    """Owns pseudo-modifier state machine and dispatches Sway IPC actions."""

    def __init__(self, config: dict[str, Any]) -> None:
        self.cfg = config
        self.timeout_s = float(config.get("timeoutSeconds", 3.0))
        self.lan_mouse_edges: set[str] = set(config.get("lanMouseEdges") or [])
        self.hud_cfg = config.get("hud", {})
        self.notify_bin: str | None = config.get("notifySend")

        self.cmd_conn = i3ipc.Connection()
        self.evt_conn = i3ipc.Connection()
        self.events: queue.Queue[tuple[str, Any]] = queue.Queue()

        self.active_mode: str | None = None
        self.state: str | None = None  # None | "held" | "oneshot"
        self.action_ran = False
        self.deadline: float | None = None
        self.hud_visible = False

        # Saved container geometry/floating state for F16+p PiP toggle.
        self.pip_saved: dict[int, dict[str, Any]] = {}
        self.stop_event = threading.Event()

    ## Notifications & HUD

    def notify(self, title: str, body: str = "", timeout_ms: int = 2000) -> None:
        if not self.notify_bin:
            return
        argv = [self.notify_bin, "-t", str(timeout_ms), title]
        if body:
            argv.append(body)
        try:
            spawn_detached(argv)
        except OSError:
            pass

    def show_hud(self, mode: str) -> None:
        if not self.hud_cfg.get("enable", False) or not self.notify_bin:
            return
        label = MODE_LABELS.get(mode, mode.capitalize())
        try:
            subprocess.Popen(
                [
                    self.notify_bin,
                    "-t",
                    "0",
                    "-h",
                    f"string:{HUD_SYNC_TAG}",
                    label,
                ],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            self.hud_visible = True
        except OSError:
            pass

    def hide_hud(self) -> None:
        if not self.hud_visible or not self.notify_bin:
            return
        self.hud_visible = False
        # Replace with a 1ms empty hint notification so mako dismisses cleanly.
        try:
            subprocess.Popen(
                [
                    self.notify_bin,
                    "-t",
                    "1",
                    "-h",
                    f"string:{HUD_SYNC_TAG}",
                    "",
                ],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except OSError:
            pass

    ## IPC helpers

    def sway_cmd(self, command: str) -> None:
        try:
            self.cmd_conn.command(command)
        except Exception as exc:  # noqa: BLE001
            print(f"sway-pmod: command failed ({command}): {exc}", file=sys.stderr)

    def clear_state(self, hide: bool = True) -> None:
        self.active_mode = None
        self.state = None
        self.action_ran = False
        self.deadline = None
        if hide:
            self.hide_hud()

    def exit_mode(self) -> None:
        had_mode = self.active_mode is not None or self.state is not None
        self.clear_state(hide=True)
        if had_mode:
            self.sway_cmd('mode "default"')

    ## State machine (mirrors pseudoModifier.lua)

    def handle_pmod(self, verb: str, mode: str, action: str | None) -> None:
        if verb == "down":
            if self.active_mode == mode and self.state == "held":
                # Ignore duplicate down events while physically held.
                return
            self.active_mode = mode
            self.state = "held"
            self.action_ran = False
            self.deadline = None
            self.show_hud(mode)
            return

        if verb == "cancel":
            if self.active_mode == mode or self.state is not None:
                self.clear_state(hide=True)
            return

        if verb == "up":
            if self.active_mode != mode or self.state != "held":
                return
            if self.action_ran:
                self.exit_mode()
            else:
                self.state = "oneshot"
                self.action_ran = False
                self.deadline = time.monotonic() + self.timeout_s
            return

        if verb == "run" and action:
            if self.state is not None:
                self.action_ran = True
            if self.state == "oneshot":
                self.exit_mode()
            self.dispatch_action(mode, action)

    def handle_mode_change(self, mode_name: str) -> None:
        if mode_name == "default" and self.state is not None:
            self.clear_state(hide=True)

    ## Window / workspace queries

    def focused_workspace_and_window(
        self, tree: i3ipc.Con
    ) -> tuple[i3ipc.Con | None, i3ipc.Con | None]:
        focused = tree.find_focused()
        if not focused:
            return None, None
        ws = focused.workspace()
        win = focused if is_leaf_window(focused) else None
        return ws, win

    def workspace_windows(self, ws: i3ipc.Con, visible_only: bool = False) -> list[i3ipc.Con]:
        nodes = list(ws.nodes) + list(ws.floating_nodes)
        leaves: list[i3ipc.Con] = []
        stack = list(nodes)
        while stack:
            cur = stack.pop()
            if cur.nodes or cur.floating_nodes:
                stack.extend(cur.nodes)
                stack.extend(cur.floating_nodes)
                continue
            if not is_leaf_window(cur):
                continue
            if visible_only and cur.type == "con":
                rect = cur.rect
                if rect.width <= 0 or rect.height <= 0:
                    continue
            leaves.append(cur)
        leaves.sort(key=spatial_key)
        return leaves

    def all_non_scratch_windows(self, tree: i3ipc.Con) -> list[tuple[i3ipc.Con, i3ipc.Con]]:
        result: list[tuple[i3ipc.Con, i3ipc.Con]] = []
        for ws in tree.workspaces():
            if ws.name == "__i3_scratch":
                continue
            for win in self.workspace_windows(ws, visible_only=False):
                result.append((ws, win))
        return result

    def adjacent_workspace_on_output(
        self, ws: i3ipc.Con, offset: int
    ) -> i3ipc.workspace.WorkspaceReply | None:
        workspaces = self.cmd_conn.get_workspaces()
        same_output = [w for w in workspaces if w.output == ws.output]
        if len(same_output) < 2:
            return None
        same_output.sort(key=lambda w: (w.num if w.num >= 0 else 10**6, w.name))
        idx = next((i for i, w in enumerate(same_output) if w.name == ws.name), None)
        if idx is None:
            return None
        return same_output[(idx + offset) % len(same_output)]

    ## Window actions (F16)

    def cycle_window(self, offset: int) -> None:
        tree = self.cmd_conn.get_tree()
        ws, focused = self.focused_workspace_and_window(tree)
        if not ws or not focused:
            return
        windows = self.workspace_windows(ws, visible_only=True)
        if not windows:
            return
        idx = next((i for i, w in enumerate(windows) if w.id == focused.id), None)
        if idx is None:
            return
        target = windows[(idx + offset) % len(windows)]
        self.sway_cmd(f"[con_id={int(target.id)}] focus")

    def create_workspace(self) -> None:
        workspaces = self.cmd_conn.get_workspaces()
        max_num = max((w.num for w in workspaces if w.num > 0), default=0)
        self.sway_cmd(f"workspace number {max_num + 1}")

    def destroy_workspace(self) -> None:
        tree = self.cmd_conn.get_tree()
        ws, _ = self.focused_workspace_and_window(tree)
        if not ws:
            return
        windows = self.workspace_windows(ws, visible_only=False)
        if windows:
            self.notify("Workspace not empty", "Close windows before destroying")
            return
        target = self.adjacent_workspace_on_output(ws, -1)
        if target:
            self.sway_cmd(f"workspace {sway_quote(target.name)}")
        else:
            self.sway_cmd("workspace prev_on_output")

    def throw_window_follow(self, offset: int) -> None:
        tree = self.cmd_conn.get_tree()
        ws, focused = self.focused_workspace_and_window(tree)
        if not ws or not focused:
            return
        target = self.adjacent_workspace_on_output(ws, offset)
        if not target:
            return
        qname = sway_quote(target.name)
        cid = int(focused.id)
        self.sway_cmd(
            f"[con_id={cid}] move container to workspace {qname}; "
            f"workspace {qname}; [con_id={cid}] focus"
        )

    def focus_output_and_warp(self, compass_dir: str, sway_dir: str) -> None:
        before_outputs = self.cmd_conn.get_outputs()
        before = next((o for o in before_outputs if o.focused), None)
        before_name = before.name if before else None

        self.sway_cmd(f"focus output {sway_dir}")
        outputs = self.cmd_conn.get_outputs()
        target = next((o for o in outputs if o.focused), None)
        if not target or not target.rect:
            return

        if before_name is not None and target.name != before_name:
            cx = int(target.rect.x + target.rect.width // 2)
            cy = int(target.rect.y + target.rect.height // 2)
            self.sway_cmd(f"seat - cursor set {cx} {cy}")
            return

        if compass_dir not in self.lan_mouse_edges:
            return

        # Output did not change and a lan-mouse peer sits past this outer edge:
        # leave Sway mode first, then land on the 1px layer-shell barrier strip.
        self.exit_mode()
        r = target.rect
        cx = int(r.x + r.width // 2)
        cy = int(r.y + r.height // 2)
        if compass_dir == "west":
            ex, ey = int(r.x), cy
        elif compass_dir == "east":
            ex, ey = int(r.x + max(0, r.width - 1)), cy
        elif compass_dir == "north":
            ex, ey = cx, int(r.y)
        else:  # south
            ex, ey = cx, int(r.y + max(0, r.height - 1))
        self.sway_cmd(f"seat - cursor set {ex} {ey}")

    def toggle_pip(self) -> None:
        tree = self.cmd_conn.get_tree()
        _, win = self.focused_workspace_and_window(tree)
        if not win:
            return
        cid = int(win.id)
        is_sticky = bool(getattr(win, "sticky", False))
        if not is_sticky:
            r = win.rect
            self.pip_saved[cid] = {
                "was_floating": win.floating in ("user_on", "auto_on"),
                "x": int(r.x),
                "y": int(r.y),
                "w": int(r.width),
                "h": int(r.height),
            }
            self.sway_cmd(
                f"[con_id={cid}] fullscreen disable, floating enable, sticky enable, "
                "resize set 28 ppt 28 ppt, move position 70 ppt 70 ppt"
            )
            return

        saved = self.pip_saved.pop(cid, None)
        if saved and not saved["was_floating"]:
            self.sway_cmd(f"[con_id={cid}] sticky disable, floating disable")
        elif saved:
            self.sway_cmd(
                f"[con_id={cid}] sticky disable, "
                f"resize set {saved['w']} px {saved['h']} px, "
                f"move absolute position {saved['x']} px {saved['y']} px"
            )
        else:
            self.sway_cmd(f"[con_id={cid}] sticky disable, floating disable")

    def snap_window(self, action: str) -> None:
        tree = self.cmd_conn.get_tree()
        ws, win = self.focused_workspace_and_window(tree)
        if not ws or not win:
            return
        cid = int(win.id)
        if action == "snap-0":
            self.sway_cmd(
                f"[con_id={cid}] fullscreen disable, floating enable, move position center"
            )
            return

        frac = SNAP_GRID.get(action)
        if not frac:
            return
        xf, yf, wf, hf = frac
        rect = ws.rect
        w = max(1, round(rect.width * wf))
        h = max(1, round(rect.height * hf))
        x = int(rect.x) + round(rect.width * xf)
        y = int(rect.y) + round(rect.height * yf)
        self.sway_cmd(
            f"[con_id={cid}] fullscreen disable, floating enable, "
            f"resize set {w} px {h} px, move absolute position {x} px {y} px"
        )

    ## Chooser helpers (run in background thread so IPC loop never blocks)

    def _run_chooser(
        self, prompt: str, lines: list[str], allow_rename: bool = False
    ) -> tuple[int, int | None, str]:
        chooser = self.cfg.get("chooser", {})
        backend = chooser.get("backend", "rofi")
        exe = chooser.get("bin") or backend
        payload = "\n".join(lines)

        if backend == "rofi":
            argv = [exe, "-dmenu", "-i", "-format", "i", "-p", prompt]
            if allow_rename:
                argv += ["-kb-custom-1", "Control+r", "-mesg", "Ctrl+R to rename"]
        elif backend == "fuzzel":
            argv = [exe, "--dmenu", "--index", "--prompt", f"{prompt} "]
        else:
            argv = [exe, "dmenu", "--prompt", prompt]

        proc = subprocess.run(
            argv,
            input=payload,
            text=True,
            capture_output=True,
            check=False,
        )
        out = proc.stdout.strip()
        if backend in ("rofi", "fuzzel") and out.isdigit():
            return proc.returncode, int(out), out
        if out and out in lines:
            return proc.returncode, lines.index(out), out
        return proc.returncode, None, out

    def _run_text_prompt(self, prompt: str, initial: str = "") -> str | None:
        chooser = self.cfg.get("chooser", {})
        backend = chooser.get("backend", "rofi")
        exe = chooser.get("bin") or backend
        if backend == "rofi":
            argv = [exe, "-dmenu", "-p", prompt, "-filter", initial]
        elif backend == "fuzzel":
            argv = [exe, "--dmenu", "--prompt", f"{prompt} ", "--search", initial]
        else:
            argv = [exe, "dmenu", "--prompt", prompt]
        proc = subprocess.run(argv, input="", text=True, capture_output=True, check=False)
        if proc.returncode != 0:
            return None
        value = proc.stdout.strip()
        return value or None

    def _chooser_thread(self, fn: Any) -> None:
        threading.Thread(target=fn, daemon=True).start()

    def choose_space_windows(self) -> None:
        conn = i3ipc.Connection()
        tree = conn.get_tree()
        ws, _ = self.focused_workspace_and_window(tree)
        if not ws:
            return
        windows = self.workspace_windows(ws, visible_only=False)
        if not windows:
            self.notify("No windows on current workspace")
            return
        lines = [
            f"{'● ' if w.focused else ''}{window_app(w)} — {window_title(w)}"
            for w in windows
        ]
        rc, idx, _ = self._run_chooser("Choose window on this space", lines)
        if rc == 0 and idx is not None and 0 <= idx < len(windows):
            conn.command(f"[con_id={int(windows[idx].id)}] focus")

    def choose_app_windows(self) -> None:
        conn = i3ipc.Connection()
        tree = conn.get_tree()
        _, focused = self.focused_workspace_and_window(tree)
        if not focused:
            return
        app = window_app(focused)
        matches = [
            (ws, win)
            for ws, win in self.all_non_scratch_windows(tree)
            if window_app(win) == app
        ]
        matches.sort(
            key=lambda item: (
                item[0].num if item[0].num >= 0 else 10**6,
                *spatial_key(item[1]),
            )
        )
        if not matches:
            self.notify(f"No {app} windows")
            return
        lines = [
            f"{'● ' if win.focused else ''}{window_title(win)}  "
            f"[ws {ws.name} · {ws.ipc_data.get('output', '?')}]"
            for ws, win in matches
        ]
        rc, idx, _ = self._run_chooser(f"Choose {app} window", lines)
        if rc == 0 and idx is not None and 0 <= idx < len(matches):
            conn.command(f"[con_id={int(matches[idx][1].id)}] focus")

    def choose_spaces(self) -> None:
        conn = i3ipc.Connection()
        while True:
            workspaces = conn.get_workspaces()
            tree = conn.get_tree()
            ws_counts: dict[str, int] = {
                ws.name: len(self.workspace_windows(ws, visible_only=False))
                for ws in tree.workspaces()
            }
            workspaces.sort(
                key=lambda w: (w.output, w.num if w.num >= 0 else 10**6, w.name)
            )
            if not workspaces:
                self.notify("No workspaces")
                return
            lines = [
                f"{'● ' if w.focused else ''}{w.name}  "
                f"[{w.output} · #{w.num} · {ws_counts.get(w.name, 0)} windows]"
                for w in workspaces
            ]
            allow_rename = self.cfg.get("chooser", {}).get("backend") == "rofi"
            rc, idx, _ = self._run_chooser("Choose workspace", lines, allow_rename=allow_rename)
            if rc == 10 and idx is not None and 0 <= idx < len(workspaces):
                old_name = workspaces[idx].name
                new_name = self._run_text_prompt(f"Rename {old_name}", old_name)
                if new_name and new_name != old_name:
                    conn.command(
                        f"rename workspace {sway_quote(old_name)} to {sway_quote(new_name)}"
                    )
                continue
            if rc == 0 and idx is not None and 0 <= idx < len(workspaces):
                conn.command(f"workspace {sway_quote(workspaces[idx].name)}")
            break

    def choose_overview(self) -> None:
        conn = i3ipc.Connection()
        tree = conn.get_tree()
        entries: list[tuple[str, str]] = []
        lines: list[str] = []
        for ws, win in self.all_non_scratch_windows(tree):
            out = ws.ipc_data.get("output", "?")
            mark = "● " if win.focused else ""
            lines.append(f"{mark}[ws {ws.name} · {out}] {window_app(win)} — {window_title(win)}")
            entries.append(("win", str(int(win.id))))
        for ws in conn.get_workspaces():
            mark = "● " if ws.focused else ""
            lines.append(f"{mark}[workspace] {ws.name} · {ws.output}")
            entries.append(("ws", ws.name))
        if not lines:
            return
        rc, idx, _ = self._run_chooser("Overview", lines)
        if rc == 0 and idx is not None and 0 <= idx < len(entries):
            kind, value = entries[idx]
            if kind == "win":
                conn.command(f"[con_id={int(value)}] focus")
            else:
                conn.command(f"workspace {sway_quote(value)}")

    ## Pointer actions (F17)

    def dispatch_pointer(self, action: str) -> None:
        ptr = self.cfg.get("pointer", {})
        tool = ptr.get("tool", "none")
        exe = ptr.get("bin")
        if not exe or tool == "none":
            return

        if tool == "warpd":
            flags_map = {
                "ptr-normal": ["--normal"],
                "ptr-smart-hint": ["--smart-hint", "--oneshot"],
                "ptr-grid": ["--grid", "--oneshot"],
                "ptr-hint": ["--hint", "--oneshot"],
                "ptr-hint2-click": ["--hint2", "--click", "1"],
            }
        elif tool == "wl-kbptr":
            flags_map = {
                "ptr-normal": [],
                "ptr-smart-hint": ["-o", "modes=floating,click"],
                "ptr-grid": ["-o", "modes=tile,bisect,split,click"],
                "ptr-hint": ["-o", "modes=floating,click"],
                "ptr-hint2-click": ["-o", "modes=floating,click"],
            }
        else:
            return

        flags = flags_map.get(action)
        if flags is None:
            return
        spawn_detached([exe, *flags])

    ## Hyper helpers (optional direct dispatch)

    def focus_or_launch(self, app_id: str, cmd: str) -> None:
        tree = self.cmd_conn.get_tree()
        for ws, win in self.all_non_scratch_windows(tree):
            if win.app_id == app_id or win.window_class == app_id:
                self.sway_cmd(f"[con_id={int(win.id)}] focus")
                return
        spawn_shell_detached(cmd)

    def toggle_wifi(self) -> None:
        nmcli = self.cfg.get("systemBinds", {}).get("nmcli")
        if not nmcli:
            return
        cur = subprocess.run(
            [nmcli, "radio", "wifi"], text=True, capture_output=True, check=False
        ).stdout.strip()
        target = "off" if cur == "enabled" else "on"
        subprocess.run([nmcli, "radio", "wifi", target], check=False)
        self.notify("Wi-Fi", target.capitalize())

    def toggle_bluetooth(self) -> None:
        btctl = self.cfg.get("systemBinds", {}).get("bluetoothctl")
        if not btctl:
            return
        cur = subprocess.run(
            [btctl, "show"], text=True, capture_output=True, check=False
        ).stdout
        target = "off" if "Powered: yes" in cur else "on"
        subprocess.run([btctl, "power", target], check=False)
        self.notify("Bluetooth", target.capitalize())

    def toggle_power_profile(self) -> None:
        ppctl = self.cfg.get("systemBinds", {}).get("powerprofilesctl")
        if not ppctl:
            return
        cur = subprocess.run(
            [ppctl, "get"], text=True, capture_output=True, check=False
        ).stdout.strip()
        target = "balanced" if cur == "power-saver" else "power-saver"
        subprocess.run([ppctl, "set", target], check=False)
        self.notify("Power profile", target)

    def toggle_gpu(self) -> None:
        cmd = self.cfg.get("systemBinds", {}).get("gpuSwitchCmd")
        if not cmd:
            return
        spawn_shell_detached(cmd)

    ## Main action router

    def dispatch_action(self, mode: str, action: str) -> None:
        if mode == "pointer":
            self.dispatch_pointer(action)
            return

        if action == "overview":
            self._chooser_thread(self.choose_overview)
        elif action == "focus-prev-window":
            self.cycle_window(-1)
        elif action == "focus-next-window":
            self.cycle_window(1)
        elif action == "focus-prev-ws":
            self.sway_cmd("workspace prev_on_output")
        elif action == "focus-next-ws":
            self.sway_cmd("workspace next_on_output")
        elif action == "ws-create":
            self.create_workspace()
        elif action == "ws-destroy":
            self.destroy_workspace()
        elif action == "throw-next":
            self.sway_cmd("move container to workspace next_on_output")
        elif action == "throw-prev":
            self.sway_cmd("move container to workspace prev_on_output")
        elif action == "throw-next-follow":
            self.throw_window_follow(1)
        elif action == "throw-prev-follow":
            self.throw_window_follow(-1)
        elif action in OUTPUT_DIR_MAP:
            compass_dir, sway_dir = OUTPUT_DIR_MAP[action]
            self.focus_output_and_warp(compass_dir, sway_dir)
        elif action == "move-output-west":
            self.sway_cmd("move container to output left")
        elif action == "move-output-east":
            self.sway_cmd("move container to output right")
        elif action == "toggle-pip":
            self.toggle_pip()
        elif action.startswith("snap-"):
            self.snap_window(action)
        elif action == "choose-space-windows":
            self._chooser_thread(self.choose_space_windows)
        elif action == "choose-app-windows":
            self._chooser_thread(self.choose_app_windows)
        elif action == "choose-spaces":
            self._chooser_thread(self.choose_spaces)
        elif action == "hyper-browser":
            b = self.cfg.get("browser", {})
            self.focus_or_launch(b.get("appId", "firefox"), b.get("cmd", "firefox"))
        elif action == "hyper-terminal":
            t = self.cfg.get("terminal", {})
            self.focus_or_launch(t.get("appId", "wezterm"), t.get("cmd", "wezterm"))
        elif action == "hyper-wifi":
            self.toggle_wifi()
        elif action == "hyper-bluetooth":
            self.toggle_bluetooth()
        elif action == "hyper-power-profile":
            self.toggle_power_profile()
        elif action == "hyper-gpu":
            self.toggle_gpu()

    ## Event loop

    def _on_binding(self, _conn: i3ipc.Connection, event: i3ipc.BindingEvent) -> None:
        if getattr(event, "change", None) != "run":
            return
        cmd = getattr(event.binding, "command", "") or ""
        match = PMOD_RE.search(cmd)
        if not match:
            return
        verb, mode, action = match.groups()
        self.events.put(("pmod", (verb, mode, action)))

    def _on_mode(self, _conn: i3ipc.Connection, event: i3ipc.ModeEvent) -> None:
        self.events.put(("mode", getattr(event, "change", "")))

    def _event_thread(self) -> None:
        self.evt_conn.on(i3ipc.Event.BINDING, self._on_binding)
        self.evt_conn.on(i3ipc.Event.MODE, self._on_mode)
        try:
            self.evt_conn.main()
        finally:
            self.events.put(("quit", None))

    def run(self) -> int:
        def _stop(_signum: int, _frame: Any) -> None:
            self.stop_event.set()
            self.events.put(("quit", None))

        signal.signal(signal.SIGTERM, _stop)
        signal.signal(signal.SIGINT, _stop)

        threading.Thread(target=self._event_thread, daemon=True).start()

        while not self.stop_event.is_set():
            timeout: float | None = None
            if self.state == "oneshot" and self.deadline is not None:
                remaining = self.deadline - time.monotonic()
                if remaining <= 0:
                    self.exit_mode()
                    continue
                timeout = remaining

            try:
                kind, payload = self.events.get(timeout=timeout)
            except queue.Empty:
                if self.state == "oneshot":
                    self.exit_mode()
                continue

            if kind == "quit":
                break
            if kind == "pmod":
                verb, mode, action = payload
                self.handle_pmod(verb, mode, action)
            elif kind == "mode":
                self.handle_mode_change(payload)

        self.hide_hud()
        return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="TLTR-userspace Sway pseudo-modifier daemon")
    parser.add_argument("--config", required=True, help="Path to JSON configuration file")
    args = parser.parse_args(argv)

    with open(args.config, encoding="utf-8") as fh:
        config = json.load(fh)

    daemon = PseudoModifierDaemon(config)
    return daemon.run()


if __name__ == "__main__":
    raise SystemExit(main())
