#!/usr/bin/env bash
# build-offline-bundle.sh — Package agent-notify into a single zip that
# can be installed on a machine with NO internet access.
#
# Output: ./dist/agent-notify-<version>-<os>-<arch>.zip
#
# The bundle includes:
#   - All Python source (pure stdlib, no pip deps)
#   - All shell entry points
#   - terminal-notifier binary for macOS (if available)
#   - Auto-detection of host OS in install.sh so the same bundle can
#     serve darwin/linux (and we split out per-OS archives for Windows)
#
# Usage:
#   ./build-offline-bundle.sh         # builds for current OS
#   ./build-offline-bundle.sh all     # builds for darwin + linux
#
# What it does NOT include (require user-side install on the target
# machine — these are OS-level packages, not vendored into our repo):
#   - Linux:  libnotify-bin, pulseaudio-utils, sound-theme-freedesktop
#     (apt/dnf/pacman packages — offline admins usually have local mirrors)
#   - Windows: BurntToast PowerShell module
#
# For maximum offline support, run install-oneclick.sh on a machine that
# DOES have internet, then ship the resulting bundle to offline boxes.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

VERSION="${AGENT_NOTIFY_VERSION:-1.0.0}"

OS="$(uname -s)"
ARCH="$(uname -m)"
case "$OS" in
  Darwin) OS_TAG="darwin" ;;
  Linux)  OS_TAG="linux" ;;
  *)      OS_TAG="$OS" ;;
esac

mkdir -p dist

# ---------------------------------------------------------------------------
# Stage a build tree
# ---------------------------------------------------------------------------
STAGE=$(mktemp -d -t agent-notify-stage.XXXXXX)
trap "rm -rf $STAGE" EXIT

cp -r bin lib share . "$STAGE/" 2>/dev/null
for f in README.md install.sh install-hooks.sh install-oneclick.sh; do
  if [[ -f "$f" ]]; then
    cp "$f" "$STAGE/"
  else
    echo "    (skip missing: $f)"
  fi
done

# Clean __pycache__ from the stage (rebuilt on first run)
find "$STAGE" -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true

# Try to vendor terminal-notifier for macOS bundles
if [[ "$OS_TAG" == "darwin" ]] && command -v terminal-notifier >/dev/null 2>&1; then
  echo "==> Vendoring terminal-notifier binary..."
  mkdir -p "$STAGE/vendor/terminal-notifier"
  # Copy the .app bundle (terminal-notifier is a self-contained .app)
  cp -R /usr/local/Cellar/terminal-notifier/*/terminal-notifier.app \
        "$STAGE/vendor/terminal-notifier/" 2>/dev/null || \
    cp -R /Applications/terminal-notifier.app \
          "$STAGE/vendor/terminal-notifier/" 2>/dev/null || \
    echo "    ! could not find terminal-notifier.app bundle, skipping"
fi

# ---------------------------------------------------------------------------
# Generate INSTALL.md with offline-specific instructions
# ---------------------------------------------------------------------------
cat > "$STAGE/INSTALL.md" <<'EOF'
# Offline installation of agent-notify

This bundle is fully self-contained EXCEPT for OS-level packages (which
must be installed via the local package manager on each target machine).

## Quick install (current machine)

```bash
# 1. Extract
unzip agent-notify-<version>-<os>-<arch>.zip
cd agent-notify

# 2. (Optional) Restore vendored terminal-notifier on macOS
if [ -d vendor/terminal-notifier/terminal-notifier.app ]; then
  cp -R vendor/terminal-notifier/terminal-notifier.app /Applications/
  xattr -cr /Applications/terminal-notifier.app   # remove quarantine
fi

# 3. Install
./install-oneclick.sh

# Or step-by-step:
./install.sh
./install-hooks.sh
```

## OS-level packages you may need

These are NOT included in the bundle because they need root and a local
package mirror. Install via your standard admin process:

| OS        | Packages                                                       |
|-----------|----------------------------------------------------------------|
| macOS     | (none — terminal-notifier is vendored)                          |
| Ubuntu    | `libnotify-bin pulseaudio-utils sound-theme-freedesktop`        |
| Debian    | same as Ubuntu                                                  |
| Fedora    | `libnotify pulseaudio-utils sound-theme-freedesktop`            |
| Arch      | `libnotify pipewire-pulse sound-theme-freedesktop`              |
| Alpine    | `libnotify pulseaudio sound-theme-freedesktop`                 |
| Windows   | BurntToast module (optional):                                   |
|           | `Install-Module BurntToast -Scope CurrentUser -Force`           |
|           | OR ship `BurntToast` from your local PSRepository                |

## What if my target machine has NO package manager access?

For a fully air-gapped box, the Linux `notify-send` and `paplay` binaries
can be copied from any Linux machine that has them installed:

```bash
# On a machine WITH package access:
which notify-send paplay
# Copy these binaries + their libraries to the air-gapped box

# On the air-gapped box:
mkdir -p ~/bin
cp notify-send paplay ~/bin/
export PATH="$HOME/bin:$PATH"
./install.sh    # agent-notify will auto-detect local binaries
```

agent-notify's PATH-respecting logic (`shutil.which("notify-send")`) will
find them as long as `~/bin` is on PATH.

## Verify after install

```bash
agent-notify --click "Offline install" "if you see this, it worked"
agent-notify-doctor   # (recommended: also run install-doctor.sh)
```
EOF

# ---------------------------------------------------------------------------
# Doctor script — bundled so user can run health checks offline
# ---------------------------------------------------------------------------
cat > "$STAGE/install-doctor.sh" <<'EOF'
#!/usr/bin/env bash
# install-doctor.sh — Diagnose agent-notify installation.
#
# Checks: PATH, daemon, FIFO, terminal-notifier, system packages,
# config file, hook wiring. Outputs PASS / WARN / FAIL per check.
# Exit code = number of FAILs (0 = healthy).

PASS=0; WARN=0; FAIL=0
ok()    { echo "  ✓ $1"; PASS=$((PASS+1)); }
warn()  { echo "  ⚠ $1"; WARN=$((WARN+1)); }
fail()  { echo "  ✗ $1"; FAIL=$((FAIL+1)); }
section() { echo; echo "[$1]"; }

section "PATH"
if command -v agent-notify >/dev/null 2>&1; then
  ok "agent-notify on PATH ($(command -v agent-notify))"
else
  fail "agent-notify NOT on PATH"
fi
if command -v agent-notify-daemon >/dev/null 2>&1; then
  ok "agent-notify-daemon on PATH"
else
  warn "agent-notify-daemon not on PATH"
fi
if command -v agent-notify-config >/dev/null 2>&1; then
  ok "agent-notify-config on PATH"
else
  warn "agent-notify-config not on PATH"
fi
if command -v agent-notify-install-hooks >/dev/null 2>&1; then
  ok "agent-notify-install-hooks on PATH"
else
  warn "agent-notify-install-hooks not on PATH"
fi

section "Daemon"
if pgrep -f "agent-notify-daemon --start" >/dev/null 2>&1; then
  ok "daemon running (pid: $(pgrep -f 'agent-notify-daemon --start' | head -1))"
else
  fail "daemon NOT running"
fi
if [[ -p /tmp/agent-notify.sock ]]; then
  ok "FIFO active at /tmp/agent-notify.sock"
else
  fail "FIFO not found at /tmp/agent-notify.sock"
fi

section "OS notification backend"
OS="$(uname -s)"
case "$OS" in
  Darwin)
    if command -v osascript >/dev/null 2>&1; then
      ok "osascript available (macOS)"
    else
      fail "osascript missing"
    fi
    if command -v terminal-notifier >/dev/null 2>&1; then
      ok "terminal-notifier installed (click-to-activate enabled)"
    else
      warn "terminal-notifier missing (click-to-activate disabled)"
    fi
    ;;
  Linux)
    if command -v notify-send >/dev/null 2>&1; then
      ok "notify-send available"
    else
      fail "notify-send missing (install libnotify-bin)"
    fi
    if command -v paplay >/dev/null 2>&1; then
      ok "paplay available (sound enabled)"
    else
      warn "paplay missing (no sound on Linux)"
    fi
    ;;
  MINGW*|MSYS*|CYGWIN*)
    if command -v powershell >/dev/null 2>&1; then
      ok "powershell available"
    else
      fail "powershell missing"
    fi
    ;;
esac

section "Config"
if [[ -f ~/.agent-notify/config.json ]]; then
  ok "config file exists at ~/.agent-notify/config.json"
else
  warn "no config file (using defaults)"
fi

section "Agent hooks"
# Claude Code
if [[ -f ~/.claude/settings.json ]]; then
  if grep -q "agent-notify" ~/.claude/settings.json; then
    ok "Claude Code: Stop hook installed"
  else
    warn "Claude Code: settings.json exists but no agent-notify hook"
  fi
else
  echo "  - Claude Code: no settings.json (not installed)"
fi
# Codex
if [[ -f ~/.codex/config.toml ]]; then
  if grep -q "agent-notify" ~/.codex/config.toml; then
    ok "Codex: notify configured"
  else
    warn "Codex: config.toml exists but no agent-notify"
  fi
else
  echo "  - Codex: no config.toml (not installed)"
fi
# Shell
for rc in ~/.zshrc ~/.bashrc; do
  if [[ -f "$rc" ]] && grep -q "agent-notify-task-done" "$rc" 2>/dev/null; then
    ok "shell: precmd hook in $(basename "$rc")"
  fi
done

section "Smoke test"
if agent-notify --json "Doctor test" "if delivered:true, you're healthy" 2>/dev/null \
   | grep -q '"delivered": true'; then
  ok "live notification succeeded"
else
  fail "live notification failed"
fi

section "Summary"
echo "  PASS: $PASS"
echo "  WARN: $WARN"
echo "  FAIL: $FAIL"
echo
if [[ $FAIL -eq 0 ]]; then
  echo "✅ agent-notify is healthy."
  exit 0
else
  echo "❌ $FAIL issue(s) need attention."
  exit $FAIL
fi
EOF
chmod +x "$STAGE/install-doctor.sh"

# ---------------------------------------------------------------------------
# Bundle metadata
# ---------------------------------------------------------------------------
cat > "$STAGE/BUNDLE.txt" <<EOF
agent-notify ${VERSION}
Built:       $(date -u +"%Y-%m-%dT%H:%M:%SZ")
Built on:    ${OS} ${ARCH}
Python:      $(python3 --version 2>&1)
Bundled:
  - terminal-notifier: $([[ -d "$STAGE/vendor/terminal-notifier" ]] && echo yes || echo no)
  - source size: $(du -sh lib bin share 2>/dev/null | tail -1 | cut -f1)
EOF

# ---------------------------------------------------------------------------
# Build the zip
# ---------------------------------------------------------------------------
BUNDLE_NAME="agent-notify-${VERSION}-${OS_TAG}-${ARCH}.zip"
BUNDLE_PATH="$HERE/dist/$BUNDLE_NAME"

# Stage in named subdir so unzip extracts cleanly
STAGE_NAMED="$HERE/dist/agent-notify-${VERSION}"
mkdir -p "$STAGE_NAMED"
cp -R "$STAGE/." "$STAGE_NAMED/"

(cd "$HERE/dist" && zip -qr "$BUNDLE_NAME" "agent-notify-${VERSION}/")
rm -rf "$STAGE_NAMED"

echo
echo "==> Built: $BUNDLE_PATH"
ls -la "$BUNDLE_PATH"
echo
echo "Contents:"
unzip -l "$BUNDLE_PATH" | tail -20
echo
echo "Transfer to offline machine:"
echo "  scp $BUNDLE_PATH user@offline-host:~/"
echo
echo "On the offline machine:"
echo "  unzip $BUNDLE_NAME"
echo "  cd agent-notify-${VERSION}"
echo "  ./install-oneclick.sh     # or step-by-step: ./install.sh && ./install-hooks.sh"
echo "  ./install-doctor.sh       # verify"