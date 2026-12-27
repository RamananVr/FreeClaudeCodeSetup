<#
.SYNOPSIS
  Install Claude Desktop and prepare an importable OmniRoute gateway profile.

.DESCRIPTION
  Requires an existing OmniRoute install. Starts the router if needed, syncs live
  Copilot models, and verifies inference before installing Desktop or writing the
  profile. Includes a local MCP web-search connector unless -NoWebSearch is set.
  Import the generated JSON using Claude's local configuration window.
  Does not edit registry policies or copy Claude's device-specific configLibrary.

.PARAMETER Model
  Default Claude model (default: github/claude-opus-5.5).

.PARAMETER ConfigPath
  Export location (default: $HOME\.omniroute\claude-desktop-gateway.json).
  Existing output is backed up once to .bak. A real gateway key is stored in
  plaintext here; use a private location outside the repository.

.PARAMETER NoLaunch
  Prepare the profile without opening Claude Desktop.

.PARAMETER NoWebSearch
  Omit the local MCP search connector and its live backend check.

.PARAMETER AdditionalConfigPath
  Optional JSON object containing managedMcpServers and/or coworkEgressAllowedHosts.
  Merges connectors by name and replaces the egress allowlist when supplied.
  Existing export settings and unrelated connectors are preserved.

.EXAMPLE
  pwsh -File .\setup-claude-desktop.ps1
#>
[CmdletBinding()]
param(
  [ValidatePattern('^(gh|github)/claude-(opus|sonnet|haiku|fable|mythos)-[a-zA-Z0-9._-]+$')]
  [string]$Model = "github/claude-opus-5.5",
  [ValidateRange(1, 65535)]
  [int]$Port = 20128,
  [string]$ConfigPath = (Join-Path $HOME ".omniroute\claude-desktop-gateway.json"),
  [string]$AdditionalConfigPath,
  [switch]$NoLaunch,
  [switch]$NoWebSearch
)

$ErrorActionPreference = "Stop"
$Model = $Model -replace '^gh/', 'github/'
$ConfigPath = [IO.Path]::GetFullPath($ConfigPath)

function Read-ProfileObject([string]$Path) {
  try { $value = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable }
  catch { throw "Invalid JSON in '$Path'; configuration was not changed." }
  if ($value -isnot [System.Collections.IDictionary]) { throw "Expected a JSON object in '$Path'." }
  return $value
}

function Test-ExtraSettings($Value) {
  if ($Value.Contains('managedMcpServers')) {
    if ($Value.managedMcpServers -isnot [array]) { throw "managedMcpServers must be an array." }
    $names = @{}
    foreach ($server in $Value.managedMcpServers) {
      if ($server -isnot [System.Collections.IDictionary] -or
          $server.name -isnot [string] -or [string]::IsNullOrWhiteSpace($server.name) -or
          $server.transport -notin @('stdio', 'http', 'sse')) {
        throw "Each managed MCP server must have a name and a supported transport."
      }
      if ($names.ContainsKey($server.name)) { throw "Duplicate managed MCP server: $($server.name)" }
      $names[$server.name] = $true
      if ($server.transport -eq 'stdio') {
        if ($server.command -isnot [string] -or [string]::IsNullOrWhiteSpace($server.command)) {
          throw "A stdio MCP server requires a command."
        }
      } else {
        $uri = $null
        if (-not [Uri]::TryCreate($server.url, [UriKind]::Absolute, [ref]$uri) -or
            $uri.Scheme -notin @('http', 'https')) { throw "A remote MCP server requires an HTTP(S) URL." }
      }
    }
  }
  if ($Value.Contains('coworkEgressAllowedHosts') -and
      ($Value.coworkEgressAllowedHosts -isnot [array] -or
       @($Value.coworkEgressAllowedHosts | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count)) {
    throw "coworkEgressAllowedHosts must be an array of nonempty host strings."
  }
}

$existing = if (Test-Path -LiteralPath $ConfigPath) { Read-ProfileObject $ConfigPath } else { @{} }
Test-ExtraSettings $existing
$additional = @{}
if ($AdditionalConfigPath) {
  $additional = Read-ProfileObject $AdditionalConfigPath
  foreach ($field in $additional.Keys) {
    if ($field -notin @('managedMcpServers', 'coworkEgressAllowedHosts')) {
      throw "Unsupported additional configuration field: $field"
    }
  }
  Test-ExtraSettings $additional
}

Write-Host "`n=== Claude Desktop + OmniRoute setup ===`n" -ForegroundColor White
& (Join-Path $PSScriptRoot "start-omniroute.ps1") -Port $Port
if ($LASTEXITCODE -ne 0) { throw "OmniRoute could not start. Run setup-omniroute.ps1 first." }

$available = @(& (Join-Path $PSScriptRoot "refresh-models.ps1") -Port $Port -Connect -VerifyModel $Model -PassThru)
if ($LASTEXITCODE -ne 0) { throw "Copilot verification failed. Desktop configuration was not changed." }

$parent = Split-Path -Parent $ConfigPath
$key = if ($env:OMNIROUTE_API_KEY) { $env:OMNIROUTE_API_KEY } else { "omniroute-no-auth" }
if (-not $NoWebSearch) {
  $node = (Get-Command node.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
  $searchSource = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..\shared\omniroute-search-mcp.mjs"))
  $searchScript = Join-Path $parent "desktop-search-mcp.mjs"
  if (-not (Test-Path -LiteralPath $searchSource)) { throw "Search connector not found: $searchSource" }
  if ($ConfigPath -eq $searchScript) { throw "ConfigPath must not overwrite desktop-search-mcp.mjs." }
  Write-Host "  [*] Verifying the keyless web-search backend through OmniRoute..." -ForegroundColor Cyan
  try {
    $search = Invoke-RestMethod -Uri "http://localhost:$Port/v1/search" -Method Post `
      -Headers @{ Authorization = "Bearer $key"; "x-api-key" = $key } -ContentType "application/json" `
      -Body (@{ query = "NASA Artemis news"; provider = "keenable-search"; max_results = 1 } | ConvertTo-Json) -TimeoutSec 20
    if (-not @($search.results | Where-Object { $_.url -match '^https?://' }).Count) {
      throw "The search backend returned no source URLs."
    }
  } catch {
    throw "Web-search verification failed: $($_.Exception.Message) Re-run with -NoWebSearch to prepare an inference-only profile."
  }
}

$package = & (Join-Path $PSScriptRoot "install-claude-desktop.ps1")
if (-not $package.PackageFamilyName) { throw "Claude Desktop installation returned no registered package." }

$models = @()
foreach ($id in @($Model, "github/claude-sonnet-5.5", "github/claude-haiku-5.5")) {
  if ($id -notin $available) { continue }
  $tier = [regex]::Match($id, '/claude-(opus|sonnet|haiku|fable|mythos)-').Groups[1].Value
  if ($tier -in @($models | ForEach-Object { $_.anthropicFamilyTier })) { continue }
  $models += [ordered]@{ name = $id; anthropicFamilyTier = $tier; isFamilyDefault = $true }
}

$profile = [ordered]@{}
foreach ($field in $existing.Keys) { $profile[$field] = $existing[$field] }
$profile.inferenceProvider = "gateway"
$profile.inferenceCredentialKind = "static"
$profile.inferenceGatewayBaseUrl = "http://localhost:$Port"
$profile.inferenceGatewayAuthScheme = "bearer"
$profile.inferenceGatewayApiKey = $key
$profile.inferenceModels = @($models)
$servers = [ordered]@{}
foreach ($server in @($existing.managedMcpServers) + @($additional.managedMcpServers)) {
  if ($null -ne $server -and $server.name -ne 'OmniRouteWebSearch') { $servers[$server.name] = $server }
}
if ($additional.Contains('coworkEgressAllowedHosts')) {
  $profile.coworkEgressAllowedHosts = $additional.coworkEgressAllowedHosts
}
New-Item -ItemType Directory -Path $parent -Force | Out-Null
if (-not $NoWebSearch) {
  if ($searchSource -ne $searchScript) { Copy-Item -LiteralPath $searchSource -Destination $searchScript -Force }
  $servers['OmniRouteWebSearch'] = [ordered]@{
    name = "OmniRouteWebSearch"
    transport = "stdio"
    command = $node
    args = @($searchScript, $ConfigPath)
    toolPolicy = @{ web_search = "allow" }
  }
  # Copilot rejects Anthropic's server-side search tool; use the local MCP tool instead.
  $profile.disabledBuiltinTools = @(@($existing.disabledBuiltinTools) + @("WebSearch") |
    Where-Object { $null -ne $_ } | Select-Object -Unique)
} else {
  $profile.disabledBuiltinTools = @($existing.disabledBuiltinTools | Where-Object { $null -ne $_ -and $_ -ne 'WebSearch' })
}
$profile.managedMcpServers = @($servers.Values)
if ((Test-Path -LiteralPath $ConfigPath) -and -not (Test-Path -LiteralPath "$ConfigPath.bak")) {
  Copy-Item -LiteralPath $ConfigPath -Destination "$ConfigPath.bak"
}
[IO.File]::WriteAllText($ConfigPath, ($profile | ConvertTo-Json -Depth 30) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))

Write-Host "`n  [+] Gateway verified; Desktop profile prepared (not applied):" -ForegroundColor Green
Write-Host "      $ConfigPath"
if ($env:OMNIROUTE_API_KEY) {
  Write-Warning "The exported profile contains your gateway API key in plaintext. Keep it private and do not commit it."
}
Write-Host "`n  Complete the supported local setup in Claude Desktop:"
Write-Host "  1. Do not sign in to Anthropic. Open Menu > Help > Troubleshooting > Enable Developer Mode."
Write-Host "     Save any ongoing work first: enabling Developer Mode may restart Desktop."
Write-Host "  2. Open Developer > Configure Third-Party Inference."
Write-Host "  3. In the configuration picker, choose Import configuration and select the JSON above."
Write-Host "  4. Click Test connection, then Apply Changes and Relaunch now."
Write-Host "  5. Confirm the model is $Model and send: Reply with exactly OMNIROUTE_DESKTOP_OK."
if (-not $NoWebSearch) {
  Write-Host "  6. Confirm OmniRouteWebSearch appears under Connectors, then ask for current news with source links."
  Write-Host "     Search uses Keenable through OmniRoute. Desktop starts the local MCP connector automatically."
  Write-Host "     Keep the exported JSON and desktop-search-mcp.mjs in their current location."
}
Write-Host "`n  Existing saved Desktop configurations and managed policies are left unchanged."

if (-not $NoLaunch) {
  Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$($package.PackageFamilyName)!Claude"
}
