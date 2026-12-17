<#
.SYNOPSIS
  Verify OmniRoute search and register its local MCP connector for Claude Code.

.DESCRIPTION
  Requires configured Claude routing. Preserves unrelated settings and MCP servers,
  backs up existing JSON once, and disables only unsupported native WebSearch.
#>
[CmdletBinding()]
param(
  [string]$SettingsPath,
  [string]$InstallDir
)
$ErrorActionPreference = "Stop"
if (-not $SettingsPath) {
  $configDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME ".claude" }
  $SettingsPath = Join-Path $configDir "settings.json"
}
if (-not $InstallDir) { $InstallDir = Join-Path $HOME ".omniroute" }
$helper = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..\shared\configure-claude-search.mjs"))
& node $helper $SettingsPath $InstallDir
if ($LASTEXITCODE -ne 0) { throw "Claude Code search setup failed. Resolve the error above, or use -NoWebSearch for an inference-only install." }
