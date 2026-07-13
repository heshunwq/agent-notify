#!/usr/bin/env python3
"""
agent_notify_core.py — Cross-platform desktop notification core.

Backends (auto-detected, first match wins):
  1. macOS  — AppleScript notification + afplay
  2. Linux  — notify-send (libnotify) + optional paplay
  3. Windows — PowerShell BurntToast / NotifyIcon balloon
  4. WSL     — PowerShell via interop
  5. Headless fallback — log to stderr

Public API:
  notify(title: str, body: str, *, sound: str | None = None,
         silent: bool = False, timeout_ms: int = 5000) -> NotifyResult

  class NotifyResult:
      delivered: bool   # True if a desktop notifier actually fired
      backend: str      # "macos" / "linux" / "windows" / "wsl" / "stderr"
      error: str | None

JSON wire format (for daemon / HTTP / SDKs):
  {"title": "...", "body": "...", "sound": "Submarine" | null,
   "silent": false, "timeout_ms": 5000, "agent_id": "claude-code"}
"""

from __future__ import annotations

import json
import os
import platform
import shutil
import subprocess
import sys
from dataclasses import asdict, dataclass
from functools import lru_cache
from pathlib import Path

import agent_notify_config as cfg_mod  # module-level; cache lives in cfg_mod


# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------

@dataclass
class NotifyResult:
    delivered: bool
    backend: str
    error: str | None = None
    click_action_set: bool = False  # True if a click handler was registered
    dock_bounced: bool = False      # True if dock-icon bounce was started


# ---------------------------------------------------------------------------
# Host-app registry — single source of truth for supported hosts and their
# /Applications bundle paths. Used by both detect_activation_hint() (env-based)
# and notify_from_json() (path-based fallback when daemon is detached).
# ---------------------------------------------------------------------------

_FALLBACK_HOSTS: tuple[tuple[str, str], ...] = (
    ("Otty",               "/Applications/Otty.app"),
    ("iTerm",              "/Applications/iTerm.app"),
    ("Terminal",           "/Applications/Utilities/Terminal.app"),
    ("Visual Studio Code", "/Applications/Visual Studio Code.app"),
    ("Cursor",             "/Applications/Cursor.app"),
    ("Windsurf",           "/Applications/Windsurf.app"),
    ("WezTerm",            "/Applications/WezTerm.app"),
    ("Alacritty",          "/Applications/Alacritty.app"),
    ("Ghostty",            "/Applications/Ghostty.app"),
)


# ---------------------------------------------------------------------------
# Dock-icon bouncing (macOS only, opt-in, best-effort)
# ---------------------------------------------------------------------------

def _bounce_dock_icon(app_name: str, critical: bool = False) -> bool:
    """
    Try to bounce the dock icon of `app_name` to get the user's attention.
    Returns True if the bounce was started successfully.

    Best-effort: many apps (Otty, some Electron apps, sandboxed apps) do
    not implement Apple's "bouncing" property; we return False silently.
    macOS 26 (Tahoe) tightened AppleScript to reject the classic syntax
    `set the bouncing of its dock icon`, so this often fails at compile
    time. Use as a hint, not a guarantee.
    """
    if platform.system() != "Darwin":
        return False
    script = f'''
    tell application "{app_name}"
        try
            set the bouncing of (its dock icon) to {str(critical).lower()}
            return "ok"
        on error errMsg
            return "failed: " & errMsg
        end try
    end tell
    '''
    try:
        r = subprocess.run(["osascript", "-e", script],
                           capture_output=True, text=True, timeout=5)
        return r.returncode == 0 and r.stdout.strip() == "ok"
    except Exception:
        return False


# ---------------------------------------------------------------------------
# Activation detection
# ---------------------------------------------------------------------------

def detect_activation_hint() -> dict:
    """
    Inspect environment variables and return hints about where the agent
    is running, so the click handler can bring that window to front.

    Returns a dict with keys:
      host_app: "iTerm2" | "Terminal" | "WezTerm" | "Alacritty" |
                "Visual Studio Code" | "Cursor" | "Sublime Text" |
                "Otty" | None
      session_id: str | None  (iTerm session, wezterm pane, etc.)
      pid: int | None         (process that should be raised)
      tty: str | None         (TTY device, for fallback)
      method: "osascript" | "terminal-notifier" | "tty-bring-process" | None
      activate_cmd: str | None  (exact command to run on click)
    """
    env = os.environ

    pid = int(env["AGENT_NOTIFY_PID"]) if env.get("AGENT_NOTIFY_PID") else None

    tty = None
    if sys.stdin.isatty():
        try:
            tty = os.ttyname(0)
        except OSError:
            pass
    tty = tty or env.get("AGENT_NOTIFY_TTY")

    # -- VSCode / Cursor / Windsurf / JetBrains -----------------------
    if env.get("VSCODE_PID"):
        return {
            "host_app": "Visual Studio Code",
            "pid": pid or int(env["VSCODE_PID"]),
            "session_id": env.get("VSCODE_IPC_HOOK_CLI"),
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Visual Studio Code" to activate\'',
        }
    if env.get("CURSOR_TRACE_ID") or env.get("CURSOR_PID"):
        return {
            "host_app": "Cursor",
            "pid": pid or (int(env["CURSOR_PID"]) if env.get("CURSOR_PID") else None),
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Cursor" to activate\'',
        }
    if env.get("WINDSURF_PID"):
        return {
            "host_app": "Windsurf",
            "pid": pid or int(env["WINDSURF_PID"]),
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Windsurf" to activate\'',
        }
    if env.get("JEDITERM_SOURCE") or env.get("JETBRAINS_IDE"):
        return {
            "host_app": env.get("JETBRAINS_IDE", "JetBrains IDE"),
            "pid": pid,
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Finder" to activate\' '
                            '  # JetBrains fallback: bring IDE process to front via \'open -a\'',
        }

    # -- Terminal apps ------------------------------------------------
    term_program = env.get("TERM_PROGRAM", "")
    if term_program == "iTerm.app" and env.get("ITERM_SESSION_ID"):
        return {
            "host_app": "iTerm2",
            "pid": pid,
            "session_id": env["ITERM_SESSION_ID"],
            "method": "osascript",
            "activate_cmd": (
                f'osascript -e \'tell application "iTerm" to activate\' '
                f'-e \'tell application "iTerm" to tactivate (first session '
                f'whose id is "{env["ITERM_SESSION_ID"].split(":")[0] if ":" in env["ITERM_SESSION_ID"] else env["ITERM_SESSION_ID"]}")\''
            ),
        }
    if term_program == "Apple_Terminal":
        return {
            "host_app": "Terminal",
            "pid": pid,
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Terminal" to activate\'',
        }
    if term_program == "WezTerm" and env.get("WEZTERM_PANE"):
        return {
            "host_app": "WezTerm",
            "pid": pid,
            "session_id": env["WEZTERM_PANE"],
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "WezTerm" to activate\'',
        }
    if term_program == "Alacritty":
        return {
            "host_app": "Alacritty",
            "pid": pid,
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Alacritty" to activate\'',
        }
    if term_program == "ghostty":
        return {
            "host_app": "Ghostty",
            "pid": pid,
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Ghostty" to activate\'',
        }
    if term_program == "otty":
        return {
            "host_app": "Otty",
            "pid": pid or (os.getppid() if hasattr(os, "getppid") else None),
            "method": "osascript",
            "activate_cmd": 'osascript -e \'tell application "Otty" to activate\'',
        }

    # -- Fallback: PID-based raise using 'open -a' or 'kill -SIGWINCH' ---
    if pid:
        return {
            "host_app": None,
            "pid": pid,
            "tty": tty,
            "method": "tty-bring-process",
            "activate_cmd": f'osascript -e \'do shell script "kill -WINCH {pid}"\' '
                            f'  # raise parent terminal by sending WINCH to agent pid',
        }

    return {"host_app": None, "pid": None, "method": None, "activate_cmd": None}


# ---------------------------------------------------------------------------
# macOS backend
# ---------------------------------------------------------------------------

def _esc(s: str) -> str:
    """AppleScript-escape: backslashes, double quotes, newlines."""
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def _notify_macos(title: str, body: str, sound: str | None,
                  silent: bool, timeout_ms: int,
                  click_command: str | None = None) -> NotifyResult:
    """
    macOS notifier. Prefers terminal-notifier when available because it
    supports click callbacks via -execute / -activate. Falls back to
    AppleScript's display notification which cannot run a click action.
    """
    t, b = _esc(title), _esc(body)

    # --- terminal-notifier path (supports click) -----------------------
    if click_command and shutil.which("terminal-notifier"):
        cmd = [
            "terminal-notifier",
            "-title", title,
            "-message", body,
            "-group", "agent-notify",
            "-timeout", str(max(1, timeout_ms // 1000)),
            "-execute", click_command,
        ]
        if silent:
            cmd += ["-sender", "com.apple.Terminal"]  # suppress default sound
        try:
            subprocess.run(cmd, check=True, timeout=5,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            # optional extra audio cue
            if not silent and sound:
                for ext in (".aiff", ".caf", ".mp3"):
                    p = Path("/System/Library/Sounds") / f"{sound}{ext}"
                    if p.exists():
                        subprocess.Popen(["afplay", str(p)],
                                         stdout=subprocess.DEVNULL,
                                         stderr=subprocess.DEVNULL)
                        break
            return NotifyResult(True, "macos+terminal-notifier",
                                click_action_set=True)
        except Exception as e:
            # fall through to osascript
            sys.stderr.write(f"terminal-notifier failed ({e}), "
                             f"falling back to osascript (no click action)\n")

    # --- osascript path (no click support) ----------------------------
    if not shutil.which("osascript"):
        return NotifyResult(False, "macos", "osascript not found")

    script = f'display notification "{b}" with title "{t}" sound name "Submarine"'

    try:
        subprocess.run(
            ["osascript", "-e", script],
            check=False, timeout=5,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    except Exception as e:
        return NotifyResult(False, "macos", f"osascript exec failed: {e}")

    if not silent and sound:
        for ext in (".aiff", ".caf", ".mp3"):
            p = Path("/System/Library/Sounds") / f"{sound}{ext}"
            if p.exists():
                subprocess.Popen(["afplay", str(p)],
                                 stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL)
                break

    return NotifyResult(True, "macos", click_action_set=False)


# ---------------------------------------------------------------------------
# Linux backend
# ---------------------------------------------------------------------------

def _notify_linux(title: str, body: str, sound: str | None,
                  silent: bool, timeout_ms: int) -> NotifyResult:
    if not shutil.which("notify-send"):
        return NotifyResult(False, "linux", "notify-send not installed")

    if not silent:
        bell = Path("/usr/share/sounds/freedesktop/stereo/complete.oga")
        if shutil.which("paplay") and bell.exists():
            try:
                subprocess.Popen(
                    ["paplay", str(bell)],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                )
            except Exception:
                pass

    try:
        subprocess.run(
            ["notify-send", "--urgency=normal",
             f"--expire-time={timeout_ms}", title, body],
            check=True, timeout=5,
        )
        return NotifyResult(True, "linux")
    except Exception as e:
        return NotifyResult(False, "linux", str(e))


# ---------------------------------------------------------------------------
# Windows backend (native PowerShell)
# ---------------------------------------------------------------------------

def _ps_quote(s: str) -> str:
    return s.replace("'", "''")


def _notify_windows(title: str, body: str, sound: str | None,
                    silent: bool, timeout_ms: int) -> NotifyResult:
    if not shutil.which("powershell"):
        return NotifyResult(False, "windows", "powershell not found")

    pt, pb = _ps_quote(title), _ps_quote(body)

    # 1. Try BurntToast
    try:
        check = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "Get-Module -ListAvailable BurntToast"],
            capture_output=True, text=True, timeout=10,
        )
        if check.returncode == 0 and "BurntToast" in check.stdout:
            subprocess.run(
                ["powershell", "-NoProfile", "-Command",
                 f"New-BurntToastNotification -Text '{pt}','{pb}'"],
                check=True, timeout=10,
            )
            return NotifyResult(True, "windows")
    except Exception:
        pass

    # 2. WinForms NotifyIcon balloon
    ps = f"""
Add-Type -AssemblyName System.Windows.Forms
$n = New-Object System.Windows.Forms.NotifyIcon
$n.Icon = [System.Drawing.SystemIcons]::Information
$n.BalloonTipTitle = '{pt}'
$n.BalloonTipText  = '{pb}'
$n.Visible = $true
$n.ShowBalloonTip({timeout_ms})
Start-Sleep -Milliseconds {timeout_ms + 500}
$n.Dispose()
"""
    try:
        subprocess.run(
            ["powershell", "-NoProfile", "-Command", ps],
            check=True, timeout=15,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        return NotifyResult(True, "windows")
    except Exception as e:
        return NotifyResult(False, "windows", str(e))


# ---------------------------------------------------------------------------
# WSL backend
# ---------------------------------------------------------------------------

@lru_cache(maxsize=1)
def _is_wsl() -> bool:
    if not sys.platform.startswith("linux"):
        return False
    try:
        return "microsoft" in Path("/proc/version").read_text().lower()
    except Exception:
        return False


def _notify_wsl(title: str, body: str, sound: str | None,
                silent: bool, timeout_ms: int) -> NotifyResult:
    if not shutil.which("powershell.exe"):
        return NotifyResult(False, "wsl", "powershell.exe interop not available")

    pt, pb = _ps_quote(title), _ps_quote(body)
    ps = f"""
Add-Type -AssemblyName System.Windows.Forms
$n = New-Object System.Windows.Forms.NotifyIcon
$n.Icon = [System.Drawing.SystemIcons]::Information
$n.BalloonTipTitle = '{pt}'
$n.BalloonTipText  = '{pb}'
$n.Visible = $true
$n.ShowBalloonTip({timeout_ms})
Start-Sleep -Milliseconds {timeout_ms + 500}
$n.Dispose()
"""
    try:
        subprocess.run(
            ["powershell.exe", "-NoProfile", "-Command", ps],
            check=True, timeout=15,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        return NotifyResult(True, "wsl")
    except Exception as e:
        return NotifyResult(False, "wsl", str(e))


# ---------------------------------------------------------------------------
# Public entry
# ---------------------------------------------------------------------------

def notify(title: str = "Agent Done",
           body: str | None = None,
           *,
           sound: str | None = None,
           silent: bool | None = None,
           timeout_ms: int | None = None,
           agent_id: str | None = None,
           click_action: str | bool = False,
           bounce_dock: bool | None = None) -> NotifyResult:
    """
    Show a desktop notification. Returns NotifyResult with .delivered flag.

    click_action:
      False (default) — no click handler registered
      True            — auto-detect host terminal/IDE and register click→activate
      str             — exact command to run on click (e.g. "open -a iTerm")

    silent:
      None (default) — read from user config (~/.agent-notify/config.json)
      True / False   — override the config for this call

    bounce_dock:
      None (default) — read from user config
      True / False   — override; macOS only, best-effort (see _bounce_dock_icon)

    User preferences are loaded from ~/.agent-notify/config.json via
    agent_notify_config.get_pref(); per-agent overrides take precedence.
    """
    pref = lambda k: cfg_mod.get_pref(k, agent_id=agent_id)

    title = title or "Agent Done"
    if body is None or body == "":
        if not sys.stdin.isatty():
            try:
                body = sys.stdin.read().strip()
            except Exception:
                body = ""
        body = body or "(no summary)"

    # Env-var override (takes priority over config so daemons can force)
    if os.environ.get("AGENT_NOTIFY_SILENT") == "1":
        silent = True
    if silent is None:
        silent = not pref("sound_enabled")
    if timeout_ms is None:
        timeout_ms = int(pref("default_timeout_ms") or 5000)
    else:
        timeout_ms = int(timeout_ms)
    sound = sound or os.environ.get("AGENT_NOTIFY_SOUND") or pref("default_sound") or "Submarine"
    if bounce_dock is None:
        bounce_dock = bool(pref("bounce_dock"))

    if agent_id and agent_id != title and not (pref("default_agent_id") or "").strip():
        title = f"{agent_id} · {title}"

    # Resolve click_action into an actual command string
    click_cmd: str | None = None
    if click_action is True:
        hint = detect_activation_hint()
        click_cmd = hint.get("activate_cmd")
    elif isinstance(click_action, str) and click_action.strip():
        click_cmd = click_action.strip()
    elif click_action is False and pref("auto_click_action"):
        hint = detect_activation_hint()
        click_cmd = hint.get("activate_cmd")

    system = platform.system()
    if system == "Darwin":
        result = _notify_macos(title, body, sound, silent, timeout_ms, click_cmd)
    elif system == "Linux":
        if _is_wsl():
            result = _notify_wsl(title, body, sound, silent, timeout_ms)
        else:
            result = _notify_linux(title, body, sound, silent, timeout_ms)
            if not result.delivered:
                # notify-send missing — try WSL interop as last resort
                result = _notify_wsl(title, body, sound, silent, timeout_ms)
    elif system == "Windows":
        result = _notify_windows(title, body, sound, silent, timeout_ms)
    else:
        result = NotifyResult(False, "unknown", f"unsupported platform: {system}")

    if not result.delivered:
        sys.stderr.write(f"agent-notify [{result.backend}]: {result.error}\n")
        sys.stderr.write(f"  title: {title}\n  body:  {body}\n")

    # Dock-icon bounce (best-effort, after main notification)
    if bounce_dock and not silent:
        host = None
        if click_cmd and "Otty" in click_cmd: host = "Otty"
        elif click_cmd and "iTerm" in click_cmd: host = "iTerm"
        elif click_cmd and "Terminal" in click_cmd: host = "Terminal"
        elif click_cmd and "Visual Studio Code" in click_cmd: host = "Visual Studio Code"
        elif click_cmd and "Cursor" in click_cmd: host = "Cursor"
        if host:
            critical = bool(pref("bounce_critical"))
            bounced = _bounce_dock_icon(host, critical=critical)
            # Record on result so agent can check
            result.dock_bounced = bounced
            if not bounced:
                sys.stderr.write(
                    f"agent-notify: dock bounce skipped — {host!r} may not "
                    f"implement AppleScript bouncing (common in Electron / "
                    f"modern terminal emulators). This is not an error.\n"
                )

    return result


def notify_from_json(payload: dict) -> NotifyResult:
    """Daemon / HTTP entry point. Accepts the wire-format dict."""
    ca = payload.get("click_action", False)
    # Daemon-side default: if click_action is True (auto) and the daemon
    # has no terminal context, use a generic "raise most-recent Terminal"
    # command. This way every agent gets a working click action even when
    # the daemon itself runs detached.
    if ca is True and not detect_activation_hint().get("activate_cmd"):
        # Pick the best host the user has installed. Daemon itself runs
        # detached (no terminal env), so we scan /Applications for the
        # first installed host terminal/IDE and target it.
        for app_name, bundle in _FALLBACK_HOSTS:
            if os.path.exists(bundle):
                ca = f'osascript -e \'tell application "{app_name}" to activate\''
                break
        else:
            ca = False  # nothing to activate

    # silent: accept None (use config), True, or False. Map "silent" in JSON
    # to the param directly. If absent, leave as None so config is read.
    silent_raw = payload.get("silent", None)
    silent = None if silent_raw is None else bool(silent_raw)
    # bounce_dock same treatment
    bounce = payload.get("bounce_dock", None)
    if bounce is not None:
        bounce = bool(bounce)

    return notify(
        title=payload.get("title", "Agent Done"),
        body=payload.get("body", ""),
        sound=payload.get("sound"),
        silent=silent,
        timeout_ms=int(payload.get("timeout_ms", 5000)) if payload.get("timeout_ms") else None,
        agent_id=payload.get("agent_id"),
        click_action=ca,
        bounce_dock=bounce,
    )


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def _main() -> int:
    import argparse

    p = argparse.ArgumentParser(
        prog="agent-notify",
        description="Cross-OS desktop notification for any agent.",
    )
    p.add_argument("title", nargs="?", default=None,
                   help="Notification title (default: 'Agent Done')")
    p.add_argument("body", nargs="?", default=None,
                   help="Notification body (default: stdin or generic)")
    p.add_argument("-s", "--sound-name", default=None,
                   dest="sound_name",
                   help="Sound name (macOS: Submarine, Glass, ...; Linux: ignored)")
    p.add_argument("-q", "--quiet", action="store_true",
                   help="Suppress sound; show only the visual notification")
    p.add_argument("-t", "--timeout", type=int, default=5000,
                   help="Notification lifetime in ms (default 5000)")
    p.add_argument("--agent-id", default=None,
                   help="Prefix title with this agent name (e.g. claude-code)")
    p.add_argument("--json", action="store_true",
                   help="Output result as JSON instead of human text")
    # New: click-to-activate support
    p.add_argument("--click", "--activate", dest="click", action="store_true",
                   help="Auto-detect host terminal/IDE and register a click "
                        "action that brings the agent window to the front "
                        "(requires terminal-notifier on macOS).")
    p.add_argument("--execute", dest="execute", default=None,
                   help="Exact shell command to run when the notification is "
                        "clicked (overrides --click auto-detect).")
    # Sound + bounce toggles
    p.add_argument("--no-sound", dest="no_sound", action="store_true",
                   help="Suppress the system sound (override config)")
    p.add_argument("--bounce", dest="bounce", action="store_true",
                   help="Bounce the host app's dock icon (macOS only, "
                        "best-effort; many modern terminals don't support it)")
    p.add_argument("--no-bounce", dest="no_bounce", action="store_true",
                   help="Skip dock bounce even if config enables it")
    args = p.parse_args()

    click = args.execute if args.execute else args.click

    # Resolve silent
    if args.no_sound:
        silent = True
    else:
        silent = None  # let notify() read config
    # Resolve bounce
    if args.bounce:
        bounce = True
    elif args.no_bounce:
        bounce = False
    else:
        bounce = None  # let notify() read config

    result = notify(
        title=args.title or "Agent Done",
        body=args.body,
        sound=args.sound_name,
        silent=silent,
        timeout_ms=args.timeout,
        agent_id=args.agent_id,
        click_action=click,
        bounce_dock=bounce,
    )

    if args.json:
        print(json.dumps(asdict(result)))
    else:
        if result.delivered:
            flags = []
            if result.click_action_set:
                flags.append("click")
            if result.dock_bounced:
                flags.append("bounce")
            suffix = f" [{', '.join(flags)}]" if flags else ""
            print(f"✓ notified via {result.backend}{suffix}")
        else:
            print(f"✗ {result.backend}: {result.error}", file=sys.stderr)
    return 0 if result.delivered else 1


if __name__ == "__main__":
    sys.exit(_main())