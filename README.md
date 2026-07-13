# agent-notify

Desktop notifications from scripts and agents.

Three ways to send:

```bash
# CLI
agent-notify "Title" "Body"

# FIFO (lower latency; one daemon, many writers)
echo '{"title":"Title","body":"Body"}' > /tmp/agent-notify.sock

# HTTP
curl -X POST http://127.0.0.1:8765/notify -d '{"title":"Title","body":"Body"}'
```

macOS, Linux, Windows, WSL. No dependencies beyond Python 3.8+ stdlib.

## What it does

- Shows a desktop notification on the current machine
- Optional click action: clicking the notification activates the terminal/IDE that launched the agent (macOS, via `terminal-notifier`)
- Optional sound (configurable; can be muted)
- Per-agent preferences in `~/.agent-notify/config.json`

What it doesn't do:
- Cross-machine delivery (use the HTTP transport and run the daemon on the target machine)
- Persistent notification history
- Notification when permissions are denied (it logs to stderr and returns `delivered: false`)

## Install

### One command

```bash
curl -fsSL https://raw.githubusercontent.com/heshunwq/agent-notify/main/install-oneclick.sh | bash
```

This installs dependencies (e.g. `terminal-notifier` on macOS), puts the binaries in `~/.local/bin`, starts the FIFO daemon, and fires a test notification.

### Step by step

```bash
git clone https://github.com/heshunwq/agent-notify ~/agent-notify
cd ~/agent-notify
./install.sh
brew install terminal-notifier    # macOS only, for click-to-activate
```

### Offline / air-gapped

Build a self-contained zip on an online machine, transfer it, install with no network:

```bash
# Online machine:
cd ~/agent-notify && ./build-offline-bundle.sh
# → dist/agent-notify-1.0.0-darwin-x86_64.zip  (~700 KB; ships terminal-notifier.app)

# Offline machine:
unzip agent-notify-1.0.0-*.zip
cd agent-notify-1.0.0
./install-oneclick.sh
```

## Usage

```bash
# Basic
agent-notify "Done" "tests passed"

# Tagged (prefixed to title)
agent-notify --agent-id my-script "Done" "tests passed"

# Click → focus the terminal/IDE that launched this
agent-notify --click "Done" "tests passed"

# Custom sound (macOS)
agent-notify -s Glass "Done" "tests passed"

# Quiet
agent-notify --no-sound "Done" "tests passed"

# From another language (Python example)
import subprocess
subprocess.run(["agent-notify", "Done", "12/12 tests"])
```

From FIFO or HTTP, send the same JSON:

```json
{
  "title":        "Done",
  "body":         "12/12 tests",
  "agent_id":     "my-script",
  "silent":       false,
  "click_action": true,
  "sound":        "Submarine",
  "timeout_ms":   5000
}
```

`title` and `body` are required; everything else is optional.

## Preferences

Optional config at `~/.agent-notify/config.json`:

```bash
# Toggle sound globally
agent-notify-config set sound_enabled false
agent-notify-config set sound_enabled true

# Bounce the host app's dock icon (macOS only; best-effort)
agent-notify-config set bounce_dock true

# Per-agent override
agent-notify-config set sound_enabled false --agent-id nightly-job

# Inspect
agent-notify-config list
agent-notify-config path
```

CLI flags `--no-sound`, `--bounce`, `--no-bounce`, `-s <name>` override the config for one call.

## Hooks

`./install-hooks.sh` wires agent-notify into the Stop / Notification events of
agents you have installed:

| Agent       | Hook                                | What it fires                                    |
|-------------|-------------------------------------|--------------------------------------------------|
| Claude Code | `Stop`                              | `agent-notify --click 'Claude Code' 'Task complete'` |
| Claude Code | `Notification` (idle/permission)    | `agent-notify --click 'Claude Code' 'Waiting for input'` |
| Codex CLI   | `notify` field                      | `agent-notify --click 'Codex' 'Task complete'`    |

```bash
./install-hooks.sh                  # install
./install-hooks.sh --only claude    # one agent
./install-hooks.sh --uninstall      # remove
```

Hooks are idempotent and reversible. They run after the agent's own logic, never blocking.

## Verify

```bash
agent-notify --click "Self-test" "if you see this, install worked"
```

For a fuller check, the offline bundle includes `install-doctor.sh` which probes PATH, daemon, FIFO, OS notification backend, and hooks (13 checks).

## Tested platforms

| OS                 | Backend                              | Status      |
|--------------------|--------------------------------------|-------------|
| macOS 26           | AppleScript + afplay                 | Tested      |
| Linux              | notify-send + paplay                 | Untested (no Linux box during dev) |
| Windows            | BurntToast / NotifyIcon              | Untested    |
| WSL                | PowerShell via interop               | Untested    |

The macOS, Linux, Windows code paths are written but only macOS has been verified end-to-end. Bug reports welcome.

## Permissions

macOS: first use triggers a system permission prompt. If notifications don't appear, check **System Settings → Notifications** and enable `terminal-notifier`, `Script Editor`, and `Terminal` (or whichever app sends the notification).

Linux: `sudo apt install libnotify-bin pulseaudio-utils` (or distro equivalent).

Windows: `Install-Module BurntToast -Scope CurrentUser` (optional; falls back to WinForms NotifyIcon).

See `share/PERMISSIONS.md` for details.

## Files

```
agent-notify/
├── lib/
│   ├── agent_notify_core.py        # notification engine (macOS / Linux / Windows / WSL)
│   └── agent_notify_config.py      # user preferences (load/save/get_pref/set_pref)
├── bin/
│   ├── agent-notify                # CLI
│   ├── agent-notify-config         # config CLI (set/get/list/path)
│   ├── agent-notify-daemon         # FIFO daemon (start/install/status/stop)
│   ├── agent-notify-server         # HTTP webhook server (start)
│   ├── agent-notify-llm-proxy      # optional LLM-error proxy
│   ├── install-hooks.sh            # wires Stop/Notification hooks into Claude Code / Codex
│   └── agent-notify.sh             # POSIX sh wrapper
├── share/
│   ├── SDK_EXAMPLES.md             # Python / Node / Rust / Go / Ruby / curl snippets
│   └── PERMISSIONS.md              # per-OS permission notes
├── install.sh                      # installs binaries + daemon
├── install-oneclick.sh             # install + deps + hooks
├── install-hooks.sh                # Claude Code / Codex hooks
├── build-offline-bundle.sh         # packages self-contained zip for offline install
└── README.md
```

## License

MIT.