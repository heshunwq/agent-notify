# claude-notify

跨平台系统通知，让你在 Claude Code 完成 agent 任务时收到桌面提醒。

## ✨ 特性

- 🔔 **任务完成通知**：`Stop` / `SubagentStop` hook 触发桌面通知
- ❌ **错误通知**：`StopFailure`（LLM API 错误）+ `SessionEnd`（异常退出）+ `SubagentStop`（payload 含 error）→ 标题加 `[错误]`
- 🎯 **点击激活窗口**：点击通知自动切回 agent 所在的 Terminal/IDE 窗口（支持 iTerm2 / Terminal.app / IDEA / Tabby / Ghostty / Kitty / WezTerm 等）
- 🔊 **可配置声音**：可关闭
- 🪟 **可配置 dock 闪图**：macOS 上可关闭
- ⏱️ **静默期去重**：30 秒内同一 session 不重复通知
- 🌐 **跨平台**：macOS / Linux / Windows 全支持，零 npm 依赖

## 📦 安装

### 方式 1：curl 一键安装（macOS / Linux）

```bash
# 项目本地安装（团队共享）
curl -fsSL https://raw.githubusercontent.com/heshunwq/agent-notify/claude-v1/install.sh | bash

# 全局安装（个人所有项目）
curl -fsSL https://raw.githubusercontent.com/heshunwq/agent-notify/claude-v1/install.sh | bash -s -- --global
```

### 方式 2：git clone

```bash
git clone https://github.com/heshun/claude-notify.git
cd claude-notify
./install.sh
```

### 方式 3：手动下载

1. 下载 `install.sh` 和 `.claude/scripts/notify.mjs`
2. 放在同一目录
3. 运行 `bash install.sh`

### Windows

PowerShell：
```powershell
irm https://raw.githubusercontent.com/heshunwq/agent-notify/claude-v1/install.ps1 | iex
```

或 Git Bash / WSL 运行 `install.sh`。

## 🚀 安装流程

脚本会**交互式**询问：

```
── 安装范围 ──
  1) 项目本地 → .claude/
  2) 全局     → ~/.claude/

── 通知偏好 ──
  启用声音提示? (Y/n)
  让 dock 栏图标闪? (Y/n, 仅 macOS)
  静默期秒数 (0=禁用)
  Linux 通知级别 (low/normal/critical)
```

完成后写入 3 个文件：
- `scripts/notify.mjs` - 通知脚本（零依赖）
- `notify.config.json` - 用户偏好
- `settings.local.json` - 5 个 hook events 合并进去

## 🪟 点击通知激活窗口（macOS 增强）

需要 `terminal-notifier`：

```bash
brew install terminal-notifier
```

首次点击通知时 macOS 会弹窗请求"辅助功能"权限，把 `osascript`（或 `Terminal.app`）加进去即可。

| 终端 | 是否精确激活 |
|------|-------------|
| iTerm2 | ✅ 精确到 session |
| Terminal.app | ✅ 精确到 tab |
| Ghostty / Kitty / Alacritty / WezTerm / Tabby | ✅ 激活 app |
| JetBrains IDEA / PyCharm / WebStorm 等 | ✅ 激活 IDE 窗口 |
| Linux / Windows 终端 | ⚠️ 仅显示通知（无点击激活） |

## ⚙️ 配置（`.claude/notify.config.json`）

```json
{
  "sound": true,         // 声音提示
  "dockBounce": true,    // macOS dock 闪图
  "debounceSec": 30,     // 静默期
  "urgency": "normal"    // Linux: low/normal/critical
}
```

命令行参数覆盖配置：

```bash
node .claude/scripts/notify.mjs "标题" "消息" --no-sound --debounce=0
```

## 🗑 卸载

```bash
# 项目本地
rm -rf .claude/scripts/notify.mjs .claude/notify.config.json
# 然后从 .claude/settings.local.json 删除 notify 相关 hooks

# 全局
rm -rf ~/.claude/scripts/notify.mjs ~/.claude/notify.config.json
# 然后从 ~/.claude/settings.local.json 删除 notify 相关 hooks
```

## 🔧 故障排查

```bash
# 测试通知
node .claude/scripts/notify.mjs "测试" "这是一条测试"

# 查看激活脚本（点击通知时执行）
ls /tmp/claude-notify-activate-*.scpt | head -1 | xargs cat

# 验证 hook 配置
cat .claude/settings.local.json | jq '.hooks'
```

## 📂 文件结构

```
claude-notify/
├── install.sh              # macOS/Linux 安装脚本
├── install.ps1             # Windows 安装脚本
├── README.md
└── .claude/
    ├── scripts/
    │   ├── notify.mjs      # 核心通知脚本
    │   └── README.md       # 详细文档
    └── notify.config.json  # 用户偏好
```

## 📜 许可证

MIT