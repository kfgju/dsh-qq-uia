param(
  [ValidateSet('list', 'read', 'send', 'chats', 'focus', 'draft')][string]$Action = 'list',
  [string]$Chat = '',
  [int]$Count = 20,
  [string]$Text = ''
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$here = Split-Path -Parent $PSCommandPath
. (Join-Path $here 'qq-uia.ps1')

function Out-Json($obj) {
  Write-Output ($obj | ConvertTo-Json -Depth 6 -Compress)
}

try {
  switch ($Action) {
    'list' {
      $items = @(Get-QQConversations | ForEach-Object { @{ name = $_.Name; preview = $_.Preview } })
      Out-Json @{ conversations = $items }
    }
    'read' {
      if ($Chat) { try { Open-QQChat -Name $Chat | Out-Null } catch { } }
      $title = Get-QQChatTitle
      $items = @(Get-QQMessages -Count $Count | ForEach-Object { @{ from = $_.From; text = $_.Text } })
      Out-Json @{ chat = $title; messages = $items }
    }
    'chats' {
      $title = Get-QQChatTitle
      $items = @(Get-QQConversations | ForEach-Object { @{ name = $_.Name; preview = $_.Preview; unread = $_.Unread } })
      Out-Json @{ chat = $title; conversations = $items }
    }
    'draft' {
      Out-Json @{ text = (Get-QQEditorText) }
    }
    'focus' {
      if ($Chat) { Open-QQChat -Name $Chat | Out-Null }
      Out-Json @{ chat = (Get-QQChatTitle) }
    }
    'send' {
      if ($Chat) { Open-QQChat -Name $Chat | Out-Null }
      Send-QQMessage -Text $Text | Out-Null
      Out-Json @{ chat = $Chat; sent = $Text }
    }
  }
}
catch {
  Out-Json @{ ok = $false; error = $_.Exception.Message }
}
