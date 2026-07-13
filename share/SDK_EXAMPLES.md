# agent-notify SDK examples
# Tested agent integrations — copy the section for your stack.

agent-notify is a CLI you call from any language that can spawn a subprocess.
The wire format is the argv itself: `agent-notify TITLE BODY [flags]`.

Optional flags:
  --agent-id NAME      prefix the title with the agent name (e.g. "claude-code · Done")
  -s NAME / -q         macOS sound / suppress sound
  --click              auto-detect host terminal/IDE and bring it to front on click
  --execute CMD        exact shell command to run on click (overrides --click)
  --bounce / --no-bounce   macOS dock-icon bounce (best-effort)
  --timeout MS         notification lifetime in ms (default 5000)
  --json               output `{delivered, backend, error}` instead of human text

`--click` and `--execute` require `terminal-notifier` on macOS
(install via `brew install terminal-notifier`). Without it, the notification
still fires but clicking it does nothing.

================================================================================
Bash
================================================================================

agent-notify "Build done" "12/12 tests passed"
agent-notify --agent-id claude-code "Done" "12/12 tests passed"
agent-notify --click "Done" "12/12 tests passed"           # clickable
echo "summary line" | agent-notify "Build done"

# POSIX sh / dash
notify_done="agent-notify"
"$notify_done" "Shell task" "ok"

# Structured error reporting
result=$(agent-notify --json "Build" "ok" 2>&1)
echo "$result" | python3 -c "import json,sys; r=json.load(sys.stdin); print(r['delivered'])"

--------------------------------------------------------------------------------
Python
--------------------------------------------------------------------------------

import subprocess

def notify(title, body, *, agent_id=None, silent=False, timeout_ms=5000,
           click=False):
    cmd = ["agent-notify", title, body]
    if silent:
        cmd.insert(1, "-q")
    if agent_id:
        cmd += ["--agent-id", agent_id, "--timeout", str(timeout_ms)]
    if click:
        cmd.append("--click")
    subprocess.run(cmd, check=False)

notify("Tests", "12/12 passed", agent_id="my-agent", click=True)

# With structured error reporting:
import json
result = subprocess.run(
    ["agent-notify", "--json", "Build", "ok"],
    capture_output=True, text=True,
)
data = json.loads(result.stdout)
if not data["delivered"]:
    print("notification did not deliver:", data)

--------------------------------------------------------------------------------
Node.js
--------------------------------------------------------------------------------

import { spawn } from "node:child_process";

function notify(title, body, opts = {}) {
  const args = ["agent-notify", title, body];
  if (opts.silent) args.splice(1, 0, "-q");
  if (opts.agentId) args.push("--agent-id", opts.agentId);
  spawn(args, { stdio: "ignore", detached: true }).unref();
}

notify("Tests", "12/12 passed", { agentId: "my-node-agent" });

--------------------------------------------------------------------------------
Rust
--------------------------------------------------------------------------------

use std::process::Command;

pub fn notify(title: &str, body: &str) {
    Command::new("agent-notify")
        .arg(title).arg(body)
        .spawn().ok();
}

fn main() {
    notify("Build", "cargo build succeeded");
}

--------------------------------------------------------------------------------
Go
--------------------------------------------------------------------------------

package main

import "os/exec"

func Notify(title, body string) {
    _ = exec.Command("agent-notify", title, body).Start()
}

func main() { Notify("Build", "go build ok") }

--------------------------------------------------------------------------------
Ruby
--------------------------------------------------------------------------------

def notify(title, body)
  system("agent-notify", title, body)
end

notify "Tests", "rspec passed"