# Offline validation of repair-antigravity.ps1 helpers (no Antigravity install required).
#Requires -Version 5.1
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
$repair = Join-Path $root "repair-antigravity.ps1"
$bat = Join-Path $root "repair-antigravity.bat"
$vbsTemplate = Join-Path $root "start-antigravity.vbs"

if (-not (Test-Path $repair)) { throw "missing repair-antigravity.ps1" }
if (-not (Test-Path $bat)) { throw "missing repair-antigravity.bat" }
if (-not (Test-Path $vbsTemplate)) { throw "missing start-antigravity.vbs" }

# Parse check: load as script block without executing the bottom flow
$astErrors = $null
$tokens = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($repair, [ref]$tokens, [ref]$astErrors)
if ($astErrors -and $astErrors.Count -gt 0) {
    $astErrors | ForEach-Object { Write-Host $_ }
    throw "repair-antigravity.ps1 has parse errors"
}

# Simulate VBS generation the same way the repair script does
$fakeDir = Join-Path ([System.IO.Path]::GetTempPath()) ("ag-repair-test-" + [guid]::NewGuid().ToString("n"))
New-Item -ItemType Directory -Path $fakeDir | Out-Null
$fakeExe = Join-Path $fakeDir "Antigravity.exe"
Set-Content -LiteralPath $fakeExe -Value "fake" -Encoding ASCII

$proxy = "http://127.0.0.1:7890"
$exeEscaped = $fakeExe.Replace('"', '""')
$proxyEscaped = $proxy.Replace('"', '""')
$vbsPath = Join-Path $fakeDir "start-antigravity.vbs"
@"
Option Explicit
Dim shell, env
Set shell = CreateObject("WScript.Shell")
Set env = shell.Environment("Process")
env("HTTP_PROXY") = "$proxyEscaped"
env("HTTPS_PROXY") = "$proxyEscaped"
shell.Run """$exeEscaped""", 1, False
"@ | Set-Content -LiteralPath $vbsPath -Encoding ASCII

$generated = Get-Content -LiteralPath $vbsPath -Raw
if ($generated -notmatch [regex]::Escape($fakeExe)) { throw "VBS missing exe path" }
if ($generated -notmatch "HTTP_PROXY") { throw "VBS missing HTTP_PROXY" }
if ($generated -notmatch [regex]::Escape($proxy)) { throw "VBS missing proxy url" }

$template = Get-Content -LiteralPath $vbsTemplate -Raw
if ($template -notmatch "HTTP_PROXY") { throw "template missing HTTP_PROXY" }
if ($template -notmatch "Antigravity.exe") { throw "template missing Antigravity.exe" }

Remove-Item -LiteralPath $fakeDir -Recurse -Force
Write-Host "PASS: parse + VBS generation simulation OK"
exit 0
