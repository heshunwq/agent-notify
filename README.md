# agent-notify

> Cross-platform desktop notification for **any agent on any OS**.
> One protocol, three transports, zero integration friction.

```
┌──────────────────────────────────────────────────────────────────────┐
│  Agent (Hermes, Claude, Codex, Aider, browser, CI, anything)         │
│                                                                      │
│   Layer 1: subprocess("agent-notify", …)                            │
│   Layer 2: write JSON to /tmp/agent-notify.sock                     │
│   Layer 3: POST http://127.0.0.1:8765/notify                       │
└──────────────────────────────────────────────────────────────────────┘
                              │
                              ▼
              ┌──────────────────────────────┐
              │  agent-notify core           │
              │  (lib/agent_notify_core.py)  │
              └──────────┬───────────────────┘
                         │
        ┌────────────────┼────────────────┐
        ▼                ▼                ▼
    macOS           Linux              Windows
  AppleScript     notify-send        BurntToast /
  + afplay                            NotifyIcon
```

## Why three layers?

| Transport        | When to use                                          | Overhead   |
|------------------|------------------------------------------------------|------------|
| **CLI**          | Agent can fork/exec (99% of the time)                | ~10 ms     |
| **FIFO daemon**  | Agent can write files but not exec; lower latency    | ~1 ms      |
| **HTTP webhook** | Remote agent, browser, container; cross-machine      | ~1 ms      |

All three speak the **same JSON payload**, so switching transports is a one-line change on the agent side.

## Install

### Quickest: one-click installer

```bash
curl -fsSL https://raw.githubusercontent.com/<owner>/agent-notify/main/install-oneclick.sh | bash
```

This single command:
1. Detects your OS and installs dependencies (`terminal-notifier` on macOS, `libnotify-bin` + `paplay` on Linux, BurntToast on Windows)
2. Installs binaries and starts the FIFO daemon
3. Wires agent-notify into Claude Code / Codex / shell hooks
4. Opens macOS Notification Settings so you can grant permission
5. Fires a test notification

### Manual (if you prefer step-by-step)

```bash
git clone <repo> ~/agent-notify
cd ~/agent-notify
./install.sh                # binaries + daemon
./install-hooks.sh          # Claude Code / Codex / shell hooks
brew install terminal-notifier    # for click-to-activate on macOS
```

### Offline / air-gapped installation

Build a self-contained zip on a machine WITH internet, transfer it to the
offline box, install with zero network access:

```bash
# On online machine:
git clone <repo> ~/agent-notify
cd ~/agent-notify
./build-offline-bundle.sh
# Produces dist/agent-notify-1.0.0-<os>-<arch>.zip  (~700 KB)

# Transfer:
scp dist/agent-notify-1.0.0-*.zip user@offline-host:~/

# On offline machine:
unzip agent-notify-1.0.0-*.zip
cd agent-notify-1.0.0
./install-oneclick.sh        # deps skipped if already installed
./install-doctor.sh          # health check — should print "PASS: 13, FAIL: 0"
```

The bundle ships with `terminal-notifier.app` pre-vendored (macOS), so no
network is needed for the notification backend. Linux/Windows may still need
local package-manager access for OS-level deps (`libnotify-bin`, BurntToast);
see `INSTALL.md` inside the zip for details.

### Verify any install

```bash
agent-notify-install-doctor     # or: ./install-doctor.sh inside bundle
# Should print: ✅ agent-notify is healthy.
```

## User preferences

Optional config at `~/.agent-notify/config.json` (auto-created on first `agent-notify-config set`). All keys optional.

```bash
# Toggle sound globally
agent-notify-config set sound_enabled false   # mute all notifications
agent-notify-config set sound_enabled true    # (default)

# Toggle dock-icon bounce on macOS (best-effort; many terminals don't support it)
agent-notify-config set bounce_dock true

# Critical bounce (continues until clicked)
agent-notify-config set bounce_critical true

# Per-agent override (e.g. claude-code should never bounce)
agent-notify-config set bounce_dock false --agent-id claude-code

# Inspect
agent-notify-config list
agent-notify-config get sound_enabled
agent-notify-config path
```

CLI flags that override the config for one call:
```bash
agent-notify --no-sound "Done" "..."          # mute just this one
agent-notify --bounce "Done" "..."            # bounce even if config off
agent-notify --no-bounce "Done" "..."         # skip bounce even if config on
agent-notify -s Glass "Done" "..."            # custom sound name
```

## Hooking into existing agents (recommended)

The `install-hooks.sh` script wires agent-notify into the native Stop /
Notification hooks of every agent installed on your machine — **zero
code changes, fully reversible**.

```bash
agent-notify-install-hooks                  # install hooks for Claude Code / Codex / shell
agent-notify-install-hooks --only claude    # just one agent
agent-notify-install-hooks --uninstall      # remove all hooks
```

What gets hooked:

| Agent | Hook event | What fires |
|---|---|---|
| Claude Code | `Stop` | `agent-notify --click 'Claude Code' 'Task complete'` |
| Claude Code | `Notification` (idle/permission) | `agent-notify --click 'Claude Code' 'Waiting for input'` |
| Codex CLI | `notify` field | `agent-notify --click 'Codex' 'Task complete'` |
| zsh/bash | `precmd` | silent `agent-notify` on every successful shell command |

All hooks run **after** the agent's own logic, never blocking. Each one is
idempotent — running `install-hooks.sh` twice doesn't duplicate.

This will:
 1. Symlink `agent-notify`, `agent-notify-daemon`, `agent-notify-server` into `~/.local/bin`
2. Register a LaunchAgent (macOS) / systemd user service (Linux) / Task Scheduler entry (Windows)
3. Start the FIFO daemon
4. Print a working test command

Verify:

```bash
agent-notify "hello from agent-notify" "all three transports wired"
echo '{"title":"FIFO works","body":"json wire format"}' > /tmp/agent-notify.sock
curl -X POST http://127.0.0.1:8765/notify \
     -H 'Content-Type: application/json' \
     -d '{"title":"HTTP works","body":"webhook online"}'
```

You should see three desktop notifications.

## Usage from an agent

```python
# Python — direct
import subprocess
subprocess.run(["agent-notify", "Build done", "12/12 tests"])

# Click-to-activate (when terminal-notifier installed)
subprocess.run(["agent-notify", "--click", "Build done", "12/12 tests"])
```

```bash
# Shell — basic
agent-notify --agent-id claude-code "Refactor done" "42 files touched"

# Shell — clickable
agent-notify --click --agent-id claude-code "Done" "tap me to focus the window"

# FIFO with click handler (low-latency, no spawn)
echo '{"title":"Done","body":"ok","agent_id":"aider","click_action":true}' > /tmp/agent-notify.sock

# HTTP with click handler (remote / browser)
curl -X POST http://127.0.0.1:8765/notify \
     -H "Content-Type: application/json" \
     -H "X-Agent-Id: chatgpt-custom-action" \
     -d '{"title":"Daily report","body":"ready","click_action":true}'
```

Click handlers will:
- on macOS: activate the host app (Otty / iTerm / Terminal / VSCode / Cursor / Windsurf / WezTerm / Alacritty / Ghostty) — bring that window to the front
- on Linux: terminal-notifier-equivalent (notify-send has no click hook, so falls back to plain notification)
- on Windows: same as macOS — activate the host window

See `share/SDK_EXAMPLES.md` for Python / Node / Rust / Go / Ruby / curl snippets.

## Wire format

```json
{
  "title":      "Build done",       // required
  "body":       "12/12 passed",     // required
  "agent_id":   "claude-code",      // optional, prefixed to title
  "sound":      "Submarine",        // optional, macOS (Submarine, Glass, ...)
  "silent":     false,              // optional, suppress sound
  "timeout_ms": 5000                // optional
}
```

The HTTP response is `{"delivered": true, "backend": "macos"}` — agents can branch on `delivered` for retry logic.

## Platforms supported

| OS                    | Backend                              | Tested on                |
|-----------------------|--------------------------------------|--------------------------|
| macOS 12+             | AppleScript + afplay                 | ✅ this machine          |
| Linux (X11/Wayland)   | notify-send + optional paplay        | ⚠ untested (no Linux box)|
| Windows 10/11         | BurntToast (if installed) else NotifyIcon balloon | ⚠ untested |
| WSL                   | PowerShell via interop               | ⚠ untested              |

On any platform where the native backend is missing, agent-notify logs to stderr instead of failing — so CI runs won't break on a headless machine.

## Disable / uninstall

```bash
# Per-session silence (env var, all transports respect it)
AGENT_NOTIFY_SILENT=1 my-agent-cmd

# Stop the daemon
agent-notify-daemon --stop

# Remove LaunchAgent / systemd / Task Scheduler entry
agent-notify-daemon --stop
rm ~/Library/LaunchAgents/com.agent-notify.daemon.plist    # macOS
rm ~/.config/systemd/user/agent-notify.service            # Linux
schtasks /Delete /TN AgentNotifyDaemon /F                  # Windows

# Remove binaries
rm ~/.local/bin/agent-notify ~/.local/bin/agent-notify-daemon ~/.local/bin/agent-notify-server ~/.local/bin/notify ~/.local/bin/agent_done
```

## Files

```
agent-notify/
├── lib/
│   └── agent_notify_core.py       # the entire notification engine (~250 LOC)
├── bin/
│   ├── agent-notify               # CLI entry point
│   ├── agent-notify.sh            # POSIX sh wrapper for subprocess lovers
│   ├── agent-notify-daemon        # FIFO service (with --install/--status/--stop)
│   └── agent-notify-server        # HTTP webhook server (stdlib only)
├── share/
│   └── SDK_EXAMPLES.md            # copy-paste snippets for 5+ languages
├── install.sh                     # one-shot installer
└── README.md                      # ← you are here
```

## License

Public domain / MIT — do whatever you want. If you find a way to ship this to other people cleanly, even better.