#!/usr/bin/env pwsh
<#
.SYNOPSIS
  Windows PowerShell runner for the Google Antigravity x OpenAI Codex workflow.
.DESCRIPTION
  Supports 'list-options', 'sync-options', 'execute' (workspace-write), 'review' (read-only),
  and 'resume' (pinned session ID with --last fallback). Enables --ignore-user-config whitelist
  isolation by default and fails closed when --worktree is requested but unsupported.
.EXAMPLE
  pwsh -NoProfile -File run-codex.ps1 list-options
  pwsh -NoProfile -File run-codex.ps1 execute C:\path\to\workspace C:\path\to\implementation_plan.md C:\path\to\codex_last_message.md -Model gpt-6.2-sol -Effort high -Tier priority
  pwsh -NoProfile -File run-codex.ps1 review  C:\path\to\workspace C:\path\to\review_spec.md C:\path\to\codex_last_message.md
  pwsh -NoProfile -File run-codex.ps1 resume  C:\path\to\workspace C:\path\to\codex_fix_instructions.md C:\path\to\codex_last_message.md
#>

[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [ValidateSet("doctor", "list-options", "sync-options", "list-projects", "init-shared", "list-sessions", "show-session", "cleanup-worktree", "set-status", "execute", "review", "resume", "fork")]
  [string]$Mode,

  [Parameter(Mandatory = $false, Position = 1)]
  [string]$WorkspaceDir = "",

  [Parameter(Mandatory = $false, Position = 2)]
  [string]$InputFile = "",

  [Parameter(Mandatory = $false, Position = 3)]
  [string]$OutputFile = "",

  [Parameter(Mandatory = $false)]
  [string]$Session = "",

  [string]$ProjectKey = "",

  [Parameter(Mandatory = $false)]
  [string]$Model = "",

  [Parameter(Mandatory = $false)]
  [string]$Status = "ready",

  [Parameter(Mandatory = $false)]
  [string]$Project = "",

  [Parameter(Mandatory = $false)]
  [string]$SessionTitle = "",

  [Parameter(Mandatory = $false)]
  [Alias("SyncRunId")]
  [string]$RunId = "",

  [Parameter(Mandatory = $false)]
  [string]$ConvId = "",

  [Parameter(Mandatory = $false)]
  [string]$Effort = "",

  [Parameter(Mandatory = $false)]
  [ValidateSet("", "priority", "default", "flex", "fast")]
  [string]$Tier = "",

  [Parameter(Mandatory = $false)]
  [int]$Limit = 10,

  [Parameter(Mandatory = $false)]
  [int]$Offset = 0,

  [Parameter(Mandatory = $false)]
  [switch]$All,

  [Parameter(Mandatory = $false)]
  [switch]$Unassigned,

  [Parameter(Mandatory = $false)]
  [int]$Turns = 10,

  [Parameter(Mandatory = $false)]
  [string]$Schema = "",

  [Parameter(Mandatory = $false)]
  [string]$Prompt = "",

  [Parameter(Mandatory = $false)]
  [string]$Base = "",

  [Parameter(Mandatory = $false)]
  [string[]]$Image = @(),

  [switch]$ExcludeState,
  [switch]$Worktree,
  [switch]$Structured,
  [switch]$Adversarial,
  [switch]$DeleteBranch,
  [switch]$Force,
  [switch]$QuitAppOnLock,
  [switch]$NoQueueOnLock,
  [switch]$NoIsolate,
  [switch]$Last,
  [switch]$VerboseOutput
)

$ErrorActionPreference = "Stop"
# Dispatch before any local workspace validation, CLI lookup or Push-Location.
$remoteHelper = Join-Path $PSScriptRoot "remote-runner.mjs"
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if ($nodeCmd) {
  $remoteArgs = @{}
  foreach ($item in $PSBoundParameters.GetEnumerator()) {
    $remoteArgs[$item.Key] = if ($item.Value -is [System.Management.Automation.SwitchParameter]) { [bool]$item.Value } else { $item.Value }
  }
  $encodedArgs = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($remoteArgs | ConvertTo-Json -Depth 5 -Compress)))
  & $nodeCmd.Source $remoteHelper --powershell $encodedArgs
  if ($LASTEXITCODE -ne 200) { exit $LASTEXITCODE }
} else {
  $needsRemoteNode = $ProjectKey -or $WorkspaceDir.StartsWith('remote://')
  $remoteConv = if ($ConvId) { $ConvId } elseif ($RunId) { $RunId } else { $env:CODEX_CONV_ID }
  $remoteHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
  $remoteStatus = Join-Path $remoteHome 'antigravity-codex-status.json'
  if ($remoteConv -and (Test-Path -LiteralPath $remoteStatus)) {
    $remoteStore = Get-Content -LiteralPath $remoteStatus -Raw -Encoding UTF8 | ConvertFrom-Json
    $remoteBinding = $remoteStore.runs.$remoteConv
    $needsRemoteNode = $needsRemoteNode -or ($remoteBinding.projectKind -eq 'remote' -and $remoteBinding.status -ne 'exited')
  }
  if ($needsRemoteNode) { throw "Node.js is required for remote project execution." }
}

$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8NoBom
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom

$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME ".codex" }
$configFile = Join-Path $codexDir "config.toml"
$cacheFile = Join-Path $codexDir "models_cache.json"

# Append common global npm and standalone Codex CLI bin paths upfront so doctor and all subcommands share one lookup rule
$fallbackBins = @()
if ($env:APPDATA) { $fallbackBins += (Join-Path $env:APPDATA "npm") }
if ($env:LOCALAPPDATA) { $fallbackBins += (Join-Path $env:LOCALAPPDATA "Programs\OpenAI\Codex\bin") }
if ($HOME) { $fallbackBins += (Join-Path $HOME ".codex\packages\standalone\current\bin") }
foreach ($fb in $fallbackBins) {
  if ($fb -and (Test-Path -LiteralPath $fb -PathType Container) -and ($env:Path -notlike "*$fb*")) {
    $env:Path = "$env:Path;$fb"
  }
}

# Read ONLY top-level string keys (stops at the first [section] header)
function Get-TomlTopLevelString([string]$Key, [string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return "" }
  $dqPattern = "^\s*$([regex]::Escape($Key))\s*=\s*`"([^`"]*)`""
  $sqPattern = "^\s*$([regex]::Escape($Key))\s*=\s*'([^']*)'"
  foreach ($line in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
    if ($line -match '^\s*#' -or $line -match '^\s*$') { continue }
    if ($line -match '^\s*\[') { break }
    if ($line -match $dqPattern) { return $Matches[1] }
    if ($line -match $sqPattern) { return $Matches[1] }
  }
  return ""
}

# Check boolean key strictly inside the [features] section
function Test-TomlFeatureTrue([string]$Key, [string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return $false }
  $inFeatures = $false
  $pattern = "^\s*$([regex]::Escape($Key))\s*=\s*true(\s*(#.*)?)?$"
  foreach ($line in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
    if ($line -match '^\s*#' -or $line -match '^\s*$') { continue }
    if ($line -match '^\s*\[features\]\s*(#.*)?$') { $inFeatures = $true; continue }
    if ($line -match '^\s*\[') { $inFeatures = $false; continue }
    if ($inFeatures -and ($line -match $pattern)) { return $true }
  }
  return $false
}

function Get-SessionIdFromJsonl([string]$EventsPath) {
  if (-not (Test-Path -LiteralPath $EventsPath)) { return "" }
  foreach ($raw in (Get-Content -LiteralPath $EventsPath -Encoding UTF8)) {
    $line = $raw.Trim()
    if (-not $line.StartsWith("{")) { continue }
    try {
      $obj = $line | ConvertFrom-Json -ErrorAction Stop
      if ($obj -and ($obj.type -eq "thread.started") -and ($obj.thread_id -is [string]) -and ($obj.thread_id.Length -ge 8)) {
        return $obj.thread_id
      }
    } catch {}
  }
  return ""
}

function Get-SessionIdFromText([string]$LogPath) {
  if (-not (Test-Path -LiteralPath $LogPath)) { return "" }
  foreach ($line in (Get-Content -LiteralPath $LogPath -Encoding UTF8)) {
    if ($line -match '(?i)^\s*session id:\s*([0-9a-f-]{8,})\s*$') {
      return $Matches[1]
    }
  }
  return ""
}

function Get-UsageFromJsonl([string]$EventsPath) {
  if (-not (Test-Path -LiteralPath $EventsPath)) { return "" }
  $inp = 0; $cached = 0; $out = 0; $turns = 0
  foreach ($raw in (Get-Content -LiteralPath $EventsPath -Encoding UTF8)) {
    $line = $raw.Trim()
    if (-not $line.StartsWith("{")) { continue }
    try {
      $obj = $line | ConvertFrom-Json -ErrorAction Stop
      if ($obj -and ($obj.type -eq "turn.completed") -and $obj.usage) {
        $turns++
        if ($null -ne $obj.usage.input_tokens) { $inp += [int]$obj.usage.input_tokens }
        if ($null -ne $obj.usage.cached_input_tokens) { $cached += [int]$obj.usage.cached_input_tokens }
        if ($null -ne $obj.usage.output_tokens) { $out += [int]$obj.usage.output_tokens }
      }
    } catch {}
  }
  if ($turns -gt 0) {
    $total = $inp + $out
    return "tokens: input=$inp (cached=$cached) output=$out total=$total"
  }
  return ""
}

function Get-CodexProjectLines {
  if ($nodeCmd) { & $nodeCmd.Source $remoteHelper --list-remote }
  $stateDb = Join-Path $codexDir "state_5.sqlite"
  if (-not (Test-Path -LiteralPath $stateDb)) { return @() }
  $pyCmd = Get-Command python -ErrorAction SilentlyContinue
  if (-not $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
  if (-not $pyCmd) { return @() }
  $pyCode = @'
import sqlite3, sys
try:
    try:
        conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
        conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
    except sqlite3.OperationalError:
        conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
    cur = conn.cursor()
    cur.execute("""
    SELECT p.name, pr.path
    FROM projects p
    JOIN project_roots pr ON p.id = pr.project_id
    WHERE pr.position = (SELECT MIN(pr2.position) FROM project_roots pr2 WHERE pr2.project_id = p.id)
    ORDER BY p.position ASC
    """)
    for name, path in cur.fetchall():
        if name and path:
            print(f"  - {name} | {path}")
    conn.close()
except Exception:
    pass
'@
  return @(& $pyCmd.Source -c $pyCode $stateDb 2>$null)
}

function Get-CodexProjectSessionLines {
  $stateDb = Join-Path $codexDir "state_5.sqlite"
  if (-not (Test-Path -LiteralPath $stateDb)) { return @() }
  $pyCmd = Get-Command python -ErrorAction SilentlyContinue
  if (-not $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
  if (-not $pyCmd) { return @() }
  $pyCode = @'
import datetime, os, sqlite3, sys
try:
    try:
        conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
        conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
    except sqlite3.OperationalError:
        conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
    cur = conn.cursor()
    tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
    if "threads" not in tables:
        conn.close()
        sys.exit(0)
    cols = {r[1] for r in cur.execute("PRAGMA table_info(threads)").fetchall()}
    title_expr = "COALESCE(NULLIF(name, ''), NULLIF(title, ''), preview, '')" if "name" in cols else "COALESCE(NULLIF(title, ''), preview, '')"
    ts_expr = "COALESCE(NULLIF(recency_at, 0), updated_at)" if "recency_at" in cols else "updated_at"
    model_filter = "AND COALESCE(model, '') != 'codex-auto-review'" if "model" in cols else ""
    projs = []
    proj_paths = set()
    if {"projects", "project_roots"}.issubset(tables):
        projs = cur.execute("""
        SELECT p.name, pr.path
        FROM projects p
        JOIN project_roots pr ON p.id = pr.project_id
        WHERE pr.position = (SELECT MIN(pr2.position) FROM project_roots pr2 WHERE pr2.project_id = p.id)
        ORDER BY p.position ASC
        """).fetchall()
        for r in cur.execute("SELECT path FROM project_roots").fetchall():
            if r and r[0]:
                proj_paths.add(r[0].rstrip("\\/"))
                proj_paths.add(os.path.realpath(r[0]).rstrip("\\/"))
    all_active = cur.execute(
        f"SELECT id, {ts_expr}, COALESCE(cwd, ''), {title_expr} FROM threads WHERE archived = 0 {model_filter} ORDER BY {ts_expr} DESC"
    ).fetchall()
    unassigned_rows = [
        (sid, ts, cwd_val, title) for sid, ts, cwd_val, title in all_active
        if (cwd_val or "").rstrip("\\/") not in proj_paths and (os.path.realpath(cwd_val).rstrip("\\/") if cwd_val else "") not in proj_paths
    ]
    if unassigned_rows:
        print("  - __unassigned__:")
        for sid, ts, cwd_val, title in unassigned_rows[:15]:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            print(f"    - {sid} | {dt} | {' '.join(str(cwd_val).split())} | {' '.join(str(title).split())[:60]}")
        if len(unassigned_rows) > 15:
            print(f"    - __more__: {len(unassigned_rows) - 15}")
    for pname, ppath in projs:
        if not pname or not ppath: continue
        norm = os.path.realpath(ppath).rstrip("\\/")
        total = cur.execute(
            f"SELECT COUNT(*) FROM threads WHERE archived = 0 {model_filter} AND (rtrim(rtrim(cwd, '/'), '\\') = ? OR rtrim(rtrim(cwd, '/'), '\\') = ?)",
            (ppath.rstrip("\\/"), norm),
        ).fetchone()[0]
        rows = cur.execute(
            f"SELECT id, {ts_expr}, {title_expr} FROM threads WHERE archived = 0 {model_filter} AND (rtrim(rtrim(cwd, '/'), '\\') = ? OR rtrim(rtrim(cwd, '/'), '\\') = ?) ORDER BY {ts_expr} DESC LIMIT 15",
            (ppath.rstrip("\\/"), norm),
        ).fetchall()
        if rows:
            print(f"  - {pname}:")
            for sid, ts, title in rows:
                dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
                print(f"    - {sid} | {dt} | {' '.join(str(title).split())[:60]}")
            if total > len(rows):
                print(f"    - __more__: {total - len(rows)}")
    conn.close()
except Exception:
    pass
'@
  return @(& $pyCmd.Source -c $pyCode $stateDb 2>$null)
}

function Get-CodexOptionsLines([bool]$IncludeSessions = $false) {
  $defaultModel = Get-TomlTopLevelString "model" $configFile
  $defaultEffort = Get-TomlTopLevelString "model_reasoning_effort" $configFile
  $defaultTier = Get-TomlTopLevelString "service_tier" $configFile

  $lines = [System.Collections.Generic.List[string]]::new()
  $lines.Add("- default_model: $(if ($defaultModel) { $defaultModel } else { 'default' })")
  $lines.Add("- default_effort: $(if ($defaultEffort) { $defaultEffort } else { 'default' })")
  $lines.Add("- default_tier: $(if ($defaultTier) { $defaultTier } else { 'default' })")

  $allEfforts = [System.Collections.Generic.List[string]]::new()
  if (Test-Path -LiteralPath $cacheFile) {
    $cacheData = Get-Content -LiteralPath $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $lines.Add("- models:")
    foreach ($m in ($cacheData.models | Where-Object { $_.visibility -eq "list" })) {
      $lvls = @($m.supported_reasoning_levels | ForEach-Object { $_.effort } | Where-Object { $_ })
      foreach ($e in $lvls) {
        if (-not $allEfforts.Contains($e)) { $allEfforts.Add($e) }
      }
      $disp = if ($m.display_name) { $m.display_name } else { $m.slug }
      $lines.Add("  - $($m.slug) ($disp)")
    }
    $lines.Add("- efforts: $($allEfforts -join ', ')")
  } else {
    $lines.Add("- models: (run codex once to populate ~/.codex/models_cache.json)")
    $lines.Add("- efforts: low, medium, high, xhigh")
  }
  $lines.Add("- service_tiers: priority (快速/Fast), default (标准)")
  $projLines = Get-CodexProjectLines
  if ($projLines.Count -gt 0) {
    $lines.Add("- projects:")
    foreach ($pl in $projLines) { $lines.Add($pl) }
  }
  if ($IncludeSessions) {
    $sessLines = Get-CodexProjectSessionLines
    if ($sessLines.Count -gt 0) {
      $lines.Add("- project_sessions:")
      foreach ($sl in $sessLines) { $lines.Add($sl) }
    }
  }
  return $lines
}

function Sync-CodexOptionsIntoSkill {
  $scriptDir = Split-Path -Parent $PSCommandPath
  $skillDir = Split-Path -Parent $scriptDir
  $pluginRoot = Split-Path -Parent (Split-Path -Parent $skillDir)
  $targets = @(
    @{ Path = (Join-Path $skillDir "SKILL.md"); IncludeSessions = $true },
    @{ Path = (Join-Path $pluginRoot "rules\AGENTS.md"); IncludeSessions = $false }
  )
  foreach ($entry in $targets) {
    $targetPath = $entry.Path
    if (-not (Test-Path -LiteralPath $targetPath)) { continue }
    $content = Get-Content -LiteralPath $targetPath -Raw -Encoding UTF8
    if ($content -notmatch "<!-- CODEX_LIVE_OPTIONS_START -->" -or $content -notmatch "<!-- CODEX_LIVE_OPTIONS_END -->") { continue }
    $block = (Get-CodexOptionsLines -IncludeSessions $entry.IncludeSessions) -join "`n"
    $replacement = "<!-- CODEX_LIVE_OPTIONS_START -->`n$block`n<!-- CODEX_LIVE_OPTIONS_END -->"
    $updated = [regex]::Replace($content, "<!-- CODEX_LIVE_OPTIONS_START -->[\s\S]*?<!-- CODEX_LIVE_OPTIONS_END -->", [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $replacement })
    [System.IO.File]::WriteAllText($targetPath, $updated, [System.Text.UTF8Encoding]::new($false))
  }
}

if ($Mode -eq "doctor") {
  $failures = 0
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    Write-Output "=== antigravity-codex doctor ==="
    $scriptDirDoc = Split-Path -Parent $PSCommandPath
    $pluginRootDoc = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $scriptDirDoc))
    $pluginJsonDoc = Join-Path $pluginRootDoc "plugin.json"
    $pluginVerDoc = "unknown"
    if (Test-Path -LiteralPath $pluginJsonDoc) {
      try {
        $pj = Get-Content -LiteralPath $pluginJsonDoc -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($pj.version) { $pluginVerDoc = $pj.version }
      } catch {}
    }
    Write-Output "  [OK]   plugin: antigravity-codex v$pluginVerDoc (Windows PowerShell $($PSVersionTable.PSVersion))"
    $codexBin = Get-Command codex -ErrorAction SilentlyContinue
    if ($codexBin) {
      $verLines = @(& codex --version 2>&1)
      $ver = if ($verLines.Count -gt 0) { "$($verLines[0])" } else { "found" }
      Write-Output "  [OK]   codex CLI: $ver ($($codexBin.Source))"
      $loginLines = @(& codex login status 2>&1)
      $loginExit = $LASTEXITCODE
      $loginOut = if ($loginLines.Count -gt 0) { "$($loginLines[0])" } else { "authenticated" }
      if ($loginExit -eq 0) {
        Write-Output "  [OK]   codex auth: $loginOut"
      } else {
        Write-Output "  [FAIL] codex auth: not signed in (run 'codex login' in terminal)"
        $failures++
      }
      $docHelp = (@(& codex exec --help 2>&1) | ForEach-Object { "$_" }) -join "`n"
      $caps = @()
      if ($docHelp -match "--json") { $caps += "--json" }
      if ($docHelp -match "--output-schema") { $caps += "--output-schema" }
      if ($docHelp -match "--worktree") { $caps += "--worktree" }
      if ($docHelp -match "--ignore-user-config") { $caps += "--ignore-user-config" }
      if ($docHelp -match "--approve-for-me") { $caps += "--approve-for-me" }
      Write-Output "  [OK]   codex exec flags: $(if ($caps.Count -gt 0) { $caps -join ' ' } else { 'basic' })"
      $docQueueHelp = (@(& codex queue --help 2>&1)) -join "`n"
      if (($docQueueHelp -match "--thread") -and ($docQueueHelp -match "--message")) {
        Write-Output "  [OK]   codex queue: available (auto-queues locked Desktop threads)"
      } else {
        Write-Output "  [INFO] codex queue: not available in this CLI version"
      }
    } else {
      Write-Output "  [FAIL] codex CLI: not found in PATH"
      $failures++
    }

    if (Test-Path -LiteralPath $configFile) {
      $dm = Get-TomlTopLevelString "model" $configFile
      $de = Get-TomlTopLevelString "model_reasoning_effort" $configFile
      $dt = Get-TomlTopLevelString "service_tier" $configFile
      $dp = Get-TomlTopLevelString "model_provider" $configFile
      Write-Output "  [OK]   config.toml: model=$(if ($dm) {$dm} else {'default'}) effort=$(if ($de) {$de} else {'default'}) tier=$(if ($dt) {$dt} else {'default'}) provider=$(if ($dp) {$dp} else {'openai'})"
    } else {
      Write-Output "  [WARN] config.toml: not found at $configFile"
    }

    if (Test-Path -LiteralPath $cacheFile) {
      Write-Output "  [OK]   models_cache.json: found ($cacheFile)"
    } else {
      Write-Output "  [WARN] models_cache.json: not found (run codex once to populate)"
    }

    $stateDb = Join-Path $codexDir "state_5.sqlite"
    if (Test-Path -LiteralPath $stateDb) {
      $pyCmd = Get-Command python -ErrorAction SilentlyContinue
      if (-not $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
      if ($pyCmd) {
        $schemaCode = @'
import sqlite3, sys
try:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro&immutable=1", uri=True)
cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
missing = sorted({"projects", "project_roots", "threads"} - tables)
if missing:
    print("INCOMPATIBLE:missing tables " + ",".join(missing))
else:
    req = {
        "projects": {"id", "name"},
        "project_roots": {"project_id", "path"},
        "threads": {"id", "cwd", "archived", "updated_at"},
    }
    bad = []
    for tbl, need in req.items():
        cols = {r[1] for r in cur.execute(f"PRAGMA table_info({tbl})").fetchall()}
        miss_c = sorted(need - cols)
        if miss_c:
            bad.append(f"{tbl}({','.join(miss_c)})")
    print("INCOMPATIBLE:missing columns " + "; ".join(bad) if bad else "OK")
conn.close()
'@
        $schemaRes = (& $pyCmd.Source -c $schemaCode $stateDb 2>$null | Select-Object -First 1)
        if ($schemaRes -eq "OK") {
          $projCount = (Get-CodexProjectLines).Count
          Write-Output "  [OK]   state_5.sqlite: schema compatible ($projCount Codex projects)"
        } elseif ($schemaRes -and $schemaRes.StartsWith("INCOMPATIBLE:")) {
          Write-Output "  [WARN] state_5.sqlite: schema incompatible ($($schemaRes.Substring(13))) — degraded to current workspace mode"
        } else {
          Write-Output "  [WARN] state_5.sqlite: unreadable or corrupted — degraded to current workspace mode"
        }
      } else {
        Write-Output "  [WARN] state_5.sqlite: found, but python3 unavailable (project/session lookup degraded; core execute/review still works)"
      }
    } else {
      Write-Output "  [WARN] state_5.sqlite: not found (Codex Desktop project/session lookup unavailable)"
    }

    $gitBin = Get-Command git -ErrorAction SilentlyContinue
    if ($gitBin) {
      $gitLines = @(& git --version 2>&1)
      $gitVer = if ($gitLines.Count -gt 0) { "$($gitLines[0])" } else { "found" }
      Write-Output "  [OK]   git: $gitVer"
    } else {
      Write-Output "  [WARN] git: not found (-Worktree and git diff summaries unavailable)"
    }

    $scriptDir = Split-Path -Parent $PSCommandPath
    $skillPath = Join-Path (Split-Path -Parent $scriptDir) "SKILL.md"
    if (Test-Path -LiteralPath $skillPath) {
      $skillText = Get-Content -LiteralPath $skillPath -Raw -Encoding UTF8
      if ($skillText -match "<USER_HOME>") {
        Write-Output "  [WARN] SKILL.md: still contains <USER_HOME> placeholder (run install.ps1)"
      } elseif ($skillText -match "(?m)^- \(not synced yet\)\r?$") {
        Write-Output "  [WARN] SKILL.md: live options not synced yet (run sync-options)"
      } else {
        Write-Output "  [OK]   SKILL.md: installed and live options synced ($skillPath)"
      }
    } else {
      Write-Output "  [WARN] SKILL.md: not found at $skillPath"
    }
  } finally {
    $ErrorActionPreference = $prevEap
  }

  if ($failures -gt 0) {
    Write-Output "==> Doctor finished with $failures failure(s)."
    exit 1
  }
  Write-Output "==> Doctor passed: environment is ready."
  exit 0
}

if ($Mode -eq "cleanup-worktree") {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    [Console]::Error.WriteLine("ERROR: 'git' is required for cleanup-worktree.")
    exit 127
  }
  if ([string]::IsNullOrWhiteSpace($WorkspaceDir) -or -not (Test-Path -LiteralPath $WorkspaceDir -PathType Container)) {
    [Console]::Error.WriteLine("ERROR: Worktree directory does not exist: $WorkspaceDir")
    exit 2
  }
  $wtReal = (Resolve-Path -LiteralPath $WorkspaceDir).Path
  $gitMarker = Join-Path $wtReal ".git"
  if (Test-Path -LiteralPath $gitMarker -PathType Container) {
    [Console]::Error.WriteLine("ERROR: Refusing to remove main Git repository checkout: $wtReal")
    exit 2
  }
  if (-not (Test-Path -LiteralPath $gitMarker -PathType Leaf)) {
    [Console]::Error.WriteLine("ERROR: Directory is not a linked Git worktree: $wtReal")
    exit 2
  }
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  try {
    $commonGitDir = (@(& git -C $wtReal rev-parse --git-common-dir 2>$null)) -join ""
    $commonGitRc = $LASTEXITCODE
    if ($commonGitRc -ne 0 -or [string]::IsNullOrWhiteSpace($commonGitDir)) {
      [Console]::Error.WriteLine("ERROR: Unable to resolve parent Git repository for worktree: $wtReal")
      exit 2
    }
    $commonGitFull = if ([System.IO.Path]::IsPathRooted($commonGitDir)) { $commonGitDir } else { Join-Path $wtReal $commonGitDir }
    $mainRepo = Split-Path -Parent ((Resolve-Path -LiteralPath $commonGitFull).Path)
    $wtBranch = (@(& git -C $wtReal symbolic-ref --short HEAD 2>$null)) -join ""
    if ($LASTEXITCODE -ne 0) { $wtBranch = "" }
    $wtHead = (@(& git -C $wtReal rev-parse --verify HEAD 2>$null)) -join ""
    if ($LASTEXITCODE -ne 0) { $wtHead = "" }

    if (-not $Force) {
      $dirty = (@(& git -C $wtReal status --porcelain 2>$null)) -join ""
      if (-not [string]::IsNullOrWhiteSpace($dirty)) {
        [Console]::Error.WriteLine("ERROR: Worktree has uncommitted changes. Commit/stash them first or pass -Force: $wtReal")
        exit 2
      }
      if (-not [string]::IsNullOrWhiteSpace($wtHead)) {
        if ([string]::IsNullOrWhiteSpace($wtBranch)) {
          $reachableRefs = @(& git -C $mainRepo for-each-ref --contains $wtHead --format="%(refname)" refs/heads refs/tags 2>$null) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
          if ($reachableRefs.Count -eq 0) {
            $shortHead = (@(& git -C $wtReal rev-parse --short HEAD 2>$null)) -join ""
            if ([string]::IsNullOrWhiteSpace($shortHead)) { $shortHead = $wtHead }
            [Console]::Error.WriteLine("ERROR: Detached worktree HEAD ($shortHead) has commits not reachable from any branch or tag. Create a branch to preserve them or pass -Force: $wtReal")
            exit 2
          }
        } elseif ($DeleteBranch) {
          $otherRefs = @(& git -C $mainRepo for-each-ref --contains $wtHead --format="%(refname)" refs/heads refs/tags 2>$null) | Where-Object { (-not [string]::IsNullOrWhiteSpace($_)) -and ($_ -ne "refs/heads/$wtBranch") }
          if ($otherRefs.Count -eq 0) {
            [Console]::Error.WriteLine("ERROR: Branch '$wtBranch' has commits not reachable from any other branch or tag. Merge it first or pass -Force: $wtReal")
            exit 2
          }
        }
      }
    }

    if ($Force) {
      & git -C $mainRepo worktree remove --force $wtReal
    } else {
      & git -C $mainRepo worktree remove $wtReal
    }
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    Write-Output "==> [Codex Engineer] Removed worktree: $wtReal"

    if ($DeleteBranch -and -not [string]::IsNullOrWhiteSpace($wtBranch)) {
      if ($Force) {
        & git -C $mainRepo branch -D $wtBranch
      } else {
        & git -C $mainRepo branch -d $wtBranch
      }
      if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
      Write-Output "==> [Codex Engineer] Deleted branch: $wtBranch"
    }
  } finally {
    $ErrorActionPreference = $prevEap
  }
  exit 0
}

function Invoke-WithStatusLock {
  param(
    [string]$StatusPath,
    [scriptblock]$Action
  )
  $lockPath = "$StatusPath.write.lock"
  $dir = Split-Path -Parent $StatusPath
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
  }
  $lockStream = $null
  $acquired = $false
  $timeoutMs = 3000
  if ($env:CODEX_STATUS_LOCK_TIMEOUT_MS) {
    $parsedTimeout = 0
    if ([int]::TryParse($env:CODEX_STATUS_LOCK_TIMEOUT_MS, [ref]$parsedTimeout) -and $parsedTimeout -ge 50) {
      $timeoutMs = $parsedTimeout
    }
  }
  $deadline = [DateTime]::UtcNow.AddMilliseconds($timeoutMs)
  while ([DateTime]::UtcNow -lt $deadline) {
    try {
      $lockStream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
      $acquired = $true
      break
    } catch {
      try {
        if (Test-Path -LiteralPath $lockPath) {
          $age = ([DateTime]::UtcNow - (Get-Item -LiteralPath $lockPath).LastWriteTimeUtc).TotalSeconds
          if ($age -gt 15) { Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue; continue }
        }
      } catch {}
      Start-Sleep -Milliseconds 25
    }
  }
  if (-not $acquired) {
    throw "ERROR: Timed out acquiring status lock: $lockPath"
  }
  try {
    & $Action
  } finally {
    if ($null -ne $lockStream) {
      try { $lockStream.Close() } catch {}
      try { $lockStream.Dispose() } catch {}
    }
    if ($acquired) {
      try { Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue } catch {}
    }
  }
}

if ($Mode -eq "set-status") {
  $statusPath = Join-Path $codexDir "antigravity-codex-status.json"
  if (-not (Test-Path -LiteralPath $codexDir)) { New-Item -ItemType Directory -Path $codexDir -Force | Out-Null }
  $resolvedWs = $WorkspaceDir
  if (-not [string]::IsNullOrWhiteSpace($WorkspaceDir) -and (Test-Path -LiteralPath $WorkspaceDir -PathType Container)) {
    $resolvedWs = (Resolve-Path -LiteralPath $WorkspaceDir).Path
  }
  $setStatusRc = 0
  try {
    Invoke-WithStatusLock -StatusPath $statusPath -Action {
      $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
      $runs = [ordered]@{}
      $activeKey = ""
      if (Test-Path -LiteralPath $statusPath) {
        try {
          $raw = Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8 | ConvertFrom-Json
          if ($raw -and ($raw.schema_version -eq 2) -and $raw.runs) {
            $activeKey = [string]$raw.active_key
            foreach ($prop in $raw.runs.PSObject.Properties) { $runs[$prop.Name] = $prop.Value }
          } elseif ($raw -and $raw.workspace) {
            $k0 = ([string]$raw.workspace).TrimEnd('\', '/')
            $runs[$k0] = $raw
            $activeKey = $k0
          }
        } catch {}
      }
      $wsKey = if (-not [string]::IsNullOrWhiteSpace($resolvedWs)) { $resolvedWs.TrimEnd('\', '/') } else { "" }
      $mutated = $false
      $foundRunning = $false
      $isActivelyRunning = {
        param([string]$Rk, $Rv)
        if (-not $Rv -or (($Rv.status -ne "running") -and ($Rv.status -ne "stopping"))) { return $false }
        if ($Force) {
          $Rv.status = "cancelled"
          $Rv.runner_pid = $null
          $Rv.finished_at = $now
          $Rv.updated_at = $now
          return $false
        }
        $pidVal = 0
        if ($Rv.runner_pid -and ([int]::TryParse([string]$Rv.runner_pid, [ref]$pidVal))) {}
        if (($pidVal -le 1) -and $Rk -and ($Rk -match '^run-\d+-(\d+)$')) {
          [void][int]::TryParse($Matches[1], [ref]$pidVal)
        }
        if (($pidVal -gt 1) -and ($pidVal -ne $PID)) {
          $alive = $true
          try {
            $null = [System.Diagnostics.Process]::GetProcessById($pidVal)
          } catch [System.ArgumentException] {
            $alive = $false
          } catch {}
          if (-not $alive) {
            $Rv.status = "cancelled"
            $Rv.runner_pid = $null
            $Rv.finished_at = $now
            $Rv.updated_at = $now
            return $false
          }
        }
        return $true
      }
      $hasRunningChild = {
        param([string]$TargetKey, $TargetEntry)
        $tWs = if ($TargetEntry -and $TargetEntry.ws_key) { ([string]$TargetEntry.ws_key).TrimEnd('\', '/') } elseif ($TargetEntry -and $TargetEntry.workspace) { ([string]$TargetEntry.workspace).TrimEnd('\', '/') } else { "" }
        $tSid = if ($TargetEntry -and $TargetEntry.session_id) { ([string]$TargetEntry.session_id).Trim() } else { "" }
        foreach ($rk in @($runs.Keys)) {
          if ($rk -eq $TargetKey) { continue }
          $rv = $runs[$rk]
          if (-not $rv -or (($rv.status -ne "running") -and ($rv.status -ne "stopping"))) { continue }
          $rConv = if ($rv.conv_id) { ([string]$rv.conv_id).Trim() } else { "" }
          $matched = $false
          if ($rConv -and ($rConv -eq $TargetKey)) { $matched = $true }
          elseif ((-not $rConv) -and $tSid -and $rv.session_id -and (([string]$rv.session_id).Trim() -eq $tSid)) {
            $rWs = if ($rv.ws_key) { ([string]$rv.ws_key).TrimEnd('\', '/') } elseif ($rv.workspace) { ([string]$rv.workspace).TrimEnd('\', '/') } else { "" }
            if ((-not $tWs) -or (-not $rWs) -or ($rWs -eq $tWs)) { $matched = $true }
          }
          if ($matched -and (& $isActivelyRunning $rk $rv)) { return $true }
        }
        return $false
      }
      if ($Status -eq "exited") {
        if (-not [string]::IsNullOrWhiteSpace($RunId)) {
          if ($runs.Contains($RunId)) {
            if ((& $isActivelyRunning $RunId $runs[$RunId]) -or (& $hasRunningChild $RunId $runs[$RunId])) {
              $foundRunning = $true
            } else {
              $runs[$RunId].status = "exited"
              $runs[$RunId].updated_at = $now
              $runs[$RunId].finished_at = $now
              $mutated = $true
            }
          }
        } elseif (-not [string]::IsNullOrWhiteSpace($Session)) {
          foreach ($k in @($runs.Keys)) {
            $v = $runs[$k]
            if (-not $v) { continue }
            $vWs = if ($v.ws_key) { ([string]$v.ws_key).TrimEnd('\', '/') } elseif ($v.workspace) { ([string]$v.workspace).TrimEnd('\', '/') } else { "" }
            if ($wsKey -and ($vWs -ne $wsKey)) { continue }
            if ($v.session_id -eq $Session) {
              if ((& $isActivelyRunning $k $v) -or (& $hasRunningChild $k $v)) {
                $foundRunning = $true
              } else {
                $v.status = "exited"
                $v.updated_at = $now
                $v.finished_at = $now
                $mutated = $true
              }
            }
          }
        } elseif ($wsKey) {
          foreach ($k in @($runs.Keys)) {
            $v = $runs[$k]
            if (-not $v) { continue }
            $vWs = if ($v.ws_key) { ([string]$v.ws_key).TrimEnd('\', '/') } elseif ($v.workspace) { ([string]$v.workspace).TrimEnd('\', '/') } else { "" }
            if ($vWs -eq $wsKey) {
              if ((& $isActivelyRunning $k $v) -or (& $hasRunningChild $k $v)) {
                $foundRunning = $true
              } else {
                $v.status = "exited"
                $v.updated_at = $now
                $v.finished_at = $now
                $mutated = $true
              }
            }
          }
        } else {
          if ($activeKey -and $runs.Contains($activeKey)) {
            if (($runs[$activeKey].status -eq "running") -or (& $hasRunningChild $activeKey $runs[$activeKey])) {
              $foundRunning = $true
            } else {
              $runs[$activeKey].status = "exited"
              $runs[$activeKey].updated_at = $now
              $runs[$activeKey].finished_at = $now
              $mutated = $true
            }
          }
        }
        if (-not $mutated) {
          $label = if (-not [string]::IsNullOrWhiteSpace($RunId)) { $RunId } elseif (-not [string]::IsNullOrWhiteSpace($Session)) { $Session } else { $wsKey }
          if ($foundRunning) {
            [Console]::Error.WriteLine("ERROR: Target task is still running and cannot be exited: $label")
            $script:setStatusRc = 4
            return
          }
          [Console]::Error.WriteLine("ERROR: Target binding not found: $label")
          $script:setStatusRc = 3
          return
        }
        $runningKeys = @($runs.Keys | Where-Object { $runs[$_].status -eq "running" })
        if ($runningKeys.Count -gt 0) { $activeKey = $runningKeys[0] }
      } else {
        $key = if (-not [string]::IsNullOrWhiteSpace($RunId)) {
          $RunId
        } elseif ($wsKey -and (-not [string]::IsNullOrWhiteSpace($Session))) {
          "lock-${wsKey}::${Session}"
        } elseif ($wsKey) {
          "lock-$wsKey"
        } else {
          "__default__"
        }
        $projName = if (-not [string]::IsNullOrWhiteSpace($Project)) { $Project } elseif (-not [string]::IsNullOrWhiteSpace($resolvedWs)) { Split-Path -Leaf $resolvedWs } else { "" }
        $runs[$key] = [ordered]@{
          run_id          = $key
          binding_id      = "bind-$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())-$PID"
          ws_key          = $wsKey
          status          = $Status
          mode            = "locked"
          workspace       = $resolvedWs
          project_name    = $projName
          session_id      = $Session
          session_title   = $SessionTitle
          model           = $Model
          effort          = $Effort
          tier            = $Tier
          started_at      = $null
          finished_at     = $now
          duration_s      = $null
          exit_code       = $null
          usage           = ""
          git_status      = ""
          git_diff_stat   = ""
          summary_preview = ""
          events_file     = ""
          updated_at      = $now
        }
        $runningKeys = @($runs.Keys | Where-Object { $runs[$_].status -eq "running" })
        $activeKey = if ($runningKeys.Count -gt 0) { $runningKeys[0] } else { $key }
      }
      if ($runs.Count -gt 16) {
        $sortedKeys = @($runs.Keys | Sort-Object -Descending -Property @{ Expression = { if ($runs[$_].status -eq "running") { 1 } else { 0 } } }, @{ Expression = { if ($runs[$_].updated_at) { [long]$runs[$_].updated_at } else { 0 } } } | Select-Object -First 16)
        $trimmed = [ordered]@{}
        foreach ($k in $sortedKeys) { $trimmed[$k] = $runs[$k] }
        $runs = $trimmed
      }
      $out = [ordered]@{ schema_version = 2; active_key = $activeKey; updated_at = $now; runs = $runs }
      $tmpPath = "$statusPath.tmp.$PID"
      [System.IO.File]::WriteAllText($tmpPath, ($out | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
      Move-Item -LiteralPath $tmpPath -Destination $statusPath -Force
    }
  } catch {
    [Console]::Error.WriteLine("ERROR: Failed to persist status file: $_")
    exit 1
  }
  exit $script:setStatusRc
}

if ($Mode -eq "list-options") {
  Get-CodexOptionsLines | ForEach-Object { Write-Output $_ }
  exit 0
}

if ($Mode -eq "sync-options") {
  Sync-CodexOptionsIntoSkill
  exit 0
}

if ($Mode -eq "list-projects") {
  $projLines = Get-CodexProjectLines
  if ($projLines.Count -gt 0) {
    $projLines | ForEach-Object { Write-Output $_ }
  } else {
    Write-Output "No Codex projects found in $(Join-Path $codexDir 'state_5.sqlite')"
  }
  exit 0
}

if ($Mode -eq "init-shared") {
  if ([string]::IsNullOrWhiteSpace($WorkspaceDir) -or -not (Test-Path -LiteralPath $WorkspaceDir -PathType Container)) {
    Write-Error "ERROR: Workspace directory does not exist: $WorkspaceDir"
    exit 2
  }
  $targetWs = (Resolve-Path -LiteralPath $WorkspaceDir).Path
  New-Item -ItemType Directory -Path (Join-Path $targetWs ".agents\skills") -Force | Out-Null
  New-Item -ItemType Directory -Path (Join-Path $targetWs ".agents\hooks") -Force | Out-Null

  $agentsMd = Join-Path $targetWs "AGENTS.md"
  if (-not (Test-Path -LiteralPath $agentsMd)) {
    $agentsBody = @"
# Project Agent Conventions (Shared by Codex & Antigravity)

- **Hot State Handoff**: Read `.agents/state.md` at the start of a session to see recent work from other agents, and update it concisely (< 50 lines) after meaningful code changes.
- **Long-Term Memory**: If a shared Memory MCP (such as `basic-memory`) is available, record lasting architecture decisions, environment caveats, and design trade-offs there.
- **Shared Project Skills**: Place project-specific skills under `.agents/skills/<name>/SKILL.md` so both Codex and Antigravity discover them natively.
"@
    [System.IO.File]::WriteAllText($agentsMd, "$agentsBody`n", [System.Text.UTF8Encoding]::new($false))
    Write-Output "  [CREATED] $agentsMd"
  } else {
    Write-Output "  [KEPT]    $agentsMd (already exists)"
  }

  $stateMd = Join-Path $targetWs ".agents\state.md"
  if (-not (Test-Path -LiteralPath $stateMd)) {
    $stateBody = @"
# Shared Workspace State

- **Current Goal**: (describe active milestone or task)
- **Last Updated By**: (Codex / Antigravity / /codex)
- **Recent Changes**:
  - None recorded yet.
- **Known Issues / Guardrails**:
  - None recorded yet.
- **Next Steps**:
  - None recorded yet.
"@
    [System.IO.File]::WriteAllText($stateMd, "$stateBody`n", [System.Text.UTF8Encoding]::new($false))
    Write-Output "  [CREATED] $stateMd"
  } else {
    Write-Output "  [KEPT]    $stateMd (already exists)"
  }

  $hookPs1 = Join-Path $targetWs ".agents\hooks\session-context.ps1"
  if (-not (Test-Path -LiteralPath $hookPs1)) {
    $hookBody = @'
$ErrorActionPreference = "SilentlyContinue"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Push-Location -LiteralPath $root
try {
  Write-Output "=== Shared Workspace Context ==="
  if (Get-Command git -ErrorAction SilentlyContinue) {
    & git rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE -eq 0) {
      Write-Output "-- git status --short --"
      & git status --short
      Write-Output "-- recent commits --"
      & git log -n 5 --oneline
    }
  }
  $statePath = Join-Path $root ".agents\state.md"
  if (Test-Path -LiteralPath $statePath) {
    Write-Output "-- .agents/state.md --"
    Get-Content -LiteralPath $statePath -TotalCount 60 -Encoding UTF8
  }
} finally {
  Pop-Location
}
'@
    [System.IO.File]::WriteAllText($hookPs1, "$hookBody`n", [System.Text.UTF8Encoding]::new($false))
    Write-Output "  [CREATED] $hookPs1"
  } else {
    Write-Output "  [KEPT]    $hookPs1 (already exists)"
  }

  $hooksJson = Join-Path $targetWs ".agents\hooks.json"
  if (-not (Test-Path -LiteralPath $hooksJson)) {
    $hooksBody = @'
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "pwsh -NoProfile -ExecutionPolicy Bypass -File .agents/hooks/session-context.ps1"
          }
        ]
      }
    ]
  }
}
'@
    [System.IO.File]::WriteAllText($hooksJson, "$hooksBody`n", [System.Text.UTF8Encoding]::new($false))
    Write-Output "  [CREATED] $hooksJson"
  } else {
    Write-Output "  [KEPT]    $hooksJson (already exists)"
  }

  if ($ExcludeState) {
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    if ($gitCmd) {
      $excludeRaw = (& git -C $targetWs rev-parse --git-path info/exclude 2>$null) -join ""
      if ($LASTEXITCODE -eq 0 -and $excludeRaw) {
        $excludeFile = if ([System.IO.Path]::IsPathRooted($excludeRaw)) { $excludeRaw } else { Join-Path $targetWs $excludeRaw }
        $excludeDir = Split-Path -Parent $excludeFile
        if (-not (Test-Path -LiteralPath $excludeDir)) { New-Item -ItemType Directory -Path $excludeDir -Force | Out-Null }
        $existingLines = if (Test-Path -LiteralPath $excludeFile) { Get-Content -LiteralPath $excludeFile -Encoding UTF8 } else { @() }
        if ($existingLines -notcontains ".agents/state.md") {
          Add-Content -LiteralPath $excludeFile -Value "`n.agents/state.md" -Encoding UTF8
          Write-Output "  [UPDATED] Added .agents/state.md to $excludeFile"
        } else {
          Write-Output "  [KEPT]    .agents/state.md already in $excludeFile"
        }
      }
    }
  }
  Write-Output "==> Shared workspace initialized: $targetWs"
  exit 0
}

if ($Mode -eq "list-sessions") {
  if ($Limit -lt 1) {
    Write-Error "ERROR: -Limit must be a positive integer."
    exit 2
  }
  if ($Offset -lt 0) {
    Write-Error "ERROR: -Offset must be a non-negative integer."
    exit 2
  }
  $listMode = if ($Unassigned -or $WorkspaceDir -eq "--unassigned") { "unassigned" } elseif ($All -or $WorkspaceDir -eq "--all") { "all" } else { "ws" }
  $targetWs = ""
  if ($listMode -eq "ws") {
    if ([string]::IsNullOrWhiteSpace($WorkspaceDir) -or -not (Test-Path -LiteralPath $WorkspaceDir -PathType Container)) {
      Write-Error "ERROR: Workspace directory does not exist: $WorkspaceDir"
      exit 2
    }
    $targetWs = (Resolve-Path -LiteralPath $WorkspaceDir).Path.TrimEnd('\', '/')
  }
  $stateDb = Join-Path $codexDir "state_5.sqlite"
  if (-not (Test-Path -LiteralPath $stateDb)) {
    Write-Output "No Codex session database found at: $stateDb"
    exit 0
  }
  $pyCmd = Get-Command python -ErrorAction SilentlyContinue
  if (-not $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
  if ($pyCmd) {
    $pyCode = @'
import datetime, os, sqlite3, sys
db_path, raw_target, limit, offset, list_mode = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
cwd_target = "" if list_mode != "ws" else os.path.realpath(raw_target).rstrip("\\/")
try:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro&immutable=1", uri=True)
cur = conn.cursor()
tables = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
if "threads" not in tables:
    conn.close()
    print("WARN: state_5.sqlite schema incompatible (missing table: threads); degraded to current workspace mode")
    sys.exit(0)
cols = {row[1] for row in cur.execute("PRAGMA table_info(threads)").fetchall()}
miss_cols = sorted({"id", "cwd", "archived", "updated_at"} - cols)
if miss_cols:
    conn.close()
    print(f"WARN: state_5.sqlite schema incompatible (missing threads columns: {','.join(miss_cols)}); degraded to current workspace mode")
    sys.exit(0)
title_parts = [f"NULLIF({c}, '')" for c in ("name", "title", "preview") if c in cols]
title_expr = f"COALESCE({', '.join(title_parts)}, '')" if title_parts else "''"
model_expr = "COALESCE(model, '')" if "model" in cols else "''"
model_filter = "AND COALESCE(model, '') != 'codex-auto-review'" if "model" in cols else ""
ts_expr = "COALESCE(NULLIF(recency_at, 0), updated_at)" if "recency_at" in cols else "updated_at"
if list_mode == "unassigned":
    proj_paths = set()
    if "project_roots" in tables:
        for r in cur.execute("SELECT path FROM project_roots").fetchall():
            if r and r[0]:
                proj_paths.add(r[0].rstrip("\\/"))
                proj_paths.add(os.path.realpath(r[0]).rstrip("\\/"))
    all_rows = cur.execute(
        f"SELECT id, {ts_expr}, {model_expr}, COALESCE(cwd, ''), {title_expr} FROM threads WHERE archived = 0 {model_filter} ORDER BY {ts_expr} DESC"
    ).fetchall()
    filtered = [
        (sid, ts, model, cwd_val, title) for sid, ts, model, cwd_val, title in all_rows
        if (cwd_val or "").rstrip("\\/") not in proj_paths and (os.path.realpath(cwd_val).rstrip("\\/") if cwd_val else "") not in proj_paths
    ]
    conn.close()
    total = len(filtered)
    rows = filtered[offset:offset + limit]
    if not rows:
        print("No active outside-project Codex sessions found")
    else:
        for sid, ts, model, cwd_val, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            print(f"{sid} | {dt} | {model or 'default'} | {' '.join(str(cwd_val).split())} | {' '.join(str(title).split())[:80]}")
        remaining = total - offset - len(rows)
        if remaining > 0:
            print(f"... (more: {remaining}, next_offset: {offset + len(rows)}, total: {total})")
elif list_mode == "all":
    total = cur.execute(f"SELECT COUNT(*) FROM threads WHERE archived = 0 {model_filter}").fetchone()[0]
    cur.execute(
        f"SELECT id, {ts_expr}, {model_expr}, COALESCE(cwd, ''), {title_expr} FROM threads WHERE archived = 0 {model_filter} ORDER BY {ts_expr} DESC LIMIT ? OFFSET ?",
        (limit, offset),
    )
    rows = cur.fetchall()
    conn.close()
    if not rows:
        print("No active Codex sessions found")
    else:
        for sid, ts, model, cwd_val, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            print(f"{sid} | {dt} | {model or 'default'} | {' '.join(str(cwd_val).split())} | {' '.join(str(title).split())[:80]}")
        remaining = total - offset - len(rows)
        if remaining > 0:
            print(f"... (more: {remaining}, next_offset: {offset + len(rows)}, total: {total})")
else:
    total = cur.execute(
        f"SELECT COUNT(*) FROM threads WHERE archived = 0 {model_filter} AND rtrim(rtrim(cwd, '/'), '\\') = ?",
        (cwd_target,),
    ).fetchone()[0]
    cur.execute(
        f"SELECT id, {ts_expr}, {model_expr}, {title_expr} FROM threads WHERE archived = 0 {model_filter} AND rtrim(rtrim(cwd, '/'), '\\') = ? ORDER BY {ts_expr} DESC LIMIT ? OFFSET ?",
        (cwd_target, limit, offset),
    )
    rows = cur.fetchall()
    conn.close()
    if not rows:
        print(f"No active Codex sessions found for workspace: {cwd_target}")
    else:
        for sid, ts, model, title in rows:
            dt = datetime.datetime.fromtimestamp(ts).strftime("%m-%d %H:%M") if isinstance(ts, (int, float)) and ts > 0 else str(ts)
            print(f"{sid} | {dt} | {model or 'default'} | {' '.join(str(title).split())[:80]}")
        remaining = total - offset - len(rows)
        if remaining > 0:
            print(f"... (more: {remaining}, next_offset: {offset + len(rows)}, total: {total})")
'@
    & $pyCmd.Source -c $pyCode $stateDb $targetWs $Limit $Offset $listMode
  } else {
    Write-Error "ERROR: python/python3 is required to query $stateDb on Windows."
    exit 127
  }
  exit 0
}

if ($Mode -eq "show-session") {
  $targetSid = if (-not [string]::IsNullOrWhiteSpace($Session)) { $Session } else { $WorkspaceDir }
  if ([string]::IsNullOrWhiteSpace($targetSid)) {
    Write-Error "ERROR: show-session requires a session ID."
    exit 2
  }
  if ($Turns -lt 1) {
    Write-Error "ERROR: -Turns must be a positive integer."
    exit 2
  }
  $stateDb = Join-Path $codexDir "state_5.sqlite"
  if (-not (Test-Path -LiteralPath $stateDb)) {
    Write-Error "ERROR: Codex session database not found at: $stateDb"
    exit 2
  }
  $pyCmd = Get-Command python -ErrorAction SilentlyContinue
  if (-not $pyCmd) { $pyCmd = Get-Command python3 -ErrorAction SilentlyContinue }
  if (-not $pyCmd) {
    Write-Error "ERROR: python/python3 is required for show-session."
    exit 127
  }
  $pyCode = @'
import json, os, sqlite3, sys, time
db_path, sid, max_turns = sys.argv[1], sys.argv[2], int(sys.argv[3])
try:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    conn.execute("SELECT 1 FROM sqlite_master LIMIT 1").fetchone()
except sqlite3.OperationalError:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro&immutable=1", uri=True)
cols = {r[1] for r in conn.execute("PRAGMA table_info(threads)").fetchall()}
if "name" in cols and "title" in cols:
    title_expr = "COALESCE(NULLIF(name, ''), title, '')"
elif "name" in cols:
    title_expr = "COALESCE(name, '')"
elif "title" in cols:
    title_expr = "COALESCE(title, '')"
else:
    title_expr = "''"
model_expr = "COALESCE(model, '')" if "model" in cols else "''"
cwd_expr = "COALESCE(cwd, '')" if "cwd" in cols else "''"
rollout_expr = "COALESCE(rollout_path, '')" if "rollout_path" in cols else "''"
row = conn.execute(f"SELECT {rollout_expr}, {cwd_expr}, {title_expr}, {model_expr} FROM threads WHERE id = ?", (sid,)).fetchone()
conn.close()
if not row:
    sys.stderr.write(f"ERROR: Session ID not found in state_5.sqlite: {sid}\n")
    sys.exit(2)
rollout_path, cwd, title, model = row
if rollout_path and not os.path.isfile(rollout_path) and os.path.isfile(rollout_path + ".zst"):
    rollout_path = rollout_path + ".zst"

def iter_rollout_lines(path):
    if not path.endswith(".zst"):
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                yield line
        return
    try:
        from compression import zstd as _zstd
        for line in _zstd.decompress(open(path, "rb").read()).decode("utf-8", errors="replace").splitlines():
            yield line
        return
    except Exception:
        pass
    try:
        import zstandard as _zstandard
        with open(path, "rb") as fh:
            for line in _zstandard.ZstdDecompressor().stream_reader(fh).read().decode("utf-8", errors="replace").splitlines():
                yield line
        return
    except Exception:
        pass
    import subprocess
    for cmd in (["zstd", "-dc", path], ["node", "-e", "const fs=require('fs'),z=require('zlib');process.stdout.write(z.zstdDecompressSync(fs.readFileSync(process.argv[1])))", path]):
        try:
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=15)
            if proc.returncode == 0 and proc.stdout:
                for line in proc.stdout.decode("utf-8", errors="replace").splitlines():
                    yield line
                return
        except Exception:
            pass

SKIP = ("# AGENTS.md instructions for ", "<environment_context>", "<INSTRUCTIONS>", "<permissions instructions>", "<app-context>", "<collaboration_mode>")
msgs = []
rollout_exists = bool(rollout_path and os.path.isfile(rollout_path))
if rollout_exists:
    for raw in iter_rollout_lines(rollout_path):
            if '"response_item"' not in raw or '"message"' not in raw: continue
            line = raw.strip()
            if not line.startswith("{"): continue
            try: obj = json.loads(line)
            except Exception: continue
            if obj.get("type") != "response_item": continue
            p = obj.get("payload") or {}
            if p.get("type") != "message": continue
            role = p.get("role")
            if role not in ("user", "assistant"): continue
            parts = [item.get("text", "").strip() for item in (p.get("content") or []) if isinstance(item, dict) and item.get("type") in ("input_text", "output_text", "text") and item.get("text", "").strip()]
            text = "\n".join(parts).strip()
            if not text or (role == "user" and any(text.startswith(sp) for sp in SKIP)): continue
            if len(text) > 1200: text = text[:1200] + "... [truncated]"
            msgs.append((role, text))

selected = msgs[-max_turns:] if rollout_exists else []
imported_turns = len(selected)

sync_run_id = os.environ.get("SYNC_RUN_ID", "").strip()
if sync_run_id:
    p = os.environ["STATUS_PATH"]
    wlock_p = p + ".write.lock"
    wlock_fd = None
    os.makedirs(os.path.dirname(p), exist_ok=True)
    try:
        _lock_timeout = max(0.05, float(os.environ.get("CODEX_STATUS_LOCK_TIMEOUT_S", "3.0")))
    except Exception:
        _lock_timeout = 3.0
    _dl = time.monotonic() + _lock_timeout
    while time.monotonic() < _dl:
        try:
            wlock_fd = os.open(wlock_p, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            os.write(wlock_fd, f"{os.getpid()}\n".encode("ascii"))
            break
        except FileExistsError:
            try:
                if time.time() - os.path.getmtime(wlock_p) > 15.0:
                    os.unlink(wlock_p)
                    continue
            except OSError:
                pass
            time.sleep(0.02)
    if wlock_fd is None:
        sys.stderr.write(f"ERROR: Timed out acquiring status lock: {wlock_p}\n")
        sys.exit(1)
    try:
        now = int(time.time())
        store = {}
        if os.path.isfile(p):
            try:
                with open(p, "r", encoding="utf-8") as f:
                    raw = json.load(f) or {}
                if isinstance(raw, dict) and raw.get("schema_version") == 2 and isinstance(raw.get("runs"), dict):
                    store = raw
            except Exception:
                store = {}
        runs = store.get("runs") if isinstance(store.get("runs"), dict) else {}
        ws_key = (os.path.realpath(cwd).rstrip("\\/") or cwd) if cwd else ""
        runs[sync_run_id] = {
            "run_id": sync_run_id,
            "binding_id": f"bind-{int(time.time() * 1000)}-{os.getpid()}",
            "ws_key": ws_key,
            "status": "ready",
            "mode": "locked",
            "workspace": cwd,
            "project_name": os.path.basename(cwd.rstrip("\\/")) if cwd else "",
            "session_id": sid,
            "session_title": title or "",
            "imported_turns": imported_turns,
            "model": os.environ.get("SYNC_MODEL", ""),
            "effort": os.environ.get("SYNC_EFFORT", ""),
            "tier": os.environ.get("SYNC_TIER", ""),
            "started_at": None,
            "finished_at": now,
            "duration_s": None,
            "exit_code": None,
            "usage": "",
            "git_status": "",
            "git_diff_stat": "",
            "summary_preview": "",
            "events_file": "",
            "updated_at": now,
        }
        running_keys = [k for k, v in runs.items() if isinstance(v, dict) and v.get("status") == "running"]
        active_key = running_keys[0] if running_keys else sync_run_id
        if len(runs) > 24:
            keep = sorted(
                runs.keys(),
                key=lambda k: (
                    1 if runs[k].get("status") == "running" else 0,
                    1 if (k.startswith("conv-") and runs[k].get("status") != "exited") else 0,
                    runs[k].get("updated_at") or 0,
                ),
                reverse=True,
            )[:24]
            runs = {k: runs[k] for k in keep}
        out = {"schema_version": 2, "active_key": active_key, "updated_at": now, "runs": runs}
        tmp = p + ".tmp." + str(os.getpid())
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(out, f, ensure_ascii=False, indent=2)
        os.replace(tmp, p)
    finally:
        if wlock_fd is not None:
            try:
                os.close(wlock_fd)
            except Exception:
                pass
            try:
                os.unlink(wlock_p)
            except Exception:
                pass

print(f"=== Codex Session Context: {sid} ===")
print(f"Workspace: {cwd}")
if title: print(f"Title: {title}")
if model: print(f"Model: {model}")
if not rollout_exists:
    print("(Rollout transcript file not found on disk)")
    sys.exit(0)
print(f"Showing last {len(selected)} of {len(msgs)} message(s):\n")
for role, text in selected:
    print(f"[{role.upper()}] {text}\n---")
'@
  $env:STATUS_PATH = Join-Path $codexDir "antigravity-codex-status.json"
  $env:SYNC_RUN_ID = $RunId
  $env:SYNC_MODEL = $Model
  $env:SYNC_EFFORT = $Effort
  $env:SYNC_TIER = $Tier
  try {
    & $pyCmd.Source -c $pyCode $stateDb $targetSid $Turns
    exit $LASTEXITCODE
  } finally {
    Remove-Item Env:STATUS_PATH, Env:SYNC_RUN_ID, Env:SYNC_MODEL, Env:SYNC_EFFORT, Env:SYNC_TIER -ErrorAction SilentlyContinue
  }
}

if ([string]::IsNullOrWhiteSpace($Model) -and $env:CODEX_MODEL) { $Model = $env:CODEX_MODEL }
if ([string]::IsNullOrWhiteSpace($Effort) -and $env:CODEX_EFFORT) { $Effort = $env:CODEX_EFFORT }
if ([string]::IsNullOrWhiteSpace($Tier) -and $env:CODEX_TIER) { $Tier = $env:CODEX_TIER }
if ($Tier -eq "fast") { $Tier = "priority" }

$isolate = (-not $NoIsolate) -and ($env:CODEX_ISOLATE -ne "0")
$verbose = $VerboseOutput -or ($env:CODEX_VERBOSE -eq "1")

$imageFlags = @()
foreach ($img in $Image) {
  if ([string]::IsNullOrWhiteSpace($img)) { continue }
  if (-not (Test-Path -LiteralPath $img -PathType Leaf)) {
    [Console]::Error.WriteLine("ERROR: Image file does not exist: $img")
    exit 2
  }
  $imageFlags += @("--image", [System.IO.Path]::GetFullPath($img))
}

$codexCmd = Get-Command codex -ErrorAction SilentlyContinue
if (-not $codexCmd) {
  Write-Error "ERROR: 'codex' CLI not found in PATH. Install it via: npm install -g @openai/codex"
  exit 127
}

if ([string]::IsNullOrWhiteSpace($WorkspaceDir) -or -not (Test-Path -LiteralPath $WorkspaceDir -PathType Container)) {
  Write-Error "ERROR: Workspace directory does not exist: $WorkspaceDir"
  exit 2
}

if ($Adversarial -or (-not [string]::IsNullOrWhiteSpace($Base))) {
  if ($Mode -ne "review") {
    [Console]::Error.WriteLine("ERROR: -Adversarial and -Base are only supported with 'review'.")
    exit 2
  }
}

if (($Mode -eq "review") -and [string]::IsNullOrWhiteSpace($InputFile) -and [string]::IsNullOrWhiteSpace($Prompt) -and (-not [string]::IsNullOrWhiteSpace($Base))) {
  $Prompt = "Review all changes in git diff ${Base}...HEAD (and any uncommitted changes in the working tree)."
}

$tmpPromptFile = ""
if (-not [string]::IsNullOrWhiteSpace($Prompt)) {
  if ((-not [string]::IsNullOrWhiteSpace($InputFile)) -and ($InputFile -ne "-")) {
    [Console]::Error.WriteLine("ERROR: Input file and -Prompt are mutually exclusive.")
    exit 2
  }
  $tmpPromptFile = Join-Path ([System.IO.Path]::GetTempPath()) ("codex-prompt-" + [guid]::NewGuid().ToString("N") + ".txt")
  [System.IO.File]::WriteAllText($tmpPromptFile, "$Prompt`n", [System.Text.UTF8Encoding]::new($false))
  $InputFile = $tmpPromptFile
}

if ([string]::IsNullOrWhiteSpace($InputFile) -or -not (Test-Path -LiteralPath $InputFile -PathType Leaf) -or ((Get-Item -LiteralPath $InputFile).Length -eq 0)) {
  Write-Error "ERROR: Input plan/instructions file is missing or empty (or pass -Prompt <text>): $InputFile"
  exit 2
}

# Resolve relative WorkspaceDir / InputFile / OutputFile paths before changing directory
$WorkspaceDir = (Resolve-Path -LiteralPath $WorkspaceDir).Path
$InputFile = (Resolve-Path -LiteralPath $InputFile).Path

# Hard guard: if this host conversation is locked to 'antigravity-only' mode,
# refuse to invoke Codex CLI (execute / review / resume / fork) to guarantee zero Codex quota usage.
$script:RunBindingId = ""
$chkConvId = if (-not [string]::IsNullOrWhiteSpace($ConvId)) { $ConvId } elseif ($env:CODEX_CONV_ID) { $env:CODEX_CONV_ID } else { "" }
if (-not [string]::IsNullOrWhiteSpace($chkConvId)) {
  $chkStatusPath = Join-Path $codexDir "antigravity-codex-status.json"
  if (Test-Path -LiteralPath $chkStatusPath) {
    try {
      $chkRaw = Get-Content -LiteralPath $chkStatusPath -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($chkRaw -and $chkRaw.runs) {
        $chkEntry = $chkRaw.runs.$chkConvId
        if ($chkEntry -and ($chkEntry.status -ne "exited")) {
          if ($chkEntry.binding_id) { $script:RunBindingId = [string]$chkEntry.binding_id }
          if ($chkEntry.model -eq "antigravity-only") {
            [Console]::Error.WriteLine("ERROR: Conversation '$chkConvId' is locked to 'antigravity-only' mode. Refusing to invoke Codex CLI (zero Codex quota guarantee). Re-run /codex to switch back to Codex collaboration.")
            exit 5
          }
        }
      }
    } catch {}
  }
}

$tmpRunDir = ""
if (-not [string]::IsNullOrWhiteSpace($OutputFile)) {
  $OutputFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputFile)
  $outDir = Split-Path -Parent $OutputFile
  if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
  }
  if ($Mode -eq "review") {
    if (Test-Path -LiteralPath $OutputFile) {
      [Console]::Error.WriteLine("ERROR: Refusing to overwrite existing file in read-only review mode: $OutputFile (choose a new output path or omit it to use a temporary directory).")
      exit 2
    }
    $tmpRunDir = Join-Path ([System.IO.Path]::GetTempPath()) ("codex-review-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $tmpRunDir -Force | Out-Null
    $logFile = Join-Path $tmpRunDir "last_message.log"
    $eventsFile = Join-Path $tmpRunDir "last_message.events.jsonl"
    $sessionFile = Join-Path $tmpRunDir "last_message.session_id"
  } else {
    $logFile = [System.IO.Path]::ChangeExtension($OutputFile, ".log")
    $eventsFile = [System.IO.Path]::ChangeExtension($OutputFile, ".events.jsonl")
    $sessionFile = [System.IO.Path]::ChangeExtension($OutputFile, ".session_id")
  }
} else {
  $tmpRunDir = Join-Path ([System.IO.Path]::GetTempPath()) ("codex-run-" + [guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Path $tmpRunDir -Force | Out-Null
  $OutputFile = Join-Path $tmpRunDir "last_message.md"
  $logFile = Join-Path $tmpRunDir "last_message.log"
  $eventsFile = Join-Path $tmpRunDir "last_message.events.jsonl"
  $sessionFile = Join-Path $tmpRunDir "last_message.session_id"
}
$outFlags = @("-o", $OutputFile)
$runFailed = $false

Push-Location -LiteralPath $WorkspaceDir
try {
  $gitFlags = @()
  $gitCmd = Get-Command git -ErrorAction SilentlyContinue
  $isGitRepo = $false
  if ($gitCmd) {
    & git rev-parse --is-inside-work-tree *> $null
    if ($LASTEXITCODE -eq 0) {
      $isGitRepo = $true
    }
  }
  if (-not $isGitRepo) {
    $gitFlags = @("--skip-git-repo-check")
  }

  $helpText = ""
  try {
    $codexItem = Get-Item -LiteralPath $codexCmd.Source -ErrorAction SilentlyContinue
    if ($codexItem -and ($codexItem.Length -gt 65536)) {
      $helpCacheFile = Join-Path $codexDir ".agy-cli-help.cache"
      $helpKey = "#KEY:$($codexItem.FullName)|$($codexItem.Length):$($codexItem.LastWriteTimeUtc.Ticks)"
      if (Test-Path -LiteralPath $helpCacheFile) {
        $cachedLines = @(Get-Content -LiteralPath $helpCacheFile -Encoding UTF8 -ErrorAction SilentlyContinue)
        if (($cachedLines.Count -gt 1) -and ($cachedLines[0] -eq $helpKey)) {
          $helpText = ($cachedLines[1..($cachedLines.Count - 1)] -join "`n")
        }
      }
      if ([string]::IsNullOrWhiteSpace($helpText)) {
        $helpText = (& codex exec --help 2>&1) -join "`n"
        if (-not [string]::IsNullOrWhiteSpace($helpText)) {
          if (-not (Test-Path -LiteralPath $codexDir)) { New-Item -ItemType Directory -Path $codexDir -Force | Out-Null }
          [System.IO.File]::WriteAllText($helpCacheFile, "$helpKey`n$helpText", [System.Text.UTF8Encoding]::new($false))
        }
      }
    }
  } catch {}
  if ([string]::IsNullOrWhiteSpace($helpText)) {
    $helpText = (& codex exec --help 2>&1) -join "`n"
  }
  $useJsonEvents = ($helpText -match "--json")
  $jsonFlags = if ($useJsonEvents) { @("--json") } else { @() }

  if ($Mode -eq "review") {
    $approvalFlags = @("-s", "read-only")
  } elseif ($helpText -match "--approve-for-me") {
    # --approve-for-me already implies workspace-write and conflicts with -s
    $approvalFlags = @("--approve-for-me")
  } else {
    $approvalFlags = @("--full-auto")
  }

  # Fail-closed --worktree check: never silently fall back to main workspace
  $worktreeFlags = @()
  if ($Worktree) {
    if ($Mode -ne "execute") {
      [Console]::Error.WriteLine("ERROR: -Worktree is only supported with 'execute'.")
      exit 2
    }
    if (-not $isGitRepo) {
      [Console]::Error.WriteLine("ERROR: -Worktree requires a Git repository, but '$WorkspaceDir' is not inside a Git work tree.")
      exit 2
    }
    if ($helpText -notmatch "--worktree") {
      [Console]::Error.WriteLine("ERROR: -Worktree was requested, but the installed codex CLI does not support --worktree. Refusing to fall back to the main workspace.")
      exit 2
    }
    $worktreeFlags = @("--worktree")
  }

  $schemaFlags = @()
  if ($Structured -or (-not [string]::IsNullOrWhiteSpace($Schema))) {
    if (($Mode -ne "execute") -and ($Mode -ne "review")) {
      [Console]::Error.WriteLine("ERROR: -Structured / -Schema is only supported with 'execute' or 'review'.")
      exit 2
    }
    $schemaPath = if (-not [string]::IsNullOrWhiteSpace($Schema)) { $Schema } else { Join-Path (Split-Path -Parent (Split-Path -Parent $PSCommandPath)) "resources\report.schema.json" }
    if (-not (Test-Path -LiteralPath $schemaPath -PathType Leaf)) {
      [Console]::Error.WriteLine("ERROR: Output schema file does not exist: $schemaPath")
      exit 2
    }
    if ($helpText -notmatch "--output-schema") {
      [Console]::Error.WriteLine("ERROR: -Structured / -Schema was requested, but the installed codex CLI does not support --output-schema.")
      exit 2
    }
    $schemaFlags = @("--output-schema", $schemaPath)
  }

  $baseDiffContext = ""
  if (-not [string]::IsNullOrWhiteSpace($Base)) {
    if (-not $isGitRepo) {
      [Console]::Error.WriteLine("ERROR: -Base requires a Git repository, but '$WorkspaceDir' is not inside a Git work tree.")
      exit 2
    }
    $prevEapBase = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
      & git rev-parse --verify "${Base}^{commit}" *> $null
      if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("ERROR: -Base ref '$Base' does not exist in this Git repository.")
        exit 2
      }
      $baseDiffStat = (@(& git diff --stat "${Base}...HEAD" 2>$null | Select-Object -First 40)) -join "`n"
    } finally {
      $ErrorActionPreference = $prevEapBase
    }
    $statNote = if (-not [string]::IsNullOrWhiteSpace($baseDiffStat)) { $baseDiffStat } else { "no committed diff vs $Base" }
    $baseDiffContext = " Focus specifically on changes relative to base ref '$Base' (inspect 'git diff ${Base}...HEAD' and any uncommitted changes). Diff stat summary: $statNote."
  }

  $isolateFlags = @()
  $cfgProvider = Get-TomlTopLevelString "model_provider" $configFile
  if ($isolate -and ($helpText -match "--ignore-user-config")) {
    if ([string]::IsNullOrWhiteSpace($cfgProvider) -or ($cfgProvider -eq "openai")) {
      $isolateFlags = @("--ignore-user-config")
      if ([string]::IsNullOrWhiteSpace($Model))  { $Model  = Get-TomlTopLevelString "model" $configFile }
      if ([string]::IsNullOrWhiteSpace($Effort)) { $Effort = Get-TomlTopLevelString "model_reasoning_effort" $configFile }
      if ([string]::IsNullOrWhiteSpace($Tier))   { $Tier   = Get-TomlTopLevelString "service_tier" $configFile }
      if (Test-TomlFeatureTrue "respect_system_proxy" $configFile) {
        $isolateFlags += @("-c", "features.respect_system_proxy=true")
      }
    } else {
      Write-Output "==> [Codex Engineer] Custom model_provider='$cfgProvider' detected; loading full ~/.codex/config.toml"
    }
  }

  $overrideFlags = @()
  $overrideDesc = @()
  if (-not [string]::IsNullOrWhiteSpace($Model)) {
    $overrideFlags += @("-m", $Model)
    $overrideDesc += "model=$Model"
  }
  if (-not [string]::IsNullOrWhiteSpace($Effort)) {
    $overrideFlags += @("-c", "model_reasoning_effort=`"$Effort`"")
    $overrideDesc += "effort=$Effort"
  }
  if (-not [string]::IsNullOrWhiteSpace($Tier)) {
    $overrideFlags += @("-c", "service_tier=`"$Tier`"")
    $overrideDesc += "tier=$Tier"
  }
  if ($isolateFlags.Count -gt 0) { $overrideDesc += "isolated=on" }
  if ($worktreeFlags.Count -gt 0) { $overrideDesc += "worktree=on" }
  if ($schemaFlags.Count -gt 0) { $overrideDesc += "schema=on" }
  if ($Adversarial) { $overrideDesc += "adversarial=on" }
  if (-not [string]::IsNullOrWhiteSpace($Base)) { $overrideDesc += "base=$Base" }

  if ($overrideDesc.Count -gt 0) {
    Write-Output "==> [Codex Engineer] Runtime config: $($overrideDesc -join ' ')"
  } else {
    Write-Output "==> [Codex Engineer] Runtime config: using ~/.codex/config.toml defaults"
  }

  $stdinContent = Get-Content -LiteralPath $InputFile -Raw -Encoding UTF8

  if ($Mode -eq "execute") {
    # Reset stale artifacts so a new task can never inherit an older run's summary or session ID
    foreach ($f in @($OutputFile, $sessionFile, $eventsFile)) {
      if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    $cwd = (Get-Location).Path
    $promptHeader = "You are the Principal Software Engineer in a Google Antigravity + OpenAI Codex workflow. <stdin> contains the user-approved specification defining the goal, UX/business behavior, edge cases, scope boundaries, and acceptance criteria inside $cwd. You own the 'How': inspect the relevant code, design clean and idiomatic engineering implementations matching existing codebase conventions, and strictly respect scope boundaries. Keep command outputs concise: never dump full large files or raw multi-hundred-line logs to stdout; prefer targeted line ranges or summarized checks. Do not run git commit, git push, git reset --hard, or git checkout -- unless explicitly requested. Before finishing, run the relevant build, typecheck, lint, and test commands yourself inside the workspace and fix any failures on the spot so you deliver working, verified code in one pass. End with a concise technical summary of files changed and verification commands executed."
    Write-Output "==> [Codex Engineer] Starting implementation & self-test in: $WorkspaceDir"
    Write-Output "==> [Codex Engineer] Spec file: $InputFile"
    $argsList = @("exec") + $approvalFlags + @("--color", "never") + $jsonFlags + $isolateFlags + $worktreeFlags + $schemaFlags + $imageFlags + $overrideFlags + $gitFlags + $outFlags + @($promptHeader)
  } elseif ($Mode -eq "review") {
    # OutputFile existence was already checked fail-closed before Push-Location,
    # and logFile / eventsFile / sessionFile live in an isolated plugin temp directory.
    $cwd = (Get-Location).Path
    if ($Adversarial) {
      $promptHeader = "You are a Red-Team Adversarial Code & Design Auditor in a Google Antigravity + OpenAI Codex workflow. You are running in strict read-only mode inside $cwd - do not modify any files. Do NOT praise the code; actively try to break it. Hunt for flawed assumptions, edge-case crashes, race conditions, locking/state bugs, security/permission boundary gaps, and silent failure modes.$baseDiffContext Inspect files or diffs concisely (never dump full large files to stdout) and report concrete findings grouped by severity (P0 Critical / P1 High / P2 Medium / P3 Low) with exact file:line references, minimal reproduction paths, and direct fixes."
      Write-Output "==> [Codex Reviewer] Starting adversarial read-only audit in: $WorkspaceDir"
    } else {
      $promptHeader = "You are a Principal Code Reviewer & Architecture Auditor in a Google Antigravity + OpenAI Codex workflow. You are running in strict read-only mode inside $cwd - do not attempt to modify any files.$baseDiffContext Read the audit scope in <stdin>, inspect the relevant source files or git diff concisely (never dump full large files to stdout), and report concrete findings grouped by severity (Critical / Warning / Suggestion) with exact file:line references and actionable recommendations."
      Write-Output "==> [Codex Reviewer] Starting read-only audit in: $WorkspaceDir"
    }
    Write-Output "==> [Codex Reviewer] Audit spec: $InputFile"
    $argsList = @("exec") + $approvalFlags + @("--color", "never") + $jsonFlags + $isolateFlags + $schemaFlags + $imageFlags + $overrideFlags + $gitFlags + $outFlags + @($promptHeader)
  } elseif ($Mode -eq "fork") {
    if ([string]::IsNullOrWhiteSpace($Session) -and (Test-Path -LiteralPath $sessionFile)) {
      $Session = ((Get-Content -LiteralPath $sessionFile -TotalCount 1 -Encoding UTF8) -join "").Trim()
    }
    if ([string]::IsNullOrWhiteSpace($Session)) {
      [Console]::Error.WriteLine("ERROR: fork requires a source session ID (pass -Session <id> or provide an output path with an existing .session_id file).")
      exit 2
    }
    $forkSourceSessionId = $Session
    foreach ($f in @($OutputFile, $eventsFile, $sessionFile)) {
      if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    Write-Output "==> [Codex Engineer] Forking Codex session '$forkSourceSessionId' in: $WorkspaceDir"
    Write-Output "==> [Codex Engineer] Fork prompt file: $InputFile"
    $argsList = @("exec") + $approvalFlags + @("--color", "never", "fork") + $jsonFlags + $isolateFlags + $imageFlags + $overrideFlags + $gitFlags + $outFlags + @($forkSourceSessionId, "-")
  } else {
    if ((-not [string]::IsNullOrWhiteSpace($Session)) -and $Last) {
      [Console]::Error.WriteLine("ERROR: -Session and -Last are mutually exclusive.")
      exit 2
    }

    $resumeMode = ""
    if (-not [string]::IsNullOrWhiteSpace($Session)) {
      $resumeMode = "pinned"
    } elseif ($Last) {
      $resumeMode = "last"
    } elseif (Test-Path -LiteralPath $sessionFile) {
      $Session = ((Get-Content -LiteralPath $sessionFile -TotalCount 1 -Encoding UTF8) -join "").Trim()
      if (-not [string]::IsNullOrWhiteSpace($Session)) {
        $resumeMode = "pinned"
      }
    }

    if ([string]::IsNullOrWhiteSpace($resumeMode)) {
      [Console]::Error.WriteLine("ERROR: No pinned session ID found for resume (checked -Session and $sessionFile). Pass -Session <id> or -Last explicitly.")
      exit 2
    }

    # Only reset stale summary/events AFTER resume target is validated
    foreach ($f in @($OutputFile, $eventsFile)) {
      if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
    }
    Write-Output "==> [Codex Engineer] Follow-up review feedback: $InputFile"
    if ($resumeMode -eq "pinned") {
      Write-Output "==> [Codex Engineer] Resuming pinned Codex session '$Session' in: $WorkspaceDir"
      $argsList = @("exec") + $approvalFlags + @("--color", "never", "resume") + $jsonFlags + $isolateFlags + $imageFlags + $overrideFlags + $gitFlags + $outFlags + @($Session, "-")
    } else {
      Write-Output "==> [Codex Engineer] Explicitly resuming latest Codex session (--last) in: $WorkspaceDir"
      $argsList = @("exec") + $approvalFlags + @("--color", "never", "resume", "--last") + $jsonFlags + $isolateFlags + $imageFlags + $overrideFlags + $gitFlags + $outFlags + @("-")
    }
  }

  function Release-CodexAppLock {
    if (-not [string]::IsNullOrWhiteSpace($env:CODEX_RELEASE_LOCK_CMD)) {
      Invoke-Expression $env:CODEX_RELEASE_LOCK_CMD
      return
    }
    $hasCodexApp = $false
    $hasChatGptApp = $false
    $hasUnknownApp = $false
    $appServers = @()
    try {
      $appServers = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        ($_.CommandLine -match '(^|[\\/\"])codex(\.exe)?[\"\s].*app-server') -or
        (($_.ExecutablePath -match '[\\/]codex(\.exe)?$') -and ($_.CommandLine -match 'app-server'))
      })
      foreach ($p in $appServers) {
        $probe = if (-not [string]::IsNullOrWhiteSpace($p.ExecutablePath)) { $p.ExecutablePath } else { $p.CommandLine }
        if ($probe -match '[\\/]ChatGPT[\\/]') { $hasChatGptApp = $true }
        elseif ($probe -match '[\\/]Codex[\\/]') { $hasCodexApp = $true }
        else { $hasUnknownApp = $true }
      }
    } catch {}

    if ($appServers.Count -eq 0) {
      [Console]::Error.WriteLine("==> [Codex Engineer] No active codex app-server process detected; skipping app quit.")
      return
    }
    if ($hasUnknownApp) {
      [Console]::Error.WriteLine("==> [Codex Engineer] Unattributed codex app-server process detected; refusing to guess which holds the lock. Please release the lock manually or use 'fork'.")
      return
    }
    if ($hasCodexApp -and $hasChatGptApp) {
      [Console]::Error.WriteLine("==> [Codex Engineer] Both Codex and ChatGPT app-server processes are running; refusing to guess which holds the lock. Please close the active app manually or use 'fork'.")
      return
    }
    $targetProc = $null
    if ($hasCodexApp) { $targetProc = "Codex" }
    elseif ($hasChatGptApp) { $targetProc = "ChatGPT" }
    else {
      [Console]::Error.WriteLine("==> [Codex Engineer] Active codex app-server could not be uniquely attributed to Codex or ChatGPT; refusing to close desktop apps automatically. Please release the lock manually or use 'fork'.")
      return
    }

    [Console]::Error.WriteLine("==> [Codex Engineer] Closing identified lock holder app: $targetProc")
    Get-Process -Name $targetProc -ErrorAction SilentlyContinue | ForEach-Object {
      try { $_.CloseMainWindow() | Out-Null } catch {}
    }
    Start-Sleep -Seconds 2
  }

  function Write-ConsoleStatus {
    param(
      [string]$Status,
      [string]$Sid,
      [long]$StartedAt,
      $DurationS,
      $ExitCodeVal,
      [string]$UsageStr,
      [string]$GitStatusStr,
      [string]$GitDiffStr
    )
    try {
      if (-not (Test-Path -LiteralPath $codexDir)) { New-Item -ItemType Directory -Path $codexDir -Force | Out-Null }
      $summaryPreview = ""
      if (($Status -ne "running") -and (Test-Path -LiteralPath $OutputFile)) {
        $rawOut = Get-Content -LiteralPath $OutputFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($rawOut) { $summaryPreview = $rawOut.Substring(0, [Math]::Min(600, $rawOut.Length)).Trim() }
      }
      $statusPath = Join-Path $codexDir "antigravity-codex-status.json"
      Invoke-WithStatusLock -StatusPath $statusPath -Action {
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $runs = [ordered]@{}
        if (Test-Path -LiteralPath $statusPath) {
          try {
            $raw = Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw -and ($raw.schema_version -eq 2) -and $raw.runs) {
              foreach ($prop in $raw.runs.PSObject.Properties) { $runs[$prop.Name] = $prop.Value }
            } elseif ($raw -and $raw.workspace) {
              $k0 = ([string]$raw.workspace).TrimEnd('\', '/')
              $runs[$k0] = $raw
            }
          } catch {}
        }
        $wsKey = $WorkspaceDir.TrimEnd('\', '/')
        $runKey = "run-$StartedAt-$PID"
        $projName = Split-Path -Leaf $WorkspaceDir
        $sessTitle = ""
        foreach ($v in $runs.Values) {
          if (-not $v) { continue }
          $vWs = if ($v.ws_key) { [string]$v.ws_key } elseif ($v.workspace) { ([string]$v.workspace).TrimEnd('\', '/') } else { "" }
          if ($vWs -eq $wsKey) {
            if (-not [string]::IsNullOrWhiteSpace($v.project_name)) { $projName = [string]$v.project_name }
            if ((-not [string]::IsNullOrWhiteSpace($Sid)) -and ($v.session_id -eq $Sid) -and $v.session_title) { $sessTitle = [string]$v.session_title }
          }
        }
        $effConvId = if (-not [string]::IsNullOrWhiteSpace($ConvId)) { $ConvId } elseif ($env:CODEX_CONV_ID) { $env:CODEX_CONV_ID } else { "" }
        $entry = [ordered]@{
          run_id          = $runKey
          conv_id         = $effConvId
          binding_id      = $script:RunBindingId
          ws_key          = $wsKey
          status          = $Status
          mode            = $Mode
          workspace       = $WorkspaceDir
          project_name    = $projName
          session_id      = $Sid
          session_title   = $sessTitle
          model           = $Model
          effort          = $Effort
          tier            = $Tier
          started_at      = $StartedAt
          finished_at     = if ($Status -eq "running") { $null } else { $now }
          duration_s      = $DurationS
          exit_code       = $ExitCodeVal
          usage           = $UsageStr
          git_status      = $GitStatusStr
          git_diff_stat   = $GitDiffStr
          summary_preview = $summaryPreview
          events_file     = $EventsFile
          runner_pid      = if ($Status -eq "running") { $PID } else { $null }
          updated_at      = $now
        }
        $runs[$runKey] = $entry
        if ($effConvId -and $runs.Contains($effConvId)) {
          $convEntry = $runs[$effConvId]
          $convWs = if ($convEntry.ws_key) { [string]$convEntry.ws_key } else { "" }
          $convBid = if ($convEntry.binding_id) { [string]$convEntry.binding_id } else { "" }
          $exactBid = (-not [string]::IsNullOrWhiteSpace($convBid)) -and ($convBid -eq $script:RunBindingId)
          $sameWs = [string]::IsNullOrWhiteSpace($convWs) -or ($convWs -eq $wsKey)
          $sameBinding = if (-not [string]::IsNullOrWhiteSpace($convBid)) { $exactBid } else { ($StartedAt -ge [long]($convEntry.updated_at)) }
          if (($convEntry.status -ne "exited") -and $sameBinding) {
            if ($now -gt [long]($convEntry.updated_at)) { $convEntry.updated_at = $now }
            if ((-not [string]::IsNullOrWhiteSpace($Sid)) -and [string]::IsNullOrWhiteSpace($convEntry.session_id) -and ($exactBid -or $sameWs)) {
              $convEntry.session_id = $Sid
            }
          }
        }
        $otherRunning = @($runs.Keys | Where-Object { ($_ -ne $runKey) -and ($runs[$_].status -eq "running") })
        $activeKey = if ($Status -eq "running") { $runKey } elseif ($otherRunning.Count -gt 0) { $otherRunning[0] } else { $runKey }
        if ($runs.Count -gt 24) {
          $sortedKeys = @($runs.Keys | Sort-Object -Descending -Property @{ Expression = { if ($runs[$_].status -eq "running") { 1 } else { 0 } } }, @{ Expression = { if ($_.StartsWith("conv-") -and ($runs[$_].status -ne "exited")) { 1 } else { 0 } } }, @{ Expression = { if ($runs[$_].updated_at) { [long]$runs[$_].updated_at } else { 0 } } } | Select-Object -First 24)
          $trimmed = [ordered]@{}
          foreach ($k in $sortedKeys) { $trimmed[$k] = $runs[$k] }
          $runs = $trimmed
        }
        $out = [ordered]@{ schema_version = 2; active_key = $activeKey; updated_at = $now; runs = $runs }
        $tmpPath = "$statusPath.tmp.$PID"
        [System.IO.File]::WriteAllText($tmpPath, ($out | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
        Move-Item -LiteralPath $tmpPath -Destination $statusPath -Force
      }
    } catch {}
  }

  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  $startEpoch = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $consoleStatusFinalized = $false
  Write-ConsoleStatus -Status "running" -Sid $Session -StartedAt $startEpoch -DurationS $null -ExitCodeVal $null -UsageStr "" -GitStatusStr "" -GitDiffStr ""
  $allowQuit = $QuitAppOnLock -or ($env:CODEX_QUIT_APP_ON_LOCK -eq "1")
  if (($Mode -eq "resume") -and $allowQuit) {
    [Console]::Error.WriteLine("==> [Codex Engineer] Closing Codex Desktop App gracefully before resuming...")
    Release-CodexAppLock
  }
  $attempt = 1
  while ($true) {
    if ($useJsonEvents) {
      if ($verbose) {
        $stdinContent | & codex @argsList 2>$logFile | Tee-Object -FilePath $eventsFile
        $exitCode = $LASTEXITCODE
        if ((Test-Path -LiteralPath $logFile) -and ((Get-Item -LiteralPath $logFile).Length -gt 0)) {
          Get-Content -LiteralPath $logFile -Encoding UTF8 | ForEach-Object { [Console]::Error.WriteLine($_) }
        }
      } else {
        $stdinContent | & codex @argsList 1>$eventsFile 2>$logFile
        $exitCode = $LASTEXITCODE
      }
      $capturedSid = Get-SessionIdFromJsonl $eventsFile
    } else {
      if ($verbose) {
        $stdinContent | & codex @argsList 2>&1 | Tee-Object -FilePath $logFile
        $exitCode = $LASTEXITCODE
      } else {
        $stdinContent | & codex @argsList *> $logFile
        $exitCode = $LASTEXITCODE
      }
      $capturedSid = Get-SessionIdFromText $logFile
    }

    if (($exitCode -ne 0) -and ($Mode -eq "resume") -and ($attempt -eq 1)) {
      $lockHit = $false
      foreach ($lf in @($logFile, $eventsFile)) {
        if ((Test-Path -LiteralPath $lf) -and ((Get-Content -LiteralPath $lf -Raw -Encoding UTF8 -ErrorAction SilentlyContinue) -match "already has an active writer")) {
          $lockHit = $true
          break
        }
      }
      if ($lockHit) {
        $allowQuit = $QuitAppOnLock -or ($env:CODEX_QUIT_APP_ON_LOCK -eq "1")
        $allowQueue = (-not $NoQueueOnLock) -and ($env:CODEX_QUEUE_ON_LOCK -ne "0")
        if ($allowQuit) {
          [Console]::Error.WriteLine("==> [Codex Engineer] Thread is locked by Codex Desktop App ('already has an active writer'). Closing Codex App gracefully and retrying resume...")
          Release-CodexAppLock
          $attempt = 2
          continue
        } elseif ($allowQueue -and (-not [string]::IsNullOrWhiteSpace($Session))) {
          $qHelp = ""
          try {
            $prevEapQ = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            $qHelp = (@(& codex queue --help 2>&1)) -join "`n"
          } finally {
            $ErrorActionPreference = $prevEapQ
          }
          if (($qHelp -match "--thread") -and ($qHelp -match "--message")) {
            $qHasImage = ($qHelp -match "--image")
            if (($imageFlags.Count -gt 0) -and (-not $qHasImage)) {
              [Console]::Error.WriteLine("==> [Codex Engineer] 'codex queue' does not support --image attachments; refusing to silently drop image(s).")
              [Console]::Error.WriteLine("HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer') and 'codex queue' does not support --image attachments (refused to silently drop image(s)). Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (-QuitAppOnLock), or fall back to 'fork'.")
            } else {
              $qHasResume = ($qHelp -match "--resume")
              $rolloutPath = ""
              $sessRoot = Join-Path $codexDir "sessions"
              if (Test-Path -LiteralPath $sessRoot) {
                $found = Get-ChildItem -LiteralPath $sessRoot -Recurse -File -Filter "*$Session*.jsonl" -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
                if ($found) { $rolloutPath = $found.FullName }
              }
              $baseOffset = 0L
              if ($rolloutPath -and (Test-Path -LiteralPath $rolloutPath)) {
                $baseOffset = (Get-Item -LiteralPath $rolloutPath).Length
              }
              $queueNonce = ([guid]::NewGuid().ToString("N")).Substring(0, 8)
              $queueTag = "[agy-q:$queueNonce]"
              $trimmedPrompt = $stdinContent.Trim()
              $queuedMessage = if ($trimmedPrompt) { "$trimmedPrompt`n`n$queueTag" } else { $queueTag }
              $qArgs = @("queue")
              if ($qHasResume) { $qArgs += "--resume" }
              $qArgs += @("--thread", $Session, "-C", $WorkspaceDir, "--message", $queuedMessage)
              if ($imageFlags.Count -gt 0) { $qArgs += $imageFlags }
            $qRc = 1
            try {
              $prevEapQ2 = $ErrorActionPreference
              $ErrorActionPreference = "Continue"
              $qOut = (@(& codex @qArgs 2>&1)) -join "`n"
              $qRc = $LASTEXITCODE
            } finally {
              $ErrorActionPreference = $prevEapQ2
            }
            if ($qRc -eq 0) {
              [Console]::Error.WriteLine("==> [Codex Engineer] Thread is open in Codex Desktop; queued message via 'codex queue' ($queueTag) and waiting for Desktop completion...")
              $timeoutS = if ($env:CODEX_QUEUE_TIMEOUT_S -and ($env:CODEX_QUEUE_TIMEOUT_S -as [int])) { [Math]::Max(5, [int]$env:CODEX_QUEUE_TIMEOUT_S) } else { 600 }
              $pollMs = if ($env:CODEX_QUEUE_POLL_MS -and ($env:CODEX_QUEUE_POLL_MS -as [int])) { [Math]::Max(50, [int]$env:CODEX_QUEUE_POLL_MS) } else { 800 }
              $deadline = [DateTime]::UtcNow.AddSeconds($timeoutS)
              $offset = $baseOffset
              $matchedPrompt = $false
              $activeTurnId = ""
              $targetTurnId = ""
              $lastAssistant = ""
              $qDone = $false
              $qAborted = $false
              while ([DateTime]::UtcNow -lt $deadline) {
                if ((-not $rolloutPath) -or (-not (Test-Path -LiteralPath $rolloutPath))) {
                  if (Test-Path -LiteralPath $sessRoot) {
                    $found = Get-ChildItem -LiteralPath $sessRoot -Recurse -File -Filter "*$Session*.jsonl" -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
                    if ($found) { $rolloutPath = $found.FullName; $offset = 0L }
                  }
                }
                if ($rolloutPath -and (Test-Path -LiteralPath $rolloutPath)) {
                  try {
                    $curLen = (Get-Item -LiteralPath $rolloutPath).Length
                    if ($curLen -lt $offset) { $offset = 0L }
                    if ($curLen -gt $offset) {
                      $fs = [System.IO.File]::Open($rolloutPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                      try {
                        $null = $fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
                        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
                        $chunk = $sr.ReadToEnd()
                        $offset = $fs.Position
                      } finally {
                        $fs.Close()
                      }
                      foreach ($ln in ($chunk -split "`r?`n")) {
                        $t = $ln.Trim()
                        if (-not $t.StartsWith("{")) { continue }
                        try { $rec = $t | ConvertFrom-Json } catch { continue }
                        $pl = $rec.payload
                        if (($rec.type -eq "response_item") -and $pl -and ($pl.type -eq "message")) {
                          $txt = ""
                          if ($pl.content -is [string] -and $pl.content.Trim()) { $txt = $pl.content.Trim() }
                          elseif ($pl.content -is [System.Array]) {
                            $parts = @()
                            foreach ($c in $pl.content) {
                              if ($c.text) { $parts += [string]$c.text } elseif ($c.output_text) { $parts += [string]$c.output_text } elseif ($c.input_text) { $parts += [string]$c.input_text }
                            }
                            if ($parts.Count -gt 0) { $txt = ($parts -join "`n").Trim() }
                          }
                          if (($pl.role -eq "user") -and (-not $matchedPrompt) -and $txt) {
                            if ($txt.Contains($queueTag)) {
                              $matchedPrompt = $true
                              $lastAssistant = ""
                              if ($activeTurnId) { $targetTurnId = $activeTurnId }
                            }
                          } elseif (($pl.role -eq "assistant") -and $matchedPrompt -and $txt) {
                            $lastAssistant = $txt
                          }
                        } elseif (($rec.type -eq "event_msg") -and $pl) {
                          $evTid = if ($pl.turn_id) { ([string]$pl.turn_id).Trim() } elseif ($pl.root_turn_id) { ([string]$pl.root_turn_id).Trim() } else { "" }
                          if ($pl.type -eq "task_started") {
                            if ($evTid) {
                              $activeTurnId = $evTid
                              if ($matchedPrompt -and (-not $targetTurnId)) { $targetTurnId = $evTid }
                            }
                          } elseif (($pl.type -eq "user_message") -and (-not $matchedPrompt)) {
                            $umsg = if ($pl.message) { [string]$pl.message } elseif ($pl.text) { [string]$pl.text } else { "" }
                            if ($umsg.Contains($queueTag)) {
                              $matchedPrompt = $true
                              $lastAssistant = ""
                              if ($activeTurnId) { $targetTurnId = $activeTurnId }
                            }
                          } elseif (($pl.type -eq "agent_message") -and $matchedPrompt -and $pl.message) {
                            $lastAssistant = ([string]$pl.message).Trim()
                          } elseif ($pl.type -eq "task_complete") {
                            if (-not $matchedPrompt) { $activeTurnId = ""; continue }
                            if ($targetTurnId -and $evTid -and ($evTid -ne $targetTurnId)) { continue }
                            $finalMsg = if ($pl.last_agent_message) { ([string]$pl.last_agent_message).Trim() } else { $lastAssistant }
                            if ($OutputFile) {
                              $outParent = Split-Path -Parent $OutputFile
                              if ($outParent -and (-not (Test-Path -LiteralPath $outParent))) { New-Item -ItemType Directory -Path $outParent -Force | Out-Null }
                              [System.IO.File]::WriteAllText($OutputFile, ($finalMsg + $(if ($finalMsg) { "`n" } else { "" })), [System.Text.UTF8Encoding]::new($false))
                            }
                            if ($eventsFile) {
                              $evJson = (@(
                                (ConvertTo-Json @{ type = "thread.started"; thread_id = $Session } -Compress),
                                (ConvertTo-Json @{ type = "turn.completed"; via = "codex_queue"; turn_id = $(if ($targetTurnId) { $targetTurnId } else { $evTid }) } -Compress)
                              ) -join "`n") + "`n"
                              [System.IO.File]::WriteAllText($eventsFile, $evJson, [System.Text.UTF8Encoding]::new($false))
                            }
                            $capturedSid = $Session
                            $exitCode = 0
                            $qDone = $true
                            break
                          } elseif ($pl.type -eq "turn_aborted") {
                            if (-not $matchedPrompt) { $activeTurnId = ""; continue }
                            if ($targetTurnId -and $evTid -and ($evTid -ne $targetTurnId)) { continue }
                            [Console]::Error.WriteLine("==> [Codex Engineer] Queued turn was aborted in Codex Desktop.")
                            $exitCode = 130
                            $qAborted = $true
                            break
                          }
                        }
                      }
                    }
                  } catch {}
                }
                if ($qDone -or $qAborted) { break }
                Start-Sleep -Milliseconds $pollMs
              }
              if ($qDone -or $qAborted) { break }
              [Console]::Error.WriteLine("ERROR: Timed out after ${timeoutS}s waiting for Codex Desktop to complete queued turn on thread $Session.")
              $exitCode = 124
              break
            } else {
              if (-not [string]::IsNullOrWhiteSpace($qOut)) {
                [Console]::Error.WriteLine("==> [Codex Engineer] codex queue failed ($qRc): $qOut")
              }
              [Console]::Error.WriteLine("HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer') and 'codex queue' failed. Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (-QuitAppOnLock), or fall back to 'fork'.")
            }
            }
          } else {
            [Console]::Error.WriteLine("HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer'). Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (-QuitAppOnLock), or fall back to 'fork'.")
          }
        } else {
          [Console]::Error.WriteLine("HINT_THREAD_LOCKED: Thread is locked by Codex Desktop App ('already has an active writer'). Ask the user to switch threads in Codex Desktop, confirm quitting Codex App (-QuitAppOnLock), or fall back to 'fork'.")
        }
      }
    }
    break
  }
  $sw.Stop()
  $elapsedS = [int][Math]::Floor($sw.Elapsed.TotalSeconds)

  if ($Mode -eq "fork") {
    if ((-not [string]::IsNullOrWhiteSpace($capturedSid)) -and ($capturedSid -ne $forkSourceSessionId)) {
      [System.IO.File]::WriteAllText($sessionFile, "$capturedSid`n", [System.Text.UTF8Encoding]::new($false))
    } else {
      if (Test-Path -LiteralPath $sessionFile) { Remove-Item -LiteralPath $sessionFile -Force -ErrorAction SilentlyContinue }
    }
  } elseif (-not [string]::IsNullOrWhiteSpace($capturedSid)) {
    [System.IO.File]::WriteAllText($sessionFile, "$capturedSid`n", [System.Text.UTF8Encoding]::new($false))
  }

  # Refresh embedded live model catalog only when source mtimes changed
  try {
    $stampPath = Join-Path $codexDir ".agy-options-sync.stamp"
    $sigParts = @()
    foreach ($sp in @($configFile, $cacheFile, (Join-Path $codexDir "state_5.sqlite"))) {
      if (Test-Path -LiteralPath $sp) {
        $it = Get-Item -LiteralPath $sp -ErrorAction SilentlyContinue
        $sigParts += "$($it.Length):$($it.LastWriteTimeUtc.Ticks)"
      } else {
        $sigParts += "missing"
      }
    }
    $curSig = ($sigParts -join "|")
    $prevSig = if (Test-Path -LiteralPath $stampPath) { (Get-Content -LiteralPath $stampPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue).Trim() } else { "" }
    if ($prevSig -ne $curSig) {
      Sync-CodexOptionsIntoSkill
      if (-not (Test-Path -LiteralPath $codexDir)) { New-Item -ItemType Directory -Path $codexDir -Force | Out-Null }
      [System.IO.File]::WriteAllText($stampPath, "$curSig`n", [System.Text.UTF8Encoding]::new($false))
    }
  } catch {}

  if ($exitCode -ne 0) {
    $runFailed = $true
    $errSid = if (-not [string]::IsNullOrWhiteSpace($capturedSid)) { $capturedSid } else { $Session }
    Write-ConsoleStatus -Status "error" -Sid $errSid -StartedAt $startEpoch -DurationS $elapsedS -ExitCodeVal $exitCode -UsageStr "" -GitStatusStr "" -GitDiffStr ""
    $consoleStatusFinalized = $true
    [Console]::Error.WriteLine("")
    [Console]::Error.WriteLine("ERROR: codex exited with code $exitCode (after ${elapsedS}s).")
    if ((-not $verbose) -and (Test-Path -LiteralPath $logFile)) {
      [Console]::Error.WriteLine("Full process log: $logFile")
      [Console]::Error.WriteLine("--- Last 60 lines of log ---")
      Get-Content -LiteralPath $logFile -Tail 60 | ForEach-Object { [Console]::Error.WriteLine($_) }
      [Console]::Error.WriteLine("----------------------------")
    }
    [Console]::Error.WriteLine("Hint: If this is an authentication error, run 'codex login' in your terminal once to sign in.")
    exit $exitCode
  }

  if (($Mode -eq "fork") -and ([string]::IsNullOrWhiteSpace($capturedSid) -or ($capturedSid -eq $forkSourceSessionId))) {
    $runFailed = $true
    Write-ConsoleStatus -Status "error" -Sid "" -StartedAt $startEpoch -DurationS $elapsedS -ExitCodeVal 1 -UsageStr "" -GitStatusStr "" -GitDiffStr ""
    $consoleStatusFinalized = $true
    [Console]::Error.WriteLine("ERROR: fork completed without a distinct new session ID (source: '$forkSourceSessionId'). Cleared stale session file to prevent accidentally resuming the source thread.")
    exit 1
  }

  if (-not [string]::IsNullOrWhiteSpace($capturedSid)) {
    Write-Output "==> [Codex Engineer] Session ID: $capturedSid (saved to $sessionFile)"
  }

  $usageSummary = if ($useJsonEvents) { Get-UsageFromJsonl $eventsFile } else { "" }
  if (-not [string]::IsNullOrWhiteSpace($usageSummary)) {
    Write-Output "==> [Codex Engineer] Telemetry: duration=${elapsedS}s | $usageSummary"
  } else {
    Write-Output "==> [Codex Engineer] Telemetry: duration=${elapsedS}s"
  }

  $gitStatusLines = @()
  $gitDiffLines = @()
  $gitDiffHeadLines = @()
  if ($isGitRepo -and ($Mode -ne "review")) {
    $gitStatusLines = @(& git status --short 2>$null | Select-Object -First 40)
    if ($gitStatusLines.Count -gt 0) {
      $gitDiffLines = @(& git diff --stat 2>$null | Select-Object -First 40)
      if (-not $verbose) {
        $gitDiffHeadLines = @(& git diff HEAD 2>$null)
      }
    }
  }
  $finalSid = if (-not [string]::IsNullOrWhiteSpace($capturedSid)) { $capturedSid } else { $Session }
  Write-ConsoleStatus -Status "done" -Sid $finalSid -StartedAt $startEpoch -DurationS $elapsedS -ExitCodeVal 0 -UsageStr $usageSummary -GitStatusStr ($gitStatusLines -join "`n") -GitDiffStr ($gitDiffLines -join "`n")
  $consoleStatusFinalized = $true

  if (-not $verbose) {
    Write-Output "==> [Codex Engineer] Completed cleanly. Full process log: $logFile"
    if ((Test-Path -LiteralPath $OutputFile) -and ((Get-Item -LiteralPath $OutputFile).Length -gt 0)) {
      Write-Output ""
      Write-Output "=== Codex Final Summary ==="
      Get-Content -LiteralPath $OutputFile -Raw -Encoding UTF8 | Write-Output
    }
    if ($isGitRepo -and ($Mode -ne "review")) {
      if ($Worktree) {
        Write-Output "==> [Codex Engineer] Note: -Worktree was enabled; verify changes inside the created worktree (Git summary below reflects the original workspace checkout)."
      }
      if ($gitStatusLines.Count -gt 0) {
        Write-Output ""
        Write-Output "=== Git Workspace Changes ==="
        $gitStatusLines | ForEach-Object { Write-Output $_ }
        if ($gitDiffLines.Count -gt 0) {
          Write-Output "--- git diff --stat ---"
          $gitDiffLines | ForEach-Object { Write-Output $_ }
        }
        if ($gitDiffHeadLines.Count -gt 0) {
          Write-Output "--- git diff HEAD (inline preview) ---"
          if ($gitDiffHeadLines.Count -le 120) {
            $gitDiffHeadLines | ForEach-Object { Write-Output $_ }
          } else {
            $gitDiffHeadLines | Select-Object -First 120 | ForEach-Object { Write-Output $_ }
            Write-Output "... (diff truncated at 120 of $($gitDiffHeadLines.Count) lines; inspect specific files only if needed)"
          }
        }
      }
    }
  }
} finally {
  if ((Get-Variable -Name consoleStatusFinalized -Scope Local -ErrorAction SilentlyContinue) -and (-not $consoleStatusFinalized)) {
    try {
      $abortDur = if ($sw) { [int][Math]::Floor($sw.Elapsed.TotalSeconds) } else { 0 }
      Write-ConsoleStatus -Status "error" -Sid $Session -StartedAt $startEpoch -DurationS $abortDur -ExitCodeVal 130 -UsageStr "" -GitStatusStr "" -GitDiffStr ""
    } catch {}
  }
  if (-not [string]::IsNullOrWhiteSpace($tmpPromptFile) -and (Test-Path -LiteralPath $tmpPromptFile)) {
    Remove-Item -LiteralPath $tmpPromptFile -Force -ErrorAction SilentlyContinue
  }
  Pop-Location
}
