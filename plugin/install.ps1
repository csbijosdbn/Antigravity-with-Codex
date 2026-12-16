#!/usr/bin/env pwsh
<#
.SYNOPSIS
  One-command installer for antigravity-codex on Windows (PowerShell).
.DESCRIPTION
  Installs the codex-collaborator plugin into $HOME\.gemini\config\plugins\codex-collaborator,
  replaces <USER_HOME> with the literal absolute home directory, and configures SKILL.md
  to invoke run-codex.ps1 natively on Windows.
#>

[CmdletBinding()]
param(
  [string]$TargetHome = $HOME,
  [switch]$DryRun,
  [switch]$Uninstall,
  [switch]$Symlink
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$srcPluginDir = $scriptDir
$destPluginDir = Join-Path $TargetHome ".gemini\config\plugins\codex-collaborator"

if ($Uninstall) {
  if ($DryRun) {
    Write-Output "[DRY-RUN] Would remove plugin directory: $destPluginDir"
    exit 0
  }
  if (Test-Path -LiteralPath $destPluginDir) {
    Remove-Item -LiteralPath $destPluginDir -Recurse -Force
    Write-Output "==> Uninstalled antigravity-codex from: $destPluginDir"
  } else {
    Write-Output "==> Nothing to uninstall (directory not found): $destPluginDir"
  }
  exit 0
}

if (-not (Test-Path -LiteralPath $srcPluginDir -PathType Container)) {
  Write-Error "Plugin template directory not found at: $srcPluginDir"
  exit 1
}

if ($DryRun) {
  Write-Output "[DRY-RUN] Would install antigravity-codex (codex-collaborator) to: $destPluginDir"
  Write-Output "[DRY-RUN] Would copy plugin bundle from: $srcPluginDir"
  Write-Output "[DRY-RUN] Would replace <USER_HOME> with '$TargetHome' in SKILL.md and rules/AGENTS.md"
  Write-Output "[DRY-RUN] Would run run-codex.ps1 sync-options to populate local Codex models and projects"
  exit 0
}

Write-Output "==> Installing antigravity-codex (codex-collaborator)..."
Write-Output "    Target directory: $destPluginDir"

$destParent = Split-Path -Parent $destPluginDir
New-Item -ItemType Directory -Path $destParent -Force | Out-Null
$stageDir = Join-Path $destParent ".codex-collaborator.stage.$PID"
$backupDir = Join-Path $destParent ".codex-collaborator.bak.$PID"
$preserveBackup = $false
if (Test-Path -LiteralPath $stageDir) { Remove-Item -LiteralPath $stageDir -Recurse -Force }
if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force }

try {
  New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

  # Copy full plugin bundle into clean staging directory first
  Copy-Item -Path (Join-Path $srcPluginDir "*") -Destination $stageDir -Recurse -Force
  foreach ($instFile in @("install.sh", "install.ps1")) {
    $pInst = Join-Path $stageDir $instFile
    if (Test-Path -LiteralPath $pInst) { Remove-Item -LiteralPath $pInst -Force -ErrorAction SilentlyContinue }
  }

  # In -Symlink dev mode, link static runtime files back to the repo working tree
  if ($Symlink) {
    $linkTargets = @(
      "plugin.json",
      "hooks.json",
      "sidecars\codex-console\server.mjs",
      "sidecars\codex-console\index.html",
      "skills\codex\scripts\run-codex.sh",
      "skills\codex\scripts\run-codex.ps1",
      "skills\codex\scripts\remote-runner.mjs",
      "skills\codex\scripts\remote-projects.mjs",
      "skills\codex\scripts\project-catalog.py",
      "skills\codex\scripts\telemetry-hook.mjs"
    )
    foreach ($rel in $linkTargets) {
      $srcFile = Join-Path $srcPluginDir $rel
      $dstFile = Join-Path $stageDir $rel
      if (Test-Path -LiteralPath $srcFile) {
        if (Test-Path -LiteralPath $dstFile) { Remove-Item -LiteralPath $dstFile -Force }
        New-Item -ItemType SymbolicLink -Path $dstFile -Target $srcFile | Out-Null
      }
    }
    Write-Output "    Mode: -Symlink (dev live-link enabled for scripts & sidecar UI)"
  }

  # Determine PowerShell executable name (prefer pwsh if installed, fallback to powershell)
  $psExe = if (Get-Command pwsh -ErrorAction SilentlyContinue) { "pwsh" } else { "powershell" }
  $finalRunnerPath = Join-Path $destPluginDir "skills\codex\scripts\run-codex.ps1"

  # Patch SKILL.md for Windows literal paths and PowerShell runner
  $skillFile = Join-Path $stageDir "skills\codex\SKILL.md"
  $skillContent = Get-Content -LiteralPath $skillFile -Raw -Encoding UTF8

  $unixPlaceholderRunner = "<USER_HOME>/.gemini/config/plugins/codex-collaborator/skills/codex/scripts/run-codex.sh"
  $winRunnerCmd = "$psExe -NoProfile -ExecutionPolicy Bypass -File `"$finalRunnerPath`""

  $skillContent = $skillContent.Replace($unixPlaceholderRunner, $winRunnerCmd)
  $skillContent = $skillContent.Replace("<USER_HOME>", $TargetHome)
  $skillContent = $skillContent.Replace("run-codex.sh", "run-codex.ps1")
  $skillContent = $skillContent.Replace("--model <model> --effort <effort> --tier <tier>", "-Model <model> -Effort <effort> -Tier <tier>")
  $skillContent = $skillContent.Replace("``--model`` / ``--effort`` / ``--tier``", "``-Model`` / ``-Effort`` / ``-Tier``")

  [System.IO.File]::WriteAllText($skillFile, $skillContent, [System.Text.UTF8Encoding]::new($false))

  # Patch rules/AGENTS.md placeholder as well (used for 1-turn /codex instant picker preload)
  $rulesFile = Join-Path $stageDir "rules\AGENTS.md"
  if (Test-Path -LiteralPath $rulesFile) {
    $rulesContent = (Get-Content -LiteralPath $rulesFile -Raw -Encoding UTF8).Replace("<USER_HOME>", $TargetHome)
    [System.IO.File]::WriteAllText($rulesFile, $rulesContent, [System.Text.UTF8Encoding]::new($false))
  }

  # Replace target directory cleanly so stale files from other versions never remain
  if (Test-Path -LiteralPath $destPluginDir) {
    Move-Item -LiteralPath $destPluginDir -Destination $backupDir -Force
  }
  try {
    Move-Item -LiteralPath $stageDir -Destination $destPluginDir -Force
  } catch {
    if (Test-Path -LiteralPath $backupDir) {
      try {
        Move-Item -LiteralPath $backupDir -Destination $destPluginDir -Force
      } catch {
        $preserveBackup = $true
        Write-Error "Failed to restore previous installation. Backup preserved at: $backupDir"
      }
    }
    throw
  }
  if (Test-Path -LiteralPath $backupDir) {
    Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue
  }
} finally {
  if (Test-Path -LiteralPath $stageDir) { Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
  if ((-not $preserveBackup) -and (Test-Path -LiteralPath $backupDir)) { Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue }
}

$runnerPath = Join-Path $destPluginDir "skills\codex\scripts\run-codex.ps1"
# Sync live Codex model catalog into SKILL.md for instant picker popups
if (Test-Path -LiteralPath $runnerPath) {
  try {
    & $psExe -NoProfile -ExecutionPolicy Bypass -File $runnerPath sync-options | Out-Null
  } catch {}
}

# Stop any stale sidecar server still running from the replaced plugin directory
try {
  $sidecarNeedle = Join-Path $destPluginDir "sidecars\codex-console\server.mjs"
  Get-CimInstance Win32_Process -Filter "Name = 'node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.Contains($sidecarNeedle) } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
} catch {}

Write-Output "==> Plugin files installed successfully!"
Write-Output ""

# Check OpenAI Codex CLI status
$npmGlobal = Join-Path $env:APPDATA "npm"
if ((Test-Path $npmGlobal) -and ($env:Path -notlike "*$npmGlobal*")) {
  $env:Path = "$npmGlobal;$env:Path"
}

$codexCmd = Get-Command codex -ErrorAction SilentlyContinue
if ($codexCmd) {
  $ver = (& codex --version 2>$null) -join ""
  Write-Output "==> Detected Codex CLI: $ver ($($codexCmd.Source))"
  $loginStatus = (& codex login status 2>&1) -join " "
  if ($LASTEXITCODE -eq 0) {
    Write-Output "==> Codex auth status: $loginStatus"
  } else {
    Write-Warning "Codex CLI is not logged in yet. Run 'codex login' once in your terminal."
  }
} else {
  Write-Warning "'codex' CLI was not found in PATH."
  Write-Output "    Install it via: npm install -g @openai/codex"
  Write-Output "    Then run:       codex login"
}

Write-Output ""
Write-Output "Done! Next steps:"
Write-Output "  1. In Antigravity, normal messages still run directly with Gemini."
Write-Output "  2. Type '/codex <your request>' whenever you want to invoke the Gemini x Codex workflow."
Write-Output "  3. On the first run of run-codex.ps1, click 'Always Allow' for seamless future runs."
