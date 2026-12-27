<#
.SYNOPSIS
  Export reusable Work IQ connector preferences for Desktop setup.
.DESCRIPTION
  Does not read Desktop credentials or modify its saved profiles. Supply your
  approved OAuth client ID and scope. OmniRouteWebSearch is generated separately
  by setup-claude-desktop.ps1 with this machine's executable and script paths.
  Existing connector preferences are preserved, with Work IQ replaced by name.
.PARAMETER CoworkEgressAllowedHosts
  Optional explicit egress allowlist. Omit to preserve existing preferences.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$WorkIqClientId,
  [Parameter(Mandatory)]
  [ValidateNotNullOrEmpty()]
  [string]$WorkIqScope,
  [ValidateRange(1, 65535)]
  [int]$WorkIqCallbackPort = 12798,
  [string[]]$CoworkEgressAllowedHosts,
  [string]$ConfigPath = (Join-Path $HOME '.omniroute\desktop-additional.json')
)
$ErrorActionPreference = 'Stop'
foreach ($value in @($WorkIqClientId, $WorkIqScope)) {
  if ([string]::IsNullOrWhiteSpace($value) -or $value -match '[<>]') {
    throw 'Supply an approved OAuth client ID and scope, not placeholder values.'
  }
}
$ConfigPath = [IO.Path]::GetFullPath($ConfigPath)
$preferences = @{}
if (Test-Path -LiteralPath $ConfigPath) {
  try { $preferences = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json -AsHashtable }
  catch { throw 'Invalid preferences JSON; refusing to change it.' }
}
if ($preferences -isnot [System.Collections.IDictionary] -or
    @($preferences.Keys | Where-Object { $_ -notin @('managedMcpServers', 'coworkEgressAllowedHosts') }).Count) {
  throw 'Expected connector/egress preferences, not a full Desktop profile.'
}
if ($preferences.Contains('managedMcpServers') -and $preferences.managedMcpServers -isnot [array]) {
  throw 'managedMcpServers must be an array.'
}
if ($preferences.Contains('coworkEgressAllowedHosts') -and
    ($preferences.coworkEgressAllowedHosts -isnot [array] -or
     @($preferences.coworkEgressAllowedHosts | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count)) {
  throw 'coworkEgressAllowedHosts must be an array of nonempty host strings.'
}
foreach ($server in $preferences.managedMcpServers) {
  if ($server -isnot [System.Collections.IDictionary] -or
      $server.name -isnot [string] -or [string]::IsNullOrWhiteSpace($server.name)) {
    throw 'Existing connectors must have names.'
  }
}
if ($PSBoundParameters.ContainsKey('CoworkEgressAllowedHosts')) {
  if (@($CoworkEgressAllowedHosts | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count) {
    throw 'Egress hosts must not be blank.'
  }
  $preferences.coworkEgressAllowedHosts = @($CoworkEgressAllowedHosts)
}
$preferences.managedMcpServers = @(
  $preferences.managedMcpServers | Where-Object { $null -ne $_ -and $_.name -ne 'Work IQ' }
) + @([ordered]@{
  name = 'Work IQ'
  transport = 'http'
  url = 'https://workiq.svc.cloud.microsoft/mcp'
  oauth = [ordered]@{
    mode = 'byo'
    clientId = $WorkIqClientId
    authorizationServer = @('https://login.microsoftonline.com/organizations/v2.0')
    scope = $WorkIqScope
    omitResource = $true
    callbackHost = 'localhost'
    callbackPort = $WorkIqCallbackPort
  }
})
New-Item -ItemType Directory -Path (Split-Path -Parent $ConfigPath) -Force | Out-Null
if ((Test-Path -LiteralPath $ConfigPath) -and -not (Test-Path -LiteralPath "$ConfigPath.bak")) {
  Copy-Item -LiteralPath $ConfigPath -Destination "$ConfigPath.bak"
}
[IO.File]::WriteAllText($ConfigPath, ($preferences | ConvertTo-Json -Depth 30) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
Write-Host "Desktop connector preferences exported to $ConfigPath (not applied)."
