# 把 dsh-qq-uia 挂进 DSH 的 profile。
# 只做一件事：在 <profile>\node_modules\@local\ 下建一个 junction 指到这个仓库。
# 不改 DSH 的任何配置文件——开关仍在 插件管理 里（include:qq-uia）。
param(
  [string]$Profile,     # profile 名字，比如 desktop
  [string]$ProfileDir,  # 或者直接给 profile 目录
  [switch]$Force        # 目标位置已存在时，先删掉再建
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$pkg = Join-Path $repo 'package.json'
if (-not (Test-Path $pkg)) {
  Write-Host "这个脚本要放在 dsh-qq-uia 仓库根目录跑（找不到 $pkg）。" -ForegroundColor Red
  exit 1
}

Write-Host "仓库: $repo"
if ($PSVersionTable.PSVersion.Major -lt 5) {
  Write-Host '需要 PowerShell 5.1 或更高。' -ForegroundColor Red
  exit 1
}

# ---- 找 profile ----
if (-not $ProfileDir) {
  $root = Join-Path $env:USERPROFILE '.dsh\profiles'
  if (-not (Test-Path $root)) {
    Write-Host "没找到 $root —— 先装并启动一次 DSH，它会自己建 profile。" -ForegroundColor Red
    exit 1
  }
  $all = @(Get-ChildItem $root -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'node_modules') })
  if ($all.Count -eq 0) {
    Write-Host "$root 下面没有带 node_modules 的 profile。" -ForegroundColor Red
    exit 1
  }
  if ($Profile) {
    $hit = $all | Where-Object { $_.Name -eq $Profile }
    if (-not $hit) {
      Write-Host "没有叫 $Profile 的 profile。现成的有：$((($all | ForEach-Object { $_.Name }) -join ', '))" -ForegroundColor Red
      exit 1
    }
    $ProfileDir = $hit.FullName
  } elseif ($all.Count -eq 1) {
    $ProfileDir = $all[0].FullName
  } else {
    Write-Host '有多个 profile，用 -Profile 指定一个：' -ForegroundColor Yellow
    $all | ForEach-Object { Write-Host ('  -Profile ' + $_.Name) }
    exit 1
  }
}

Write-Host "profile: $ProfileDir"

# ---- 检查 QQ ----
$qq = Get-CimInstance Win32_Process -Filter "Name='QQ.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -and $_.CommandLine -like '*-force-renderer-accessibility*' }
if ($qq) {
  Write-Host 'QQ: 正在以无障碍模式运行，好。' -ForegroundColor Green
} else {
  Write-Host 'QQ: 没看到带 --force-renderer-accessibility 的 QQ 进程。' -ForegroundColor Yellow
  Write-Host '    装完先跑一次仓库里的 launch-qq.ps1（或者手动带参数启动），否则读不到聊天内容。'
}

# ---- 建 junction ----
$localDir = Join-Path $ProfileDir 'node_modules\@local'
$dest = Join-Path $localDir 'dsh-qq-uia'
if (-not (Test-Path $localDir)) { New-Item -ItemType Directory -Path $localDir -Force | Out-Null }

if (Test-Path $dest) {
  $item = Get-Item $dest -Force
  $isLink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
  if ($isLink) {
    Write-Host "已经挂好了：$dest -> $($item.Target)" -ForegroundColor Green
    exit 0
  }
  if (-not $Force) {
    Write-Host "$dest 已经存在（而且不是 junction），不覆盖。要换就加 -Force。" -ForegroundColor Red
    exit 1
  }
  Remove-Item $dest -Recurse -Force
}

New-Item -ItemType Junction -Path $dest -Target $repo | Out-Null
Write-Host ''
Write-Host "挂好了：$dest" -ForegroundColor Green
Write-Host "        -> $repo"
Write-Host ''
Write-Host '接下来：'
Write-Host '  1. 重启 DSH，或者在 插件管理 里把 include:qq-uia 关掉再打开'
Write-Host '  2. 用 launch-qq.ps1 启动 QQ（带无障碍参数）'
Write-Host '  3. 设置 → QQ 投递 里填白名单，先选「只写文件」确认能读到话'
