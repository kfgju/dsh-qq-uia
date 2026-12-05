# 把 dsh-qq-uia 装进 DSH 的一个 profile。
# 做三件事：
#   1. profile 的 package.json 里加一条 link: 依赖
#   2. 把 @local/dsh-qq-uia 加进 dsh.profile.bundles（这样它的 cordis.patch.yml 会被应用）
#   3. 在 node_modules\@local\ 下建 junction 指到这个仓库
# 装完重启 DSH，插件就是启用状态；不想要了把 package.json 里那两行删掉即可。
param(
  [string]$Profile,     # profile 名字，比如 desktop
  [string]$ProfileDir,  # 或者直接给 profile 目录
  [switch]$Force,       # 目标位置已存在且不是 junction 时，先删掉再建
  [switch]$DryRun       # 只说要做什么，不动文件
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$pkg = Join-Path $repo 'package.json'
if (-not (Test-Path $pkg)) {
  Write-Host "这个脚本要放在 dsh-qq-uia 仓库根目录跑（找不到 $pkg）。" -ForegroundColor Red
  exit 1
}
if ($PSVersionTable.PSVersion.Major -lt 5) {
  Write-Host '需要 PowerShell 5.1 或更高。' -ForegroundColor Red
  exit 1
}
Write-Host "仓库: $repo"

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

# ---- QQ 状态（只提示，不拦）----
$qq = Get-CimInstance Win32_Process -Filter "Name='QQ.exe'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -and $_.CommandLine -like '*-force-renderer-accessibility*' }
if ($qq) {
  Write-Host 'QQ: 正在以无障碍模式运行，好。' -ForegroundColor Green
} else {
  Write-Host 'QQ: 没看到带 --force-renderer-accessibility 的 QQ 进程。' -ForegroundColor Yellow
  Write-Host '    装完先跑一次仓库里的 launch-qq.ps1，否则读不到聊天内容。'
}

# ---- 1&2. 改 profile 的 package.json ----
$id = '@local/dsh-qq-uia'
$spec = 'link:' + ($repo -replace '\\', '/')
$pkgPath = Join-Path $ProfileDir 'package.json'
if (-not (Test-Path $pkgPath)) {
  Write-Host "找不到 $pkgPath —— 这个目录不像 DSH profile。" -ForegroundColor Red
  exit 1
}
$manifest = Get-Content $pkgPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $manifest.dependencies) {
  $manifest | Add-Member -NotePropertyName dependencies -NotePropertyValue ([pscustomobject]@{}) -Force
}
$oldSpec = $manifest.dependencies.$id
$manifest.dependencies | Add-Member -NotePropertyName $id -NotePropertyValue $spec -Force

if (-not $manifest.dsh) {
  $manifest | Add-Member -NotePropertyName dsh -NotePropertyValue ([pscustomobject]@{}) -Force
}
if (-not $manifest.dsh.profile) {
  $manifest.dsh | Add-Member -NotePropertyName profile -NotePropertyValue ([pscustomobject]@{}) -Force
}
$bundles = @($manifest.dsh.profile.bundles | Where-Object { $_ })
$inBundles = $bundles -contains $id
if (-not $inBundles) { $bundles += $id }
$manifest.dsh.profile | Add-Member -NotePropertyName bundles -NotePropertyValue $bundles -Force

Write-Host ''
Write-Host "package.json 依赖：$id -> $spec"
if ($oldSpec -and $oldSpec -ne $spec) { Write-Host "  （原来是 $oldSpec，会改掉）" -ForegroundColor Yellow }
Write-Host ("dsh.profile.bundles：{0}" -f $(if ($inBundles) { '已经在里面了' } else { '加进去' }))

# ---- 3. junction ----
$localDir = Join-Path $ProfileDir 'node_modules\@local'
$dest = Join-Path $localDir 'dsh-qq-uia'
$linkState = 'create'
if (Test-Path $dest) {
  $item = Get-Item $dest -Force
  $isLink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
  if ($isLink) {
    if (($item.Target -join '') -eq $repo) {
      $linkState = 'ok'
      Write-Host "junction：已经挂好了"
    } else {
      $linkState = 'replace'
      Write-Host "junction：指向别处（$($item.Target)），会换成这个仓库" -ForegroundColor Yellow
    }
  } elseif ($Force) {
    $linkState = 'replace'
    Write-Host "junction：$dest 是普通目录，-Force 会删掉重建" -ForegroundColor Yellow
  } else {
    Write-Host "$dest 已经存在（而且不是 junction），不覆盖。要换就加 -Force。" -ForegroundColor Red
    exit 1
  }
} else {
  Write-Host "junction：新建 $dest"
}

if ($DryRun) {
  Write-Host ''
  Write-Host '（-DryRun：以上都没真的写）' -ForegroundColor Yellow
  exit 0
}

$backup = "$pkgPath.bak"
Copy-Item $pkgPath $backup -Force
[IO.File]::WriteAllText($pkgPath, ($manifest | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding($false)))
Write-Host "package.json 已更新（备份 $backup）" -ForegroundColor Green

if (-not (Test-Path $localDir)) { New-Item -ItemType Directory -Path $localDir -Force | Out-Null }
if ($linkState -ne 'ok') {
  if ($linkState -eq 'replace') { Remove-Item $dest -Recurse -Force }
  New-Item -ItemType Junction -Path $dest -Target $repo | Out-Null
  Write-Host "junction 已建" -ForegroundColor Green
}

# ---- 顺手让 pnpm 把 lockfile 对齐（找不到 pnpm 就交给 DSH 自己处理）----
$pnpm = Get-ChildItem "$env:USERPROFILE\.dsh\dsh-runtimes\*\dependencies\pnpm\bin\pnpm.mjs" -ErrorAction SilentlyContinue | Select-Object -First 1
$node = Get-ChildItem "$env:USERPROFILE\.dsh\dsh-runtimes\*\dependencies\node\bin\node.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($pnpm -and $node) {
  Write-Host '正在用 DSH 自带的 pnpm 对齐依赖…'
  $out = & $node.FullName $pnpm.FullName install --dir $ProfileDir 2>&1
  if ($LASTEXITCODE -eq 0) {
    Write-Host 'pnpm install 完成' -ForegroundColor Green
  } else {
    Write-Host 'pnpm install 没成功，不影响——重启 DSH 时它自己会装。' -ForegroundColor Yellow
    $out | Select-Object -Last 5 | ForEach-Object { Write-Host "  $_" }
  }
} else {
  Write-Host '没找到 DSH 自带的 pnpm，跳过对齐（重启 DSH 时它会自己装依赖）。'
}

Write-Host ''
Write-Host '接下来：'
Write-Host '  1. 重启 DSH——插件会自动启用（bundles 里已经有它了）'
Write-Host '  2. 用 launch-qq.ps1 启动 QQ（带无障碍参数）'
Write-Host '  3. 设置 → QQ 投递 里填白名单，先选「只写文件」确认能读到话'
