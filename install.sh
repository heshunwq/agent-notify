#!/usr/bin/env bash
# install.sh — One-shot installer for agent-notify.
#
# Just installs CLI binaries + config helper + hook installer into $PREFIX/bin.
# No daemon, no background process. Each `agent-notify` invocation is a
# short-lived Python process that fires one notification and exits.
#
# Usage:
#   ./install.sh                  # install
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

for arg in "$@"; do
  case "$arg" in
    --help|-h)
      sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
  esac
done

echo "==> Installing agent-notify to $BIN_DIR"
for f in "$HERE"/bin/agent-notify \
         "$HERE"/bin/agent-notify.sh \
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

echo
echo "==> Smoke test:"
"$BIN_DIR/agent-notify" "agent-notify installed" "CLI ✓"

echo
echo "Done. Usage:"
echo "  agent-notify \"Title\" \"Body\"                  # CLI"
echo "  agent-notify --agent-id claude-code \"Done\"   # tagged"
echo "  echo 'msg' | agent-notify \"Title\"            # stdin"