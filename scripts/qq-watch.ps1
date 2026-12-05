param(
  [int]$BridgePort = 17888,
  [string[]]$Chats = @(),
  [int]$IntervalSec = 20
)

# QQ → 大肥鱼的投递器（白名单版）
#   · 只递白名单会话里的消息（默认从 state.json 的 chats 读）
#   · 递进去的正文只有两样：投递人（speaker）+ 消息本身；guest=true 让她知道这是外人，不是主人
#   · 只读 QQ，不替你回话
# 用法：qq-watch.ps1 -BridgePort 17888 -Chats 刘jiayu -IntervalSec 20

$ErrorActionPreference = 'Continue'
# 子进程 powershell 输出 UTF-8；不设的话中文按 GBK 解，「对方」就匹配不上
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$OutputEncoding = [System.Text.Encoding]::UTF8

# 单实例
$mutex = New-Object System.Threading.Mutex($false, 'Local\dsh-qq-watch')
if (-not $mutex.WaitOne(0)) { exit }

$here = Split-Path -Parent $PSCommandPath
$cli = Join-Path $here 'qq.ps1'
$dir = Join-Path $env:LOCALAPPDATA 'dsh-qq-watch'
$stateFile = Join-Path $dir 'state.json'
$logFile = Join-Path $dir 'watch.log'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

function Log($m) { Add-Content -Path $logFile -Value ("{0} {1}" -f (Get-Date -Format 's'), $m) -Encoding UTF8 }

# 心跳：Host 插件靠这个文件的修改时间判断投递器还活着不活着（读文件比拉一个
# powershell 进程问便宜得多，也不会闪窗）。
$beatFile = Join-Path $dir 'beat.txt'
function Beat {
  try { [IO.File]::WriteAllText($beatFile, (Get-Date -Format 'o')) } catch { }
}

# 递过哪些话要落盘：这份记忆原来只在进程里，重启一次就全忘，于是「第一次见这个
# 会话」的补投逻辑又把旧话递了一遍（凌晨那三条就是这么来的）。
$seenFile = Join-Path $dir 'seen.json'
$seen = @{}      # chat -> List[string]（已递过的正文指纹）
$primed = @{}    # chat -> bool（第一次只记底，不补历史）

function Load-Seen {
  try {
    $data = [IO.File]::ReadAllText($seenFile) | ConvertFrom-Json
    if ($data.seen) {
      foreach ($p in $data.seen.PSObject.Properties) {
        $l = New-Object 'System.Collections.Generic.List[string]'
        foreach ($x in @($p.Value)) { if ($x) { $l.Add([string]$x) } }
        $script:seen[$p.Name] = $l
      }
    }
    foreach ($c in @($data.primed)) { if ($c) { $script:primed[[string]$c] = $true } }
  } catch { }
  $parts = @()
  foreach ($k in $script:seen.Keys) { $parts += ("$k/" + $script:seen[$k].Count) }
  Log ('记忆载入：' + ($parts -join ' ') + ' | primed=' + (@($script:primed.Keys) -join ','))
}

function Save-Seen {
  try {
    $payload = [ordered]@{ seen = @{}; primed = @() }
    foreach ($k in $script:seen.Keys) { $payload.seen[$k] = @($script:seen[$k]) }
    $payload.primed = @($script:primed.Keys)
    [IO.File]::WriteAllText($seenFile, ($payload | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false)))
  } catch { }
}

# 同一句话在窗格上长得不一样：当天是「20:28 …」，隔天是「昨天 20:28 …」。
# 拿原文当身份，过了零点就认不出来，于是同一句递第二遍。去掉这些前缀再比。
function Key($text) {
  $t = [string]$text
  for ($i = 0; $i -lt 3; $i++) {
    $t = $t -replace '^(昨天|今天|前天|星期[一二三四五六日天])\s*', ''
    $t = $t -replace '^\d{4}[-/.]\d{1,2}[-/.]\d{1,2}\s*', ''
    $t = $t -replace '^\d{1,2}:\d{2}\s*', ''
  }
  return $t.Trim()
}

$st = $null
if (Test-Path $stateFile) {
  try { $st = Get-Content $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
}
if ($st) {
  if (-not $BridgePort -or $BridgePort -eq 17888) { if ($st.bridgePort) { $BridgePort = [int]$st.bridgePort } }
  if (-not $Chats -or $Chats.Count -eq 0) { $Chats = @($st.chats | Where-Object { $_ }) }
  $Owner = @($st.owner | Where-Object { $_ })
}

# ---- 递到哪儿去 ----
# fish  = 大肥鱼的桥（POST /say {text, guest, speaker}）
# http  = 任何能接 JSON 的地址（{text, chat, speaker, guest, at}）
# log   = 只写文件，谁都不打扰（先看看这东西能读到什么的时候用）
$SinkKind = 'fish'
$SinkUrl = "http://127.0.0.1:$BridgePort/say"
$SinkLog = Join-Path $dir 'delivered.log'
if ($st -and $st.sink) {
  if ($st.sink.kind) { $SinkKind = [string]$st.sink.kind }
  if ($st.sink.url) { $SinkUrl = [string]$st.sink.url }
  if ($st.sink.log) { $SinkLog = [string]$st.sink.log }
}
if ($SinkKind -notin @('fish', 'http', 'log')) { $SinkKind = 'fish' }

function Invoke-Cli([string[]]$a) {
  $raw = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $cli @a 2>$null
  if (-not $raw) { return $null }
  try { return (($raw -join '') | ConvertFrom-Json) } catch { return $null }
}

function Send-ToHer([string]$chat, [string]$text) {
  # 主人名单里的人，话就算「他说的」；其他会话带上说话人，按「外人」递
  $fromOwner = $Owner -contains $chat

  if ($SinkKind -eq 'log') {
    try {
      $tag = if ($fromOwner) { '主人' } else { "外人 $chat" }
      Add-Content -Path $SinkLog -Value ('{0} [{1}] {2}' -f (Get-Date -Format 's'), $tag, $text) -Encoding UTF8
      return $true
    } catch {
      Log ('投递失败（写日志）：' + $_.Exception.Message)
      return $null
    }
  }

  if ($SinkKind -eq 'fish') {
    if ($fromOwner) { $body = @{ text = $text } }
    else { $body = @{ text = $text; guest = $true; speaker = $chat } }
  } else {
    $body = @{ text = $text; chat = $chat; speaker = $chat; guest = (-not $fromOwner); at = (Get-Date -Format 'o') }
  }

  try {
    $json = $body | ConvertTo-Json -Compress
    $r = Invoke-RestMethod -Uri $SinkUrl -Method Post -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec 120
    return $r
  } catch {
    Log ("投递失败 $SinkKind $SinkUrl ：" + $_.Exception.Message)
    return $null
  }
}

Log ("启动 投递=$SinkKind" + $(if ($SinkKind -eq 'log') { "($SinkLog)" } else { "($SinkUrl)" }) + " 白名单=" + ($Chats -join '/') + " 主人=" + ($Owner -join '/') + " interval=${IntervalSec}s")

$warned = $false
$lastDwell = ''
Load-Seen

while ($true) {
  Beat
  # 先看会话列表：当前打开的是谁 + 别的白名单会话有没有未读
  $now = Invoke-Cli @('-Action', 'chats')
  if (-not $now) {
    if (-not $warned) { Log '读不到 QQ（窗口关了或缩到托盘？）'; $warned = $true }
    Start-Sleep -Seconds $IntervalSec
    continue
  }
  $warned = $false
  # 可能是空：QQ 开着、但没有任何对话窗口打开。这时候也得能投递，不然白名单里的
  # 未读会一直搁着（以前这里一空就整轮跳过，还误报「读不到 QQ」）。
  $cur = [string]$now.chat
  $convs = @($now.conversations)

  $todo = New-Object System.Collections.Generic.List[object]
  if ($Chats -contains $cur) { $todo.Add([pscustomobject]@{ name = $cur; unread = 0; isCur = $true }) }
  foreach ($c in $convs) {
    if (-not $c) { continue }
    if ($c.unread -le 0) { continue }
    if ($Chats -notcontains $c.name) { continue }
    if ($c.name -eq $cur) { continue }
    if (@($todo | Where-Object { $_.name -eq $c.name }).Count -gt 0) { continue }
    $todo.Add([pscustomobject]@{ name = [string]$c.name; unread = [int]$c.unread; isCur = $false })
  }
  if ($todo.Count -eq 0) {
    if (-not $warned) {
      $who = if ($cur) { "当前是 $cur" } else { '没有打开的会话' }
      Log ($who + '，不在白名单（' + ($Chats -join '/') + '），也没有别的白名单未读，跳过')
      $warned = $true
    }
    Start-Sleep -Seconds $IntervalSec
    continue
  }
  $dwelled = ''
  foreach ($t in $todo) {
    if (-not $t.isCur) {
      # 换会话之前先看输入框：有草稿就不动，免得把你打到一半的字冲掉
      $d = Invoke-Cli @('-Action', 'draft')
      $dt = ''
      if ($d -and $d.text) { $dt = [string]$d.text }
      if ($dt.Trim()) {
        $peek = $dt.Trim(); if ($peek.Length -gt 12) { $peek = $peek.Substring(0, 12) + '…' }
        Log ("输入框里有字（$peek），先不切到 $($t.name)")
        continue
      }
    }
    $res = Invoke-Cli @('-Action', 'read', '-Chat', $t.name, '-Count', '10')
    if (-not $res -or -not $res.chat) { continue }
    if ([string]$res.chat -ne $t.name) {
      Log ("切不到 {0}（现在是 {1}），这一轮跳过" -f $t.name, $res.chat)
      continue
    }
    if (-not $t.isCur) { $dwelled = $t.name }

    $others = @($res.messages | Where-Object { $_.from -eq '对方' })
    if (-not $seen.ContainsKey($t.name)) { $seen[$t.name] = New-Object System.Collections.Generic.List[string] }
    $list = $seen[$t.name]
    $first = -not $primed.ContainsKey($t.name)

    if ($first -and $t.isCur) {
      # 当前会话第一次见：只记底，不把历史补进去
      foreach ($m in $others) { $k = Key $m.text; if (-not $list.Contains($k)) { $list.Add($k) } }
      $primed[$t.name] = $true
      Save-Seen
      continue
    }
    if ($first) {
      # 别的会话第一次见、但有未读：只递最新的那 N 条（N=未读数）
      $take = [Math]::Min([Math]::Max($t.unread, 1), $others.Count)
      $batch = @($others | Select-Object -Last $take)
      foreach ($m in $others) { $k = Key $m.text; if (-not $list.Contains($k)) { $list.Add($k) } }
      $primed[$t.name] = $true
      Save-Seen
      foreach ($m in $batch) {
        $r = Send-ToHer $t.name $m.text
        if ($r) { Log ("递给 {0}: {1}" -f $t.name, $m.text) }
      }
      continue
    }
    foreach ($m in $others) {
      $k = Key $m.text
      if ($list.Contains($k)) { continue }
      $list.Add($k)
      if ($list.Count -gt 60) { $list.RemoveAt(0) }
      Save-Seen
      $r = Send-ToHer $t.name $m.text
      if ($r) { Log ("递给 {0}: {1}" -f $t.name, $m.text) }
    }
  }

  # 不切回去：谁刚说话就停在哪条，她 qq_send 不带 chat 也能发对人
  if ($dwelled -and $dwelled -ne $lastDwell) {
    Log ("窗口停在 $dwelled")
    $lastDwell = $dwelled
  }

  Start-Sleep -Seconds $IntervalSec
}
