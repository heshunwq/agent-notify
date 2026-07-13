# agent-notify 权限矩阵 — 每个 OS 都得过这关

## macOS

### 第一次发通知时发生什么

macOS 10.14+ 引入了通知授权。**系统通知不再像以前那样无条件弹**——发通知的 app 必须先在 `TCC.db`（Apple 的权限数据库）里登记。

### 谁会被授权

关键：**不是 user 授权，而是发通知的 app**。agent-notify 用两种 backend：

| Backend | 谁会被授权 | 怎么授权 |
|---|---|---|
| `osascript display notification` | `osascript` 这个 binary 所在的 app = **Script Editor.app** 或 **Terminal.app**（取决于 spawn 链） | macOS 首次调用会**静默失败**或弹系统级提示去 System Settings → Notifications 打开 |
| `terminal-notifier` | `terminal-notifier` 自己的 bundle id (`com.github.alloy.terminal-notifier`) | **首次安装后必须去 System Settings → Notifications → terminal-notifier 打开 "Allow notifications"**，否则它发的通知也被系统吃掉 |

### 你已经遇到的实际表现

之前你看到的 5 条 + 1 条 "Final test" 弹窗**说明你的 macOS 已经把通知权给某个 app 了**（可能是 Otty 或 Terminal，因为它们 spawn 了我们的 Python）。如果不弹，去：

```
System Settings → Notifications
  → 找到 "Script Editor" / "Terminal" / "Otty" / "terminal-notifier"
  → 打开 "Allow notifications"
```

### 给终端用户的最简授权脚本

```bash
# Open notification settings for the apps that matter
open "x-apple.systempreferences:com.apple.preference.notifications"
```

或者在 System Settings 里直接搜索 "Notifications"。

### 检测当前权限（Python）

```python
import subprocess
r = subprocess.run(
    ["osascript", "-e",
     'tell application "System Events" to get name of every process whose name contains "Notif"'],
    capture_output=True, text=True, timeout=5,
)
print(r.stdout)
# 应该返回: NotificationCenter, UserNotificationCenter, ...
```

---

## Linux

### Wayland

大多数 Wayland 桌面（GNOME 42+, KDE Plasma 6+）有 `org.freedesktop.Notifications` D-Bus 接口，**不弹授权框**——第一次发通知就行。

### X11

`notify-send` 通过 libnotify，**也不弹授权框**——只要 `notification-daemon` 在跑就行。

### 但！有些桌面会"勿扰模式"

GNOME 的 "Do Not Disturb" 开关会静音所有通知。用户在 `~/bin` 里跑个 daemon 时没人看通知中心也是常事——所以 daemon 路径一定要带**声音**作为兜底（agent-notify 默认已经做了）。

---

## Windows

### Windows 10 / 11

从 **Windows 10 Anniversary Update (1607)** 开始，应用必须：
1. 在注册表 / manifest 里声明它支持 `ToastNotification`
2. 通过 `Windows.UI.Notifications` API 发通知
3. **第一次发通知时系统会弹一个** "Allow app to send notifications" **的 toast**

### 给 agent-notify 的影响

| Backend | 权限情况 |
|---|---|
| PowerShell BurntToast | ✅ 第一次弹系统授权框，用户点 "Yes" 就完事 |
| PowerShell WinForms NotifyIcon | ⚠️ Win32 NotifyIcon 在 Win10+ 上**经常被系统路由到 "less prominent" 模式**，可能不弹系统通知但仍显示在通知历史里 |
| `msg.exe` (fallback) | ❌ Win32 message box，需要前台 app context |

### 用户第一次跑要做的

```
Settings → System → Notifications
  → 找到 "PowerShell" / "Windows PowerShell" / "BurntToast"
  → 打开通知权限
```

---

## 跨 OS 权限统一处理 — agent-notify 的设计

agent-notify 的设计原则是 **fail loudly but non-fatally**：

1. **通知发不出来时，stderr 报错**（`agent-notify [backend]: error`），agent 可以 catch 并降级
2. **`delivered: false` 在 JSON 返回里** — agent 可以重试或换 backend
3. **不抛异常** — 通知失败不会让 agent 任务崩溃
4. **有 fallback** — macOS 走 osascript 失败时 stderr 记录但不 abort

## 用户装机清单

| OS | 必做 | 命令 |
|---|---|---|
| macOS | 装 `terminal-notifier`（已在 install.sh 里加） | `brew install terminal-notifier` |
| macOS | System Settings → Notifications → 打开 terminal-notifier / Script Editor / Terminal | 手动一次 |
| Linux | `sudo apt install libnotify-bin`（Debian/Ubuntu）或 distro 包管理器装 notify-send | distro 包 |
| Linux | 装 `paplay` + freedesktop sound theme（可选，声音兜底） | distro 包 |
| Windows | `Install-Module BurntToast -Scope CurrentUser`（可选，PowerShell 5.1+） | PowerShell |
| Windows | Settings → Notifications → 打开 PowerShell | 手动一次 |

## 已经在 agent-notify 里做的容错

- macOS 走 `osascript` 失败 → stderr 写错误但 exit 0（agent 任务不会中断）
- Linux 没装 `notify-send` → 写 stderr，agent 可读 `delivered: false`
- Windows 没装 BurntToast → 自动 fallback 到 WinForms NotifyIcon
- daemon / server 启动时权限检查 → daemon 启动日志写明用的 backend

## 验证当前机器权限状态

```bash
# macOS — 测一次，看 Notification Center 有没有反应
agent-notify --click "Permissions test" "if you see this, all permissions are good"

# 看不到？去 System Settings → Notifications → 找到
#   terminal-notifier / Script Editor / Otty / Terminal
# 都打开 Allow notifications
```