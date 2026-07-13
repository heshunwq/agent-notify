#!/usr/bin/env bash
# POSIX sh wrapper for agents that prefer subprocess.run(["sh", "agent-notify"])
exec python3 "$(dirname "$(readlink -f "$0" 2>/dev/null || echo "$0")")/agent-notify" "$@"