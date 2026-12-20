<#
  cww 控制台托盘宿主：隐藏窗口后台运行 + 系统托盘唤出
  入口：G:\cww\start-console-tray.vbs（推荐，双击即用）或
        powershell.exe -NoProfile -ExecutionPolicy Bypass -File G:\cww\tools\console-tray.ps1
  行为约定：
    1. 启动先检测端口 17323。已被监听则进入「接管模式」，只提供托盘界面，不触碰已有 node 进程。
    2. 端口空闲时才以完全隐藏窗口方式启动 node tools/start-console.mjs，输出追加到 data\console-tray.log。
    3. 菜单中「重启服务到后台模式」「停止服务」会结束当前监听 17323 的 node 进程，属于会产生影响的动作。
#>
[CmdletBinding()]
param(
  [string]$Root = 'G:\cww',
  [int]$Port = 17323
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[void][System.Windows.Forms.Application]::EnableVisualStyles()

$RootPath     = (Resolve-Path -LiteralPath $Root).Path
$DataDir      = Join-Path $RootPath 'data'
$LogPath      = Join-Path $DataDir 'console-tray.log'
$HostLogPath  = Join-Path $DataDir 'console-tray-host.log'
$ProcIdPath   = Join-Path $DataDir 'console-tray.pid'
$ConsoleUrl   = 'http://127.0.0.1:' + $Port + '/'
$MutexName    = 'Global\CwwConsoleTrayHost'

if (-not (Test-Path -LiteralPath $DataDir)) { New-Item -ItemType Directory -Path $DataDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $LogPath)) { New-Item -ItemType File -Path $LogPath -Force | Out-Null }

function Write-TrayHostLog {
  param([string]$Message)
  $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
  try { Add-Content -LiteralPath $HostLogPath -Value $line -Encoding UTF8 } catch { }
}

function Test-ConsoleListening {
  $client = $null
  try {
    $client = New-Object System.Net.Sockets.TcpClient
    $async = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
    if (-not $async.AsyncWaitHandle.WaitOne(800)) { return $false }
    $client.EndConnect($async)
    return $true
  } catch {
    return $false
  } finally {
    if ($client) { try { $client.Close() } catch { } }
  }
}

function Get-ConsoleOwnerPid {
  try {
    $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop | Select-Object -First 1
    if ($conn) { return [int]$conn.OwningProcess }
  } catch { }
  try {
    $rows = netstat -ano -p TCP | Select-String -Pattern (':' + $Port + '\s+.*LISTENING')
    foreach ($row in $rows) {
      $parts = @(($row.Line -split '\s+') | Where-Object { $_ -ne '' })
      if ($parts.Count -ge 5) { return [int]$parts[$parts.Count - 1] }
    }
  } catch { }
  return 0
}

function Start-ConsoleHidden {
  $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
  if (-not $nodeCmd) {
    Write-TrayHostLog '未在 PATH 中找到 node，无法后台启动控制台服务。'
    return $null
  }
  $nodeExe = $nodeCmd.Source
  $inner = '"' + $nodeExe + '" tools/start-console.mjs >> "' + $LogPath + '" 2>&1'
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = (Join-Path $env:SystemRoot 'System32\cmd.exe')
  $psi.Arguments = '/s /c "' + $inner + '"'
  $psi.WorkingDirectory = $RootPath
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
  try {
    $proc = [System.Diagnostics.Process]::Start($psi)
    Set-Content -LiteralPath $ProcIdPath -Value $proc.Id -Encoding ASCII
    Write-TrayHostLog ('已按隐藏窗口方式启动控制台服务，启动进程 PID=' + $proc.Id + '；node=' + $nodeExe)
    return $proc
  } catch {
    Write-TrayHostLog ('后台启动失败：' + $_.Exception.Message)
    return $null
  }
}

function Stop-ConsoleOwner {
  $ownerPid = Get-ConsoleOwnerPid
  if ($ownerPid -le 0) {
    Write-TrayHostLog '当前没有监听中的控制台服务，无需停止。'
    return $false
  }
  try {
    Stop-Process -Id $ownerPid -Force -ErrorAction Stop
    Write-TrayHostLog ('已结束监听端口 ' + $Port + ' 的进程 PID=' + $ownerPid)
  } catch {
    Write-TrayHostLog ('结束进程失败：' + $_.Exception.Message)
    return $false
  }
  if (Test-Path -LiteralPath $ProcIdPath) {
    $launcher = Get-Content -LiteralPath $ProcIdPath -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($launcher -and [int]$launcher -ne $ownerPid) {
      try { Stop-Process -Id ([int]$launcher) -Force -ErrorAction SilentlyContinue } catch { }
    }
    Remove-Item -LiteralPath $ProcIdPath -Force -ErrorAction SilentlyContinue
  }
  for ($i = 0; $i -lt 24; $i++) {
    Start-Sleep -Milliseconds 250
    if (-not (Test-ConsoleListening)) { break }
  }
  return $true
}

function Open-ConsolePage {
  if (-not (Test-ConsoleListening)) {
    Write-TrayHostLog '端口未监听，取消打开网页。'
    [void][System.Windows.Forms.MessageBox]::Show(('控制台服务当前未运行（端口 ' + $Port + ' 未监听）。'), 'cww 控制台', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    return
  }
  Start-Process -FilePath $ConsoleUrl | Out-Null
  Write-TrayHostLog ('已打开 ' + $ConsoleUrl)
}

$script:lastOpenTicks = 0
function Open-ConsolePageThrottled {
  $now = [DateTime]::UtcNow.Ticks
  if (($now - $script:lastOpenTicks) -lt 6000000) { return }
  $script:lastOpenTicks = $now
  Open-ConsolePage
}

function Open-RunLog {
  $command = 'if (Test-Path -LiteralPath ''' + $LogPath + ''') { Get-Content -LiteralPath ''' + $LogPath + ''' -Encoding UTF8 -Tail 200 -Wait } else { Write-Host ''日志文件暂不存在：' + $LogPath + ''' }'
  Start-Process -FilePath 'powershell.exe' -ArgumentList ('-NoExit -NoProfile -Command "' + $command + '"') | Out-Null
  Write-TrayHostLog '已打开运行日志窗口（实时跟随）。'
}

function Restart-ConsoleHidden {
  Write-TrayHostLog '按菜单指令重启服务到后台模式。'
  [void](Stop-ConsoleOwner)
  Start-Sleep -Milliseconds 500
  $proc = Start-ConsoleHidden
  if ($proc) {
    for ($i = 0; $i -lt 60; $i++) {
      Start-Sleep -Milliseconds 250
      if (Test-ConsoleListening) { break }
    }
  }
  Update-TrayState
}

function Update-TrayState {
  try {
    $listening = Test-ConsoleListening
    $owner = 0
    if ($listening) { $owner = Get-ConsoleOwnerPid }
    if ($listening) {
      $text = 'cww 控制台 - 运行中 端口' + $Port + ' PID' + $owner
    } else {
      $text = 'cww 控制台 - 未运行'
    }
    if ($text.Length -gt 63) { $text = $text.Substring(0, 63) }
    $notify.Text = $text
    if ($listening) {
      $menuStatus.Text = '状态：运行中（PID ' + $owner + '）'
    } else {
      $menuStatus.Text = '状态：未运行'
    }
  } catch { }
}

$mutex = New-Object System.Threading.Mutex($false, $MutexName)
$isFirst = $false
try { $isFirst = $mutex.WaitOne(0) } catch { $isFirst = $true }
if (-not $isFirst) {
  Write-TrayHostLog '检测到已有托盘实例，本次启动退出。'
  [void][System.Windows.Forms.MessageBox]::Show('cww 托盘已在运行，无需重复启动。', 'cww 控制台', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
  exit 0
}

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menuStatus = $menu.Items.Add('状态：检测中')
$menuStatus.Enabled = $false
$itemOpen = $menu.Items.Add('打开控制台网页')
$itemLog = $menu.Items.Add('查看运行日志（实时跟随）')
[void]$menu.Items.Add('-')
$itemRestart = $menu.Items.Add('重启服务到后台模式（会先结束当前 node 服务）')
$itemStop = $menu.Items.Add('停止服务（会结束当前监听 ' + $Port + ' 的 node 进程）')
[void]$menu.Items.Add('-')
$itemExit = $menu.Items.Add('退出托盘（不影响正在运行的控制台服务）')

$notify = New-Object System.Windows.Forms.NotifyIcon
$icon = $null
try { $icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Join-Path $env:SystemRoot 'System32\shell32.dll')) } catch { }
if (-not $icon) { $icon = [System.Drawing.SystemIcons]::Application }
$notify.Icon = $icon
$notify.ContextMenuStrip = $menu
$notify.add_MouseClick({ param($sender, $e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Open-ConsolePageThrottled } })
$notify.add_MouseDoubleClick({ param($sender, $e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Open-ConsolePageThrottled } })

$itemOpen.add_Click({ Open-ConsolePage })
$itemLog.add_Click({ Open-RunLog })
$itemRestart.add_Click({ Restart-ConsoleHidden })
$itemStop.add_Click({ [void](Stop-ConsoleOwner); Update-TrayState })

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.add_Tick({ Update-TrayState })
$timer.Start()

$context = New-Object System.Windows.Forms.ApplicationContext

$itemExit.add_Click({
  try { $timer.Stop() } catch { }
  try { $notify.Visible = $false; $notify.Dispose() } catch { }
  Write-TrayHostLog '托盘已退出，未结束控制台服务进程。'
  try { $mutex.ReleaseMutex() } catch { }
  $context.ExitThread()
})

Write-TrayHostLog ('托盘宿主启动，Root=' + $RootPath + '，Port=' + $Port)
if (Test-ConsoleListening) {
  $owner = Get-ConsoleOwnerPid
  Write-TrayHostLog ('接管模式：端口 ' + $Port + ' 已被 PID=' + $owner + ' 监听，本次不启动新的 node 进程。')
} else {
  Write-TrayHostLog ('端口 ' + $Port + ' 未监听，进入隐藏后台启动流程。')
  [void](Start-ConsoleHidden)
  for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Milliseconds 500
    if (Test-ConsoleListening) { break }
  }
}

Update-TrayState
$notify.Visible = $true
Write-TrayHostLog '托盘图标已就绪。'
[void][System.Windows.Forms.Application]::Run($context)
Write-TrayHostLog '消息循环结束，进程退出。'

