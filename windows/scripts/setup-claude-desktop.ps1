<#
.SYNOPSIS
  Install Claude Desktop and prepare an importable OmniRoute gateway profile.

.DESCRIPTION
  Requires an existing OmniRoute install. Starts the router if needed, syncs live
  Copilot models, and verifies inference before installing Desktop or writing the
  profile. Import the generated JSON using Claude's local configuration window.
  Does not edit registry policies or copy Claude's device-specific configLibrary.

.PARAMETER Model
  Default Claude model (default: github/claude-opus-5.5).

.PARAMETER ConfigPath
  Export location (default: $HOME\.omniroute\claude-desktop-gateway.json).
  Existing output is backed up once to .bak. A real gateway key is stored in
  plaintext here; use a private location outside the repository.

.PARAMETER NoLaunch
  Prepare the profile without opening Claude Desktop.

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
  [switch]$NoLaunch
)

$ErrorActionPreference = "Stop"
$Model = $Model -replace '^gh/', 'github/'
$ConfigPath = [IO.Path]::GetFullPath($ConfigPath)

Write-Host "`n=== Claude Desktop + OmniRoute setup ===`n" -ForegroundColor White
& (Join-Path $PSScriptRoot "start-omniroute.ps1") -Port $Port
if ($LASTEXITCODE -ne 0) { throw "OmniRoute could not start. Run setup-omniroute.ps1 first." }

$available = @(& (Join-Path $PSScriptRoot "refresh-models.ps1") -Port $Port -Connect -VerifyModel $Model -PassThru)
if ($LASTEXITCODE -ne 0) { throw "Copilot verification failed. Desktop configuration was not changed." }

$package = & (Join-Path $PSScriptRoot "install-claude-desktop.ps1")
if (-not $package.PackageFamilyName) { throw "Claude Desktop installation returned no registered package." }

$models = @()
foreach ($id in @($Model, "github/claude-sonnet-5.5", "github/claude-haiku-5.5")) {
  if ($id -notin $available) { continue }
  $tier = [regex]::Match($id, '/claude-(opus|sonnet|haiku|fable|mythos)-').Groups[1].Value
  if ($tier -in @($models | ForEach-Object { $_.anthropicFamilyTier })) { continue }
  $models += [ordered]@{ name = $id; anthropicFamilyTier = $tier; isFamilyDefault = $true }
}

$profile = [ordered]@{
  inferenceProvider = "gateway"
  inferenceCredentialKind = "static"
  inferenceGatewayBaseUrl = "http://localhost:$Port"
  inferenceGatewayAuthScheme = "bearer"
  inferenceGatewayApiKey = $(if ($env:OMNIROUTE_API_KEY) { $env:OMNIROUTE_API_KEY } else { "omniroute-no-auth" })
  inferenceModels = @($models)
}
$parent = Split-Path -Parent $ConfigPath
New-Item -ItemType Directory -Path $parent -Force | Out-Null
if ((Test-Path -LiteralPath $ConfigPath) -and -not (Test-Path -LiteralPath "$ConfigPath.bak")) {
  Copy-Item -LiteralPath $ConfigPath -Destination "$ConfigPath.bak"
}
[IO.File]::WriteAllText($ConfigPath, ($profile | ConvertTo-Json -Depth 6) + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))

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
Write-Host "`n  Existing saved Desktop configurations and managed policies are left unchanged."

if (-not $NoLaunch) {
  Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$($package.PackageFamilyName)!Claude"
}
