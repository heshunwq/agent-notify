#!/usr/bin/env bash
# install-oneclick.sh — True one-shot installer for agent-notify.
#
# Goes from "nothing installed" to "all 3 agents notify, with click +
# bounce + sound + preferences, ready to use" in a single command.
#
# What it does (in order):
#   1. Detect OS + package manager
#   2. Install system dependencies:
#        macOS:  terminal-notifier (brew) — required for click-to-activate
#        Linux:  libnotify-bin + paplay + freedesktop sound theme (apt/dnf/pacman)
#        Windows: BurntToast module (PowerShell) — recommended
#   3. Run install.sh (binaries + daemon)
#   4. Run install-hooks.sh (Claude Code / Codex / shell)
#   5. Open System Settings → Notifications on macOS so user can grant
#      permission in one click
#   6. Run a final smoke test
#   7. Print a one-page "you're done" summary
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/<you>/agent-notify/main/install-oneclick.sh | bash
#   # OR if you already cloned:
#   cd ~/agent-notify && ./install-oneclick.sh
#
# Override paths (for forks):
#   AGENT_NOTIFY_HOME=/path/to/repo  ./install-oneclick.sh
#
# Idempotent: safe to run multiple times.

set -euo pipefail

# Resolve AGENT_NOTIFY_HOME
if [[ -z "${AGENT_NOTIFY_HOME:-}" ]]; then
  if [[ -f "$PWD/install.sh" && -f "$PWD/lib/agent_notify_core.py" ]]; then
    AGENT_NOTIFY_HOME="$PWD"
  elif [[ -f "$HOME/agent-notify/install.sh" ]]; then
    AGENT_NOTIFY_HOME="$HOME/agent-notify"
  else
    echo "ERROR: Could not find agent-notify repo."
    echo "       Either clone it to ~/agent-notify or cd into the repo first."
    exit 1
  fi
fi

export AGENT_NOTIFY_HOME
HERE="$AGENT_NOTIFY_HOME"

echo "==> agent-notify one-click installer"
echo "    Home:  $HERE"
echo "    OS:    $(uname -s) ($(uname -m))"
echo

# ---------------------------------------------------------------------------
# 1. System dependency installer
# ---------------------------------------------------------------------------
install_deps_macos() {
  echo "==> Installing macOS dependencies..."
  if ! command -v brew >/dev/null 2>&1; then
    echo "    ! Homebrew not found. Install from https://brew.sh first,"
    echo "      then re-run this script."
    exit 1
  fi
  if ! command -v terminal-notifier >/dev/null 2>&1; then
    echo "    → brew install terminal-notifier  (for click-to-activate)"
    brew install terminal-notifier 2>&1 | tail -3
  else
    echo "    ✓ terminal-notifier already installed"
  fi
}

install_deps_linux() {
  echo "==> Installing Linux dependencies..."
  if   command -v apt-get >/dev/null 2>&1; then
    PM="apt-get"; SUDO="sudo"
  elif command -v dnf >/dev/null 2>&1; then
    PM="dnf"; SUDO="sudo"
  elif command -v pacman >/dev/null 2>&1; then
    PM="pacman"; SUDO="sudo"
  elif command -v apk >/dev/null 2>&1; then
    PM="apk"; SUDO="sudo"
  else
    echo "    ! No supported package manager found (apt/dnf/pacman/apk)."
    echo "      Install these manually:"
    echo "        - libnotify (provides notify-send)"
    echo "        - pulseaudio-utils or pipewire-pulse (provides paplay)"
    echo "        - sound-theme-freedesktop"
    return
  fi

  local pkgs=()
  case "$PM" in
    apt-get) pkgs=(libnotify-bin pulseaudio-utils sound-theme-freedesktop) ;;
    dnf)     pkgs=(libnotify pulseaudio-utils sound-theme-freedesktop) ;;
    pacman)  pkgs=(libnotify pipewire-pulse sound-theme-freedesktop) ;;
    apk)     pkgs=(libnotify pulseaudio sound-theme-freedesktop) ;;
  esac

  echo "    → $SUDO $PM install ${pkgs[*]}"
  $SUDO $PM install -y "${pkgs[@]}" 2>&1 | tail -3 || \
    echo "    ! Package install failed; continuing anyway (notifications may not work)"
}

install_deps_windows() {
  echo "==> Installing Windows dependencies..."
  echo "    → Install-Module BurntToast -Scope CurrentUser (PowerShell 5.1+)"
  if command -v powershell >/dev/null 2>&1; then
    powershell -NoProfile -Command \
      "Install-Module BurntToast -Scope CurrentUser -Force -SkipPublisherCheck" 2>&1 | tail -3 \
      || echo "    ! BurntToast install failed (optional)"
  fi
}

case "$(uname -s)" in
  Darwin) install_deps_macos ;;
  Linux)  install_deps_linux  ;;
  MINGW*|MSYS*|CYGWIN*) install_deps_windows ;;
  *) echo "    ? Unknown OS, skipping deps" ;;
esac

# ---------------------------------------------------------------------------
# 2. Core install
# ---------------------------------------------------------------------------
echo
echo "==> Running install.sh (binaries + daemon)..."
bash "$HERE/install.sh" 2>&1 | tail -10

# ---------------------------------------------------------------------------
# 3. Hooks
# ---------------------------------------------------------------------------
echo
echo "==> Running install-hooks.sh (Claude Code / Codex / shell hooks)..."
bash "$HERE/install-hooks.sh" 2>&1 | tail -20

# ---------------------------------------------------------------------------
# 4. macOS notification permission
# ---------------------------------------------------------------------------
if [[ "$(uname -s)" == "Darwin" ]]; then
  echo
  echo "==> Opening macOS Notification Settings..."
  echo "    (Grant permission to: terminal-notifier, Script Editor, Otty,"
  echo "     Terminal, iTerm — whichever app actually sends the notifications.)"
  open "x-apple.systempreferences:com.apple.preference.notifications" 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# 5. Final smoke test
# ---------------------------------------------------------------------------
echo
echo "==> Final smoke test..."
sleep 1
"$HOME/.local/bin/agent-notify" --click "agent-notify ready ✓" \
  "If you see this notification, you're done. Click it to focus this terminal."

# ---------------------------------------------------------------------------
# 6. Summary
# ---------------------------------------------------------------------------
cat <<EOF

================================================================
   🎉  agent-notify installation complete!
================================================================

You can now use these commands (already in PATH):

  agent-notify "Title" "Body"            # one-shot
  agent-notify --click "Title" "Body"    # click → focus window
  agent-notify --no-sound "Title"        # mute for this one
  agent-notify-config set sound_enabled false   # mute all
  agent-notify-install-hooks --uninstall # remove all hooks

Other agents that auto-notify now (after restart):
  • Claude Code  → exits/finishes a task
  • Codex CLI    → exits/finishes a task
  • zsh/bash     → every successful shell command (silent)

Daemon status:   agent-notify-daemon --status
Uninstall:       rm -rf ~/agent-notify ~/.local/bin/agent-notify*

More help:
  cat $AGENT_NOTIFY_HOME/README.md
  cat $AGENT_NOTIFY_HOME/share/SDK_EXAMPLES.md

================================================================
EOF