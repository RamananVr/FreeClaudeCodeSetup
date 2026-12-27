<#
.SYNOPSIS
  Add optional user-scoped GitHub and Work IQ MCP connectors to Claude Code.
.DESCRIPTION
  Requires PowerShell 7 and Claude Code on PATH. Existing connectors are left
  unchanged; remove a named connector explicitly with claude mcp remove to replace it.
  GitHub uses gh's credential store via headersHelper, not a token in JSON.
.PARAMETER WorkIqClientId
  OAuth application client ID approved for your Work IQ deployment.
#>
[CmdletBinding()]
param(
  [switch]$GitHub,
  [switch]$WorkIq,
  [string]$WorkIqClientId,
  [ValidateRange(1, 65535)]
  [int]$WorkIqCallbackPort = 12798,
  [string]$InstallDir = (Join-Path $HOME ".omniroute")
)
$ErrorActionPreference = "Stop"
if (-not $GitHub -and -not $WorkIq) { throw "Select -GitHub and/or -WorkIq." }
if ($WorkIq -and [string]::IsNullOrWhiteSpace($WorkIqClientId)) {
  throw "-WorkIq requires -WorkIqClientId from your deployment administrator."
}
Get-Command claude -ErrorAction Stop | Out-Null
$configPath = Join-Path $(if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { $HOME }) ".claude.json"
$config = @{}
if (Test-Path -LiteralPath $configPath) {
  try { $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable }
  catch { throw "Invalid Claude user configuration; refusing to change it." }
  if ($config -isnot [System.Collections.IDictionary] -or
      ($config.Contains('mcpServers') -and $config.mcpServers -isnot [System.Collections.IDictionary])) {
    throw "Invalid Claude user configuration; refusing to change it."
  }
}
$existingServers = if ($config.mcpServers) { $config.mcpServers } else { @{} }
$servers = [ordered]@{}
if ($GitHub -and -not $existingServers.ContainsKey('github')) {
  Get-Command gh -CommandType Application -ErrorAction Stop | Out-Null
  $pwsh = (Get-Command pwsh -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
  $InstallDir = [IO.Path]::GetFullPath($InstallDir)
  $helper = Join-Path $InstallDir 'github-mcp-headers.ps1'
  if ($helper.Contains('"')) { throw "InstallDir must not contain double quotes." }
  New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'github-mcp-headers.ps1') -Destination $helper -Force
  $servers.github = @{
    type = 'http'
    url = 'https://api.githubcopilot.com/mcp/'
    headersHelper = "`"$pwsh`" -NoProfile -File `"$helper`""
  }
}
if ($WorkIq -and -not $existingServers.ContainsKey('workiq')) {
  $servers.workiq = @{
    type = 'http'
    url = 'https://workiq.svc.cloud.microsoft/mcp'
    oauth = @{ clientId = $WorkIqClientId; callbackPort = $WorkIqCallbackPort }
  }
}
if ($servers.Count -and (Test-Path -LiteralPath $configPath) -and -not (Test-Path -LiteralPath "$configPath.bak")) {
  Copy-Item -LiteralPath $configPath -Destination "$configPath.bak"
}
foreach ($name in $servers.Keys) {
  & claude mcp add-json --scope user $name ($servers[$name] | ConvertTo-Json -Depth 10 -Compress)
  if ($LASTEXITCODE -ne 0) { throw "Failed to register $name. Existing connectors were not removed." }
}
Write-Host "Optional connectors configured; existing entries preserved. Start a new Claude session and authenticate via /mcp."
