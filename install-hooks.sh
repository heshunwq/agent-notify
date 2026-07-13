#!/usr/bin/env bash
# install-hooks.sh — Wire agent-notify into the Stop / task-complete hooks of
# every agent installed on this machine. Zero code changes, fully reversible.
#
# Supported agents (auto-detected):
#   - Claude Code  → ~/.claude/settings.json   (Stop / Notification hooks)
#   - Codex CLI    → ~/.codex/config.toml     (notify field, all task events)
#   - Hermes Agent → ~/.zshrc precmd wrapper (catch shell-level completion)
#   - OpenCode     → ~/.config/opencode/config.json (experimental)
#   - aider        → no native hook; symlink a wrapper
#
# Usage:
#   ./install-hooks.sh                    # install all
#   ./install-hooks.sh --uninstall        # remove all
#   ./install-hooks.sh --only claude      # just one agent
#
# Each hook fires `agent-notify "Done" "<agent_id>"` (or with the agent's
# actual output if the hook system supports it). The hook ALWAYS returns
# success so it never blocks the agent.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NOTIFY="$HOME/.local/bin/agent-notify"
if [[ ! -x "$NOTIFY" ]]; then
  echo "ERROR: $NOTIFY not found. Run install.sh first." >&2
  exit 1
fi

UNINSTALL=0
ONLY=""
for arg in "$@"; do
  case "$arg" in
    --uninstall) UNINSTALL=1 ;;
    --only) shift; ONLY="${1:-}" ;;
    -h|--help)
      sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
  esac
done

# What to call
# (each install_<agent> function constructs its own agent-notify command)

# ---------------------------------------------------------------------------
# Claude Code
# ---------------------------------------------------------------------------
install_claude() {
  local cfg="$HOME/.claude/settings.json"
  [[ -f "$cfg" ]] || { echo "  - claude: no settings.json, skip"; return; }

  if [[ $UNINSTALL -eq 1 ]]; then
    python3 - "$cfg" <<'PY'
import json, sys
p = sys.argv[1]
try:
    cfg = json.loads(open(p).read())
except Exception:
    sys.exit(0)
hooks = cfg.get("hooks", {})
removed = False
for event in ("Stop", "Notification"):
    if event in hooks:
        # Filter out our hooks (those whose command contains 'agent-notify')
        before = len(hooks[event])
        hooks[event] = [
            g for g in hooks[event]
            if not any('agent-notify' in (h.get('command') or '')
                       for h in g.get('hooks', []))
        ]
        if len(hooks[event]) < before:
            removed = True
        if not hooks[event]:
            del hooks[event]
if removed or not hooks:
    if not hooks:
        cfg.pop("hooks", None)
    else:
        cfg["hooks"] = hooks
    open(p, "w").write(json.dumps(cfg, indent=2))
    print(f"  ✓ claude: removed agent-notify hooks")
else:
    print(f"  - claude: no agent-notify hooks to remove")
PY
    return
  fi

  python3 - "$cfg" "$NOTIFY" <<'PY'
import json, sys
p, notifier = sys.argv[1], sys.argv[2]
try:
    cfg = json.loads(open(p).read())
except Exception:
    cfg = {}
hooks = cfg.setdefault("hooks", {})

# Stop hook (task finished)
stop_hook = {
    "matcher": "",
    "hooks": [{"type": "command", "command": f"{notifier} --click 'Claude Code' 'Task complete'"}],
}
existing = hooks.get("Stop", [])
if any('agent-notify' in h.get('command','') for g in existing for h in g.get('hooks', [])):
    print("  - claude: Stop hook already present")
else:
    hooks["Stop"] = existing + [stop_hook]
    print("  ✓ claude: Stop hook installed")

# Notification hook (idle / permission_request)
notif_hook = {
    "matcher": "idle_prompt|permission_prompt",
    "hooks": [{"type": "command", "command": f"{notifier} --click 'Claude Code' 'Waiting for input'"}],
}
existing_n = hooks.get("Notification", [])
if any('agent-notify' in h.get('command','') for g in existing_n for h in g.get('hooks', [])):
    print("  - claude: Notification hook already present")
else:
    hooks["Notification"] = existing_n + [notif_hook]
    print("  ✓ claude: Notification hook installed")

open(p, "w").write(json.dumps(cfg, indent=2))
PY
}

# ---------------------------------------------------------------------------
# Codex CLI
# ---------------------------------------------------------------------------
install_codex() {
  local cfg="$HOME/.codex/config.toml"
  [[ -f "$cfg" ]] || { echo "  - codex: no config.toml, skip"; return; }

  if [[ $UNINSTALL -eq 1 ]]; then
    # Remove any lines containing 'agent-notify' in the notify = ... block
    if grep -q "agent-notify" "$cfg"; then
      # crude: remove any line that contains agent-notify
      python3 - "$cfg" <<'PY'
import sys, re
p = sys.argv[1]
out = []
skip_next = False
for line in open(p):
    # Remove notify lines that contain agent-notify
    if re.match(r"^\s*notify\s*=", line) and 'agent-notify' in line:
        continue
    out.append(line)
open(p, 'w').write(''.join(out))
PY
      echo "  ✓ codex: removed agent-notify notify"
    else
      echo "  - codex: no agent-notify notify to remove"
    fi
    return
  fi

  if grep -q "agent-notify" "$cfg"; then
    echo "  - codex: notify already configured"
    return
  fi

  cat >> "$cfg" <<EOF

# >>> agent-notify >>>
notify = ["bash", "-c", "$NOTIFY --click 'Codex' 'Task complete'"]
# <<< agent-notify <<<
EOF
  echo "  ✓ codex: notify installed in $cfg"
}

# ---------------------------------------------------------------------------
# Hermes / generic shell
# ---------------------------------------------------------------------------
install_shell() {
  # NOTE: We do NOT install a `precmd` hook. Shell commands (ls, echo,
  # etc.) shouldn't trigger notifications — that's noise. Agent tasks
  # are the right granularity, and they're already covered by Claude Code
  # Stop / Codex notify hooks. The shell install is intentionally a
  # no-op now; we leave it for backwards compat with existing installs.
  local rc="$HOME/.zshrc"
  [[ -f "$rc" ]] || rc="$HOME/.bashrc"
  [[ -f "$rc" ]] || { echo "  - shell: no rc file, skip"; return; }

  if [[ $UNINSTALL -eq 1 ]]; then
    if grep -q "agent-notify-task-done" "$rc"; then
      python3 - "$rc" <<PY
import sys, re
p = sys.argv[1]
src = open(p).read()
src = re.sub(r"\n# >>> agent-notify-task-done >>>.*?# <<< agent-notify-task-done <<<\n",
             "\n", src, flags=re.DOTALL)
open(p, "w").write(src)
PY
      echo "  ✓ shell: removed precmd hook from $rc"
    else
      echo "  - shell: no precmd hook to remove"
    fi
    return
  fi

  echo "  - shell: precmd hook NOT installed (shell command notifications are noise)"
  echo "          uninstall existing one with: agent-notify-install-hooks --only shell --uninstall"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

echo "==> agent-notify hooks installer"
if [[ $UNINSTALL -eq 1 ]]; then
  echo "    mode: uninstall"
else
  echo "    mode: install"
fi
echo

run() {
  local name="$1"; shift
  if [[ -n "$ONLY" && "$ONLY" != "$name" ]]; then return; fi
  echo "[$name]"
  install_"$name"
  echo
}

run claude
run codex
run shell

echo "==> Done. Restart the affected agents to pick up new hooks:"
echo "    claude  → /exit then start a new session"
echo "    codex   → restart codex"
echo "    shell   → open a new terminal window"
echo
echo "Test: agent-notify --click 'Test' 'hooks installed'"