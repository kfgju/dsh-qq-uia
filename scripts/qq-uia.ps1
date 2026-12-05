# QQ 无障碍读取/发送 —— 只在本机用 UI Automation 操作已登录的 QQNT
# 前提：QQ 以 --force-renderer-accessibility 启动；命令要有中完整性（不要在低权限沙箱里跑）
# 用法：
#   . 'C:\Users\rsjjj\.dsh-fish\home\qq-uia.ps1'
#   Get-QQConversations
#   Open-QQChat '大肥鱼'
#   Get-QQMessages -Count 20
#   Send-QQMessage -Text '在的'

if(-not ('System.Windows.Automation.AutomationElement' -as [type])){
  Add-Type -AssemblyName UIAutomationClient
  Add-Type -AssemblyName UIAutomationTypes
}

Add-Type -Namespace QQWin -Name Api -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
'@ -ErrorAction SilentlyContinue

function Get-QQWindow {
  $pids = @(Get-Process QQ -ErrorAction SilentlyContinue).Id
  if(-not $pids){ throw 'QQ 没在运行' }
  $root = [System.Windows.Automation.AutomationElement]::RootElement
  $wins = $root.FindAll([System.Windows.Automation.TreeScope]::Children,
    [System.Windows.Automation.Condition]::TrueCondition)
  $w = @($wins | Where-Object { $pids -contains $_.Current.ProcessId -and $_.Current.ClassName -eq 'Chrome_WidgetWin_1' })
  if(-not $w){ throw '找不到 QQ 主窗口（可能缩在托盘里，先点开）' }
  $w[0]
}

function Get-QQConversations {
  $win = Get-QQWindow
  $cond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'recent-contact-item')
  $tcond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Text)
  foreach($g in $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)){
    $t = $g.FindAll([System.Windows.Automation.TreeScope]::Descendants, $tcond)
    if($t.Count -lt 1){ continue }
    $preview = @($t | Select-Object -Skip 1 | ForEach-Object { $_.Current.Name }) -join ' '
    $unread = 0
    foreach($el in $g.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)){
      if($el.Current.Name -match '(\d+)\s*条未读'){ $unread = [int]$Matches[1]; break }
    }
    [pscustomobject]@{ Name = $t[0].Current.Name; Preview = $preview; Unread = $unread }
  }
}

function Open-QQChat {
  param([Parameter(Mandatory)][string]$Name)
  # 已经就是这条了：什么都不用动。会话开着的时候它不在列表里，
  # 硬去列表里找只会报「没有」——这是之前「给刘jiayu发不出去」的真正原因。
  $now = Get-QQChatTitle
  if ($now -eq $Name) { return "已经在：$Name" }
  $win = Get-QQWindow
  $cond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'recent-contact-item')
  $ncond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::NameProperty, $Name)
  foreach($g in $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)){
    if(-not $g.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $ncond)){ continue }
    $g.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 800
    return "已切到：$Name"
  }
  # 会话列表是虚拟化的：只渲染当前打开的那条之外的一两项。
  # 列表里没有就直说，不去动搜索框——那会抢你的焦点、把字写进搜索框。
  throw "列表里现在没有「$Name」（它没渲染出来，只能等它自己浮到列表上）"
}

function Get-QQMessages {
  param([int]$Count = 20)
  $win = Get-QQWindow
  $ncond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::NameProperty, '消息列表')
  $list = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $ncond)
  if(-not $list){ throw '没有打开任何会话' }
  $mcond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'message')
  $tcond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ControlTypeProperty,
    [System.Windows.Automation.ControlType]::Text)
  $out = @()
  foreach($m in $list.FindAll([System.Windows.Automation.TreeScope]::Descendants, $mcond)){
    $text = (@($m.FindAll([System.Windows.Automation.TreeScope]::Descendants, $tcond) | ForEach-Object { $_.Current.Name }) -join ' ').Trim()
    if(-not $text){ continue }
    $self = $false
    foreach ($el in $m.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
      if ($el.Current.ClassName -like '*message-container--self*') { $self = $true; break }
    }
    $out += [pscustomobject]@{ From = $(if($self){'我'}else{'对方'}); Text = $text }
  }
  if($Count -gt 0){ $out | Select-Object -Last $Count } else { $out }
}

function Send-QQMessage {
  param([Parameter(Mandatory)][string]$Text)
  $win = Get-QQWindow
  $hwnd = [IntPtr]$win.Current.NativeWindowHandle
  [void][QQWin.Api]::ShowWindow($hwnd, 9)          # SW_RESTORE
  [void][QQWin.Api]::SetForegroundWindow($hwnd)
  Start-Sleep -Milliseconds 400
  if([QQWin.Api]::GetForegroundWindow() -ne $hwnd){ throw 'QQ 没抢到前台，拒绝盲发' }

  $all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants,
    [System.Windows.Automation.Condition]::TrueCondition)
  $editor = @($all | Where-Object { $_.Current.ClassName -match 'ExEditor-qq-msg-editor' })[0]
  if(-not $editor){ throw '找不到输入框' }
  $editor.SetFocus()
  Set-Clipboard -Value $Text
  (New-Object -ComObject WScript.Shell).SendKeys('^v')
  Start-Sleep -Milliseconds 700
  $got = ''
  try {
    $tp = $editor.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    $got = $tp.DocumentRange.GetText(-1)
  } catch { }
  if(-not $got.Trim()){ throw '文字没粘进输入框，已中止发送' }

  $scond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'send-msg')
  $send = $null
  for($i = 0; $i -lt 30 -and -not $send; $i++){
    $send = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $scond)
    if($send -and -not $send.Current.IsEnabled){ $send = $null }
    if(-not $send){ Start-Sleep -Milliseconds 100 }
  }
  if(-not $send){ throw '发送按钮不可用' }
  $send.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  Start-Sleep -Milliseconds 500
  "已发送：$Text"
}

function Get-QQEditorText {
  $win = Get-QQWindow
  $all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants,
    [System.Windows.Automation.Condition]::TrueCondition)
  $editor = @($all | Where-Object { $_.Current.ClassName -match 'ExEditor-qq-msg-editor' })[0]
  if(-not $editor){ return '' }
  try {
    $tp = $editor.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern)
    return ((($tp.DocumentRange.GetText(-1)) -replace '[\r\n]', ' ').Trim())
  } catch {
    return ''
  }
}

function Get-QQChatTitle {
  $win = Get-QQWindow
  $cond = New-Object System.Windows.Automation.PropertyCondition(
    [System.Windows.Automation.AutomationElement]::ClassNameProperty, 'chat-header__contact-name')
  for($i = 0; $i -lt 4; $i++){
    $e = $win.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if ($e -and $e.Current.Name) { return $e.Current.Name }
    Start-Sleep -Milliseconds 150
  }
  return ''
}