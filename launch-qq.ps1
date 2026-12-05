# 用带无障碍参数的方式启动 QQNT。
# 不带 --force-renderer-accessibility 的话，QQ 的控件树里只有窗口外壳，
# 插件读不到任何聊天内容（日志会写「读不到 QQ」）。
param(
  [switch]$Kill  # 正在跑但参数不对时，先退出它
)

$ErrorActionPreference = 'Stop'

function Find-QQ {
  $cands = @(
    "$env:ProgramFiles\Tencent\QQNT\QQ.exe",
    "${env:ProgramFiles(x86)}\Tencent\QQNT\QQ.exe",
    "$env:LOCALAPPDATA\Programs\Tencent\QQNT\QQ.exe",
    "$env:LOCALAPPDATA\Tencent\QQNT\QQ.exe"
  )
  foreach ($p in $cands) { if (Test-Path $p) { return $p } }

  foreach ($key in @(
      'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\QQ',
      'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\QQ',
      'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\QQ'
    )) {
    try {
      $loc = (Get-ItemProperty $key -ErrorAction Stop).InstallLocation
      if ($loc) {
        $exe = Join-Path $loc 'QQ.exe'
        if (Test-Path $exe) { return $exe }
      }
    } catch { }
  }
  return $null
}

$exe = Find-QQ
if (-not $exe) {
  Write-Host '没找到 QQNT。装一下 QQ，或者把 QQ.exe 的路径告诉我，我加进候选里。' -ForegroundColor Red
  exit 1
}
Write-Host "QQ: $exe"

$running = @(Get-CimInstance Win32_Process -Filter "Name='QQ.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine -like '*-force-renderer-accessibility*' })
$allQQ = @(Get-Process QQ -ErrorAction SilentlyContinue)

if ($running.Count -gt 0) {
  Write-Host '已经在用无障碍模式跑着了，不用再启动。' -ForegroundColor Green
  exit 0
}

if ($allQQ.Count -gt 0) {
  if (-not $Kill) {
    Write-Host ''
    Write-Host 'QQ 正在跑，但没带无障碍参数——这样插件什么都读不到。' -ForegroundColor Yellow
    Write-Host '请在托盘图标上右键 → 退出 QQ，再跑一次这个脚本；'
    Write-Host '或者加 -Kill 让它直接重启（没发出去的草稿会丢）。'
    exit 2
  }
  Write-Host '正在退出 QQ…'
  $allQQ | ForEach-Object { $_.CloseMainWindow() | Out-Null }
  Start-Sleep -Seconds 3
  @(Get-Process QQ -ErrorAction SilentlyContinue) | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2
}

Start-Process -FilePath $exe -ArgumentList '--force-renderer-accessibility'
Start-Sleep -Seconds 4
$ok = @(Get-CimInstance Win32_Process -Filter "Name='QQ.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine -like '*-force-renderer-accessibility*' })
if ($ok.Count -gt 0) {
  Write-Host '起来了，带上了无障碍参数。' -ForegroundColor Green
} else {
  Write-Host '启动了，但没看到无障碍参数。可能是 QQ 自己拉起了常驻进程——' -ForegroundColor Yellow
  Write-Host '先退出 QQ 再跑一次，或者检查是不是有其他入口把它带起来了。'
  exit 3
}
