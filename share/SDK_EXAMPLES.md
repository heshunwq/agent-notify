# agent-notify SDK examples
# Tested agent integrations — copy the section for your stack.

agent-notify offers three transport layers, all using the same JSON wire
format:

  {
    "title":        "Build done",            # required
    "body":         "12/12 tests passed",    # required
    "agent_id":     "claude-code",           # optional, prefix to title
    "sound":        "Submarine",             # optional, macOS only
    "silent":       false,                   # optional, suppress sound
    "bounce_dock":  false,                   # optional, macOS dock bounce
    "timeout_ms":   5000,                    # optional
    "click_action": true | "open -a iTerm"    # optional, click handler
  }

`click_action` controls what happens when the user clicks the notification:
  - `false` (default) — no click action; notification is informational
  - `true`  — auto-detect host terminal/IDE (Otty/iTerm/Terminal/VSCode/Cursor/etc.)
              and bring that window to the front
  - `"your command"` — exact shell command to run on click

`bounce_dock` (macOS only):
  - `false` (default) — no bounce
  - `true`             — try to bounce the host app's dock icon
  - Note: many modern terminals (Otty, Electron apps) don't implement
    Apple's bouncing property. agent-notify skips silently and writes a
    hint to stderr. Not an error.

`silent`:
  - `null`/absent — read from user config (~/.agent-notify/config.json)
  - `true`         — never play sound for this notification
  - `false`        — play sound even if config says muted

  Note: click actions require `terminal-notifier` on macOS
  (install via `brew install terminal-notifier`). Without it, the
  notification still fires but clicking it does nothing.

================================================================================
LAYER 1 — CLI subprocess (works from any language with subprocess)
================================================================================

# Bash (no daemon required)
agent-notify "Build done" "12/12 tests passed"
agent-notify --agent-id claude-code "Done" "12/12 tests passed"
agent-notify --click "Done" "12/12 tests passed"           # clickable
echo "summary line" | agent-notify "Build done"

# POSIX sh / dash
notify_done="agent-notify"
"$notify_done" "Shell task" "ok"

--------------------------------------------------------------------------------
Python
--------------------------------------------------------------------------------
import subprocess, json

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


================================================================================
LAYER 2 — FIFO daemon (file IPC, no subprocess overhead)
================================================================================

Any process that can write to /tmp/agent-notify.sock works:

# FIFO (low-latency, no spawn)
echo '{"title":"Done","body":"12/12 tests","agent_id":"my-agent",
       "click_action":true}' > /tmp/agent-notify.sock

# Python
with open("/tmp/agent-notify.sock", "w") as f:
    f.write(json.dumps({"title":"Done","body":"all green",
                        "agent_id":"pytest"}) + "\n")

# Node.js
fs.writeFileSync("/tmp/agent-notify.sock",
  JSON.stringify({title:"Done", body:"all green", agent_id:"jest"}) + "\n");

# Rust
use std::fs;
let payload = format!(
    r#"{{"title":"{}","body":"{}","agent_id":"cargo"}}"#,
    "Build done", "ok"
);
fs::write("/tmp/agent-notify.sock", payload).ok();


================================================================================
LAYER 3 — HTTP webhook (remote agents, browser, CI runners)
================================================================================

# Start the server (one time):
agent-notify-server --port 8765

# curl (the lingua franca — works from literally any agent)
curl -X POST http://127.0.0.1:8765/notify \
  -H "Content-Type: application/json" \
  -d '{"title":"Build","body":"ok","agent_id":"github-actions",
       "click_action":true}'

# Python
import urllib.request
req = urllib.request.Request(
    "http://127.0.0.1:8765/notify",
    data=json.dumps({"title":"Build","body":"ok",
                     "agent_id":"my-agent"}).encode(),
    headers={"Content-Type": "application/json"},
)
urllib.request.urlopen(req).read()

# Node.js
await fetch("http://127.0.0.1:8765/notify", {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ title: "Build", body: "ok",
                         agent_id: "my-agent" }),
});

# Browser (CORS preflight is handled by the server)
await fetch("http://localhost:8765/notify", {
  method: "POST", mode: "cors",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ title: "Action done",
                         body: "result", agent_id: "claude.ai" }),
});


================================================================================
Picking the right layer
================================================================================

  Can call subprocess / fork?     → Layer 1 (CLI). Simplest. No daemon needed.
  Can write a file?               → Layer 2 (FIFO). Lower latency, no spawn.
  Can make HTTP requests?         → Layer 3 (HTTP). Cross-machine, browser.
  Can't do any of those?          → You're not an agent, you're a teapot.

Subprocess / FIFO / HTTP all share the exact same JSON payload, so the
agent's "I am done" code doesn't change when you switch transports.