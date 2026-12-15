<#
.SYNOPSIS
  claude-code-kit installer cho Windows (PowerShell). Gọi install.sh qua Git Bash.

.DESCRIPTION
  Skill và hook của kit là script bash, và Claude Code trên Windows cũng chạy lệnh qua Git Bash,
  nên Git for Windows là bắt buộc. Script này tìm bash.exe, kiểm tra jq rồi chuyển tham số cho install.sh
  (luôn --mode copy trên Windows).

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
  Write-Error "Không tìm thấy Git Bash. Cài Git for Windows: winget install Git.Git  (rồi mở lại PowerShell)"
}
if (-not (Get-Command jq -ErrorAction SilentlyContinue)) {
  Write-Warning "Chưa có jq trong PATH. Cài: winget install jqlang.jq  (mở lại terminal sau khi cài)"
}

$kit = Split-Path -Parent $MyInvocation.MyCommand.Path
$argsList = @("$kit/install.sh".Replace('\', '/'), '--scope', $Scope, '--mode', 'copy')
if ($Scope -eq 'project') { $argsList += @('--project', $Project.Replace('\', '/')) }
if ($Skills) { $argsList += @('--skills', $Skills) }
if ($NoHook) { $argsList += '--no-hook' }
if ($ClaudeMd) { $argsList += '--claude-md' }
if ($Uninstall) { $argsList += '--uninstall' }
if ($DryRun) { $argsList += '--dry-run' }

# Dùng HOME của Windows (C:\Users\<you>) để ~/.claude trùng với thư mục Claude Code dùng.
if (-not $env:HOME) { $env:HOME = $env:USERPROFILE }
$env:CHERE_INVOKING = '1'
& $bash @argsList
exit $LASTEXITCODE
