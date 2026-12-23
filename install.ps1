<#
.SYNOPSIS
  claude-code-kit installer for Windows (PowerShell). Calls install.sh through Git Bash.

.DESCRIPTION
  The kit's skills and hook are bash scripts, and Claude Code on Windows also runs commands through Git Bash,
  so Git for Windows is required. This script finds bash.exe, checks for jq, then passes its arguments to install.sh
  (always --mode copy on Windows).

.EXAMPLE
  .\install.ps1                                   # level user (~\.claude)
  .\install.ps1 -ClaudeMd
  .\install.ps1 -Scope project -Project C:\code\app -ClaudeMd
  .\install.ps1 -Skills fe-via-agy -NoHook
  .\install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
  [ValidateSet('user', 'project')] [string]$Scope = 'user',
  [string]$Project = (Get-Location).Path,
  [string]$Skills = '',
  [switch]$NoHook,
  [switch]$ClaudeMd,
  [switch]$Uninstall,
  [switch]$DryRun
)
$ErrorActionPreference = 'Stop'

function Find-GitBash {
  if ($env:CLAUDE_CODE_GIT_BASH_PATH -and (Test-Path $env:CLAUDE_CODE_GIT_BASH_PATH)) { return $env:CLAUDE_CODE_GIT_BASH_PATH }
  $candidates = @(
    "$env:ProgramFiles\Git\bin\bash.exe",
    "${env:ProgramFiles(x86)}\Git\bin\bash.exe",
    "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
  )
  $git = Get-Command git.exe -ErrorAction SilentlyContinue
  if ($git) { $candidates += (Join-Path (Split-Path (Split-Path $git.Source)) 'bin\bash.exe') }
  foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
  return $null
}

$bash = Find-GitBash
if (-not $bash) {
  Write-Error "Git Bash not found. Install Git for Windows: winget install Git.Git  (then reopen PowerShell)"
}
if (-not (Get-Command jq -ErrorAction SilentlyContinue)) {
  Write-Warning "jq is not in PATH. Install it: winget install jqlang.jq  (reopen the terminal afterwards)"
}

$kit = Split-Path -Parent $MyInvocation.MyCommand.Path
$argsList = @("$kit/install.sh".Replace('\', '/'), '--scope', $Scope, '--mode', 'copy')
if ($Scope -eq 'project') { $argsList += @('--project', $Project.Replace('\', '/')) }
if ($Skills) { $argsList += @('--skills', $Skills) }
if ($NoHook) { $argsList += '--no-hook' }
if ($ClaudeMd) { $argsList += '--claude-md' }
if ($Uninstall) { $argsList += '--uninstall' }
if ($DryRun) { $argsList += '--dry-run' }

# Use the Windows HOME (C:\Users\<you>) so ~/.claude is the same directory Claude Code uses.
if (-not $env:HOME) { $env:HOME = $env:USERPROFILE }
$env:CHERE_INVOKING = '1'
& $bash @argsList
exit $LASTEXITCODE
