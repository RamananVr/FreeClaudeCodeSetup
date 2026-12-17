<#
.SYNOPSIS
  One-command bootstrap: install OmniRoute and route the default `claude` through it,
  then register the logon autostart task.

.DESCRIPTION
  Runs scripts\setup-omniroute.ps1 followed by scripts\install-autostart.ps1 so a fresh
  machine goes from nothing to a working `claude` (routed through OmniRoute -> Copilot) in
  a single command. Both child scripts are resolved relative to this file, so it works from
  wherever the repo is cloned. -Desktop additionally installs Claude Desktop and
  prepares its supported local gateway profile for import.

.PARAMETER Model
  Main model Claude Code should use (default: github/claude-opus-5.5).

.PARAMETER Port
  OmniRoute server port, applied to both setup and autostart (default: 20128).

.PARAMETER OmniRouteVersion
  OmniRoute package version to install (default: 3.8.55).

.PARAMETER X64NodeVersion
  On ARM64 hosts, the pinned x64 Node version auto-provisioned for OmniRoute
  (default: 22.22.2). Ignored on x64 hosts.

.PARAMETER NoAutostart
  Run setup only; skip registering the logon task.

.PARAMETER NoLaunch
  Do not open Claude Code or Claude Desktop after setup.

.PARAMETER Desktop
  Also install Claude Desktop and prepare an importable gateway profile.
  Opens Desktop instead of an interactive CLI session unless -NoLaunch is set.

.PARAMETER NoWebSearch
  Omit the local MCP web-search connectors and backend checks for Code and Desktop.

.PARAMETER AcceptRoutingChange
  Skip the interactive confirmation pause before routing the default `claude`.

.PARAMETER RefreshFeedAuth
  Refresh the Azure Artifacts feed token before installing (fixes TLS/401 errors).

.EXAMPLE
  pwsh -File .\bootstrap.ps1

.EXAMPLE
  pwsh -File .\bootstrap.ps1 -Model github/claude-opus-5.5 -NoLaunch
#>
[CmdletBinding()]
param(
  [string]$Model = "github/claude-opus-5.5",
  [int]$Port = 20128,
  [string]$OmniRouteVersion = "3.8.55",
  [string]$X64NodeVersion = "22.22.2",
  [switch]$NoAutostart,
  [switch]$NoLaunch,
  [switch]$Desktop,
  [switch]$NoWebSearch,
  [switch]$AcceptRoutingChange,
  [switch]$RefreshFeedAuth
)

$ErrorActionPreference = "Stop"

$scripts   = Join-Path $PSScriptRoot "scripts"
$setup     = Join-Path $scripts "setup-omniroute.ps1"
$autostart = Join-Path $scripts "install-autostart.ps1"
$desktopSetup = Join-Path $scripts "setup-claude-desktop.ps1"
foreach ($s in @($setup, $autostart)) {
  if (-not (Test-Path $s)) { throw "Required script not found: $s" }
}
if ($Desktop -and -not (Test-Path $desktopSetup)) { throw "Required script not found: $desktopSetup" }
$stepCount = if ($Desktop) { 3 } else { 2 }

Write-Host "`n=== OmniRoute bootstrap ===`n" -ForegroundColor White

# --- 1. Setup ---------------------------------------------------------------
$setupArgs = @{
  Model = $Model
  Port = $Port
  OmniRouteVersion = $OmniRouteVersion
  X64NodeVersion = $X64NodeVersion
}
if ($NoLaunch)            { $setupArgs.NoLaunch = $true }
if ($AcceptRoutingChange) { $setupArgs.AcceptRoutingChange = $true }
if ($RefreshFeedAuth)     { $setupArgs.RefreshFeedAuth = $true }
if ($NoWebSearch)         { $setupArgs.NoWebSearch = $true }
# Always suppress the interactive launch until autostart is registered; re-launch after.
$deferLaunch = -not $NoLaunch -and (-not $NoAutostart -or $Desktop)
if ($deferLaunch) { $setupArgs.NoLaunch = $true }

Write-Host "[1/$stepCount] Running setup-omniroute.ps1..." -ForegroundColor Cyan
& $setup @setupArgs
if ($LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) { throw "setup-omniroute.ps1 failed (exit $LASTEXITCODE)." }

# --- 2. Autostart -----------------------------------------------------------
if ($NoAutostart) {
  Write-Host "[2/$stepCount] -NoAutostart set; skipping logon task registration." -ForegroundColor Yellow
} else {
  Write-Host "[2/$stepCount] Registering logon autostart task..." -ForegroundColor Cyan
  & $autostart -Port $Port
}

if ($Desktop) {
  Write-Host "[3/3] Installing Claude Desktop and preparing its gateway profile..." -ForegroundColor Cyan
  & $desktopSetup -Port $Port -Model $Model -NoLaunch:$NoLaunch -NoWebSearch:$NoWebSearch
}

Write-Host "`n=== Bootstrap complete ===" -ForegroundColor Green
Write-Host "  Launch: claude"
if ($Desktop) { Write-Host "  Desktop: import the generated profile using the instructions above." }

# Re-open the interactive session we deferred above.
if ($deferLaunch -and -not $Desktop) {
  Write-Host "`nLaunching Claude Code (routed through OmniRoute)..." -ForegroundColor Cyan
  & claude
}
