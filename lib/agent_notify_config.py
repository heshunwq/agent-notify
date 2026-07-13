"""
agent_notify_config.py — User preferences (sound, dock bounce, defaults).

Config file: ~/.agent-notify/config.json (overridable with $AGENT_NOTIFY_HOME).
Loaded once per process; mutated via `set_pref(key, value)` and `save()`.

Schema (all keys optional):
  {
    "sound_enabled": true,           # play system sound with notification
    "bounce_dock": false,            # macOS only: bounce target app's dock icon
    "bounce_critical": false,        # critical bounce (continues until clicked)
    "default_sound": "Submarine",    # macOS sound name
    "default_timeout_ms": 5000,
    "auto_click_action": false,      # default click_action when not specified
    "default_agent_id": null,        # auto-prefix title with this agent id
    "per_agent": {                   # per-agent overrides (matched by agent_id)
      "claude-code": {"sound_enabled": true, "bounce_dock": true},
      "codex":       {"sound_enabled": false}
    }
  }
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from typing import Any


_CONFIG_DIR = Path(os.environ.get("AGENT_NOTIFY_HOME")
                   or Path.home() / ".agent-notify")
_CONFIG_FILE = _CONFIG_DIR / "config.json"

DEFAULTS: dict[str, Any] = {
    "sound_enabled": True,
    "bounce_dock": False,
    "bounce_critical": False,
    "default_sound": "Submarine",
    "default_timeout_ms": 5000,
    "auto_click_action": False,
    "default_agent_id": None,
    "per_agent": {},
}


def _deep_merge(base: dict, override: dict) -> dict:
    """Merge override into base recursively (override wins)."""
    out = dict(base)
    for k, v in (override or {}).items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _deep_merge(out[k], v)
        else:
            out[k] = v
    return out


# Module-level cache: (mtime, merged_config). Invalidated by save() and by
# detecting that the file changed on disk since we last read it.
_CACHE: dict | None = None
_CACHE_MTIME: float | None = None


def load(force: bool = False) -> dict:
    """Load config from disk, falling back to DEFAULTS for missing keys.

    Caches the merged result keyed on file mtime so back-to-back get_pref()
    calls don't re-read the disk. save() invalidates the cache.
    """
    global _CACHE, _CACHE_MTIME

    if not _CONFIG_FILE.exists():
        _CACHE = dict(DEFAULTS)
        _CACHE_MTIME = None
        return _CACHE

    try:
        mtime = _CONFIG_FILE.stat().st_mtime
    except OSError:
        mtime = None

    if not force and _CACHE is not None and mtime == _CACHE_MTIME:
        return _CACHE

    try:
        on_disk = json.loads(_CONFIG_FILE.read_text(encoding="utf-8"))
        _CACHE = _deep_merge(DEFAULTS, on_disk)
        _CACHE_MTIME = mtime
    except json.JSONDecodeError as e:
        sys.stderr.write(
            f"agent-notify: {config_path()}: invalid JSON ({e}); "
            f"using defaults\n"
        )
        _CACHE = dict(DEFAULTS)
        _CACHE_MTIME = None
    except OSError as e:
        sys.stderr.write(f"agent-notify: {config_path()}: {e}\n")
        _CACHE = dict(DEFAULTS)
        _CACHE_MTIME = None
    return _CACHE


def save(cfg: dict) -> None:
    global _CACHE, _CACHE_MTIME
    _CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    _CONFIG_FILE.write_text(json.dumps(cfg, indent=2, ensure_ascii=False),
                            encoding="utf-8")
    # Invalidate cache — next load() will re-read from disk.
    _CACHE = None
    _CACHE_MTIME = None


def get_pref(key: str, *, agent_id: str | None = None) -> Any:
    """Look up a preference, with optional per-agent override."""
    cfg = load()
    if agent_id:
        per = cfg.get("per_agent", {}).get(agent_id, {})
        if key in per:
            return per[key]
    return cfg.get(key, DEFAULTS.get(key))


def set_pref(key: str, value: Any, *, agent_id: str | None = None) -> None:
    """Update a preference and persist."""
    cfg = load()
    if agent_id:
        per = cfg.setdefault("per_agent", {})
        per.setdefault(agent_id, {})[key] = value
    else:
        cfg[key] = value
    save(cfg)


def config_path() -> Path:
    return _CONFIG_FILE


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def _main() -> int:
    import argparse, sys
    p = argparse.ArgumentParser(
        prog="agent-notify-config",
        description="View/set agent-notify user preferences.",
    )
    p.add_argument("action", choices=["get", "set", "list", "path"],
                   help="What to do")
    p.add_argument("key", nargs="?",
                   help="Preference key (e.g. sound_enabled, bounce_dock)")
    p.add_argument("value", nargs="?",
                   help="For 'set': new value (true/false/number/string)")
    p.add_argument("--agent-id", default=None,
                   help="Set per-agent preference instead of global")
    p.add_argument("--unset", action="store_true",
                   help="Remove the preference (revert to default)")
    args = p.parse_args()

    if args.action == "path":
        print(_CONFIG_FILE)
        return 0

    if args.action == "list":
        cfg = load()
        print(json.dumps(cfg, indent=2, ensure_ascii=False))
        return 0

    if args.action == "get":
        if not args.key:
            print("ERROR: get requires a key", file=sys.stderr)
            return 2
        print(get_pref(args.key, agent_id=args.agent_id))
        return 0

    if args.action == "set":
        if not args.key or args.value is None:
            print("ERROR: set requires KEY and VALUE", file=sys.stderr)
            return 2
        # parse value type
        v: Any = args.value
        if v.lower() in ("true", "yes", "1"):
            v = True
        elif v.lower() in ("false", "no", "0"):
            v = False
        else:
            try:
                v = int(v)
            except ValueError:
                try:
                    v = float(v)
                except ValueError:
                    pass  # leave as string
        if args.unset:
            cfg = load()
            if args.agent_id and args.key in cfg.get("per_agent", {}).get(args.agent_id, {}):
                del cfg["per_agent"][args.agent_id][args.key]
                save(cfg)
            elif not args.agent_id and args.key in cfg:
                del cfg[args.key]
                save(cfg)
            print(f"unset {args.key}")
        else:
            set_pref(args.key, v, agent_id=args.agent_id)
            print(f"set {args.key} = {v!r}"
                  + (f" for agent_id={args.agent_id}" if args.agent_id else ""))
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(_main())