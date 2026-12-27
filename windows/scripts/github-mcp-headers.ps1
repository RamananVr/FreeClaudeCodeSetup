$ErrorActionPreference = "Stop"
$gh = Get-Command gh -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $gh) {
  [Console]::Error.WriteLine("GitHub CLI is not installed or 'gh' is not on PATH.")
  exit 1
}
$output = @(& $gh.Source auth token 2>&1)
if ($LASTEXITCODE -ne 0 -or -not $output.Count -or [string]::IsNullOrWhiteSpace([string]$output[0])) {
  [Console]::Error.WriteLine("GitHub CLI is not authenticated. Run 'gh auth login'.")
  exit 1
}
[Console]::Out.Write((@{ Authorization = "Bearer $(([string]$output[0]).Trim())" } | ConvertTo-Json -Compress))
