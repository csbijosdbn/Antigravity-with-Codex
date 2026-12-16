# One-command bootstrap for Windows PowerShell 5.1+; plugin runtime requires pwsh 7+.
[CmdletBinding()]
param(
  [string]$TargetHome = $HOME,
  [string]$Ref = 'main',
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
  throw 'PowerShell 7 is required. Install with: winget install --id Microsoft.PowerShell --exact ; then run this installer again.'
}
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw 'Install Node.js 22 LTS, then run this installer again.' }
if (-not ((Get-Command python -ErrorAction SilentlyContinue) -or (Get-Command python3 -ErrorAction SilentlyContinue))) {
  throw 'Install Python 3 (with PATH enabled), then run this installer again.'
}
# Use the checked-out bundle when available; a downloaded standalone script fetches the bundle.
$localInstaller = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'plugin/install.ps1' } else { '' }
$temporaryRoot = $null
try {
  if (-not $localInstaller -or -not (Test-Path -LiteralPath $localInstaller -PathType Leaf)) {
    if ($Ref -notmatch '^[A-Za-z0-9_.-]+$') { throw 'Ref must be a branch, tag or commit without slashes.' }
    $temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ('antigravity-with-codex-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $temporaryRoot | Out-Null
    $archive = Join-Path $temporaryRoot 'source.zip'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/csbijosdbn/Antigravity-with-Codex/archive/$Ref.zip" -OutFile $archive
    Expand-Archive -LiteralPath $archive -DestinationPath $temporaryRoot
    $bundles = @(Get-ChildItem -LiteralPath $temporaryRoot -Directory)
    if ($bundles.Count -ne 1) { throw 'Unexpected archive structure.' }
    $localInstaller = Join-Path $bundles[0].FullName 'plugin/install.ps1'
    if (-not (Test-Path -LiteralPath $localInstaller -PathType Leaf)) { throw 'Plugin installer missing in archive.' }
  }
  $installerArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $localInstaller, '-TargetHome', $TargetHome)
  if ($DryRun) { $installerArgs += '-DryRun' }
  & pwsh @installerArgs
  if ($LASTEXITCODE -ne 0) { throw "Plugin installation failed (exit $LASTEXITCODE)." }
  if (-not $DryRun) {
    Write-Output 'In Antigravity: reload the window, enable codex-collaborator under Customize / Plugins, then type /codex.'
    Write-Output 'For remote projects, install/login Codex on the remote host and configure SSH first. See docs/REMOTE_PROJECTS.md.'
  }
} finally {
  if ($temporaryRoot) {
    $resolvedTemporary = [IO.Path]::GetFullPath($temporaryRoot)
    $expectedParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($resolvedTemporary.StartsWith($expectedParent, [StringComparison]::OrdinalIgnoreCase) -and
        ([IO.Path]::GetFileName($resolvedTemporary) -match '^antigravity-with-codex-[a-f0-9]{32}$')) {
      Remove-Item -LiteralPath $resolvedTemporary -Recurse -Force
    }
  }
}
