$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$root = Join-Path ([IO.Path]::GetTempPath()) ("claude-config-test-" + [guid]::NewGuid())
$oldConfigDir = $env:CLAUDE_CONFIG_DIR
$oldKey = $env:OMNIROUTE_API_KEY
function Assert($Condition, [string]$Message) {
  if (-not $Condition) { throw $Message }
}
function Write-Json([string]$Path, $Value) {
  [IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 30))
}
try {
  $scripts = Join-Path $root 'windows\scripts'
  $shared = Join-Path $root 'shared'
  New-Item -ItemType Directory -Path $scripts, $shared -Force | Out-Null
  Copy-Item -LiteralPath (Join-Path $repo 'windows\scripts\setup-claude-desktop.ps1') -Destination $scripts
  Copy-Item -LiteralPath (Join-Path $repo 'shared\omniroute-search-mcp.mjs') -Destination $shared
  [IO.File]::WriteAllText((Join-Path $scripts 'start-omniroute.ps1'), '$global:LASTEXITCODE = 0')
  [IO.File]::WriteAllText((Join-Path $scripts 'refresh-models.ps1'), '$global:LASTEXITCODE = 0; "github/claude-opus-5.5"; "github/claude-sonnet-5.5"')
  [IO.File]::WriteAllText((Join-Path $scripts 'install-claude-desktop.ps1'), '[pscustomobject]@{PackageFamilyName = "test-package"}')
  function Invoke-RestMethod { return @{ results = @(@{ url = 'https://example.com' }) } }
  $env:OMNIROUTE_API_KEY = $null
  $profilePath = Join-Path $root 'profile.json'
  $extraPath = Join-Path $root 'additional.json'
  $oldServer = @{ name = 'Work IQ'; transport = 'http'; url = 'https://example.com/mcp'; oauth = @{ mode = 'byo'; scope = 'original' } }
  $original = @{
    managedMcpServers = @($oldServer, @{ name = 'Other'; transport = 'stdio'; command = 'other.exe' })
    disabledBuiltinTools = @('Unrelated')
    coworkEgressAllowedHosts = @('example.com')
    unrelated = @{ nested = @{ retained = $true } }
  }
  Write-Json $profilePath $original
  $newServer = @{ name = 'Work IQ'; transport = 'http'; url = 'https://example.com/mcp'; oauth = @{ mode = 'byo'; scope = 'updated'; authorizationServer = @('https://example.com/oauth') } }
  Write-Json $extraPath @{ managedMcpServers = @($newServer); coworkEgressAllowedHosts = @() }
  & (Join-Path $scripts 'setup-claude-desktop.ps1') -ConfigPath $profilePath -AdditionalConfigPath $extraPath -NoLaunch
  $profile = Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json -AsHashtable
  Assert ($profile.managedMcpServers.Count -eq 3) 'Desktop connector merge lost a server.'
  Assert (($profile.managedMcpServers | Where-Object name -eq 'Work IQ').oauth.scope -eq 'updated') 'OAuth fields were not merged.'
  Assert ($profile.coworkEgressAllowedHosts.Count -eq 0) 'Explicit empty egress list was ignored.'
  Assert ($profile.unrelated.nested.retained) 'Unrelated export settings were lost.'
  Assert ('Unrelated' -in $profile.disabledBuiltinTools -and 'WebSearch' -in $profile.disabledBuiltinTools) 'Disabled tool merge failed.'
  Assert ($profile.inferenceModels.Count -eq 2) 'Unavailable models were included.'
  $first = Get-Content -LiteralPath $profilePath -Raw
  & (Join-Path $scripts 'setup-claude-desktop.ps1') -ConfigPath $profilePath -NoLaunch
  Assert ((Get-Content -LiteralPath $profilePath -Raw) -eq $first) 'Desktop regeneration is not idempotent.'
  & (Join-Path $scripts 'setup-claude-desktop.ps1') -ConfigPath $profilePath -NoLaunch -NoWebSearch
  $profile = Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json -AsHashtable
  Assert ($profile.managedMcpServers.Count -eq 2) 'NoWebSearch removed unrelated connectors.'
  Assert ('Unrelated' -in $profile.disabledBuiltinTools -and 'WebSearch' -notin $profile.disabledBuiltinTools) 'NoWebSearch changed unrelated tool policy.'
  $before = Get-Content -LiteralPath $profilePath -Raw
  Write-Json $extraPath @{ managedMcpServers = @(@{ name = 'Bad'; transport = 'http'; url = 'file:///bad' }) }
  $failed = $false
  try { & (Join-Path $scripts 'setup-claude-desktop.ps1') -ConfigPath $profilePath -AdditionalConfigPath $extraPath -NoLaunch }
  catch { $failed = $true }
  Assert $failed 'Invalid additional configuration was accepted.'
  Assert ((Get-Content -LiteralPath $profilePath -Raw) -eq $before) 'Invalid input changed the export.'
  Assert ((Get-Content -LiteralPath "$profilePath.bak" -Raw | ConvertFrom-Json -AsHashtable).unrelated.nested.retained) 'Original export backup was lost.'

  $exporter = Join-Path $repo 'windows\scripts\export-claude-desktop-preferences.ps1'
  $preferencesPath = Join-Path $root 'preferences.json'
  & $exporter -WorkIqClientId 'test-client' -WorkIqScope 'test-scope' -ConfigPath $preferencesPath
  $preferences = Get-Content -LiteralPath $preferencesPath -Raw | ConvertFrom-Json -AsHashtable
  Assert ($preferences.managedMcpServers.Count -eq 1 -and
    $preferences.managedMcpServers[0].oauth.clientId -eq 'test-client' -and
    $preferences.managedMcpServers[0].oauth.scope -eq 'test-scope') 'Work IQ preference export failed.'
  Assert (-not $preferences.Contains('coworkEgressAllowedHosts') -and
    -not $preferences.Contains('inferenceGatewayApiKey')) 'Preference export introduced gateway credentials or an egress default.'
  $preferences.managedMcpServers += @{ name = 'Other'; transport = 'stdio'; command = 'other.exe' }
  $preferences.coworkEgressAllowedHosts = @('example.com')
  Write-Json $preferencesPath $preferences
  & $exporter -WorkIqClientId 'updated-client' -WorkIqScope 'updated-scope' -ConfigPath $preferencesPath
  $updated = Get-Content -LiteralPath $preferencesPath -Raw | ConvertFrom-Json -AsHashtable
  Assert ($updated.managedMcpServers.Count -eq 2 -and
    ($updated.managedMcpServers | Where-Object name -eq 'Work IQ').oauth.clientId -eq 'updated-client' -and
    $updated.coworkEgressAllowedHosts[0] -eq 'example.com') 'Preference regeneration lost existing settings.'
  & $exporter -WorkIqClientId 'updated-client' -WorkIqScope 'updated-scope' -ConfigPath $preferencesPath -CoworkEgressAllowedHosts @()
  Assert ((Get-Content $preferencesPath -Raw | ConvertFrom-Json -AsHashtable).coworkEgressAllowedHosts.Count -eq 0) 'Explicit empty preference egress list was ignored.'
  & (Join-Path $scripts 'setup-claude-desktop.ps1') -ConfigPath $profilePath -AdditionalConfigPath $preferencesPath -NoLaunch
  $imported = Get-Content $profilePath -Raw | ConvertFrom-Json -AsHashtable
  Assert (($imported.managedMcpServers | Where-Object name -eq 'Work IQ').oauth.scope -eq 'updated-scope' -and
    @($imported.managedMcpServers | Where-Object name -eq 'OmniRouteWebSearch').Count -eq 1) 'Exported preferences did not integrate with Desktop setup.'
  foreach ($bad in @(@{ inferenceGatewayApiKey = 'fixture-key' }, @{ managedMcpServers = @($null) })) {
    Write-Json $preferencesPath $bad
    $before = Get-Content $preferencesPath -Raw
    $failed = $false
    try { & $exporter -WorkIqClientId 'test-client' -WorkIqScope 'test-scope' -ConfigPath $preferencesPath }
    catch { $failed = $true }
    Assert $failed 'Invalid preference export input was accepted.'
    Assert ((Get-Content $preferencesPath -Raw) -eq $before) 'Invalid preference input was changed.'
  }
  Remove-Item -LiteralPath $preferencesPath
  $failed = $false
  try { & $exporter -WorkIqClientId '<placeholder>' -WorkIqScope 'test-scope' -ConfigPath $preferencesPath }
  catch { $failed = $true }
  Assert ($failed -and -not (Test-Path $preferencesPath)) 'Placeholder OAuth settings created preferences.'

  $env:CLAUDE_CONFIG_DIR = $root
  $userPath = Join-Path $root '.claude.json'
  function claude {
    $config = if (Test-Path -LiteralPath $userPath) { Get-Content -LiteralPath $userPath -Raw | ConvertFrom-Json -AsHashtable } else { @{ mcpServers = @{} } }
    if (-not $config.mcpServers) { $config.mcpServers = @{} }
    $config.mcpServers[$args[4]] = $args[5] | ConvertFrom-Json -AsHashtable
    Write-Json $userPath $config
    $global:LASTEXITCODE = 0
  }
  $connectorScript = Join-Path $repo 'windows\scripts\configure-claude-connectors.ps1'
  & $connectorScript -WorkIq -WorkIqClientId 'test-client'
  $user = Get-Content -LiteralPath $userPath -Raw | ConvertFrom-Json -AsHashtable
  Assert ($user.mcpServers.workiq.oauth.clientId -eq 'test-client') 'Work IQ registration failed.'
  $first = Get-Content -LiteralPath $userPath -Raw
  & $connectorScript -WorkIq -WorkIqClientId 'different-client'
  Assert ((Get-Content -LiteralPath $userPath -Raw) -eq $first) 'Existing Work IQ connector was replaced.'
  $failed = $false
  try { & $connectorScript -WorkIq }
  catch { $failed = $true }
  Assert $failed 'Work IQ accepted a missing OAuth client ID.'
  Assert ((Get-Content -LiteralPath $userPath -Raw) -eq $first) 'Invalid connector input changed user configuration.'
  $fakeGh = Join-Path $root 'fake-gh.ps1'
  [IO.File]::WriteAllText($fakeGh, '$global:LASTEXITCODE = 0; "test-only-credential"')
  $helper = Join-Path $repo 'windows\scripts\github-mcp-headers.ps1'
  $command = "`$fakeGh = '$($fakeGh.Replace("'", "''"))'; " + {
    function Get-Command {
      param($Name, $CommandType, $ErrorAction)
      if ($Name -eq 'gh') { return [pscustomobject]@{ Source = $fakeGh } }
      Microsoft.PowerShell.Core\Get-Command @PSBoundParameters
    }
  }.ToString() + "; & '$($helper.Replace("'", "''"))'"
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
  $headers = & pwsh -NoProfile -EncodedCommand $encoded
  Assert ($LASTEXITCODE -eq 0) 'GitHub helper failed with fixture credentials.'
  Assert (($headers | Out-String | ConvertFrom-Json).Authorization -eq 'Bearer test-only-credential') 'GitHub helper did not return clean authentication-header JSON.'
  [IO.File]::WriteAllText($fakeGh, '$global:LASTEXITCODE = 1; "test-only-credential"')
  $failure = & pwsh -NoProfile -EncodedCommand $encoded 2>&1
  Assert ($LASTEXITCODE -eq 1) 'GitHub helper accepted failed authentication.'
  Assert (($failure | Out-String) -notmatch 'test-only-credential') 'GitHub helper exposed credential output on failure.'
  Write-Host 'PASS: Desktop preservation/validation, optional Code connectors, and GitHub credential helper.'
} finally {
  $env:CLAUDE_CONFIG_DIR = $oldConfigDir
  $env:OMNIROUTE_API_KEY = $oldKey
  Remove-Item -LiteralPath $root -Recurse -Force
}
