# claude-notify 一键安装脚本 (Windows PowerShell)
# 用法: .\install.ps1
# 需要 PowerShell 5+ (Windows 10/11 默认已带)

$ErrorActionPreference = 'Stop'

# 颜色
function Info($msg)  { Write-Host "ℹ️  $msg" -ForegroundColor Cyan }
function Ok($msg)    { Write-Host "✅ $msg" -ForegroundColor Green }
function Warn($msg)  { Write-Host "⚠️  $msg" -ForegroundColor Yellow }
function Fail($msg)  { Write-Host "❌ $msg" -ForegroundColor Red; exit 1 }
function Section($msg) { Write-Host "`n── $msg ──" -ForegroundColor Cyan }

# Banner
Write-Host @"
  ╭───────────────────────────────────────╮
  │      claude-notify · 一键安装          │
  ╰───────────────────────────────────────╯
"@ -ForegroundColor Cyan

# 1. 检查 node
$node = Get-Command node -ErrorAction SilentlyContinue
if (-not $node) { Fail "未检测到 node，请先安装 Node.js 18+ （https://nodejs.org）" }
$nodeVer = (node --version) -replace 'v', '' -split '\.' | Select-Object -First 1
if ([int]$nodeVer -lt 18) { Fail "需要 Node.js 18+，当前 $(node --version)" }
Ok "Node.js $(node --version)"

# 2. 选择安装范围
Section "安装范围"
Write-Host "  1) 项目本地 → .claude\   (适合团队共享)"
Write-Host "  2) 全局     → ~\.claude\  (适合个人所有项目)"
Write-Host ""
$scopeChoice = Read-Host "请选择 [1/2] (默认 1)"

switch ($scopeChoice) {
  { $_ -in '1', '', 'project', 'local', '项目' } {
    $installDir = Join-Path (Get-Location) '.claude'
    $scopeDesc = '项目本地'
  }
  '2' {
    $installDir = Join-Path $env:USERPROFILE '.claude'
    $scopeDesc = '全局'
  }
  default { Fail "无效选择: $scopeChoice" }
}
Ok "安装范围: $scopeDesc → $installDir"

# 3. 询问偏好
Section "通知偏好"
$soundInput = Read-Host "启用声音提示? (Y/n, 默认 Y)"
if ($soundInput -match '^[Nn]') { $soundBool = 'false' } else { $soundBool = 'true' }

$debounceInput = Read-Host "静默期秒数 (0=禁用, 默认 30)"
if ([string]::IsNullOrWhiteSpace($debounceInput)) { $debounceInput = '30' }

$urgencyInput = Read-Host "Linux 通知级别 (low/normal/critical, 默认 normal)"
if ([string]::IsNullOrWhiteSpace($urgencyInput)) { $urgencyInput = 'normal' }

Info "配置: sound=$soundBool, debounceSec=$debounceInput, urgency=$urgencyInput"

# 4. 创建目录并复制脚本
Section "复制文件"
$scriptsDir = Join-Path $installDir 'scripts'
New-Item -ItemType Directory -Force -Path $scriptsDir | Out-Null

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcScript = Join-Path $scriptDir '.claude\scripts\notify.mjs'
Copy-Item -Path $srcScript -Destination (Join-Path $scriptsDir 'notify.mjs') -Force
Ok "notify.mjs → $scriptsDir\"

# 5. 写入 notify.config.json
$configJson = @"
{
  "sound": $soundBool,
  "dockBounce": true,
  "debounceSec": $debounceInput,
  "urgency": "$urgencyInput"
}
"@
$configPath = Join-Path $installDir 'notify.config.json'
Set-Content -Path $configPath -Value $configJson -Encoding UTF8
Ok "notify.config.json → $installDir\"

# 6. 合并 settings.local.json
Section "配置 Claude Code hooks"
$settingsPath = Join-Path $installDir 'settings.local.json'

# 调用 node 合并 JSON
$isGlobalJs = if ($scopeDesc -eq '全局') { 'true' } else { 'false' }
$nodeScript = @"
const fs = require('fs');
const path = require('path');
const isGlobal = $isGlobalJs;
const installDir = '$($installDir -replace '\\', '\\\\')';
const settingsPath = '$($settingsPath -replace '\\', '\\\\')';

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

const scriptCmd = isGlobal
  ? 'node "' + path.join(installDir, 'scripts', 'notify.mjs') + '"'
  : 'node "\$CLAUDE_PROJECT_DIR/.claude/scripts/notify.mjs"';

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
    console.log('  ✓ ' + event + ' (已存在)');
  }
}

fs.writeFileSync(settingsPath, JSON.stringify(settings, null, 2) + '\n');
console.log('✅ 已写入: ' + settingsPath);
"@
node -e $nodeScript

# 7. 完成
Section "安装完成"
Ok "全部就绪！"
Write-Host ""
Write-Host "📋 已安装："
Write-Host "   • $scriptsDir\notify.mjs"
Write-Host "   • $installDir\notify.config.json"
Write-Host "   • $settingsPath (5 个 hook events)"
Write-Host ""
Write-Host "🚀 下次启动 Claude Code 即生效"
Write-Host ""
Write-Host "📖 详细文档: $scriptsDir\README.md"