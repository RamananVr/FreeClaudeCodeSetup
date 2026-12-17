[CmdletBinding()]
param(
  [int]$Port = 20128,
  [string]$StageDir = (Join-Path $env:USERPROFILE "omniroute-stage"),
  [switch]$ListOnly,
  [switch]$Connect,
  [string]$VerifyModel,
  [switch]$PassThru
)
$ErrorActionPreference = "Stop"
function Info($m) { Write-Host "[*] $m" }
function Warn($m) { Write-Host "[!] $m" -ForegroundColor Yellow }

$omni = Get-Command omniroute -ErrorAction SilentlyContinue
if (-not $omni) {
  Warn "omniroute is not on PATH. Run setup-omniroute.ps1 first."
  exit 1
}

function Invoke-OmniJson([string[]]$CommandArgs) {
  $raw = (& $omni.Source --quiet --output json --base-url "http://localhost:$Port" @CommandArgs | Out-String)
  if ($LASTEXITCODE -ne 0) { throw "OmniRoute command failed: $($CommandArgs -join ' ')" }
  $jsonStart = $raw.IndexOf('{')
  if ($jsonStart -lt 0) { throw "OmniRoute returned no JSON object." }
  $response = $raw.Substring($jsonStart) | ConvertFrom-Json
  if ($response.error) { throw "OmniRoute API error: $($response.error | ConvertTo-Json -Compress -Depth 5)" }
  if ($response.ok -eq $false) { throw "OmniRoute rejected the model sync." }
  return $response
}

function Get-CopilotConnections {
  $response = Invoke-OmniJson @("api", "providers", "get-api-providers")
  if ($null -eq $response.connections) { throw "OmniRoute returned no provider inventory." }
  $response.connections | Where-Object { $_.isActive -and $_.provider -match '^(gh|github)$' }
}

try {
  if ($ListOnly -and ($Connect -or $VerifyModel)) { throw "-ListOnly cannot connect or verify inference." }
  $connections = @(Get-CopilotConnections)
  if ($connections.Count -eq 0 -and $Connect) {
    Warn "Connect GitHub Copilot at http://localhost:$Port/dashboard/oauth (Providers/OAuth -> GitHub Copilot -> Connect)."
    if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
      Start-Process "http://localhost:$Port/dashboard/oauth"
      Read-Host "Press ENTER after GitHub Copilot is connected" | Out-Null
      $connections = @(Get-CopilotConnections)
    }
  }
  if ($connections.Count -eq 0) {
    throw "No active GitHub Copilot connection. Connect at http://localhost:$Port/dashboard/oauth, then re-run."
  }

  $catalog = @(
    foreach ($connection in $connections) {
      if (-not $ListOnly) {
        Info "Syncing live models for Copilot connection $($connection.id)..."
        $sync = Invoke-OmniJson @("api", "providers", "post-api-providers-id-sync-models", "--id", $connection.id)
        if ($sync.ok -ne $true -or $sync.source -ne "api") {
          throw "Copilot did not return a live model catalog. Check the connection and re-run."
        }
      }
      $response = Invoke-OmniJson @("api", "providers", "get-api-providers-id-models", "--id", $connection.id)
      if ($response.source -notin @("api", "cache")) {
        throw "Only a bundled model catalog is available. Run refresh-models.ps1 without -ListOnly to sync live models."
      }
      if ($null -eq $response.models) { throw "Copilot returned no model inventory." }
      foreach ($model in $response.models) {
        if (-not $model.id) { throw "Copilot returned a model without an id." }
        "github/$($model.id -replace '^(gh|github)/', '')"
      }
    }
  ) | Sort-Object -Unique
  $catalog = @($catalog)
  if ($catalog.Count -eq 0) { throw "No Copilot models were discovered. Check the provider connection." }
  Info "$(if ($ListOnly) { 'Cached' } else { 'Live' }) Copilot models ($($catalog.Count)):"
  $catalog | ForEach-Object { Write-Host "    $_" }

  if ($VerifyModel) {
    $VerifyModel = $VerifyModel -replace '^gh/', 'github/'
    if ($VerifyModel -notin $catalog) {
      throw "Model '$VerifyModel' is not in the live Copilot catalog. Re-run setup with -Model <id> from the list above."
    }
    Info "Sending a minimal inference request to verify $VerifyModel..."
    $key = if ($env:OMNIROUTE_API_KEY) { $env:OMNIROUTE_API_KEY } else { "omniroute-no-auth" }
    $headers = @{ Authorization = "Bearer $key"; "x-api-key" = $key; "anthropic-version" = "2023-06-01" }
    $body = @{
      model = $VerifyModel
      max_tokens = 16
      messages = @(@{ role = "user"; content = "Reply with exactly OK." })
    } | ConvertTo-Json -Depth 5
    try {
      $result = Invoke-RestMethod -Uri "http://localhost:$Port/v1/messages" -Method Post -Headers $headers -ContentType "application/json" -Body $body -TimeoutSec 90
    } catch {
      throw "Inference failed for '$VerifyModel': $($_.Exception.Message) $($_.ErrorDetails.Message)"
    }
    if ($result.type -ne "message" -or -not @($result.content | Where-Object { $_.type -eq "text" -and $_.text }).Count) {
      throw "Inference returned no text for '$VerifyModel'. Check the provider and model before retrying setup."
    }
    Info "Inference verified for $VerifyModel."
  }
  if ($PassThru) { $catalog }
} catch {
  Warn $_.Exception.Message
  exit 1
}
exit 0
