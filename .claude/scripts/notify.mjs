#!/usr/bin/env node
// .claude/scripts/notify.mjs
// 跨平台系统通知脚本 - 供 Claude Code hooks 和其他 AI agent 调用
//
// 用法 1 (其他 agent)：
//   node .claude/scripts/notify.mjs "标题" "消息" [--no-sound] [--debounce=30] [--click=/path]
//
// 用法 2 (Claude Code hook)：
//   从 stdin 接收 JSON，自动识别 SessionStart / Stop / SubagentStop 事件
//
// 工作流：
//   1. SessionStart 写入 session_id → 终端类型映射
//   2. Stop/SubagentStop 读取映射 + 触发通知（点击时跳回 agent 所在窗口）
//   3. 跨平台系统通知（macOS / Linux / Windows）
//
// 特性：
//   - macOS / Linux / Windows 跨平台系统通知
//   - 倒计时静默期（默认 30s 内同 key 不重复通知）
//   - macOS 点击通知自动激活 agent 所在的 Terminal/iTerm2 窗口 + tab
//   - 任务完成播放提示音
//   - 零外部依赖（仅用 Node 内置 API）

import { execFile, exec } from 'node:child_process';
import { promisify } from 'node:util';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { homedir, platform } from 'node:os';

const execFileAsync = promisify(execFile);
const execAsync = promisify(exec);

// ===== 路径常量 =====
const CACHE_DIR = join(homedir(), '.cache', 'claude-notify');
const SESSIONS_DIR = join(CACHE_DIR, 'sessions');
const LAST_FIRE_FILE = join(CACHE_DIR, 'last-fire.json');

// ===== 默认值 =====
const DEFAULTS = {
  title: 'Agent',
  message: '任务完成',
  sound: true,         // 是否播放提示音
  dockBounce: true,    // macOS: 是否让发送方 app 的 dock 图标闪
  debounceSec: 30,     // 静默期秒数
  debounceKey: null,
  clickPath: null,
  urgency: 'normal',
};

// ===== 工具函数 =====

// 返回 paths 数组中第一个存在的路径（用于找 binary / 配置文件）
function firstExisting(paths) {
  return paths.find((p) => existsSync(p));
}

// 安全读取 JSON，失败返回 fallback
function readJsonSafe(path, fallback = null) {
  if (!existsSync(path)) return fallback;
  try { return JSON.parse(readFileSync(path, 'utf8')); }
  catch { return fallback; }
}

// ===== 配置加载（从 notify.config.json） =====

function loadNotifyConfig() {
  const projectDir = process.env.CLAUDE_PROJECT_DIR || process.cwd();
  return readJsonSafe(join(projectDir, '.claude', 'notify.config.json'))
      ?? readJsonSafe(join(projectDir, '.claude', 'notify.config.local.json'))
      ?? {};
}

function mergeConfig(DEFAULTS, config) {
  const merged = { ...DEFAULTS };
  // 只合并已知字段，避免 settings 注入未知字段
  if (typeof config.sound === 'boolean') merged.sound = config.sound;
  if (typeof config.dockBounce === 'boolean') merged.dockBounce = config.dockBounce;
  if (typeof config.debounceSec === 'number') merged.debounceSec = config.debounceSec;
  if (typeof config.urgency === 'string') merged.urgency = config.urgency;
  return merged;
}

// ===== Session 映射 =====

// SessionStart 时记录当前 terminal 类型（不获取 tty/ps，避免阻塞 hook hot path）
async function recordSession(payload) {
  const sessionId = payload.session_id;
  if (!sessionId) return;

  const info = {
    session_id: sessionId,
    term_type: process.env.TERM_PROGRAM || 'unknown',
    term_session_id: process.env.ITERM_SESSION_ID || null,
    claude_pid: process.ppid,
    cwd: payload.cwd || process.cwd(),
    started_at: Date.now(),
  };

  mkdirSync(SESSIONS_DIR, { recursive: true });
  writeFileSync(
    join(SESSIONS_DIR, `${sessionId}.json`),
    JSON.stringify(info, null, 2),
  );
}

// 读取：Stop 时拿 session → terminal 映射
function readSession(sessionId) {
  return readJsonSafe(join(SESSIONS_DIR, `${sessionId}.json`));
}

// ===== AppleScript 激活（macOS） =====

// 终端类型 → (bundle ID, app 名) 映射
const TERM_APP_MAP = {
  'iTerm.app':              { bundle: 'com.googlecode.iterm2',     app: 'iTerm2' },
  'Apple_Terminal':         { bundle: 'com.apple.Terminal',        app: 'Terminal' },
  'ghostty':                { bundle: 'com.mitchellh.ghostty',     app: 'Ghostty' },
  'kitty':                  { bundle: 'net.kovidgoyal.kitty',      app: 'kitty' },
  'Alacritty':              { bundle: 'org.alacritty.Alacritty',   app: 'Alacritty' },
  'WezTerm':                { bundle: 'com.github.wez.wezterm',    app: 'WezTerm' },
  'Tabby':                  { bundle: 'org.tabby.terminal',        app: 'Tabby' },
  'Hyper':                  { bundle: 'co.zeit.hyper',             app: 'Hyper' },
  'IntelliJ IDEA':          { bundle: 'com.jetbrains.intellij',   app: 'IntelliJ IDEA' },
  'IntelliJ IDEA Ultimate': { bundle: 'com.jetbrains.intellij',   app: 'IntelliJ IDEA' },
  'PyCharm':                { bundle: 'com.jetbrains.pycharm',    app: 'PyCharm' },
  'WebStorm':               { bundle: 'com.jetbrains.WebStorm',   app: 'WebStorm' },
  'GoLand':                 { bundle: 'com.jetbrains.goland',     app: 'GoLand' },
  'CLion':                  { bundle: 'com.jetbrains.CLion',      app: 'CLion' },
  'RubyMine':               { bundle: 'com.jetbrains.RubyMine',   app: 'RubyMine' },
  'PhpStorm':               { bundle: 'com.jetbrains.PhpStorm',   app: 'PhpStorm' },
  'DataGrip':               { bundle: 'com.jetbrains.datagrip',   app: 'DataGrip' },
  'Rider':                  { bundle: 'com.jetbrains.rider',      app: 'Rider' },
};

// 返回 AppleScript 字符串，调用方通过 `osascript -e` 执行（无临时文件、无清理 timer）
function buildActivateAppleScript(sessionInfo) {
  const entry = sessionInfo && TERM_APP_MAP[sessionInfo.term_type];
  if (!entry) return null;
  const { app } = entry;
  // 双保险：先 activate，再用 System Events 强制前台
  return `tell application "${app}" to activate
delay 0.1
tell application "System Events"
  set frontmost of process "${app}" to true
end tell`;
}

// ===== 输入解析 =====

async function parseInput() {
  const opts = { ...DEFAULTS };
  let sessionInfo = null;

  // 1) stdin - Claude Code hook 调用
  if (!process.stdin.isTTY) {
    try {
      const chunks = [];
      for await (const chunk of process.stdin) chunks.push(chunk);
      const stdinRaw = Buffer.concat(chunks).toString('utf8').trim();
      if (stdinRaw) {
        const payload = JSON.parse(stdinRaw);
        const event = payload.hook_event_name;

        // SessionStart：只记录映射，不发通知
        if (event === 'SessionStart') {
          await recordSession(payload);
          process.exit(0);
        }

        // 其他事件：读取映射 + 解析标题消息
        sessionInfo = readSession(payload.session_id);
        opts.clickPath = sessionInfo?.cwd || process.cwd();

        // 检查是否是错误事件（标题加 [错误] 前缀）
        // StopFailure 默认是错误；SubagentStop 仅在 payload 含 error 时
        // SessionEnd 根据 reason 判断（在下方单独处理）
        const isError = event === 'StopFailure'
          || (event === 'SubagentStop' && (payload.error || payload.stop_reason === 'error'));
        const errorPrefix = isError ? '[错误] ' : '';

        if (event === 'Stop') {
          opts.title = `${errorPrefix}Claude Code · 任务完成`;
          opts.message = formatAssistantMessage(payload.last_assistant_message) || '主 agent 已停止';
          opts.debounceKey = payload.session_id ? `Stop:${payload.session_id}` : null;
        } else if (event === 'StopFailure') {
          const errInfo = payload.error || {};
          const errType = errInfo.type || 'API_ERROR';
          const errMsg = errInfo.message || errInfo.error?.message || '未知错误';
          opts.title = `${errorPrefix}Claude Code · API 错误`;
          opts.message = `[${errType}] ${errMsg}`.slice(0, 200);
          opts.debounceKey = payload.session_id ? `StopFailure:${payload.session_id}` : null;
        } else if (event === 'SubagentStop') {
          opts.title = `${errorPrefix}Claude Code · Subagent 完成`;
          opts.message = formatAssistantMessage(payload.last_assistant_message) || '子 agent 已完成';
          opts.debounceKey = payload.session_id
            ? `SubagentStop:${payload.session_id}`
            : null;
        } else if (event === 'SessionEnd') {
          const reason = payload.reason || 'unknown';
          const isAbnormal = !['exit', 'clear', 'logout', 'resume'].includes(reason);
          const finalPrefix = isAbnormal ? '[错误] ' : '';
          opts.title = `${finalPrefix}Claude Code · Session 结束`;
          opts.message = `退出原因: ${reason}` + (payload.last_assistant_message
            ? ` | ${payload.last_assistant_message.slice(0, 100).replace(/\n+/g, ' ')}`
            : '');
          opts.debounceKey = payload.session_id ? `SessionEnd:${payload.session_id}` : null;
        } else if (event === 'Notification') {
          opts.title = payload.title || 'Claude Code';
          opts.message = payload.message || '';
          opts.debounceKey = `Notification:${payload.session_id || 'global'}`;
        } else {
          // 未知 hook 事件，仍然发通知便于调试
          opts.title = `${errorPrefix}Claude Code · ${event || 'event'}`;
          opts.message = 'Claude Code 触发了事件';
          opts.debounceKey = null;
        }
      }
    } catch {
      // stdin JSON 解析失败也不致命，按命令行处理
    }
  }

  // 2) argv - 其他 agent 调用（命令行参数覆盖）
  const args = process.argv.slice(2);
  let positionalIdx = 0;
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (a === '--no-sound') opts.sound = false;
    else if (a === '--sound') opts.sound = true;
    else if (a.startsWith('--debounce=')) opts.debounceSec = parseInt(a.slice(11), 10);
    else if (a.startsWith('--click=')) opts.clickPath = a.slice(8);
    else if (a.startsWith('--urgency=')) opts.urgency = a.slice(10);
    else if (a.startsWith('--key=')) opts.debounceKey = a.slice(6);
    else if (a === '--help' || a === '-h') {
      printHelp();
      process.exit(0);
    } else if (positionalIdx === 0) {
      opts.title = a;
      positionalIdx++;
    } else if (positionalIdx === 1) {
      opts.message = a;
      positionalIdx++;
    }
  }

  return { opts, sessionInfo };
}

// 统一格式化 last_assistant_message：截断 + 折叠换行
function formatAssistantMessage(msg, maxLen = 200) {
  if (!msg) return null;
  return msg.slice(0, maxLen).replace(/\n+/g, ' ');
}

function printHelp() {
  console.log(`跨平台系统通知脚本

用法:
  node notify.mjs [title] [message] [options]

选项:
  --no-sound               禁用声音提示
  --sound                  启用声音提示（默认）
  --debounce=<sec>         静默期秒数（默认 30）
  --click=<path>           macOS 点击通知跳转路径（需 terminal-notifier）
  --urgency=<level>        Linux 通知级别: low / normal / critical
  --key=<key>              自定义去重 key
  -h, --help               显示帮助

Claude Code Hook 模式:
  从 stdin 读取 JSON，自动识别 SessionStart / Stop / SubagentStop / Notification 事件
  SessionStart 记录 session → terminal 类型映射，Stop 时点击通知激活 agent 所在的 app 到前台`);
}

// ===== 倒计时静默期 =====

function shouldDebounce(opts) {
  if (!opts.debounceSec || opts.debounceSec <= 0) return false;

  const key = opts.debounceKey || `${opts.title}|${opts.message}`;
  const now = Date.now();

  const store = readJsonSafe(LAST_FIRE_FILE, {});

  const entry = store[key];
  if (entry && (now - entry.t) / 1000 < opts.debounceSec) {
    return true;
  }

  store[key] = { t: now };
  try {
    mkdirSync(CACHE_DIR, { recursive: true });
    writeFileSync(LAST_FIRE_FILE, JSON.stringify(store));
  } catch {
    // 缓存写入失败不影响通知
  }
  return false;
}

// ===== 平台通知 =====

// fallback：所有平台原生通知失败时统一降级到 stderr
function notifyFallback(opts) {
  console.error(`\n🔔 ${opts.title}: ${opts.message}\n`);
}

const TERMINAL_NOTIFIER_PATHS = [
  '/opt/homebrew/bin/terminal-notifier',
  '/usr/local/bin/terminal-notifier',
  '/usr/bin/terminal-notifier',
];

async function notifyMac(opts, sessionInfo) {
  // 优先用 terminal-notifier（支持点击执行命令）
  const tn = firstExisting(TERMINAL_NOTIFIER_PATHS);

  if (tn) {
    const args = [
      '-title', opts.title,
      '-message', opts.message,
      '-group', opts.debounceKey || 'claude-notify',
    ];
    // -sender 让通知中心认作该 app 发出 → 点击时系统自动激活该 app 到前台 + dock 图标闪
    // dockBounce=false 时跳过 -sender，使用纯 osascript（无 dock 闪烁）
    if (opts.dockBounce !== false && sessionInfo) {
      const entry = TERM_APP_MAP[sessionInfo.term_type];
      if (entry) args.push('-sender', entry.bundle);
    }
    // 激活 app 到前台的 AppleScript（按需生成，仅 terminal-notifier 路径需要）
    const appleScript = buildActivateAppleScript(sessionInfo);
    if (appleScript) args.push('-execute', appleScript);

    try {
      await execFileAsync(tn, args);
      return;
    } catch {
      // 失败降级到 osascript
    }
  }

  // 降级方案：osascript（无点击跳转，但 terminal-notifier 不存在时这是唯一路径）
  const safeTitle = opts.title.replace(/"/g, '\\"');
  const safeMessage = opts.message.replace(/"/g, '\\"');
  const script = `display notification "${safeMessage}" with title "${safeTitle}" sound name "Glass"`;
  try {
    await execAsync(`osascript -e '${script}'`);
  } catch {
    notifyFallback(opts);
  }
}

async function notifyLinux(opts) {
  try {
    await execFileAsync('notify-send', [
      '-u', opts.urgency,
      '-a', opts.title,
      '-h', `string:x-dunst-stack-tag:${opts.debounceKey || 'claude-notify'}`,
      opts.message,
    ]);
  } catch {
    notifyFallback(opts);
  }
}

async function notifyWindows(opts) {
  const safeTitle = opts.title.replace(/'/g, "''");
  const safeMessage = opts.message.replace(/'/g, "''");
  const ps = `
    Add-Type -AssemblyName System.Windows.Forms;
    Add-Type -AssemblyName System.Drawing;
    $n = New-Object System.Windows.Forms.NotifyIcon;
    $n.Icon = [System.Drawing.SystemIcons]::Information;
    $n.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info;
    $n.BalloonTipTitle = '${safeTitle}';
    $n.BalloonTipText = '${safeMessage}';
    $n.Visible = $true;
    $n.ShowBalloonTip(5000);
    Start-Sleep -Milliseconds 5000;
    $n.Dispose();
  `.replace(/\s+/g, ' ').trim();

  try {
    await execAsync(`powershell -NoProfile -Command "${ps}"`);
  } catch {
    notifyFallback(opts);
  }
}

// ===== 声音提示 =====

const LINUX_SOUND_PATHS = [
  '/usr/share/sounds/freedesktop/stereo/complete.oga',
  '/usr/share/sounds/gnome/default/alerts/glass.ogg',
];
const LINUX_SOUND_PLAYERS = ['paplay', 'aplay'];

async function playSound() {
  const p = platform();
  try {
    if (p === 'darwin') {
      await execFileAsync('afplay', ['/System/Library/Sounds/Glass.aiff']);
    } else if (p === 'linux') {
      const soundFile = firstExisting(LINUX_SOUND_PATHS);
      if (soundFile) {
        for (const player of LINUX_SOUND_PLAYERS) {
          try {
            await execFileAsync(player, [soundFile]);
            return;
          } catch { /* 试下一个 player */ }
        }
      }
      process.stdout.write('\x07');
    } else if (p === 'win32') {
      await execAsync('powershell -NoProfile -Command "[console]::beep(880,300)"');
    }
  } catch {
    // 声音失败不致命
  }
}

// ===== Main =====

async function main() {
  const { opts: parsedOpts, sessionInfo } = await parseInput();

  // debounce 检查基于 stdin/argv 设置的初始 opts（无需加载 config 文件）
  if (shouldDebounce(parsedOpts)) {
    process.exit(0);
  }

  // 配置覆盖 DEFAULTS（仅在确定要发通知时加载，节省 debounce 命中的 I/O）
  const opts = mergeConfig(parsedOpts, loadNotifyConfig());

  const notifier = {
    darwin: notifyMac,
    linux: notifyLinux,
    win32: notifyWindows,
  }[platform()] || notifyFallback;

  // Fire-and-forget：terminal-notifier 会一直挂起到用户点击通知才退出，
  // 不能 await 它，否则 hook 进程永远不退出。
  // 通知失败时直接走 fallback，错误吞掉（hook 不该被通知阻塞）。
  notifier(opts, sessionInfo).catch(() => notifyFallback(opts));
  if (opts.sound) playSound().catch(() => {});

  process.exit(0);
}

main().catch((err) => {
  console.error('notify.mjs error:', err?.message || err);
  process.exit(0);
});