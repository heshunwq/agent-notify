#!/usr/bin/env bash
# install.sh — One-shot installer for agent-notify.
#
# Default install uses nohup for the FIFO daemon. This is the most reliable
# path on macOS — launchd-managed Python daemons can have stdio buffering
# issues that swallow log output. LaunchAgent is offered as --launchd.
#
# Usage:
#   ./install.sh                  # install + start daemon via nohup
#   ./install.sh --launchd        # install + start daemon via LaunchAgent (macOS)
#   PREFIX=/opt/agent-notify ./install.sh   # system-wide
#
# Override paths:
#   PREFIX=/usr/local ./install.sh
#   AGENT_NOTIFY_HOME=/opt/agent-notify ./install.sh

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
mkdir -p "$BIN_DIR"

USE_LAUNCHD=0
for arg in "$@"; do
  case "$arg" in
    --launchd) USE_LAUNCHD=1 ;;
    --help|-h)
      sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
  esac
done

echo "==> Installing agent-notify to $BIN_DIR"
for f in "$HERE"/bin/agent-notify "$HERE"/bin/agent-notify-daemon \
         "$HERE"/bin/agent-notify-server "$HERE"/bin/agent-notify.sh \
         "$HERE"/bin/agent-notify-config; do
  if [[ ! -f "$f" ]]; then
    echo "ERROR: missing source file $f" >&2
    exit 1
  fi
  chmod +x "$f"
  ln -sf "$f" "$BIN_DIR/$(basename "$f")"
done
ln -sf "$HERE/install-hooks.sh" "$BIN_DIR/agent-notify-install-hooks"
ln -sf "$BIN_DIR/agent-notify" "$BIN_DIR/notify"
ln -sf "$BIN_DIR/agent-notify" "$BIN_DIR/agent_done"

echo "==> Installed commands in $BIN_DIR:"
ls -la "$BIN_DIR" | grep -E 'agent-notify|notify|agent_done' || true

if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
  echo
  echo "NOTE: $BIN_DIR is not on your PATH. Add to ~/.zshrc / ~/.bashrc:"
  echo "  export PATH=\"$BIN_DIR:\$PATH\""
  echo
fi

# Stop any existing daemon so we don't double-bind the FIFO
echo "==> Stopping any existing daemon..."
"$BIN_DIR/agent-notify-daemon" --stop >/dev/null 2>&1 || true
# Belt-and-suspenders: kill stragglers
pkill -f "agent-notify-daemon --start" 2>/dev/null || true
sleep 1

if [[ $USE_LAUNCHD -eq 1 ]]; then
  echo "==> Installing system service (LaunchAgent / systemd / Task Scheduler)"
  "$BIN_DIR/agent-notify-daemon" --install
else
  echo "==> Starting daemon via nohup (recommended — LaunchAgent is buggy with Python stdio on macOS)"
  PYTHONUNBUFFERED=1 nohup "$BIN_DIR/agent-notify-daemon" --start \
      --fifo /tmp/agent-notify.sock \
      >> ~/.local/share/agent-notify/daemon.log 2>&1 &
  disown 2>/dev/null || true
  mkdir -p ~/.local/share/agent-notify
  echo "  PID: $(pgrep -f 'agent-notify-daemon --start' | head -1)"
  echo "  log: ~/.local/share/agent-notify/daemon.log"
  echo "  FIFO: /tmp/agent-notify.sock"
fi

sleep 2
echo
echo "==> Verifying daemon is live..."
"$BIN_DIR/agent-notify-daemon" --status || echo "WARNING: daemon did not respond to status"

echo
echo "==> Smoke test (all three transports):"
echo '{"title":"agent-notify installed","body":"if you see this, all layers work"}' > /tmp/agent-notify.sock 2>/dev/null \
  || true

"$BIN_DIR/agent-notify" "agent-notify installed" "Layer 1 (CLI) ✓"

if command -v curl >/dev/null 2>&1; then
  if pgrep -f "agent-notify-server" >/dev/null 2>&1; then
    curl -s -X POST http://127.0.0.1:8765/notify \
         -H "Content-Type: application/json" \
         -d '{"title":"agent-notify installed","body":"Layer 3 (HTTP) ✓"}' \
         >/dev/null
    echo "  Layer 3 (HTTP) ✓ (server already running on :8765)"
  else
    echo "  Layer 3 (HTTP) skipped — server not running. Start with:"
    echo "    agent-notify-server --port 8765 &"
  fi
fi

echo
echo "Done. Usage:"
echo "  agent-notify \"Title\" \"Body\"                       # direct"
echo "  agent-notify --agent-id claude-code \"Done\"        # tagged"
echo "  echo 'msg' | agent-notify \"Title\"                 # stdin"
echo "  curl -X POST localhost:8765/notify -d '{...}'      # HTTP webhook"
echo "  echo '{...}' > /tmp/agent-notify.sock               # FIFO"