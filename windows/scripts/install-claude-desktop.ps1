<#
.SYNOPSIS
  Install the official Claude Desktop MSIX, reusing an existing packaged install.

.PARAMETER PackagePath
  An optional previously downloaded official MSIX. Its signature is verified.
  Without this parameter, downloads the current release for the host architecture.
#>
[CmdletBinding()]
param([string]$PackagePath)

$ErrorActionPreference = "Stop"

$package = Get-AppxPackage -Name "Claude" |
  Where-Object { $_.PackageFamilyName -eq "Claude_pzs8sxrjxfjjc" } |
  Sort-Object Version -Descending | Select-Object -First 1
if ($package) {
  Write-Host "  [+] Reusing Claude Desktop $($package.Version)." -ForegroundColor Green
  return $package
}

$downloaded = $false
try {
  if (-not $PackagePath) {
    $hostArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    $arch = switch ($hostArch) {
      "AMD64" { "x64" }
      "ARM64" { "arm64" }
      default { throw "Claude Desktop requires x64 or ARM64 Windows; found '$hostArch'." }
    }
    $PackagePath = Join-Path ([IO.Path]::GetTempPath()) "claude-desktop-$([guid]::NewGuid()).msix"
    $downloaded = $true
    Write-Host "  [*] Downloading the official Claude Desktop MSIX ($arch)..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri "https://claude.ai/api/desktop/win32/$arch/msix/latest/redirect" -OutFile $PackagePath -UseBasicParsing -TimeoutSec 300
  }

  $PackagePath = (Resolve-Path -LiteralPath $PackagePath).ProviderPath
  $signature = Get-AuthenticodeSignature -LiteralPath $PackagePath
  if ($signature.Status -ne "Valid" -or $signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O="?Anthropic, PBC"?(?:,|$)') {
    throw "Refusing to install: the MSIX does not have a valid Anthropic publisher signature."
  }

  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = [Security.Principal.WindowsPrincipal]::new($identity)
  if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Add-AppxPackage -Path $PackagePath -ErrorAction Stop
  } else {
    Write-Host "  [*] Approve the Windows administrator prompt to install Claude's packaged service." -ForegroundColor Cyan
    $shell = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $process = Start-Process -FilePath $shell -Verb RunAs -Wait -PassThru -ArgumentList @(
      "-NoProfile", "-File", "`"$PSCommandPath`"", "-PackagePath", "`"$PackagePath`""
    )
    if ($process.ExitCode -ne 0) { throw "Claude Desktop installation failed (exit $($process.ExitCode))." }
  }

  $package = Get-AppxPackage -Name "Claude" |
    Where-Object { $_.PackageFamilyName -eq "Claude_pzs8sxrjxfjjc" } |
    Sort-Object Version -Descending | Select-Object -First 1
  if (-not $package) {
    throw "Claude Desktop was not registered for this Windows account. Approve elevation with this account, or ask your administrator to deploy the MSIX."
  }
  Write-Host "  [+] Installed Claude Desktop $($package.Version)." -ForegroundColor Green
  return $package
} finally {
  if ($downloaded -and (Test-Path -LiteralPath $PackagePath)) {
    Remove-Item -LiteralPath $PackagePath -Force
  }
}
