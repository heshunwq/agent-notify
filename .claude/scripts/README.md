# Agent 通知系统

跨平台系统通知脚本，兼容 Claude Code 内部 agent 和外部 AI 工具（Cursor、Copilot、Aider 等）。

## 工作原理

- **脚本位置**：[`.claude/scripts/notify.mjs`](./notify.mjs)
- **触发方式**：通过 Claude Code 的 `Stop` / `SubagentStop` hook + 其他 agent 主动调用
- **跨平台支持**：macOS / Linux / Windows

## Claude Code 自动集成

5 个 hook 已通过 `.claude/settings.local.json` 配置自动触发通知：

| Hook | 触发场景 | 通知标题示例 |
|------|----------|--------------|
| `SessionStart` | Claude Code 启动 | （仅记录映射，不发通知） |
| `Stop` | 主 agent 正常完成 | `Claude Code · 任务完成` |
| `StopFailure` | LLM API 错误（429/500/401 等） | `[错误] Claude Code · API 错误` |
| `SubagentStop` | Subagent 完成（含失败） | `Claude Code · Subagent 完成` 或 `[错误] ...` |
| `SessionEnd` | Session 退出 | `Claude Code · Session 结束` 或 `[错误] ...`（异常原因时） |

### 错误通知规则

- **StopFailure**：默认加 `[错误]` 前缀，包含错误类型（如 `rate_limit_error`）和消息
- **SubagentStop**：仅当 payload 含 `error` 字段或 `stop_reason === 'error'` 时加 `[错误]`
- **SessionEnd**：根据 `reason` 字段判断（`exit`/`clear`/`logout`/`resume` 为正常，其他为异常）

## 其他 AI Agent 调用方式

### Aider
在 `~/.aider.conf.yml` 或项目 `.aider.conf.yml` 中：
```yaml
notifications-command: node /path/to/.claude/scripts/notify.mjs "Aider" "任务完成"
```

### Cursor
Cursor 自带通知。如需自定义，通过 Command Palette → "Install 'Shell Command'" 安装后：
```bash
# 在 Cursor 外部脚本中调用
node /path/to/.claude/scripts/notify.mjs "Cursor" "AI 任务完成"
```

### GitHub Copilot CLI
```bash
copilot --help  # 不支持内置通知
# 通过包装脚本：
copilot "$@" && node /path/to/.claude/scripts/notify.mjs "Copilot CLI" "完成"
```

### 自定义脚本 / 后端服务
```bash
# 直接调用
node /path/to/.claude/scripts/notify.mjs "My Agent" "分析完成" --click=/Users/me/project

# 禁用声音
node /path/to/.claude/scripts/notify.mjs "My Agent" "完成" --no-sound

# 自定义去重（同一 key 在 60s 内只通知一次）
node /path/to/.claude/scripts/notify.mjs "My Agent" "完成" --debounce=60 --key=build-123
```

### CI/CD (GitHub Actions / GitLab CI)
```yaml
- name: Notify completion
  if: always()
  run: node .claude/scripts/notify.mjs "CI" "Build ${{ github.run_id }} done"
```

## 命令行参数

| 参数 | 说明 | 默认 |
|------|------|------|
| `<title>` | 通知标题（位置参数 1） | `Agent` |
| `<message>` | 通知消息（位置参数 2） | `任务完成` |
| `--no-sound` / `--sound` | 禁用/启用声音 | 启用 |
| `--debounce=<sec>` | 静默期秒数（0 禁用） | `30` |
| `--click=<path>` | macOS 点击跳转（需 terminal-notifier） | 无 |
| `--urgency=<low\|normal\|critical>` | Linux 通知级别 | `normal` |
| `--key=<key>` | 自定义去重 key | `<title>\|<message>` |

## 平台说明

### macOS
- 系统通知：`osascript -e 'display notification ...'`
- 声音：`afplay /System/Library/Sounds/Glass.aiff`
- **点击跳转**：需先 `brew install terminal-notifier`

### Linux
- 系统通知：`notify-send`（libnotify，大多数桌面自带）
- 声音：`paplay` / `aplay` / 终端响铃（按可用性回退）

### Windows
- 系统通知：PowerShell + WinForms NotifyIcon
- 声音：`[console]::beep()`

## 高级功能

### 倒计时静默期
同一去重 key 在静默期内重复触发会被丢弃，避免短时间内多次通知。状态文件：`~/.cache/claude-notify/last-fire.json`。

Claude Code hook 中，Stop 与 SubagentStop 默认按 session_id 去重（30s 静默）。

### 跨平台一致性
- macOS 用 `-group` 参数让相同 key 替换旧通知而非叠加
- Linux 用 `-h string:x-dunst-stack-tag` 实现类似效果

### 用户偏好配置（`.claude/notify.config.json`）

把偏好放到独立配置文件（**不能用 settings.local.json，schema 不接受自定义字段**）：

```json
{
  "sound": true,         // 是否播放提示音
  "dockBounce": true,    // macOS: 是否让 Terminal/IDE 的 dock 图标闪
  "debounceSec": 30,     // 静默期秒数
  "urgency": "normal"    // Linux 通知级别: low / normal / critical
}
```

- 路径优先级：`.claude/notify.config.json` > `.claude/notify.config.local.json`
- 命令行参数（`--no-sound`、`--debounce=60`）会覆盖配置文件
- 未设置的字段使用默认值

**`sound=false` 适用场景**：深夜编程、会议室演示、长时间挂机
**`dockBounce=false` 适用场景**：双屏工作（不希望主屏 dock 反复闪）、专注模式

### 配置示例

**极简模式（仅通知 + 跳转）**：
```json
{ "sound": false, "dockBounce": false, "debounceSec": 60 }
```

**会议模式（安静 + 关键通知）**：
```json
{ "sound": false, "dockBounce": false, "debounceSec": 0, "urgency": "critical" }
```

**激进模式（每次都提醒）**：
```json
{ "sound": true, "dockBounce": true, "debounceSec": 0 }
```

## 故障排查

```bash
# 1. 测试脚本本身
node /path/to/.claude/scripts/notify.mjs "测试" "这是一条测试通知"

# 2. 检查 hook 是否触发
cat .claude/settings.local.json | jq '.hooks'

# 3. 调试 hook 输入
echo '{"hook_event_name":"Stop","session_id":"test-123"}' | node /path/to/.claude/scripts/notify.mjs

# 4. macOS 安装 terminal-notifier（启用点击跳转）
brew install terminal-notifier

# 5. Linux 安装 notify-send
sudo apt install libnotify-bin   # Debian/Ubuntu
sudo dnf install libnotify        # Fedora
```