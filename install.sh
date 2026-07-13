#!/usr/bin/env bash
# claude-notify 一键安装脚本
# 用法: ./install.sh
# 支持 macOS / Linux (Windows 用户请用 Git Bash 运行本脚本)

set -e

# 解析真实路径（支持 source 和 symlink）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"

# ============ 颜色输出 ============
if [ -t 1 ]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'
  BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'
fi
info()  { echo -e "${BLUE}ℹ️  $*${NC}"; }
ok()    { echo -e "${GREEN}✅ $*${NC}"; }
warn()  { echo -e "${YELLOW}⚠️  $*${NC}"; }
fail()  { echo -e "${RED}❌ $*${NC}"; exit 1; }
section() { echo -e "\n${BOLD}${CYAN}── $* ──${NC}"; }

# ============ Banner ============
echo -e "${BOLD}${CYAN}"
echo "  ╭───────────────────────────────────────╮"
echo "  │      claude-notify · 一键安装          │"
echo "  ╰───────────────────────────────────────╯"
echo -e "${NC}"

# ============ 1. 平台检测 ============
OS="$(uname -s)"
case "$OS" in
  Darwin) PLATFORM=macos ;;
  Linux)  PLATFORM=linux ;;
  *) fail "不支持的操作系统: $OS（Windows 请用 install.ps1 或 Git Bash 运行本脚本）" ;;
esac
info "检测到平台: $PLATFORM"

# ============ 2. 检查依赖 ============
if ! command -v node >/dev/null 2>&1; then
  fail "未检测到 node，请先安装 Node.js 18+ （https://nodejs.org）"
fi
NODE_MAJOR=$(node --version | sed 's/v//' | cut -d. -f1)
if [ "$NODE_MAJOR" -lt 18 ]; then
  fail "需要 Node.js 18+，当前 $(node --version)"
fi
ok "Node.js $(node --version)"

# ============ 3. 选择安装范围 ============
section "安装范围"
echo "  1) 项目本地 → .claude/   (适合团队共享，commit 到 git)"
echo "  2) 全局     → ~/.claude/ (适合个人所有项目复用)"
echo ""
read -p "$(echo -e "${CYAN}请选择 [1/2]${NC} (默认 1): ")" SCOPE_CHOICE
SCOPE_CHOICE="${SCOPE_CHOICE:-1}"

case "$SCOPE_CHOICE" in
  1|project|local|项目)
    INSTALL_DIR="$(pwd)/.claude"
    SCOPE_DESC="项目本地"
    ;;
  2|global|全局)
    INSTALL_DIR="$HOME/.claude"
    SCOPE_DESC="全局"
    ;;
  *) fail "无效选择: $SCOPE_CHOICE" ;;
esac
ok "安装范围: $SCOPE_DESC → $INSTALL_DIR"

# ============ 4. 询问偏好 ============
section "通知偏好"
read -p "$(echo -e "${CYAN}启用声音提示?${NC} (Y/n, 默认 Y): ")" SOUND_INPUT
SOUND_INPUT="${SOUND_INPUT:-Y}"
SOUND_INPUT_UC=$(echo "$SOUND_INPUT" | tr '[:lower:]' '[:upper:]')
if [ "$SOUND_INPUT_UC" = "N" ]; then SOUND_BOOL=false; else SOUND_BOOL=true; fi

if [ "$PLATFORM" = "macos" ]; then
  read -p "$(echo -e "${CYAN}让 dock 栏图标闪?${NC} (Y/n, 默认 Y): ")" DOCK_INPUT
  DOCK_INPUT="${DOCK_INPUT:-Y}"
  DOCK_INPUT_UC=$(echo "$DOCK_INPUT" | tr '[:lower:]' '[:upper:]')
  if [ "$DOCK_INPUT_UC" = "N" ]; then DOCK_BOOL=false; else DOCK_BOOL=true; fi
else
  DOCK_BOOL=true
fi

read -p "$(echo -e "${CYAN}静默期秒数${NC} (0=禁用, 默认 30): ")" DEBOUNCE_INPUT
DEBOUNCE_INPUT="${DEBOUNCE_INPUT:-30}"

if [ "$PLATFORM" = "linux" ]; then
  read -p "$(echo -e "${CYAN}Linux 通知级别${NC} (low/normal/critical, 默认 normal): ")" URGENCY_INPUT
  URGENCY_INPUT="${URGENCY_INPUT:-normal}"
else
  URGENCY_INPUT="normal"
fi

echo ""
info "配置: sound=$SOUND_BOOL, dockBounce=$DOCK_BOOL, debounceSec=$DEBOUNCE_INPUT, urgency=$URGENCY_INPUT"

# ============ 5. 创建目录并复制脚本 ============
section "复制文件"
mkdir -p "$INSTALL_DIR/scripts"

cp "$SCRIPT_DIR/.claude/scripts/notify.mjs" "$INSTALL_DIR/scripts/notify.mjs"
chmod +x "$INSTALL_DIR/scripts/notify.mjs"
ok "notify.mjs → $INSTALL_DIR/scripts/"

# ============ 6. 写入 notify.config.json ============
cat > "$INSTALL_DIR/notify.config.json" <<EOF
{
  "sound": $SOUND_BOOL,
  "dockBounce": $DOCK_BOOL,
  "debounceSec": $DEBOUNCE_INPUT,
  "urgency": "$URGENCY_INPUT"
}
EOF
ok "notify.config.json → $INSTALL_DIR/"

# ============ 7. 合并 settings.local.json ============
section "配置 Claude Code hooks"
SETTINGS_FILE="$INSTALL_DIR/settings.local.json"

# 使用 node 处理 JSON（避免 jq 路径复杂度）
IS_GLOBAL="false"
if [ "$SCOPE_DESC" = "全局" ]; then IS_GLOBAL="true"; fi

node -e "
const fs = require('fs');
const path = require('path');
const isGlobal = $IS_GLOBAL;
const installDir = '$INSTALL_DIR';
const settingsPath = '$SETTINGS_FILE';

let settings = {};
if (fs.existsSync(settingsPath)) {
  try {
    settings = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
  } catch (e) {
    console.error('⚠️  settings.local.json 解析失败，将合并到新文件');
    settings = {};
  }
}

settings['\$schema'] = settings['\$schema'] || 'https://json.schemastore.org/claude-code-settings.json';
settings.preferredNotifChannel = settings.preferredNotifChannel || 'auto';
settings.hooks = settings.hooks || {};

// 项目本地用 \$CLAUDE_PROJECT_DIR，全局用绝对路径到 \$HOME/.claude
const scriptCmd = isGlobal
  ? 'node \"' + path.join(installDir, 'scripts', 'notify.mjs') + '\"'
  : 'node \"\$CLAUDE_PROJECT_DIR/.claude/scripts/notify.mjs\"';

const hookEvents = ['SessionStart', 'Stop', 'StopFailure', 'SubagentStop', 'SessionEnd'];

for (const event of hookEvents) {
  if (!settings.hooks[event]) settings.hooks[event] = [];
  const hasNotify = settings.hooks[event].some(entry =>
    (entry.hooks || []).some(h => h.command && h.command.includes('notify.mjs'))
  );
  if (!hasNotify) {
    settings.hooks[event].push({
      hooks: [{ type: 'command', command: scriptCmd, async: true }],
    });
    console.log('  + ' + event);
  } else {
    console.log('  ✓ ' + event + ' (已存在，跳过)');
  }
}

fs.writeFileSync(settingsPath, JSON.stringify(settings, null, 2) + '\n');
console.log('✅ 已写入: ' + settingsPath);
"

# ============ 8. 完成 ============
section "安装完成"
echo ""
ok "全部就绪！"
echo ""
echo "📋 已安装："
echo "   • $INSTALL_DIR/scripts/notify.mjs"
echo "   • $INSTALL_DIR/notify.config.json"
echo "   • $SETTINGS_FILE (5 个 hook events)"
echo ""
echo "🚀 下次启动 Claude Code 即生效"
echo ""
echo "📖 详细文档: $INSTALL_DIR/scripts/README.md"
echo ""